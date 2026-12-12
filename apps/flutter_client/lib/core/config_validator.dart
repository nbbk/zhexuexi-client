import 'package:flutter_sing_box/flutter_sing_box.dart';
import '../l10n/l10n.dart';

/// 配置校验器（可注入 fake 做测试）。
abstract class ConfigValidator {
  /// 返回错误列表；空列表即合法。错误文案给诊断与日志用，不直接展示给
  /// 用户（用户侧只显示“配置校验失败，已保留旧配置继续跑”）。
  Future<List<String>> validate(Map<String, dynamic> config);
}

/// 官方 JSON Schema 校验（插件内置 sing-box 1.14 schema，纯离线）＋
/// 结构检查。
///
/// 两层缺一不可：schema 校验按官方字段表逐项核对（类型、枚举、必填）；
/// 结构检查是 builder 回归的快速防线（legacy 写法、tag 重复、
/// default_domain_resolver 缺失这类 schema 可能放过的、但 1.14 运行时
/// 一定会拒绝的问题）。
///
/// 注意（0.1.36）：schema 里没有内联 `geoip` 字段——上游 schema 生成器
/// 把它标了 `schema:"omit"`（值是动态国家码、无法枚举），0.1.35 还为
/// 此补过快照；现在不需要了，规则模式改走 `rule_set`（1.14 标准字段，
/// schema 直接认），内联 geoip 规则本身在 1.12+ 已被运行时作废。
class SingBoxSchemaConfigValidator implements ConfigValidator {
  SingBoxSchemaConfigValidator({this._assetLoader});

  final Future<String> Function(String)? _assetLoader;

  @override
  Future<List<String>> validate(Map<String, dynamic> config) async {
    final errors = <String>[];
    errors.addAll(structuralErrors(config));
    try {
      final validator = await SingBoxSchemaValidator.instance(
        assetLoader: _assetLoader,
      );
      final schemaErrors = validator.validateSync(config);
      for (final e in schemaErrors) {
        errors.add(e.toErrorString());
        errors.addAll(validator.diagnoseCombinatorError(config, e));
      }
    } catch (e) {
      // schema 加载失败不等于配置非法，但宁可不换配置、不冒险跑坏配置：
      // 记一条错误，让调用方按校验失败处理（保留旧配置）。
      errors.add(trf('schema 校验器加载失败：{0}', [e]));
    }
    return errors;
  }

  /// 是否 IP 字面量（IPv4 点分十进制，或含 `:` 的 IPv6 字面量）；
  /// 域名不是 IP，须走引导解析。
  static bool _isIpLiteral(String value) {
    if (value.contains(':')) return true;
    return RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(value);
  }

  /// 与 schema 无关的结构检查（纯同步，单测可直接调）。
  static List<String> structuralErrors(Map<String, dynamic> config) {
    final errors = <String>[];
    for (final section in ['dns', 'inbounds', 'outbounds', 'route']) {
      if (config[section] == null) errors.add(trf('缺少 {0} 段', [section]));
    }
    // DNS 段：legacy address 写法在 1.14 下会被核心直接拒绝。
    final dns = config['dns'];
    if (dns is Map<String, dynamic>) {
      final servers = dns['servers'];
      if (servers is List) {
        for (var i = 0; i < servers.length; i++) {
          final server = servers[i];
          if (server is Map<String, dynamic>) {
            if (server.containsKey('address')) {
              errors.add(trf('dns.servers[{0}] 仍是 legacy address 写法', [i]));
            }
            if (server['type'] == null) {
              errors.add(trf('dns.servers[{0}] 缺少 type', [i]));
            }
            // 带 detour 的 DNS 服务器必须写 IP、不能写域名：域名要先
            // 经 default_domain_resolver 解析才能建连，引导解析一死
            // 就全死（2026-11-26 根因：dns.google 经 Proxy 的引导
            // 依赖直连 1.1.1.1，国内直连境外解析被拦）。
            if (server.containsKey('detour')) {
              final srv = server['server'];
              if (srv is String && !_isIpLiteral(srv)) {
                errors.add(
                  trf('dns.servers[{0}] 带 detour 却用域名 {1}（须写 IP）', [i, srv]),
                );
              }
            }
          } else {
            errors.add(trf('dns.servers[{0}] 不是对象', [i]));
          }
        }
      } else {
        errors.add(tr('dns.servers 不是数组'));
      }
      // 0.1.46，P2-5；0.1.47：DNS 策略不再恒为 prefer_ipv6——默认档
      // 跟节点走（v4 入站 prefer_ipv4、v6 入站 prefer_ipv6），显式
      // 优先档按开关覆盖，选中节点已知无 v6 / “关闭（仅 IPv4）”时
      // ipv4_only。0.1.60：入站档位 v6 时生成器写 ipv6_only（只回
      // AAAA，sing-box dns.strategy 的合法值之一，见 schema）——
      // 四个策略值都是生成器会写的合法值，只拦非法值
      // （旧的“必须是 prefer_ipv6”会把 0.1.46 的正常配置当成校验
      // 失败拦在开关外）。
      const legalDnsStrategies = {
        'prefer_ipv4',
        'prefer_ipv6',
        'ipv4_only',
        'ipv6_only',
      };
      if (!legalDnsStrategies.contains(dns['strategy'])) {
        errors.add(
          tr('dns.strategy 不是合法值（prefer_ipv4/prefer_ipv6/ipv4_only/ipv6_only）'),
        );
      }
    }
    final route = config['route'];
    if (route is Map<String, dynamic>) {
      if (route['default_domain_resolver'] == null) {
        errors.add(tr('route 缺少 default_domain_resolver'));
      }
    }
    // 出站 tag 必须唯一，否则核心拒绝加载。
    final outbounds = config['outbounds'];
    if (outbounds is List) {
      final tags = <String>{};
      for (final ob in outbounds) {
        if (ob is Map<String, dynamic>) {
          final tag = ob['tag'] as String?;
          if (tag == null || tag.isEmpty) {
            errors.add(tr('有出站缺少 tag'));
          } else if (!tags.add(tag)) {
            errors.add(trf('出站 tag 重复：{0}', [tag]));
          }
        }
      }
    }
    return errors;
  }
}

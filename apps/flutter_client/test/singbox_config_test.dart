// 切片 2：sing-box 配置生成的回归测试。
//
// fixture 全部用脱敏数据（example.com / 203.0.113.x / 假 UUID），形状按
// 面板 1.3.37 的实际输出与 panel-adapter.md §6.1.2 的域名清单编。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/custom_rule.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_config.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';

Future<String> _fixture(String name) =>
    File('test/fixtures/$name').readAsString();

/// 取配置里的 dns.servers。
List<Map<String, dynamic>> _dnsServers(Map<String, dynamic> config) {
  final dns = config['dns'] as Map<String, dynamic>;
  return (dns['servers'] as List).cast<Map<String, dynamic>>();
}

/// 取配置里的 outbounds（按 tag 索引）。
Map<String, Map<String, dynamic>> _outboundsByTag(
  Map<String, dynamic> config,
) {
  final outbounds = config['outbounds'] as List;
  return {
    for (final ob in outbounds.cast<Map<String, dynamic>>())
      ob['tag'] as String: ob,
  };
}

void main() {
  group('DNS（客户端自生成，新格式）', () {
    test('两台服务器：直连 AliDNS DoH＋代理 8.8.8.8 DoH，默认 IPv4 优先', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      expect(result.skipped, isEmpty);

      final dns = result.config['dns'] as Map<String, dynamic>;
      // 0.1.46，P2-5：没选中节点时按出口优先开关，默认是 prefer_ipv4
      //（0.1.45 的默认是 prefer_ipv6，已改——与 Hiddify 默认关 v6
      // 的保守策略一致）。
      expect(dns['strategy'], 'prefer_ipv4');
      // 未列入规则的域名走代理 DNS（有节点时），不再走直连 DoT。
      expect(dns['final'], 'dns-proxy');

      final servers = _dnsServers(result.config);
      expect(servers.length, 2);
      final direct = servers[0];
      expect(direct['tag'], 'dns-direct');
      expect(direct['type'], 'https');
      // 直连解析走阿里云 223.5.5.5：1.1.1.1 国内直连被拦。
      expect(direct['server'], '223.5.5.5');
      expect(direct['server_port'], 443);
      expect(direct['path'], '/dns-query');
      // 直连解析不写 detour（detour 指 direct 出站时 1.14.4 run 拒绝）。
      expect(direct.containsKey('detour'), isFalse);
      expect(direct.containsKey('address'), isFalse);

      final proxy = servers[1];
      expect(proxy['tag'], 'dns-proxy');
      expect(proxy['type'], 'https');
      // 代理 DNS 必须写 IP 不能写域名：dns.google 要先经
      // default_domain_resolver 解析，直连解析一死就全死。
      expect(proxy['server'], '8.8.8.8');
      expect(proxy['server_port'], 443);
      // 代理 DNS 的 detour 必须是 selector 的 tag `Proxy`（逐字一致）。
      expect(proxy['detour'], 'Proxy');

      // 全配置里不许出现 legacy address 写法与已退场的 dns-dot。
      final flat = jsonEncode(result.config);
      expect(flat.contains('"address"'), isFalse);
      expect(flat.contains('dns-dot'), isFalse);
      expect(flat.contains('dns.google'), isFalse);
      expect(flat.contains('1.1.1.1'), isFalse);
    });

    test('DNS 规则：.cn 直连、TikTok / 测 IP / 社交 / 流媒体走代理', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      final dns = result.config['dns'] as Map<String, dynamic>;
      final rules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      expect(rules.length, 6);
      expect(rules[0]['domain_suffix'], ['.cn']);
      expect(rules[0]['server'], 'dns-direct');
      expect(
        (rules[1]['domain_suffix'] as List).contains('tiktok.com'),
        isTrue,
      );
      expect(rules[1]['server'], 'dns-proxy');
      expect(
        (rules[2]['domain_suffix'] as List).contains('ip-api.com'),
        isTrue,
      );
      expect(rules[2]['server'], 'dns-proxy');
      expect(
        (rules[3]['domain_suffix'] as List).contains('facebook.com'),
        isTrue,
      );
      expect(rules[3]['server'], 'dns-proxy');
      expect(
        (rules[4]['domain_suffix'] as List).contains('youtube.com'),
        isTrue,
      );
      expect(rules[4]['server'], 'dns-proxy');
      expect(
        (rules[5]['domain_suffix'] as List).contains('google.com'),
        isTrue,
      );
      expect(rules[5]['server'], 'dns-proxy');
    });
  });

  group('route 规则与出站组', () {
    test('面板 fixture：4 节点＋Proxy＋自动选择＋direct＋block', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      final byTag = _outboundsByTag(result.config);
      expect(byTag.length, 8);

      final proxy = byTag['Proxy']!;
      expect(proxy['type'], 'selector');
      expect(proxy['outbounds'], [
        '智利-直连',
        '香港-中转',
        '日本-直连',
        '新加坡-中转',
      ]);
      // 默认选第一个直连节点（智利-直连）。
      expect(proxy['default'], '智利-直连');

      final auto = byTag['自动选择']!;
      expect(auto['type'], 'urltest');
      expect(auto['url'], 'http://www.gstatic.com/generate_204');
      expect(auto['interval'], '5m');

      final route = result.config['route'] as Map<String, dynamic>;
      // 0.1.35：不传 geoipDbPath 时 final=Proxy（fail-closed：没库可查
      // 中国 IP，宁可多走代理、也不静默回 direct）；规则仍是 9 条
      // （没写 geoip-cn rule_set 规则）。
      expect(route['final'], 'Proxy');
      expect(route['default_domain_resolver'], 'dns-direct');
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();
      // 前两条（0.1.2 根因 R1，0.1.3 D 路第 1 步删掉 DNS 劫持，
      // 0.1.4 D 路第 2 步删掉 QUIC 阻断，0.1.5 加回，0.1.6 回滚删掉）：
      // sniff、私网旁路；其后才是 TikTok / 社交 / 流媒体 / 测 IP /
      // Google / GitHub → Proxy，.cn → direct。
      expect(rules.length, 9);
      expect(rules[0], {'action': 'sniff', 'timeout': '300ms'});
      expect(rules[1], {'ip_is_private': true, 'outbound': 'direct'});
      expect(rules[2]['outbound'], 'Proxy');
      expect(
        (rules[2]['domain_suffix'] as List).contains('tiktok.com'),
        isTrue,
      );
      expect(rules[3]['outbound'], 'Proxy');
      expect(
        (rules[3]['domain_suffix'] as List).contains('facebook.com'),
        isTrue,
      );
      expect(rules[4]['outbound'], 'Proxy');
      expect(
        (rules[4]['domain_suffix'] as List).contains('youtube.com'),
        isTrue,
      );
      expect(rules[5]['outbound'], 'Proxy');
      expect(
        (rules[5]['domain_suffix'] as List).contains('ip-api.com'),
        isTrue,
      );
      expect(rules[6]['outbound'], 'Proxy');
      expect(
        (rules[6]['domain_suffix'] as List).contains('google.com'),
        isTrue,
      );
      expect(rules[7]['outbound'], 'Proxy');
      expect(
        (rules[7]['domain_suffix'] as List).contains('github.com'),
        isTrue,
      );
      expect(rules[8]['domain_suffix'], ['.cn']);
      expect(rules[8]['outbound'], 'direct');
    });

    test('空节点：合法空配置，不引用不存在的 Proxy 组', () {
      final result = SingboxConfigBuilder.build([]);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag.keys, {'direct', 'block'});
      final route = result.config['route'] as Map<String, dynamic>;
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();
      // 无节点时也保留前两条（sniff / 私网旁路，都不
      // 引用 Proxy 组），其后只有 .cn。
      expect(rules.length, 3);
      expect(rules[0], {'action': 'sniff', 'timeout': '300ms'});
      expect(rules[1], {'ip_is_private': true, 'outbound': 'direct'});
      expect(rules[2]['domain_suffix'], ['.cn']);
      expect(route['final'], 'direct');
      // DNS 与入站、Clash API 照常在；节点为空没有 Proxy 组，
      // 代理 DNS 也不写 detour，服务器是 IP（域名无人解析）。
      // 无节点时 final 回落直连解析（没有代理可走）。
      final dnsServers = _dnsServers(result.config);
      expect(dnsServers.length, 2);
      expect(dnsServers[1].containsKey('detour'), isFalse);
      expect(dnsServers[1]['server'], '8.8.8.8');
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-direct');
      final inbounds = result.config['inbounds'] as List;
      expect((inbounds.first as Map)['listen_port'], 2080);
      final experimental = result.config['experimental'] as Map;
      expect(
        (experimental['clash_api'] as Map)['external_controller'],
        '127.0.0.1:9090',
      );
    });

    test('重名节点加 (2) 后缀，不丢节点', () {
      final nodes = [
        Node(
          name: '同名-直连',
          protocol: NodeProtocol.vless,
          address: '203.0.113.1',
          port: 443,
          source: NodeSource.direct,
          uuidOrPassword: '11111111-2222-3333-4444-555555555555',
          tls: true,
        ),
        Node(
          name: '同名-直连',
          protocol: NodeProtocol.vless,
          address: '203.0.113.2',
          port: 443,
          source: NodeSource.direct,
          uuidOrPassword: '11111111-2222-3333-4444-555555555555',
          tls: true,
        ),
      ];
      final result = SingboxConfigBuilder.build(nodes);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag.containsKey('同名-直连'), isTrue);
      expect(byTag.containsKey('同名-直连 (2)'), isTrue);
      final proxy = byTag['Proxy']!;
      expect(proxy['outbounds'], ['同名-直连', '同名-直连 (2)']);
    });

    test('全是中转节点时 selector 默认取第一个节点', () {
      final nodes = [
        Node(
          name: '甲-中转',
          protocol: NodeProtocol.trojan,
          address: '203.0.113.1',
          port: 443,
          source: NodeSource.relay,
          uuidOrPassword: 'example-password',
          tls: true,
        ),
        Node(
          name: '乙-中转',
          protocol: NodeProtocol.trojan,
          address: '203.0.113.2',
          port: 443,
          source: NodeSource.relay,
          uuidOrPassword: 'example-password',
          tls: true,
        ),
      ];
      final result = SingboxConfigBuilder.build(nodes);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['Proxy']!['default'], '甲-中转');
    });
  });

  group('节点出站字段', () {
    test('VLESS：UUID＋TLS SNI＋WS 路径与 Host 头', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      final vless = _outboundsByTag(result.config)['智利-直连']!;
      expect(vless['type'], 'vless');
      expect(vless['server'], 'cl04.example.com');
      expect(vless['server_port'], 24443);
      expect(vless['uuid'], '11111111-2222-3333-4444-555555555555');
      expect((vless['tls'] as Map)['server_name'], 'cl04.example.com');
      final transport = vless['transport'] as Map<String, dynamic>;
      expect(transport['type'], 'ws');
      expect(transport['path'], '/example-path');
      expect((transport['headers'] as Map)['Host'], 'cl04.example.com');
    });

    test('SS：加密方式与密码都在；VMess：alter_id 0、security auto', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      final byTag = _outboundsByTag(result.config);
      final ss = byTag['新加坡-中转']!;
      expect(ss['type'], 'shadowsocks');
      expect(ss['method'], 'aes-256-gcm');
      expect(ss['password'], 'example-ss-password');
      final vmess = byTag['日本-直连']!;
      expect(vmess['alter_id'], 0);
      expect(vmess['security'], 'auto');
      // 该 VMess 节点无 Host 头，transport 里不写 headers。
      expect((vmess['transport'] as Map).containsKey('headers'), isFalse);
    });

    test('链接列表：HY2 出站带密码＋TLS；SS 方法从链接里取', () async {
      final body = await _fixture('links_plain.txt');
      final parsed = parseLinkList(body);
      expect(parsed.nodes.length, 5);
      expect(parsed.failedCount, 1);
      final result = SingboxConfigBuilder.build(parsed.nodes);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      // VMess 先占了“日本-直连”，HY2 去重后是“日本-直连 (2)”。
      final hy2 = byTag['日本-直连 (2)']!;
      expect(hy2['type'], 'hysteria2');
      expect(hy2['password'], 'example-hy2-password');
      // 0.1.8：HY2 出站不填 up/down_mbps（删掉 0.1.7 的两行，回 BBR）。
      expect(hy2.containsKey('up_mbps'), isFalse);
      expect(hy2.containsKey('down_mbps'), isFalse);
      expect((hy2['tls'] as Map)['enabled'], isTrue);
      expect((hy2['tls'] as Map)['server_name'], 'hy2.example.com');
      final ss = byTag['新加坡-中转']!;
      expect(ss['method'], 'aes-256-gcm');
    });

    test('TUIC：uuid 与密码从 userInfo 拆开；拆不开的跳过', () {
      final ok = Node(
        name: 'TUIC-直连',
        protocol: NodeProtocol.tuic,
        address: '203.0.113.20',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555:example-password',
        tls: true,
        sni: 'tuic.example.com',
      );
      final bad = Node(
        name: '坏TUIC-直连',
        protocol: NodeProtocol.tuic,
        address: '203.0.113.21',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: 'no-colon-here',
        tls: true,
      );
      final result = SingboxConfigBuilder.build([ok, bad]);
      expect(result.skipped.length, 1);
      expect(result.skipped.first, contains('坏TUIC-直连'));
      final tuic = _outboundsByTag(result.config)['TUIC-直连']!;
      expect(tuic['uuid'], '11111111-2222-3333-4444-555555555555');
      expect(tuic['password'], 'example-password');
    });

    test('HY2/TUIC：alpn 与 congestion_control 解析后写回出站', () {
      final hy2 = Node(
        name: 'HY2-直连',
        protocol: NodeProtocol.hysteria2,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
        alpn: 'h3',
      );
      final tuic = Node(
        name: 'TUIC-直连',
        protocol: NodeProtocol.tuic,
        address: '203.0.113.20',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555:example-password',
        tls: true,
        sni: 'example.com',
        alpn: 'h3',
        congestionControl: 'bbr',
      );
      final result = SingboxConfigBuilder.build([hy2, tuic]);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      final hy2Out = byTag['HY2-直连']!;
      expect((hy2Out['tls'] as Map)['alpn'], ['h3']);
      final tuicOut = byTag['TUIC-直连']!;
      expect(tuicOut['congestion_control'], 'bbr');
      expect((tuicOut['tls'] as Map)['alpn'], ['h3']);
    });

    test('HY2/TUIC：没有 alpn 时不写 alpn 键、不写 congestion_control 键', () {
      final hy2 = Node(
        name: 'HY2-直连',
        protocol: NodeProtocol.hysteria2,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
      );
      final result = SingboxConfigBuilder.build([hy2]);
      expect(result.skipped, isEmpty);
      final hy2Out = _outboundsByTag(result.config)['HY2-直连']!;
      expect((hy2Out['tls'] as Map).containsKey('alpn'), isFalse);
      expect(hy2Out.containsKey('congestion_control'), isFalse);
      // 0.1.8：无 alpn 也不填 Brutal 带宽（两行已删，回 BBR）。
      expect(hy2Out.containsKey('up_mbps'), isFalse);
      expect(hy2Out.containsKey('down_mbps'), isFalse);
    });

    test('grpc 节点跳过不静默当裸 TCP；SS 缺方法跳过', () {
      final grpc = Node(
        name: 'GRPC-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.30',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        transport: 'grpc',
        tls: true,
      );
      final noMethod = Node(
        name: '无方法-中转',
        protocol: NodeProtocol.shadowsocks,
        address: '203.0.113.31',
        port: 8388,
        source: NodeSource.relay,
        uuidOrPassword: 'example-password',
      );
      final result = SingboxConfigBuilder.build([grpc, noMethod]);
      expect(result.skipped.length, 2);
      expect(result.skipped[0], contains('GRPC-直连'));
      expect(result.skipped[0], contains('grpc'));
      expect(result.skipped[1], contains('无方法-中转'));
      // 两个都跳过后仍是合法空配置。
      expect(_outboundsByTag(result.config).keys, {'direct', 'block'});
    });

    test('Trojan 出站带 TLS：tls.enabled=true 且 server_name 取节点 sni', () {
      // 0.1.33：第三方 trojan 解析出来曾是 tls=false，出站没有 tls
      // 对象，明文 TCP 打到只认 TLS 的服务端全灭；解析修好后出站
      // 必须带 tls.enabled=true，server_name 是解析到的 sni。
      final trojan = Node(
        name: '加拿大-多伦多01',
        protocol: NodeProtocol.trojan,
        address: 'ca.example.com',
        port: 52521,
        source: NodeSource.direct,
        uuidOrPassword: 'example-trojan-password',
        transport: 'tcp',
        tls: true,
        sni: 'ca.example.com',
      );
      final result = SingboxConfigBuilder.build([trojan]);
      final ob = _outboundsByTag(result.config)['加拿大-多伦多01']!;
      expect(ob['type'], 'trojan');
      expect(ob['password'], 'example-trojan-password');
      final tls = ob['tls'] as Map<String, dynamic>;
      expect(tls['enabled'], isTrue);
      expect(tls['server_name'], 'ca.example.com');
    });

    test('配置 JSON 可往返编解码', () async {
      final body = await _fixture('singbox_137.json');
      final nodes = parseSingboxJson(body).nodes;
      final result = SingboxConfigBuilder.build(nodes);
      final decoded = jsonDecode(result.toJsonString());
      expect(decoded, isA<Map<String, dynamic>>());
      expect((decoded['outbounds'] as List).length, 8);
    });
  });

  group('模式切换（切片 3：规则 / 全局 / 直连）', () {
    List<Node> twoNodes() => [
      Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
      ),
      Node(
        name: '乙-中转',
        protocol: NodeProtocol.trojan,
        address: '203.0.113.2',
        port: 443,
        source: NodeSource.relay,
        uuidOrPassword: 'example-password',
        tls: true,
      ),
    ];

    List<Map<String, dynamic>> dnsRules(Map<String, dynamic> config) {
      final dns = config['dns'] as Map<String, dynamic>;
      return (dns['rules'] as List).cast<Map<String, dynamic>>();
    }

    test('默认不传 mode 就是规则模式（老调用不受影响）', () {
      final result = SingboxConfigBuilder.build(twoNodes());
      final route = result.config['route'] as Map<String, dynamic>;
      // 0.1.35：不传 geoipDbPath 时 final=Proxy（fail-closed，见上）；
      // 0.1.33：规则模式内置组 5 → 6（新增 GitHub），规则总数 8 → 9。
      expect(route['final'], 'Proxy');
      expect((route['rules'] as List).length, 9);
    });

    test('全局模式：route 无规则、final 指 Proxy；DNS 全部走代理', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        mode: RoutingMode.global,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      // 全局模式 route 只有前两条（不引用 Proxy 的基础规则），无内置组。
      expect((route['rules'] as List).length, 2);
      expect(route['final'], 'Proxy');
      // 出站组还在（Proxy selector 与自动选择都在）。
      expect(_outboundsByTag(result.config).containsKey('Proxy'), isTrue);
      final rules = dnsRules(result.config);
      // 除 .cn 外全部走代理 DNS；.cn 恒走直连解析（0.1.2 全局慢 P1-1）。
      expect(rules[0]['domain_suffix'], ['.cn']);
      expect(rules[0]['server'], 'dns-direct');
      expect(
        rules.skip(1).every((r) => r['server'] == 'dns-proxy'),
        isTrue,
      );
    });

    test('全局模式无节点：final 回落 direct，不指不存在的 Proxy', () {
      final result = SingboxConfigBuilder.build(
        [],
        mode: RoutingMode.global,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect((route['rules'] as List).length, 2);
      expect(route['final'], 'direct');
      expect(_outboundsByTag(result.config).keys, {'direct', 'block'});
    });

    test('直连模式：route 无规则、final 是 direct；DNS 全部走直连解析', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        mode: RoutingMode.direct,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      // 直连模式 route 也只有前两条（都不引用 Proxy），无内置组。
      expect((route['rules'] as List).length, 2);
      expect(route['final'], 'direct');
      final rules = dnsRules(result.config);
      expect(rules.every((r) => r['server'] == 'dns-direct'), isTrue);
      // 直连模式没有任何一条 route 规则引用 Proxy。
      final routeRules =
          (route['rules'] as List).cast<Map<String, dynamic>>();
      expect(
        routeRules.any((r) => r['outbound'] == 'Proxy'),
        isFalse,
      );
      // 直连模式 final 同样走直连解析，不让任何 DNS 查询经代理。
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-direct');
      // 节点出站本身还在（直连模式不断核心，只是 route 不走它们）。
      expect(_outboundsByTag(result.config).containsKey('Proxy'), isTrue);
    });

    test('规则模式 DNS：.cn 直连、TikTok / 测 IP / 社交 / 流媒体走代理', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        mode: RoutingMode.rule,
      );
      final rules = dnsRules(result.config);
      expect(rules.length, 6);
      expect(rules[0]['server'], 'dns-direct');
      expect(rules[1]['server'], 'dns-proxy');
      expect(rules[2]['server'], 'dns-proxy');
      expect(rules[3]['server'], 'dns-proxy');
      expect(rules[4]['server'], 'dns-proxy');
      expect(rules[5]['server'], 'dns-proxy');
      expect(
        (rules[5]['domain_suffix'] as List).contains('google.com'),
        isTrue,
      );
      // 规则模式有节点时 final 走代理 DNS（未列入规则的域名也一样）。
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-proxy');
    });
  });

  group('规则模式 GEOIP（0.1.36：境外默认走代理，改走 rule_set）', () {
    const geoipPath = '/data/geoip-cn.srs';
    const geositePath = '/data/geosite-cn.srs';

    List<Node> twoNodes() => [
      Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
      ),
      Node(
        name: '乙-中转',
        protocol: NodeProtocol.trojan,
        address: '203.0.113.2',
        port: 443,
        source: NodeSource.relay,
        uuidOrPassword: 'example-password',
        tls: true,
      ),
    ];

    List<Map<String, dynamic>> routeRules(Map<String, dynamic> config) {
      final route = config['route'] as Map<String, dynamic>;
      return (route['rules'] as List).cast<Map<String, dynamic>>();
    }

    test('有节点＋传库路径：写 route.rule_set，geoip-cn 规则在 .cn 之后，final=Proxy', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': geoipPath,
        },
      ]);
      expect(route['final'], 'Proxy');
      final rules = routeRules(result.config);
      // sniff、私网旁路、六组白名单、.cn、geoip-cn，共 10 条。
      expect(rules.length, 10);
      expect(
        (rules[2]['domain_suffix'] as List).contains('tiktok.com'),
        isTrue,
      );
      expect(
        (rules[7]['domain_suffix'] as List).contains('github.com'),
        isTrue,
      );
      expect(rules[8]['domain_suffix'], ['.cn']);
      expect(rules[8]['outbound'], 'direct');
      expect(rules[9], {
        'rule_set': 'geoip-cn',
        'outbound': 'direct',
      });
    });

    test('未列入名单的境外域名（nodeseek.com）没有任何规则命中，落 final=Proxy', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['final'], 'Proxy');
      final rules = routeRules(result.config);
      // 全部 domain_suffix 规则里都没有 nodeseek.com：它不靠白名单，
      // 靠“境外默认走代理”兜底——以前 final=direct 时它直连撞墙。
      final suffixes = rules
          .where((r) => r.containsKey('domain_suffix'))
          .expand((r) => (r['domain_suffix'] as List).cast<String>());
      expect(suffixes.any((s) => s.contains('nodeseek.com')), isFalse);
    });

    test('.cn 规则在 geoip-cn 规则之前（域名直连优先于 IP 归属）', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
      );
      final rules = routeRules(result.config);
      final cnIndex = rules.indexWhere(
        (r) => (r['domain_suffix'] as List?)?.contains('.cn') ?? false,
      );
      final geoIndex = rules.indexWhere(
        (r) => r['rule_set'] == 'geoip-cn',
      );
      expect(cnIndex, isNot(-1));
      expect(geoIndex, isNot(-1));
      expect(cnIndex, lessThan(geoIndex));
    });

    test('自定义规则插在 geoip-cn 规则前面（用户规则优先）', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
        customRules: const [
          CustomRule(
            id: '1',
            domain: 'nodeseek.com',
            action: CustomRuleAction.proxy,
          ),
          CustomRule(
            id: '2',
            domain: 'example.com',
            action: CustomRuleAction.direct,
          ),
        ],
      );
      final rules = routeRules(result.config);
      final geoIndex = rules.indexWhere(
        (r) => r['rule_set'] == 'geoip-cn',
      );
      final proxyIndex = rules.indexWhere(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('nodeseek.com') ??
            false,
      );
      final directIndex = rules.indexWhere(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('example.com') ?? false,
      );
      expect(proxyIndex, lessThan(geoIndex));
      expect(directIndex, lessThan(geoIndex));
      expect(rules[proxyIndex]['outbound'], 'Proxy');
      expect(rules[directIndex]['outbound'], 'direct');
    });

    test('无节点：不写 rule_set 段、final 回落 direct', () {
      final result = SingboxConfigBuilder.build([], geoipDbPath: geoipPath);
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route.containsKey('rule_set'), isFalse);
      expect(route['final'], 'direct');
      final rules = routeRules(result.config);
      expect(rules.any((r) => r.containsKey('rule_set')), isFalse);
    });

    test('不传库路径：不写 rule_set 段、final 仍是 Proxy（fail-closed）', () {
      final result = SingboxConfigBuilder.build(twoNodes());
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route.containsKey('rule_set'), isFalse);
      // 缺库也不静默回 direct：中国 IP 会多走代理，不会直连撞墙；
      // 真正缺库时 applyNodes 那层 loud 失败（见 core_service_test）。
      expect(route['final'], 'Proxy');
      expect(routeRules(result.config).length, 9);
    });

    test('全局／直连模式不写 rule_set 段', () {
      for (final mode in [RoutingMode.global, RoutingMode.direct]) {
        final result = SingboxConfigBuilder.build(
          twoNodes(),
          mode: mode,
          geoipDbPath: geoipPath,
        );
        final route = result.config['route'] as Map<String, dynamic>;
        expect(route.containsKey('rule_set'), isFalse);
      }
    });

    test('回归（0.1.36/0.1.37）：规则模式配置里任何地方都不含 geoip/source_geoip/geosite 键', () {
      // 0.1.35 的内联 geoip 规则在 sing-box 1.12+ 直接作废，真机
      // Windows 与安卓都起不来；改走 rule_set 后，生成的配置里不许
      // 再出现 geoip/source_geoip 这两个键（route 与全部 rules 递归查）。
      // 0.1.37：内联 geosite 同样作废，一并禁掉（geosite-cn 只许以
      // rule_set 引用的形式出现，键名是 `rule_set` 不是 `geosite`）。
      bool hasInlineGeoKey(Object? node) {
        if (node is Map) {
          return node.keys.any(
                (k) =>
                    k == 'geoip' || k == 'source_geoip' || k == 'geosite',
              ) ||
              node.values.any(hasInlineGeoKey);
        }
        if (node is List) return node.any(hasInlineGeoKey);
        return false;
      }

      for (final result in [
        SingboxConfigBuilder.build(
          twoNodes(),
          geoipDbPath: geoipPath,
          geositeDbPath: geositePath,
        ),
        SingboxConfigBuilder.build(twoNodes()),
        SingboxConfigBuilder.build(
          twoNodes(),
          mode: RoutingMode.global,
          geoipDbPath: geoipPath,
          geositeDbPath: geositePath,
        ),
        SingboxConfigBuilder.build(
          twoNodes(),
          mode: RoutingMode.direct,
          geoipDbPath: geoipPath,
          geositeDbPath: geositePath,
        ),
      ]) {
        final route = result.config['route'] as Map<String, dynamic>;
        expect(hasInlineGeoKey(route), isFalse);
        final dns = result.config['dns'] as Map<String, dynamic>;
        expect(hasInlineGeoKey(dns), isFalse);
      }
    });
  });

  group('规则模式 GEOSITE（0.1.37：中国域名直连，淘宝／京东慢的修法）', () {
    const geositePath = '/data/geosite-cn.srs';
    const geoipPath = '/data/geoip-cn.srs';

    List<Node> twoNodes() => [
      Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
      ),
      Node(
        name: '乙-中转',
        protocol: NodeProtocol.trojan,
        address: '203.0.113.2',
        port: 443,
        source: NodeSource.relay,
        uuidOrPassword: 'example-password',
        tls: true,
      ),
    ];

    List<Map<String, dynamic>> routeRules(Map<String, dynamic> config) {
      final route = config['route'] as Map<String, dynamic>;
      return (route['rules'] as List).cast<Map<String, dynamic>>();
    }

    List<Map<String, dynamic>> dnsRules(Map<String, dynamic> config) {
      final dns = config['dns'] as Map<String, dynamic>;
      return (dns['rules'] as List).cast<Map<String, dynamic>>();
    }

    test('有节点＋两库路径：rule_set 两项（geosite 在前），geosite 规则在 .cn 之后、geoip 之前，final=Proxy', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
        geositeDbPath: geositePath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {
          'tag': 'geosite-cn',
          'type': 'local',
          'format': 'binary',
          'path': geositePath,
        },
        {
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': geoipPath,
        },
      ]);
      expect(route['final'], 'Proxy');
      final rules = routeRules(result.config);
      // sniff、私网旁路、六组白名单、.cn、geosite-cn、geoip-cn，共 11 条。
      expect(rules.length, 11);
      expect(rules[8]['domain_suffix'], ['.cn']);
      expect(rules[8]['outbound'], 'direct');
      expect(rules[9], {
        'rule_set': 'geosite-cn',
        'outbound': 'direct',
      });
      expect(rules[10], {
        'rule_set': 'geoip-cn',
        'outbound': 'direct',
      });
      // DNS：geosite-cn 规则在六组之后，走 dns-direct。
      final dns = dnsRules(result.config);
      final geoDnsIndex = dns.indexWhere(
        (r) => r['rule_set'] == 'geosite-cn',
      );
      expect(geoDnsIndex, isNot(-1));
      expect(dns[geoDnsIndex]['server'], 'dns-direct');
      final googleDnsIndex = dns.indexWhere(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('google.com') ?? false,
      );
      expect(googleDnsIndex, lessThan(geoDnsIndex));
    });

    test('只给 geosite 路径：只写 geosite 一项，geoip 规则不出', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geositeDbPath: geositePath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {
          'tag': 'geosite-cn',
          'type': 'local',
          'format': 'binary',
          'path': geositePath,
        },
      ]);
      final rules = routeRules(result.config);
      expect(rules.any((r) => r['rule_set'] == 'geoip-cn'), isFalse);
      expect(rules.any((r) => r['rule_set'] == 'geosite-cn'), isTrue);
      expect(route['final'], 'Proxy');
    });

    test('只给 geoip 路径：只写 geoip 一项，geosite 规则不出（0.1.36 行为不变）', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': geoipPath,
        },
      ]);
      final rules = routeRules(result.config);
      expect(rules.any((r) => r['rule_set'] == 'geosite-cn'), isFalse);
      final dns = dnsRules(result.config);
      expect(dns.any((r) => r['rule_set'] == 'geosite-cn'), isFalse);
    });

    test('不传 geosite 路径：不写 geosite 规则、final 仍是 Proxy（fail-closed）', () {
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['final'], 'Proxy');
      expect(routeRules(result.config).length, 10);
    });

    test('重叠域名代理优先：与 geosite-cn 重叠的代理组域名仍走代理（route 与 DNS 都是）', () {
      // 覆盖检查（2026-12-02，真 geosite-cn.srs 导出表）：
      // `dl.google.com`、`google-analytics.com` 字面就在 geosite-cn
      // 表里，另有 9 处是 geosite 条目落在代理组后缀之下；顺序保证
      // 它们先命中代理组规则。位置断言用规则下标，不靠域名本身在
      // 不在表里（表的内容由 update_geosite_db.py 的导出步骤保证）。
      final result = SingboxConfigBuilder.build(
        twoNodes(),
        geoipDbPath: geoipPath,
        geositeDbPath: geositePath,
      );
      final rules = routeRules(result.config);
      final googleIndex = rules.indexWhere(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('google.com') ?? false,
      );
      final geositeIndex = rules.indexWhere(
        (r) => r['rule_set'] == 'geosite-cn',
      );
      expect(googleIndex, isNot(-1));
      expect(geositeIndex, isNot(-1));
      expect(googleIndex, lessThan(geositeIndex));
      expect(rules[googleIndex]['outbound'], 'Proxy');
      final dns = dnsRules(result.config);
      final googleDnsIndex = dns.indexWhere(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('google.com') ?? false,
      );
      final geoDnsIndex = dns.indexWhere(
        (r) => r['rule_set'] == 'geosite-cn',
      );
      expect(googleDnsIndex, lessThan(geoDnsIndex));
      expect(dns[googleDnsIndex]['server'], 'dns-proxy');
    });

    test('无节点：不写 rule_set 段、不写 geosite 规则，final 回落 direct', () {
      final result = SingboxConfigBuilder.build(
        [],
        geoipDbPath: geoipPath,
        geositeDbPath: geositePath,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route.containsKey('rule_set'), isFalse);
      expect(route['final'], 'direct');
      expect(
        routeRules(result.config).any((r) => r.containsKey('rule_set')),
        isFalse,
      );
      expect(
        dnsRules(result.config).any((r) => r.containsKey('rule_set')),
        isFalse,
      );
    });

    test('全局／直连模式不写 rule_set 段、不写 geosite 规则', () {
      for (final mode in [RoutingMode.global, RoutingMode.direct]) {
        final result = SingboxConfigBuilder.build(
          twoNodes(),
          mode: mode,
          geoipDbPath: geoipPath,
          geositeDbPath: geositePath,
        );
        final route = result.config['route'] as Map<String, dynamic>;
        expect(route.containsKey('rule_set'), isFalse);
        expect(
          routeRules(result.config).any((r) => r.containsKey('rule_set')),
          isFalse,
        );
        expect(
          dnsRules(result.config).any((r) => r.containsKey('rule_set')),
          isFalse,
        );
      }
    });
  });

  group('selector 默认节点与 tag 映射（切片 4）', () {
    Node node(
      String name,
      NodeSource source, {
      NodeProtocol protocol = NodeProtocol.vless,
      String transport = 'tcp',
    }) => Node(
      name: name,
      protocol: protocol,
      address: '203.0.113.1',
      port: 443,
      source: source,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      transport: transport,
      tls: true,
    );

    test('tagForNode：名字就是 tag；重名加 (2) 后缀，与配置一致', () {
      final a = node('香港-中转', NodeSource.relay);
      final b = node('香港-中转', NodeSource.relay);
      final c = node('智利-直连', NodeSource.direct);
      final nodes = [a, b, c];
      expect(SingboxConfigBuilder.tagForNode(nodes, a), '香港-中转');
      expect(SingboxConfigBuilder.tagForNode(nodes, b), '香港-中转 (2)');
      expect(SingboxConfigBuilder.tagForNode(nodes, c), '智利-直连');
      // 和 build() 生成的 tag 对得上（同一个列表、同一套去重）。
      final built = SingboxConfigBuilder.build(nodes);
      final tags = _outboundsByTag(built.config).keys;
      expect(tags, containsAll(['香港-中转', '香港-中转 (2)', '智利-直连']));
    });

    test('tagForNode：生成时会被跳过的节点返回 null', () {
      final grpc = node(
        'grpc-直连',
        NodeSource.direct,
        transport: 'grpc',
      );
      final unknown = node(
        '未知-直连',
        NodeSource.direct,
        protocol: NodeProtocol.unknown,
      );
      final ok = node('智利-直连', NodeSource.direct);
      final nodes = [grpc, unknown, ok];
      expect(SingboxConfigBuilder.tagForNode(nodes, grpc), isNull);
      expect(SingboxConfigBuilder.tagForNode(nodes, unknown), isNull);
      expect(SingboxConfigBuilder.tagForNode(nodes, ok), '智利-直连');
    });

    test('selectorTagForNode（0.1.45）：每条入站各占自己的一位，不再是组 tag', () {
      // 0.1.45 起 selector 钉死入站：同节点多入站不再归成 urltest 组，
      // 选哪个入站就切哪个的出站 tag（以前只占组 tag 一位，拿自身
      // tag 去 PUT 会 400）。
      final realityA = node('测试机-reality-443-A', NodeSource.direct);
      final realityB = node('测试机-reality-443-B', NodeSource.relay);
      final hy2A = node('测试机-hy2-443-A', NodeSource.direct);
      final single = node('智利-直连', NodeSource.direct);
      final nodes = [realityA, realityB, hy2A, single];
      // 测速仍用自身 tag（delay 接口认出站 tag）。
      expect(
        SingboxConfigBuilder.tagForNode(nodes, realityA),
        '测试机-reality-443-A',
      );
      // 切换认的就是自身 tag（与 tagForNode 同一个值）。
      expect(
        SingboxConfigBuilder.selectorTagForNode(nodes, realityA),
        '测试机-reality-443-A',
      );
      expect(
        SingboxConfigBuilder.selectorTagForNode(nodes, realityB),
        '测试机-reality-443-B',
      );
      expect(
        SingboxConfigBuilder.selectorTagForNode(nodes, hy2A),
        '测试机-hy2-443-A',
      );
      expect(
        SingboxConfigBuilder.selectorTagForNode(nodes, single),
        '智利-直连',
      );
      // 和 build() 的 selector 成员、default 对得上。
      final built = SingboxConfigBuilder.build(nodes);
      final byTag = _outboundsByTag(built.config);
      expect(byTag['Proxy']!['outbounds'], [
        '测试机-reality-443-A',
        '测试机-reality-443-B',
        '测试机-hy2-443-A',
        '智利-直连',
      ]);
      expect(byTag['Proxy']!['default'], '测试机-reality-443-A');
      // 没有 per-node urltest 组了。
      expect(byTag.containsKey('测试机'), isFalse);
    });

    test('selectorTagForNode：生成时会被跳过的节点返回 null', () {
      final grpc = node(
        'grpc-直连',
        NodeSource.direct,
        transport: 'grpc',
      );
      final ok = node('智利-直连', NodeSource.direct);
      final nodes = [grpc, ok];
      expect(SingboxConfigBuilder.selectorTagForNode(nodes, grpc), isNull);
      expect(
        SingboxConfigBuilder.selectorTagForNode(nodes, ok),
        '智利-直连',
      );
    });

    test('defaultNodeName：第一个直连节点；没有直连时取第一个', () {
      expect(
        SingboxConfigBuilder.defaultNodeName([
          node('甲-中转', NodeSource.relay),
          node('乙-直连', NodeSource.direct),
        ]),
        '乙-直连',
      );
      expect(
        SingboxConfigBuilder.defaultNodeName([
          node('甲-中转', NodeSource.relay),
          node('乙-中转', NodeSource.relay),
        ]),
        '甲-中转',
      );
      expect(SingboxConfigBuilder.defaultNodeName([]), isNull);
      // 全是跳过的节点时也没有默认节点。
      expect(
        SingboxConfigBuilder.defaultNodeName([
          node('grpc-直连', NodeSource.direct, transport: 'grpc'),
        ]),
        isNull,
      );
    });

    test('build(selectedNodeName)：selector 默认用指定的节点', () {
      final nodes = [
        node('甲-直连', NodeSource.direct),
        node('乙-中转', NodeSource.relay),
      ];
      final result = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '乙-中转',
      );
      final proxy = _outboundsByTag(result.config)['Proxy']!;
      expect(proxy['default'], '乙-中转');
    });

    test('build(selectedNodeName)：名字不在列表里、或节点被跳过时回落默认', () {
      final nodes = [
        node('甲-直连', NodeSource.direct),
        node('乙-中转', NodeSource.relay),
      ];
      final unknown = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '不存在的节点',
      );
      expect(
        _outboundsByTag(unknown.config)['Proxy']!['default'],
        '甲-直连',
      );
      final skipped = SingboxConfigBuilder.build(
        [
          node('甲-直连', NodeSource.direct),
          node('grpc-中转', NodeSource.relay, transport: 'grpc'),
        ],
        selectedNodeName: 'grpc-中转',
      );
      expect(
        _outboundsByTag(skipped.config)['Proxy']!['default'],
        '甲-直连',
      );
    });

    test('build 不传 selectedNodeName 时默认规则不变（老调用不受影响）', () {
      final nodes = [
        node('甲-中转', NodeSource.relay),
        node('乙-直连', NodeSource.direct),
      ];
      final result = SingboxConfigBuilder.build(nodes);
      expect(
        _outboundsByTag(result.config)['Proxy']!['default'],
        '乙-直连',
      );
    });
  });

  group('自定义规则与 TUN（切片 6）', () {
    Node ruleNode(String name, NodeSource source) => Node(
      name: name,
      protocol: NodeProtocol.vless,
      address: '203.0.113.1',
      port: 443,
      source: source,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      tls: true,
    );

    test('自定义规则插在内置规则前面；DNS 映射同样在前', () {
      final rules = [
        const CustomRule(
          id: '1',
          domain: 'example.com',
          action: CustomRuleAction.direct,
        ),
        const CustomRule(
          id: '2',
          domain: 'work.example.net',
          action: CustomRuleAction.proxy,
        ),
      ];
      final result = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        customRules: rules,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      final routeRules = (route['rules'] as List).cast<Map<String, dynamic>>();
      // 0.1.6：route 前 2 条是前缀（sniff/私网旁路，
      // QUIC 阻断随 0.1.6 回滚删掉），自定义规则在 [2][3]、TikTok 在 [4]。
      expect(routeRules[2]['domain_suffix'], ['example.com']);
      expect(routeRules[2]['outbound'], 'direct');
      expect(routeRules[3]['domain_suffix'], ['work.example.net']);
      expect(routeRules[3]['outbound'], 'Proxy');
      expect(
        routeRules[4]['domain_suffix'],
        SingboxConfigBuilder.tiktokSuffixes,
      );

      final dns = result.config['dns'] as Map<String, dynamic>;
      final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      expect(dnsRules[0]['domain_suffix'], ['example.com']);
      expect(dnsRules[0]['server'], 'dns-direct');
      expect(dnsRules[1]['domain_suffix'], ['work.example.net']);
      expect(dnsRules[1]['server'], 'dns-proxy');
    });

    test('关闭的规则不进配置；没有节点时走代理的规则不进', () {
      final disabled = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        customRules: [
          const CustomRule(
            id: '1',
            domain: 'example.com',
            action: CustomRuleAction.direct,
            enabled: false,
          ),
        ],
      );
      expect(jsonEncode(disabled.config).contains('example.com'), isFalse);

      final noNodes = SingboxConfigBuilder.build(
        [],
        customRules: [
          const CustomRule(
            id: '1',
            domain: 'proxy.example.com',
            action: CustomRuleAction.proxy,
          ),
          const CustomRule(
            id: '2',
            domain: 'direct.example.com',
            action: CustomRuleAction.direct,
          ),
        ],
      );
      final route = noNodes.config['route'] as Map<String, dynamic>;
      final routeRules = (route['rules'] as List).cast<Map<String, dynamic>>();
      // 无节点：2 条前缀＋直连自定义 1 条＋.cn 1 条＝4 条；
      // 走代理的自定义规则没进（没有 Proxy 组可指）。
      expect(routeRules.length, 4);
      expect(routeRules[2]['domain_suffix'], ['direct.example.com']);
    });

    test('tunEnabled=true 加一条 tun 入站；=false 不写', () {
      final off = SingboxConfigBuilder.build([
        ruleNode('甲-直连', NodeSource.direct),
      ]);
      final offInbounds = off.config['inbounds'] as List;
      expect(offInbounds.length, 1);

      final on = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        tunEnabled: true,
      );
      final onInbounds = on.config['inbounds'] as List;
      expect(onInbounds.length, 2);
      final tun = onInbounds[1] as Map<String, dynamic>;
      expect(tun['type'], 'tun');
      expect(tun['tag'], 'tun-in');
      expect(tun['auto_route'], isTrue);
    });

    test('tun 入站写 stack: gvisor（0.1.10，TUN 回包修法）', () {
      // 0.1.10：TUN 栈从默认（mixed）改成 gvisor——system 栈的 TCP
      // 回包链（内核监听器→内核路由进 tun0→NAT LookupBack→写回）
      // 在死态真机上断了，gvisor 把 TCP 全收进用户态 netstack、
      // 响应直接写回 TUN fd，整条脆弱链一次绕过。2026-11-26 的
      // “不写 stack”禁令已解除：上游 option/tun.go:52 的 Stack
      // 字段（enum system,gvisor,mixed）已补进本地 schema 快照，
      // gen_models.dart 重生成了 TunInbound 模型，校验放行。
      final on = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        tunEnabled: true,
      );
      final tun =
          (on.config['inbounds'] as List)[1] as Map<String, dynamic>;
      expect(tun['stack'], 'gvisor');
      // 0.1.45 follow-up：地址加回 v4＋v6 两段（0.1.43 的值；0.1.44
      // 曾回滚到只有 v4 一段）。string 或 list 都认，这里固定写两段
      // 列表。
      expect(tun['address'], ['172.19.0.1/30', 'fdfe:dcba:9876::1/126']);
      expect(tun['strict_route'], isTrue);
      expect(tun['mtu'], 1500);
    });

    test('TUN 地址是 v4＋v6 两段（0.1.45 follow-up 加回 v6 段）', () {
      // 0.1.44 回滚到只有 v4 一段后，应用的 v6 流量根本进不了隧道，
      // 浏览器查 IP 全显示 v4（0.1.44 上选 v6 入站，四个查 IP 的站
      // 全是 v4）。0.1.43 全断的根因不是 TUN v6 本身，而是当时 DNS
      // 写死 prefer_ipv6、v6 流量不分节点全进隧道撞上无 v6 的节点；
      // 0.1.45 的 DNS 跟随就是 guard（选 v4 入站时 prefer_ipv4，
      // 应用只解析 v4，不会有 v6 流量进隧道），所以 v6 段可以加回来。
      final on = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        tunEnabled: true,
      );
      final tun =
          (on.config['inbounds'] as List)[1] as Map<String, dynamic>;
      final addresses = tun['address'] as List;
      expect(addresses.length, 2);
      expect(addresses[0], '172.19.0.1/30');
      expect(addresses[1], 'fdfe:dcba:9876::1/126');
      expect((addresses[1] as String).contains(':'), isTrue);
      // 其余 TUN 字段不动：gvisor 栈、自动路由、严格路由、MTU 1500。
      expect(tun['stack'], 'gvisor');
      expect(tun['auto_route'], isTrue);
      expect(tun['strict_route'], isTrue);
      expect(tun['mtu'], 1500);
    });

    test('TUN MTU 是 1500，不写 9000（2026-11-26 二轮修复）', () {
      // 9000 远高于手机物理 MTU 约 1500，大包分片/黑洞风险；
      // 拨测不走 TUN 所以它不是拨测全灭的主因，只是叠加因素。
      final on = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        tunEnabled: true,
      );
      final tun =
          (on.config['inbounds'] as List)[1] as Map<String, dynamic>;
      expect(tun['mtu'], 1500);
    });

    test('route 写 auto_detect_interface，不写 default_interface / '
        'override_android_vpn / bind_interface（0.1.9）', () {
      // 0.1.9：route 写 `auto_detect_interface: true`（016 已证
      // guard 在 Android 上不触发：`C.IsLinux` 为真；写上后拨号
      // 挂 ProtectFunc() 走 protect(fd) 绕过 TUN）。2026-11-26
      // 的旧说法（“Android 上写了就启动报错”）是把 goos.IsLinux
      // 与 constant.IsLinux 混为一谈，已纠正，见 singbox_config.dart
      // 的 route 注释；其余三项仍不写。
      final on = SingboxConfigBuilder.build(
        [ruleNode('甲-直连', NodeSource.direct)],
        tunEnabled: true,
      );
      final route = on.config['route'] as Map<String, dynamic>;
      expect(route['auto_detect_interface'], isTrue);
      expect(route.containsKey('default_interface'), isFalse);
      expect(route.containsKey('override_android_vpn'), isFalse);
      final outbounds = on.config['outbounds'] as List;
      for (final ob in outbounds.cast<Map<String, dynamic>>()) {
        expect(ob.containsKey('bind_interface'), isFalse);
      }
    });

    test('DNS 摘要含 DoH 双路、默认 IPv4 优先、不回落明文、防泄漏不可关闭', () {
      final text = SingboxConfigBuilder.dnsSummary
          .map((e) => '${e.label}：${e.value}')
          .join('\n');
      expect(text, contains('223.5.5.5'));
      expect(text, contains('8.8.8.8/dns-query'));
      // 0.1.46，P2-5：静态文案不再是“优先 IPv6（prefer_ipv6）”，
      // 改成“按选中节点与出口优先定（默认 IPv4 优先）”；当前生效值
      // 是设置页那行动态的“当前解析策略”。
      expect(text, contains('IPv4 优先'));
      expect(text, contains('不可关闭'));
      // 退场的写法不许再出现在摘要里。
      expect(text.contains('dns.google'), isFalse);
      expect(text.contains('1.1.1.1'), isFalse);
      expect(text.contains('8.8.8.8:853'), isFalse);
    });
  });

  group('切片 10：REALITY / AnyTLS / SOCKS5 出站（0.1.45：同节点 fallback 组已撤）', () {
    // 契约样例（~/workspace/slice10-fixtures/contract.md）：先解析
    // 再生成，出站与分组必须与契约一致。
    const contractBase64 =
        'dmxlc3M6Ly8xMTExMTExMS0yMjIyLTMzMzMtNDQ0NC01NTU1NTU1NTU1NTVAMjAzLjAuMTEzLjE6NDQzP2VuY3J5cHRpb249bm9uZSZzZWN1cml0eT1yZWFsaXR5JnBiaz1BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBJnNpZD1hYmNkZWYwMSZzbmk9d3d3Lm1pY3Jvc29mdC5jb20mZnA9Y2hyb21lJnR5cGU9dGNwJmZsb3c9eHRscy1ycHJ4LXZpc2lvbiNleGFtcGxlLW5vZGUtcmVhbGl0eS00NDMKYW55dGxzOi8vMTExMTExMTEtMjIyMi0zMzMzLTQ0NDQtNTU1NTU1NTU1NTU1QDIwMy4wLjExMy4xOjQ0Mz9zbmk9ZXhhbXBsZS5jb20jZXhhbXBsZS1ub2RlLWFueXRscy00NDMKc29ja3M1Oi8vdXNlcjE6cGFzczEyMzRAMjAzLjAuMTEzLjE6MTA4MCNleGFtcGxlLW5vZGUtc29ja3MtMTA4MAo=';

    List<Node> contractNodes() =>
        parseLinkList(contractBase64).nodes;

    test('契约三节点：出站形状与契约逐字一致', () {
      final result = SingboxConfigBuilder.build(contractNodes());
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);

      final reality = byTag['example-node-reality-443']!;
      expect(reality, {
        'type': 'vless',
        'tag': 'example-node-reality-443',
        'server': '203.0.113.1',
        'server_port': 443,
        'uuid': '11111111-2222-3333-4444-555555555555',
        'flow': 'xtls-rprx-vision',
        'tls': {
          'enabled': true,
          'server_name': 'www.microsoft.com',
          'utls': {'enabled': true, 'fingerprint': 'chrome'},
          'reality': {
            'enabled': true,
            'public_key':
                'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
            'short_id': 'abcdef01',
          },
        },
      });

      final anytls = byTag['example-node-anytls-443']!;
      expect(anytls, {
        'type': 'anytls',
        'tag': 'example-node-anytls-443',
        'server': '203.0.113.1',
        'server_port': 443,
        'password': '11111111-2222-3333-4444-555555555555',
        'tls': {'enabled': true, 'server_name': 'example.com'},
      });

      final socks = byTag['example-node-socks-1080']!;
      expect(socks, {
        'type': 'socks',
        'tag': 'example-node-socks-1080',
        'server': '203.0.113.1',
        'server_port': 1080,
        'version': '5',
        'username': 'user1',
        'password': 'pass1234',
      });
    });

    test('契约三节点（0.1.45）：不再成 urltest 组，selector 各占一位', () {
      final result = SingboxConfigBuilder.build(contractNodes());
      final byTag = _outboundsByTag(result.config);

      // 0.1.45 起同节点多入站不再归成 urltest 组（组名就是节点名的
      // 那个组撤了）：组内自动切入站会盖掉用户点的入站（用户
      // 2026-12-05 真机报：选了 hy2-443-A，流量走了 hy2-443-v6-A）。
      expect(byTag.containsKey('example-node'), isFalse);

      // selector 里每条入站各占自己的一位，默认是第一个直连入站
      // 自己的 tag。
      final proxy = byTag['Proxy']!;
      expect(proxy['type'], 'selector');
      expect(proxy['outbounds'], [
        'example-node-reality-443',
        'example-node-anytls-443',
        'example-node-socks-1080',
      ]);
      expect(proxy['default'], 'example-node-reality-443');

      // '自动选择' 仍列全部节点自己的 tag（原有行为）。
      final auto = byTag['自动选择']!;
      expect(auto['outbounds'], [
        'example-node-reality-443',
        'example-node-anytls-443',
        'example-node-socks-1080',
      ]);
    });

    test('单个入站的节点直接进 selector（0.1.45：本来就没有组）', () {
      final nodes = [
        parseNodeLink(
          'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
          '?encryption=none&security=reality'
          '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
          '&sid=abcdef01&sni=www.microsoft.com&fp=chrome&type=tcp'
          '&flow=xtls-rprx-vision#example-node-reality-443',
        )!,
      ];
      final result = SingboxConfigBuilder.build(nodes);
      final byTag = _outboundsByTag(result.config);
      expect(byTag.containsKey('example-node'), isFalse);
      expect(byTag['Proxy']!['outbounds'], ['example-node-reality-443']);
      expect(byTag['Proxy']!['default'], 'example-node-reality-443');
    });

    test('多入站节点＋单入站节点混排（0.1.45）：selector 按顺序列全部入站', () {
      final nodes = [
        ...contractNodes(),
        Node(
          name: '智利-直连',
          protocol: NodeProtocol.vless,
          address: '203.0.113.2',
          port: 443,
          source: NodeSource.direct,
          uuidOrPassword: '11111111-2222-3333-4444-555555555555',
          tls: true,
          sni: 'cl04.example.com',
        ),
      ];
      final result = SingboxConfigBuilder.build(nodes);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['Proxy']!['outbounds'], [
        'example-node-reality-443',
        'example-node-anytls-443',
        'example-node-socks-1080',
        '智利-直连',
      ]);
      // 默认选第一个直连节点：契约三节点都是直连来源，第一个是
      // reality 入站自己的 tag。
      expect(byTag['Proxy']!['default'], 'example-node-reality-443');
    });

    test('selectedNodeName 指向某入站时默认就是该入站自己的 tag', () {
      final result = SingboxConfigBuilder.build(
        contractNodes(),
        selectedNodeName: 'example-node-anytls-443',
      );
      final byTag = _outboundsByTag(result.config);
      expect(byTag['Proxy']!['default'], 'example-node-anytls-443');
    });

    test('REALITY 指纹缺省时按 chrome 写；无 flow 时不写 flow', () {
      final node = Node(
        name: 'example-node-reality-443',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'www.microsoft.com',
        realityPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        realityShortId: 'abcdef01',
      );
      final result = SingboxConfigBuilder.build([node]);
      final byTag = _outboundsByTag(result.config);
      final reality = byTag['example-node-reality-443']!;
      final tls = reality['tls'] as Map<String, dynamic>;
      expect(
        (tls['utls'] as Map<String, dynamic>)['fingerprint'],
        'chrome',
      );
      expect(reality.containsKey('flow'), isFalse);
    });

    test('SOCKS5 缺用户名：跳过并给出原因', () {
      final node = Node(
        name: 'example-node-socks-1080',
        protocol: NodeProtocol.socks5,
        address: '203.0.113.1',
        port: 1080,
        source: NodeSource.direct,
        uuidOrPassword: 'pass1234',
      );
      final result = SingboxConfigBuilder.build([node]);
      expect(result.skipped, ['example-node-socks-1080：缺少 SOCKS5 用户名']);
      final byTag = _outboundsByTag(result.config);
      expect(byTag.containsKey('example-node-socks-1080'), isFalse);
    });
  });

  group('0.1.45：选哪个入站就走哪个（钉死入站＋DNS 跟随）', () {
    // 用户 2026-12-05 真机报：选了测试机-hy2-443-A（v4），日志里
    // Telegram 流量却走了测试机-hy2-443-v6-A——多入站节点归成
    // urltest 组、组内自动切入站，再加上 DNS 写死 prefer_ipv6，
    // 选 v4 也不落地 v4。

    Node v4Hy2() => Node(
      name: '测试机-hy2-443-A',
      protocol: NodeProtocol.hysteria2,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
    );

    // v6 的真实形态：server 是域名＋AAAA，不是字面量 v6 地址；
    // 名字里的 -v6-（在 A/B 前）是 v6 判定的另一路。
    Node v6Hy2() => Node(
      name: '测试机-hy2-443-v6-A',
      protocol: NodeProtocol.hysteria2,
      address: 'hy2test.930327.xyz',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
    );

    String dnsStrategy(Map<String, dynamic> config) =>
        (config['dns'] as Map<String, dynamic>)['strategy'] as String;

    test('选 v4 入站：selector 默认是该入站 tag，strategy 是 ipv4_only（0.1.61 fail-closed）', () {
      final nodes = [v4Hy2(), v6Hy2()];
      final result = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '测试机-hy2-443-A',
      );
      final byTag = _outboundsByTag(result.config);
      expect(byTag['Proxy']!['default'], '测试机-hy2-443-A');
      expect(byTag['Proxy']!['outbounds'], [
        '测试机-hy2-443-A',
        '测试机-hy2-443-v6-A',
      ]);
      // 0.1.61：无档位 v4 节点＋没测过时不再是 prefer_ipv4（仍回
      // AAAA，安卓 Chrome 先试 v6 撞上没 v6 的出口而死），改成
      // ipv4_only；探明有 v6 后才是 prefer_ipv4（见 046 测试）。
      expect(dnsStrategy(result.config), 'ipv4_only');
    });

    test('选 v6 入站（域名＋-v6- 名）：selector 默认是该入站 tag，strategy 是 prefer_ipv6', () {
      final nodes = [v4Hy2(), v6Hy2()];
      final result = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '测试机-hy2-443-v6-A',
      );
      final byTag = _outboundsByTag(result.config);
      expect(byTag['Proxy']!['default'], '测试机-hy2-443-v6-A');
      expect(dnsStrategy(result.config), 'prefer_ipv6');
    });

    test('自动选择：选中节点后 strategy 跟节点族走，没选才默认 prefer_ipv4', () {
      final nodes = [v4Hy2(), v6Hy2()];
      // 0.1.45 follow-up：自动选择挑中 v4 入站就 ipv4_only（0.1.61
      // fail-closed：没测过时不发 AAAA），挑中 v6 入站就
      // prefer_ipv6——不然自动选中无 v6 的节点时，v6 流量进隧道撞
      // 上无 v6 的节点，就是 0.1.43 全断的重演。探明有 v6 的 v4
      // 入站仍是 prefer_ipv4（见 046 测试）。
      final autoV4 = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '测试机-hy2-443-A',
        autoSelect: true,
      );
      expect(_outboundsByTag(autoV4.config)['Proxy']!['default'], '测试机-hy2-443-A');
      expect(dnsStrategy(autoV4.config), 'ipv4_only');
      final autoV6 = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '测试机-hy2-443-v6-A',
        autoSelect: true,
      );
      expect(_outboundsByTag(autoV6.config)['Proxy']!['default'], '测试机-hy2-443-v6-A');
      expect(dnsStrategy(autoV6.config), 'prefer_ipv6');
      // 没选节点时才是默认规则＋prefer_ipv4（0.1.46，P2-5：默认
      // 从 prefer_ipv6 改成 prefer_ipv4）。
      final none = SingboxConfigBuilder.build(nodes);
      expect(_outboundsByTag(none.config)['Proxy']!['default'], '测试机-hy2-443-A');
      expect(dnsStrategy(none.config), 'prefer_ipv4');
    });

    test('dnsStrategyForSelection：名字不在列表里回 prefer_ipv4；字面量 v6 地址认 v6', () {
      final nodes = [v4Hy2(), v6Hy2()];
      // 0.1.46，P2-5：名字不在列表里、没选中时按出口优先开关，默认
      // 是 prefer_ipv4（0.1.45 是 prefer_ipv6）。
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(
          nodes,
          '不存在的节点',
        ).strategy,
        'prefer_ipv4',
      );
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(nodes, null).strategy,
        'prefer_ipv4',
      );
      // 字面量 v6 地址（地址含 :）同样认 v6，不依赖名字。
      final literalV6 = Node(
        name: '美国01-reality-443-A',
        protocol: NodeProtocol.vless,
        address: '2602:f7a3:0:900::a',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
      );
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(
          [literalV6],
          '美国01-reality-443-A',
        ).strategy,
        'prefer_ipv6',
      );
      // 0.1.45 follow-up：autoSelect 不再短路——自动选择选中节点后
      // 同样跟节点族走；只有没选中时才默认 prefer_ipv4（0.1.46，
      // P2-5：默认从 prefer_ipv6 改成 prefer_ipv4）。0.1.61：
      // 选中的 v4 入站没测过时是 ipv4_only（fail-closed），不是
      // prefer_ipv4；v6 入站与没选中时不变。
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(
          nodes,
          '测试机-hy2-443-A',
          autoSelect: true,
        ).strategy,
        'ipv4_only',
      );
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(
          nodes,
          '测试机-hy2-443-v6-A',
          autoSelect: true,
        ).strategy,
        'prefer_ipv6',
      );
      expect(
        SingboxConfigBuilder.dnsStrategyForSelection(
          nodes,
          null,
          autoSelect: true,
        ).strategy,
        'prefer_ipv4',
      );
    });
  });

  group('DNS 根因回归（2026-11-26：开关开着没网络＋测速全红点）', () {
    Node dnsNode(String name) => Node(
      name: name,
      protocol: NodeProtocol.vless,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      tls: true,
      sni: 'www.microsoft.com',
    );

    test('测速地址 www.gstatic.com 的 DNS 走代理，不走直连死路', () {
      // Clash API delay 测 https://www.gstatic.com/generate_204。
      // 0.1.2 之前该域名不在任何 DNS 规则里，走 final；final 曾是
      // 直连 DoT 8.8.8.8，国内被拦，每个节点的 delay 都 503，全红点。
      // 0.1.2 起 Google 基础域组覆盖 gstatic.com，明确走代理 DNS。
      final result = SingboxConfigBuilder.build([dnsNode('甲-直连')]);
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-proxy');
      final rules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      final matched = rules.where(
        (r) => (r['domain_suffix'] as List).contains('gstatic.com'),
      );
      expect(matched.length, 1);
      expect(matched.first['server'], 'dns-proxy');
    });

    test('带 detour 的 DNS 服务器写 IP：全配置无域名型 DNS 服务器', () {
      final result = SingboxConfigBuilder.build([dnsNode('甲-直连')]);
      final dns = result.config['dns'] as Map<String, dynamic>;
      final servers = (dns['servers'] as List).cast<Map<String, dynamic>>();
      for (final server in servers) {
        if (!server.containsKey('detour')) continue;
        final address = server['server'] as String;
        expect(
          RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(address),
          isTrue,
          reason: '${server['tag']} 的 server 必须是 IP：$address',
        );
      }
      // 直连解析也不依赖境外 IP。
      expect(servers[0]['server'], '223.5.5.5');
    });

    test('TUN 开着的配置同样走新 DNS（开关开着才进 TUN）', () {
      final result = SingboxConfigBuilder.build(
        [dnsNode('甲-直连')],
        tunEnabled: true,
      );
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-proxy');
      final flat = jsonEncode(result.config);
      expect(flat.contains('dns-dot'), isFalse);
      expect(flat.contains('dns.google'), isFalse);
    });
  });

  group('0.1.2：REALITY 指纹强制 chrome、规则模式 sniff、Google 组', () {
    Node realityNode({String? fingerprint}) => Node(
      name: 'reality-节点',
      protocol: NodeProtocol.vless,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      transport: 'tcp',
      tls: true,
      sni: 'www.microsoft.com',
      realityPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      fingerprint: fingerprint,
    );

    test('firefox/safari 指纹的 REALITY 节点仍生成 chrome', () {
      for (final fp in ['firefox', 'safari', null]) {
        final result = SingboxConfigBuilder.build([realityNode(fingerprint: fp)]);
        final outbound =
            (result.config['outbounds'] as List).first as Map<String, dynamic>;
        final tls = outbound['tls'] as Map<String, dynamic>;
        expect((tls['utls'] as Map)['fingerprint'], 'chrome');
      }
    });

    test('reality 块不含 support_x25519mlkem768（1.14.4 无此字段）', () {
      final result = SingboxConfigBuilder.build([realityNode()]);
      final flat = jsonEncode(result.config);
      expect(flat.contains('support_x25519mlkem768'), isFalse);
    });

    test('DNS 段有 reverse_mapping；劫持对一起去掉（0.1.3 D 路第 1 步）', () {
      // 劫持对是同一机制的两端，必须一起开关：route 里没有 hijack-dns
      // 规则，TUN 入站里也没有 dns_mode 键；只去其一更差（TUN 还在
      // 拦截 DNS、却没有规则应答它）。三种模式＋TUN 开/关全查。
      for (final mode in RoutingMode.values) {
        for (final tun in [false, true]) {
          final result = SingboxConfigBuilder.build(
            [realityNode()],
            mode: mode,
            tunEnabled: tun,
          );
          final flat = jsonEncode(result.config);
          expect(flat.contains('hijack-dns'), isFalse);
          expect(flat.contains('dns_mode'), isFalse);
          final dns = result.config['dns'] as Map<String, dynamic>;
          expect(dns['reverse_mapping'], isTrue);
          if (tun) {
            final inbounds = result.config['inbounds'] as List;
            final tunInbound = inbounds[1] as Map<String, dynamic>;
            expect(tunInbound['type'], 'tun');
            expect(tunInbound.containsKey('dns_mode'), isFalse);
          }
        }
      }
    });

    test('Google 基础域组齐全（20 个）且 route/DNS 各有一条', () {
      expect(SingboxConfigBuilder.googleInfraSuffixes.length, 20);
      for (final domain in [
        'google.com',
        'googleapis.com',
        'gstatic.com',
        'play.google.com',
        'android.com',
        'youtube-nocookie.com',
      ]) {
        expect(
          SingboxConfigBuilder.googleInfraSuffixes,
          contains(domain),
        );
      }
      final result = SingboxConfigBuilder.build([realityNode()]);
      final route = result.config['route'] as Map<String, dynamic>;
      final routeRules =
          (route['rules'] as List).cast<Map<String, dynamic>>();
      final googleRoute = routeRules.where(
        (r) => (r['domain_suffix'] as List?)?.contains('google.com') ?? false,
      );
      expect(googleRoute.length, 1);
      expect(googleRoute.first['outbound'], 'Proxy');
      final dns = result.config['dns'] as Map<String, dynamic>;
      final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      final googleDns = dnsRules.where(
        (r) => (r['domain_suffix'] as List).contains('google.com'),
      );
      expect(googleDns.length, 1);
      expect(googleDns.first['server'], 'dns-proxy');
    });

    test('GitHub 基础域组（0.1.33：更新下载走代理）且 route 有一条走 Proxy', () {
      for (final domain in ['github.com', 'githubusercontent.com']) {
        expect(
          SingboxConfigBuilder.githubInfraSuffixes,
          contains(domain),
        );
      }
      final result = SingboxConfigBuilder.build([realityNode()]);
      final route = result.config['route'] as Map<String, dynamic>;
      final routeRules =
          (route['rules'] as List).cast<Map<String, dynamic>>();
      final githubRoute = routeRules.where(
        (r) => (r['domain_suffix'] as List?)?.contains('github.com') ?? false,
      );
      expect(githubRoute.length, 1);
      expect(githubRoute.first['outbound'], 'Proxy');
      // DNS 不单列 GitHub：未列入规则的域名走 DNS final（有节点时
      // dns-proxy），与 google 组不同——google 组 DNS 单列是历史遗留
      // （0.1.2 之前 final 是直连解析，不单列就死在直连上）。
      final dns = result.config['dns'] as Map<String, dynamic>;
      final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      expect(
        dnsRules.any(
          (r) => (r['domain_suffix'] as List).contains('github.com'),
        ),
        isFalse,
      );
      expect(dns['final'], 'dns-proxy');
    });

    test('全局模式 .cn 走 dns-direct，route final 仍是 Proxy', () {
      final result = SingboxConfigBuilder.build(
        [realityNode()],
        mode: RoutingMode.global,
      );
      final dns = result.config['dns'] as Map<String, dynamic>;
      final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      final cnRule = dnsRules.firstWhere(
        (r) => (r['domain_suffix'] as List).contains('.cn'),
      );
      expect(cnRule['server'], 'dns-direct');
      final route = result.config['route'] as Map<String, dynamic>;
      expect(route['final'], 'Proxy');
      expect(dns['final'], 'dns-proxy');
    });

    test('直连模式没有任何 route 规则引用 Proxy', () {
      final result = SingboxConfigBuilder.build(
        [realityNode()],
        mode: RoutingMode.direct,
      );
      final route = result.config['route'] as Map<String, dynamic>;
      final routeRules =
          (route['rules'] as List).cast<Map<String, dynamic>>();
      expect(
        routeRules.any((r) => r['outbound'] == 'Proxy'),
        isFalse,
      );
    });
  });

  group('0.1.42，②：端口跳跃生效端口', () {
    Node hy2Node({String? hopPorts}) => Node(
      name: '测试机-hy2-443-A',
      protocol: NodeProtocol.hysteria2,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
      hopPorts: hopPorts,
    );

    Node tuicNode({String? hopPorts}) => Node(
      name: '测试机-tuic-443-A',
      protocol: NodeProtocol.tuic,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: '11111111-2222-3333-4444-555555555555:example-password',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
      congestionControl: 'bbr',
      hopPorts: hopPorts,
    );

    test('没有覆盖时走主端口 443（跳跃段只是备用）', () {
      final result = SingboxConfigBuilder.build([
        hy2Node(hopPorts: '21000-30000'),
        tuicNode(hopPorts: '21000-30000'),
      ]);
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['测试机-hy2-443-A']!['server_port'], 443);
      expect(byTag['测试机-tuic-443-A']!['server_port'], 443);
    });

    test('覆盖表里有该节点时 HY2/TUIC 出站写覆盖端口', () {
      final hy2 = hy2Node(hopPorts: '21000-30000');
      final tuic = tuicNode(hopPorts: '21000-30000');
      final result = SingboxConfigBuilder.build(
        [hy2, tuic],
        hopPortOverrides: {hy2.dedupKey: 21234, tuic.dedupKey: 25678},
      );
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['测试机-hy2-443-A']!['server_port'], 21234);
      expect(byTag['测试机-tuic-443-A']!['server_port'], 25678);
    });

    test('覆盖端口落在段外时回主端口（管理员改了段的旧落盘值）', () {
      final hy2 = hy2Node(hopPorts: '21000-30000');
      final result = SingboxConfigBuilder.build(
        [hy2],
        hopPortOverrides: {hy2.dedupKey: 40000},
      );
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['测试机-hy2-443-A']!['server_port'], 443);
    });

    test('节点没有跳跃段时覆盖表里的值不生效', () {
      final hy2 = hy2Node();
      final result = SingboxConfigBuilder.build(
        [hy2],
        hopPortOverrides: {hy2.dedupKey: 21234},
      );
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['测试机-hy2-443-A']!['server_port'], 443);
    });

    test('VLESS 等其余协议忽略覆盖表', () {
      final vless = Node(
        name: '测试机-reality-443-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
      );
      final result = SingboxConfigBuilder.build(
        [vless],
        hopPortOverrides: {vless.dedupKey: 21234},
      );
      expect(result.skipped, isEmpty);
      final byTag = _outboundsByTag(result.config);
      expect(byTag['测试机-reality-443-A']!['server_port'], 443);
    });
  });

  group('0.1.54：只给 -v6 域名出站挂 ipv6_only 解析器', () {
    // 根因：-v6 链接的服务器是域名，解析走全局 dns.strategy，全局
    // 策略只跟选中节点走。选 9929（无 v6）时 prefer_ipv4／探测模式
    // 下 ipv4_only，-v6 拨号被解析到 A 记录（hy2test 的 A 还是错的
    // 154.37.217.13），要么测不通、要么测到的是 v4 的数。
    // 修法：只给 -v6 域名出站挂 domain_resolver 对象式
    // {server: dns-direct, strategy: ipv6_only}，绕过全局策略；
    // 单点、批量、urltest 组扫测都走出站自己的解析，各测各的通道。
    // 纠正（2026-12-07 06:31，主代理再核面板代码＋面板实见收回）：
    // v4 链接（-A）的服务器一律是节点 IP（backendInboundLink 用
    // node.Address；HY2 的 -A 链接里域名只作 SNI、不解析），根本
    // 没有域名型的 v4 出站——之前说的“v4 HY2 坏了、A 记录为 v4 链接
    // 而改、要做 dns-v4 对称修法”全是错的。v4 HY2 没坏、不靠 A
    // 记录；错的 A 记录只坏两件事：-v6 链接在 v4 策略下的解析，和
    // 弹窗里显示的 IPv4。0.1.54 只做 -v6 这边，不做 dns-v4，不给
    // v4 出站加 domain_resolver。
    // 不用单独的 dns-v6 服务器：1.14.4 的 DNS 服务器没有
    // strategy 字段（真机 sing-box check：unknown field
    // "strategy"，rc=1）。

    test('-v6 HY2 域名出站挂 ipv6_only 解析器，SNI 不变，不加 dns-v6', () {
      final v6 = Node(
        name: '测试机-hy2-443-v6-A',
        protocol: NodeProtocol.hysteria2,
        address: 'hy2test.example.com',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'hy2test.example.com',
        alpn: 'h3',
      );
      final result = SingboxConfigBuilder.build([v6]);
      expect(result.skipped, isEmpty);
      final out = _outboundsByTag(result.config)['测试机-hy2-443-v6-A']!;
      expect(out['domain_resolver'], {
        'server': 'dns-direct',
        'strategy': 'ipv6_only',
      });
      // TLS 的 SNI 仍是域名本身，证书校验不受影响。
      expect((out['tls'] as Map)['server_name'], 'hy2test.example.com');
      // 没有新增 DNS 服务器：还是直连＋代理两台。
      final servers = _dnsServers(result.config);
      expect(servers.map((s) => s['tag']), ['dns-direct', 'dns-proxy']);
    });

    test('-v6 VLESS 域名出站同样挂 ipv6_only', () {
      final v6 = Node(
        name: '美国01-reality-443-v6-A',
        protocol: NodeProtocol.vless,
        address: 'us01.example.com',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        transport: 'tcp',
        tls: true,
        sni: 'www.microsoft.com',
      );
      final result = SingboxConfigBuilder.build([v6]);
      expect(result.skipped, isEmpty);
      final out =
          _outboundsByTag(result.config)['美国01-reality-443-v6-A']!;
      expect(out['domain_resolver'], {
        'server': 'dns-direct',
        'strategy': 'ipv6_only',
      });
      expect((out['tls'] as Map)['server_name'], 'www.microsoft.com');
    });

    test('v4 域名出站也不挂解析器（纠正：v4 链接服务器一律是节点 IP，域名只作 SNI）', () {
      final v4 = Node(
        name: '测试机-hy2-443-A',
        protocol: NodeProtocol.hysteria2,
        address: 'hy2test.example.com',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'hy2test.example.com',
        alpn: 'h3',
      );
      final result = SingboxConfigBuilder.build([v4]);
      expect(result.skipped, isEmpty);
      final out = _outboundsByTag(result.config)['测试机-hy2-443-A']!;
      // v4 出站不挂解析器（不做 dns-v4；真实订阅里 v4 链接的服务器
      // 本来就是节点 IP，根本不走 DNS）。
      expect(out.containsKey('domain_resolver'), isFalse);
      expect((out['tls'] as Map)['server_name'], 'hy2test.example.com');
    });

    test('-v6 字面量 IPv6 出站不挂解析器（不解析）', () {
      final v6 = Node(
        name: '测试机-hy2-443-v6-A',
        protocol: NodeProtocol.hysteria2,
        address: '2001:db8::1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'hy2test.example.com',
        alpn: 'h3',
      );
      final result = SingboxConfigBuilder.build([v6]);
      expect(result.skipped, isEmpty);
      expect(
        _outboundsByTag(result.config)['测试机-hy2-443-v6-A']!
            .containsKey('domain_resolver'),
        isFalse,
      );
    });

    test('v4 字面量 IPv4 出站不挂解析器（不解析）', () {
      final v4 = Node(
        name: '美国-洛杉矶9929-reality-443-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        transport: 'tcp',
        tls: true,
        sni: 'www.microsoft.com',
      );
      final result = SingboxConfigBuilder.build([v4]);
      expect(result.skipped, isEmpty);
      expect(
        _outboundsByTag(result.config)['美国-洛杉矶9929-reality-443-A']!
            .containsKey('domain_resolver'),
        isFalse,
      );
    });

    test('全局策略不动：选 v4 节点时是 ipv4_only（0.1.61 fail-closed），-v6 出站挂 ipv6_only', () {
      final v6 = Node(
        name: '测试机-hy2-443-v6-A',
        protocol: NodeProtocol.hysteria2,
        address: 'hy2test.example.com',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'hy2test.example.com',
        alpn: 'h3',
      );
      final v4 = Node(
        name: '美国-洛杉矶9929-reality-443-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        transport: 'tcp',
        tls: true,
        sni: 'www.microsoft.com',
      );
      final result = SingboxConfigBuilder.build(
        [v6, v4],
        selectedNodeName: '美国-洛杉矶9929-reality-443-A',
      );
      expect(result.skipped, isEmpty);
      final dns = result.config['dns'] as Map<String, dynamic>;
      // 0.1.61：无档位 v4 节点＋没测过时全局策略是 ipv4_only
      // （以前是 prefer_ipv4）；-v6 出站的解析器不受全局策略影响，
      // 仍挂 ipv6_only——这才是本用例要钉的。
      expect(dns['strategy'], 'ipv4_only');
      expect(
        _outboundsByTag(result.config)['测试机-hy2-443-v6-A']!['domain_resolver'],
        {'server': 'dns-direct', 'strategy': 'ipv6_only'},
      );
      // 字面量 v4 出站不挂解析器。
      expect(
        _outboundsByTag(result.config)['美国-洛杉矶9929-reality-443-A']!
            .containsKey('domain_resolver'),
        isFalse,
      );
    });
  });
}

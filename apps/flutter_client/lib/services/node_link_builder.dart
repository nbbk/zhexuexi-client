import 'dart:convert';

import '../core/node_model.dart';

/// 把一个 [Node] 拼回可分享的节点链接（与 `parseNodeLink` 互逆）。
///
/// 用途：节点行长按菜单里的“复制链接”——节点是从订阅解析出来的，
/// 原文链接没存下来，只能按模型字段现拼。拼出来的链接再经
/// `parseNodeLink` 解析，要与原节点在解析器读到的字段上一致
/// （见 test/node_link_builder_test.dart 的往返测试）。
///
/// 只写解析器会读的字段：没值的字段不写（写了空值反而可能被解析器
/// 当成有值）；`egress_ip_version` 有档位时也写回去（别的客户端
/// 不认这个参数会直接忽略，再导回本客户端时档位还在）。SS 链接
/// 没有放查询参数的位置，档位带不回去（0.1.60 的结论，见
/// subscription_parser.dart 的注释）。
///
/// 不支持的协议返回 null，调用方提示“不支持复制链接”：
/// - [NodeProtocol.unknown]（解析器也不认，没法拼）；
/// - SOCKS5 但缺用户名或密码（解析器要求账号齐全，缺一半的链接
///   本来就解析失败，拼出来也没用）。
String? buildNodeLink(Node node) {
  final password = node.uuidOrPassword;
  if (password == null || password.isEmpty) return null;
  return switch (node.protocol) {
    NodeProtocol.vless => _uriLink(
      'vless',
      node,
      password,
      _vlessQuery(node),
    ),
    NodeProtocol.trojan => _uriLink(
      'trojan',
      node,
      password,
      _trojanQuery(node),
    ),
    NodeProtocol.vmess => _vmessLink(node, password),
    NodeProtocol.shadowsocks => _ssLink(node, password),
    NodeProtocol.hysteria2 => _uriLink(
      'hysteria2',
      node,
      password,
      _hy2Query(node),
    ),
    NodeProtocol.tuic => _uriLink(
      'tuic',
      node,
      password,
      _tuicQuery(node),
    ),
    NodeProtocol.anytls => _uriLink(
      'anytls',
      node,
      password,
      _anytlsQuery(node),
    ),
    NodeProtocol.socks5 => _socks5Link(node, password),
    NodeProtocol.unknown => null,
  };
}

/// URI 型链接（`scheme://userInfo@host:port?query#name`）：
/// `Uri` 负责拼与编码（密码/名字里的特殊字符自动百分号编码，
/// 解析器那边用 `_decodeComponentSafe` 解回来；IPv6 字面量地址
/// 自动加方括号）。
String _uriLink(
  String scheme,
  Node node,
  String userInfo,
  Map<String, String> query,
) {
  return Uri(
    scheme: scheme,
    userInfo: userInfo,
    host: node.address,
    port: node.port,
    queryParameters: query.isEmpty ? null : query,
    fragment: node.name,
  ).toString();
}

/// VLESS：`encryption=none` 固定写（解析器不校验它，但 VLESS 本来
/// 就不加密）；`security` 按 TLS/REALITY 写，没 TLS 就不写
/// （解析器没 `security` 参数时判不明文）；`type` 照 `transport`
/// 写（解析器没 `type` 时默认 ws——JSON/Clash 来的 tcp 节点不写
/// 就会变回 ws，所以必须写）。
Map<String, String> _vlessQuery(Node node) {
  final query = <String, String>{'encryption': 'none'};
  if (node.realityPublicKey != null) {
    query['security'] = 'reality';
    query['pbk'] = node.realityPublicKey!;
    if (node.realityShortId != null) query['sid'] = node.realityShortId!;
    if (node.fingerprint != null) query['fp'] = node.fingerprint!;
    if (node.flow != null) query['flow'] = node.flow!;
  } else if (node.tls) {
    query['security'] = 'tls';
    if (node.fingerprint != null) query['fp'] = node.fingerprint!;
    if (node.flow != null) query['flow'] = node.flow!;
  }
  query['type'] = node.transport;
  if (node.sni != null) query['sni'] = node.sni!;
  if (node.wsPath != null) query['path'] = node.wsPath!;
  if (node.wsHost != null) query['host'] = node.wsHost!;
  _addEgress(query, node);
  return query;
}

/// Trojan：恒为 TLS，不写 `security`（解析器 trojan 固定判 TLS）；
/// `type` 只在不是默认 tcp 时写（解析器 trojan 没 `type` 时默认 tcp）。
Map<String, String> _trojanQuery(Node node) {
  final query = <String, String>{};
  if (node.transport != 'tcp') query['type'] = node.transport;
  if (node.sni != null) query['sni'] = node.sni!;
  if (node.fingerprint != null) query['fp'] = node.fingerprint!;
  if (node.flow != null) query['flow'] = node.flow!;
  if (node.wsPath != null) query['path'] = node.wsPath!;
  if (node.wsHost != null) query['host'] = node.wsHost!;
  _addEgress(query, node);
  return query;
}

/// HY2：密码就是 `uuidOrPassword`；`alpn`/`congestion_control`/
/// `hop_ports` 有就写回去（解析器都读，配置生成也要它们）。
Map<String, String> _hy2Query(Node node) {
  final query = <String, String>{};
  if (node.sni != null) query['sni'] = node.sni!;
  if (node.alpn != null) query['alpn'] = node.alpn!;
  if (node.congestionControl != null) {
    query['congestion_control'] = node.congestionControl!;
  }
  if (node.hopPorts != null) query['hop_ports'] = node.hopPorts!;
  _addEgress(query, node);
  return query;
}

/// TUIC：`uuidOrPassword` 里本来就是 `uuid:password` 整串
/// （解析器把 userInfo 整段存进去），原样写回去；其余参数同 HY2。
Map<String, String> _tuicQuery(Node node) {
  final query = <String, String>{};
  if (node.sni != null) query['sni'] = node.sni!;
  if (node.alpn != null) query['alpn'] = node.alpn!;
  if (node.congestionControl != null) {
    query['congestion_control'] = node.congestionControl!;
  }
  if (node.hopPorts != null) query['hop_ports'] = node.hopPorts!;
  _addEgress(query, node);
  return query;
}

/// AnyTLS：只有 `sni` 一个参数（解析器只读它）。
Map<String, String> _anytlsQuery(Node node) {
  final query = <String, String>{};
  if (node.sni != null) query['sni'] = node.sni!;
  _addEgress(query, node);
  return query;
}

void _addEgress(Map<String, String> query, Node node) {
  if (node.egressIpVersion != null) {
    query['egress_ip_version'] = node.egressIpVersion!.key;
  }
}

/// VMess：base64url（去 `=`）的 JSON。`tls` 写 `'tls'` 或空串
/// （解析器只认 `== 'tls'`）；`host` 写 wsHost、没有就写 sni
/// （解析器 sni 为空时拿 `host` 当 sni——JSON 里本来就有这个回退）；
/// `path` 没有就写空串（解析器空串归一化成 null）。
String _vmessLink(Node node, String id) {
  final json = <String, dynamic>{
    'v': '2',
    'ps': node.name,
    'add': node.address,
    'port': node.port,
    'id': id,
    'aid': '0',
    'net': node.transport,
    'type': 'none',
    'host': node.wsHost ?? node.sni ?? '',
    'path': node.wsPath ?? '',
    'tls': node.tls ? 'tls' : '',
  };
  if (node.sni != null) json['sni'] = node.sni!;
  if (node.egressIpVersion != null) {
    json['egress_ip_version'] = node.egressIpVersion!.key;
  }
  final encoded = base64Url
      .encode(utf8.encode(jsonEncode(json)))
      .replaceAll('=', '');
  return 'vmess://$encoded';
}

/// SS：`ss://base64url(method:password)@host:port#name`
/// （解析器认这种写法；base64url 去 `=`，解析器宽松解码两种
/// 字母表都认）。
String? _ssLink(Node node, String password) {
  final method = node.method;
  if (method == null || method.isEmpty) return null;
  final userInfo = base64Url
      .encode(utf8.encode('$method:$password'))
      .replaceAll('=', '');
  return Uri(
    scheme: 'ss',
    userInfo: userInfo,
    host: node.address,
    port: node.port,
    fragment: node.name,
  ).toString();
}

/// SOCKS5：`socks5://username:password@host:port#name`。
/// 用户名或密码缺一半时返回 null（解析器同样要求齐全）。
String? _socks5Link(Node node, String password) {
  final username = node.username;
  if (username == null || username.isEmpty) return null;
  return Uri(
    scheme: 'socks5',
    userInfo: '$username:$password',
    host: node.address,
    port: node.port,
    fragment: node.name,
  ).toString();
}

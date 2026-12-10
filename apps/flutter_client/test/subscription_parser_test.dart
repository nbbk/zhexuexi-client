// 切片 1：三种订阅格式解析的回归测试。
//
// fixture 全部用脱敏数据（example.com / 203.0.113.x / 假 UUID），形状按
// 面板 1.3.37 的实际输出（sing-box JSON 新 DNS 格式）与 panel-adapter.md
// §6 的字段清单编。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
import 'package:zhexuexi_client/core/ipv6_support.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';

Future<String> _fixture(String name) =>
    File('test/fixtures/$name').readAsString();

void main() {
  group('sing-box JSON（面板 1.3.37 形状）', () {
    test('4 个节点 + 1 个坏节点，组出站不计失败', () async {
      final body = await _fixture('singbox_137.json');
      final result = parseSingboxJson(body);
      expect(result.nodes.length, 4);
      expect(result.failedCount, 1);

      final vless = result.nodes[0];
      expect(vless.name, '智利-直连');
      expect(vless.protocol, NodeProtocol.vless);
      expect(vless.address, 'cl04.example.com');
      expect(vless.port, 24443);
      expect(vless.source, NodeSource.direct);
      expect(vless.tls, isTrue);
      expect(vless.sni, 'cl04.example.com');
      expect(vless.transport, 'ws');
      expect(vless.wsPath, '/example-path');
      expect(vless.isPlainText, isFalse);

      final trojan = result.nodes[1];
      expect(trojan.name, '香港-中转');
      expect(trojan.protocol, NodeProtocol.trojan);
      expect(trojan.source, NodeSource.relay);
      expect(trojan.tls, isTrue);

      final vmess = result.nodes[2];
      expect(vmess.name, '日本-直连');
      expect(vmess.protocol, NodeProtocol.vmess);
      expect(vmess.tls, isFalse);
      expect(vmess.isPlainText, isTrue);
      expect(vmess.wsPath, '/example-path2');

      final ss = result.nodes[3];
      expect(ss.name, '新加坡-中转');
      expect(ss.protocol, NodeProtocol.shadowsocks);
      expect(ss.source, NodeSource.relay);
      expect(ss.isPlainText, isTrue);
    });

    test('空配置：0 个节点，不算失败', () {
      final result = parseSingboxJson('{"outbounds": []}');
      expect(result.nodes, isEmpty);
      expect(result.failedCount, 0);
    });

    test('没有 outbounds 数组：抛 FormatException（调用方走回退链）', () {
      expect(() => parseSingboxJson('{}'), throwsFormatException);
      expect(() => parseSingboxJson('not json'), throwsFormatException);
    });

    test('dns / route 段不影响解析（只读 outbounds）', () async {
      final body = await _fixture('singbox_137.json');
      final result = parseSingboxJson(body);
      // dns-direct / dns-proxy 是 DNS 服务器，不是节点。
      expect(
        result.nodes.any((n) => n.name.contains('dns')),
        isFalse,
      );
    });
  });

  group('Clash YAML', () {
    test('4 个节点 + 1 个坏节点，proxy-groups/rules/dns 不读', () async {
      final body = await _fixture('clash.yaml');
      final result = parseClashYaml(body);
      expect(result.nodes.length, 4);
      expect(result.failedCount, 1);

      final vless = result.nodes[0];
      expect(vless.name, '智利-直连');
      expect(vless.protocol, NodeProtocol.vless);
      expect(vless.tls, isTrue);
      expect(vless.sni, 'cl04.example.com');
      expect(vless.transport, 'ws');
      expect(vless.wsPath, '/example-path');

      final vmess = result.nodes[2];
      expect(vmess.protocol, NodeProtocol.vmess);
      expect(vmess.tls, isFalse);
      expect(vmess.isPlainText, isTrue);

      // 策略组里的名字不是节点，不重复计入。
      expect(
        result.nodes.where((n) => n.name == '自动选择'),
        isEmpty,
      );
    });

    test('没有 proxies 数组：抛 FormatException', () {
      expect(() => parseClashYaml('port: 7890\n'), throwsFormatException);
    });
  });

  group('base64 / plain 链接列表', () {
    test('base64：5 个节点 + 1 行垃圾，HY2 保留', () async {
      final body = await _fixture('links_base64.txt');
      final result = parseLinkList(body);
      expect(result.nodes.length, 5);
      expect(result.failedCount, 1);
      expect(
        result.nodes.map((n) => n.protocol),
        contains(NodeProtocol.hysteria2),
      );
    });

    test('plain：与 base64 同样的 5 个节点', () async {
      final body = await _fixture('links_plain.txt');
      final result = parseLinkList(body);
      expect(result.nodes.length, 5);
      expect(result.failedCount, 1);

      final vless = result.nodes[0];
      expect(vless.name, '智利-直连');
      expect(vless.tls, isTrue);
      expect(vless.wsPath, '/example-path');

      final vmess = result.nodes[1];
      expect(vmess.name, '日本-直连');
      expect(vmess.address, '203.0.113.12');
      expect(vmess.port, 8080);
      expect(vmess.isPlainText, isTrue);

      final hy2 = result.nodes[4];
      expect(hy2.protocol, NodeProtocol.hysteria2);
      expect(hy2.tls, isTrue);
    });

    test('空行跳过不计失败', () {
      final result = parseLinkList('\n\nvless://11111111-2222-3333-4444-555555555555@203.0.113.10:443#测试-直连\n\n');
      expect(result.nodes.length, 1);
      expect(result.failedCount, 0);
    });
  });

  group('单条链接解析', () {
    test('vless 无 TLS 是明文，sni 为空时取 host', () {
      final node = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.10:8080?type=ws&path=%2Fexample-path&host=ws.example.com#测试-直连',
      );
      expect(node, isNotNull);
      expect(node!.tls, isFalse);
      expect(node.isPlainText, isTrue);
      expect(node.sni, 'ws.example.com');
      expect(node.wsPath, '/example-path');
    });

    test('ss 三种写法都能解', () {
      // base64(method:password)@host:port
      final a = parseNodeLink(
        'ss://YWVzLTI1Ni1nY206ZXhhbXBsZS1zcy1wYXNzd29yZA==@203.0.113.13:8388#新加坡-中转',
      );
      expect(a, isNotNull);
      expect(a!.protocol, NodeProtocol.shadowsocks);
      expect(a.uuidOrPassword, 'example-ss-password');
      // base64(method:password@host:port) 整体
      final b = parseNodeLink(
        'ss://YWVzLTI1Ni1nY206ZXhhbXBsZS1zcy1wYXNzd29yZEAyMDMuMC4xMTMuMTM6ODM4OA==#新加坡-中转',
      );
      expect(b, isNotNull);
      expect(b!.address, '203.0.113.13');
      expect(b.port, 8388);
      // 明文 method:password@host:port
      final c = parseNodeLink(
        'ss://aes-256-gcm:example-ss-password@203.0.113.13:8388#新加坡-中转',
      );
      expect(c, isNotNull);
      expect(c!.address, '203.0.113.13');
    });

    test('垃圾链接返回 null', () {
      expect(parseNodeLink('this-is-not-a-link'), isNull);
      expect(parseNodeLink('vless://@203.0.113.10:443#无UUID-直连'), isNull);
      expect(parseNodeLink('unknown://abc@203.0.113.10:443#测试-直连'), isNull);
    });
  });

  group('0.1.33：Trojan 恒为 TLS（第三方形状）', () {
    // Trojan 协议本身恒为 TLS：Clash 里 trojan 条目不写 tls 字段、
    // SNI 在 sni 字段；sing-box JSON 的 trojan 出站也不带 tls 块；
    // 标准 trojan:// 链接不带 security 参数。三处解析之前都没把
    // trojan 当成恒 TLS（只认 anytls/hy2/tuic），第三方 trojan 全被
    // 解析成明文，生成的出站没有 tls 对象，明文 TCP 打到只认 TLS
    // 的服务端，测延迟与实际使用全灭；面板自家 trojan 链接带
    // security=tls、Clash 输出写 tls:true，所以自家的一直能用，
    // fixture 也是按面板形状编的，没拦住这条路。
    test('Clash：第三方形状 trojan（无 tls 字段、sni 在 sni 字段）恒为 TLS', () {
      const yaml = '''
proxies:
  - name: '加拿大-多伦多01'
    type: trojan
    server: ca.example.com
    port: 52521
    password: example-trojan-password
    sni: ca.example.com
''';
      final result = parseClashYaml(yaml);
      expect(result.nodes.length, 1);
      expect(result.failedCount, 0);
      final node = result.nodes[0];
      expect(node.protocol, NodeProtocol.trojan);
      expect(node.tls, isTrue);
      expect(node.sni, 'ca.example.com');
      expect(node.isPlainText, isFalse);
    });

    test('sing-box JSON：无 tls 块的 trojan 出站恒为 TLS', () {
      const body =
          '{"outbounds": [{"type": "trojan", "tag": "加拿大-多伦多01", '
          '"server": "ca.example.com", "server_port": 52521, '
          '"password": "example-trojan-password"}]}';
      final result = parseSingboxJson(body);
      expect(result.nodes.length, 1);
      expect(result.failedCount, 0);
      final node = result.nodes[0];
      expect(node.protocol, NodeProtocol.trojan);
      expect(node.tls, isTrue);
      expect(node.isPlainText, isFalse);
    });

    test('单条链接：无 security 参数的 trojan:// 恒为 TLS、默认走 TCP', () {
      final node = parseNodeLink(
        'trojan://example-trojan-password@ca.example.com:52521'
        '?sni=ca.example.com#加拿大-多伦多01',
      );
      expect(node, isNotNull);
      expect(node!.protocol, NodeProtocol.trojan);
      expect(node.tls, isTrue);
      expect(node.sni, 'ca.example.com');
      expect(node.isPlainText, isFalse);
      // trojan 默认 TCP（VLESS 链接默认 ws 是面板约定，trojan 不是）：
      // 没写 type 时不能落到 ws，否则出站会对明文 TCP 服务端做 WS 握手。
      expect(node.transport, 'tcp');
    });
  });

  group('切片 10：REALITY / AnyTLS / SOCKS5（对齐契约）', () {
    // 契约样例（~/workspace/slice10-fixtures/contract.md 与 links.txt，
    // 脱敏值，逐字照抄）。
    const realityLink =
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
        '?encryption=none&security=reality'
        '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        '&sid=abcdef01&sni=www.microsoft.com&fp=chrome&type=tcp'
        '&flow=xtls-rprx-vision#example-node-reality-443';
    const anytlsLink =
        'anytls://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
        '?sni=example.com#example-node-anytls-443';
    const socks5Link =
        'socks5://user1:pass1234@203.0.113.1:1080#example-node-socks-1080';
    // 契约的 base64 订阅（subscription-base64.txt，逐字照抄）。
    const contractBase64 =
        'dmxlc3M6Ly8xMTExMTExMS0yMjIyLTMzMzMtNDQ0NC01NTU1NTU1NTU1NTVAMjAzLjAuMTEzLjE6NDQzP2VuY3J5cHRpb249bm9uZSZzZWN1cml0eT1yZWFsaXR5JnBiaz1BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBJnNpZD1hYmNkZWYwMSZzbmk9d3d3Lm1pY3Jvc29mdC5jb20mZnA9Y2hyb21lJnR5cGU9dGNwJmZsb3c9eHRscy1ycHJ4LXZpc2lvbiNleGFtcGxlLW5vZGUtcmVhbGl0eS00NDMKYW55dGxzOi8vMTExMTExMTEtMjIyMi0zMzMzLTQ0NDQtNTU1NTU1NTU1NTU1QDIwMy4wLjExMy4xOjQ0Mz9zbmk9ZXhhbXBsZS5jb20jZXhhbXBsZS1ub2RlLWFueXRscy00NDMKc29ja3M1Oi8vdXNlcjE6cGFzczEyMzRAMjAzLjAuMTEzLjE6MTA4MCNleGFtcGxlLW5vZGUtc29ja3MtMTA4MAo=';

    test('契约 base64 订阅：3 节点 0 失败，REALITY 字段齐全', () {
      final result = parseLinkList(contractBase64);
      expect(result.nodes.length, 3);
      expect(result.failedCount, 0);

      final reality = result.nodes[0];
      expect(reality.name, 'example-node-reality-443');
      expect(reality.protocol, NodeProtocol.vless);
      expect(reality.address, '203.0.113.1');
      expect(reality.port, 443);
      expect(
        reality.uuidOrPassword,
        '11111111-2222-3333-4444-555555555555',
      );
      expect(reality.tls, isTrue);
      expect(reality.isPlainText, isFalse);
      expect(reality.transport, 'tcp');
      expect(
        reality.realityPublicKey,
        'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      expect(reality.realityShortId, 'abcdef01');
      expect(reality.sni, 'www.microsoft.com');
      expect(reality.fingerprint, 'chrome');
      expect(reality.flow, 'xtls-rprx-vision');

      final anytls = result.nodes[1];
      expect(anytls.name, 'example-node-anytls-443');
      expect(anytls.protocol, NodeProtocol.anytls);
      expect(
        anytls.uuidOrPassword,
        '11111111-2222-3333-4444-555555555555',
      );
      expect(anytls.tls, isTrue);
      expect(anytls.sni, 'example.com');

      final socks = result.nodes[2];
      expect(socks.name, 'example-node-socks-1080');
      expect(socks.protocol, NodeProtocol.socks5);
      expect(socks.address, '203.0.113.1');
      expect(socks.port, 1080);
      expect(socks.username, 'user1');
      expect(socks.uuidOrPassword, 'pass1234');
      expect(socks.isPlainText, isTrue);
    });

    test('契约 plain 三行：与 base64 同样的 3 个节点', () {
      final result = parseLinkList(
        '$realityLink\n$anytlsLink\n$socks5Link\n',
      );
      expect(result.nodes.length, 3);
      expect(result.failedCount, 0);
      expect(
        result.nodes.map((n) => n.name),
        [
          'example-node-reality-443',
          'example-node-anytls-443',
          'example-node-socks-1080',
        ],
      );
    });

    test('REALITY 不依赖参数顺序，encryption=none 有无都能解', () {
      final shuffled = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
        '?flow=xtls-rprx-vision&fp=chrome&sni=www.microsoft.com'
        '&sid=abcdef01&type=tcp&security=reality'
        '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        '#example-node-reality-443',
      );
      expect(shuffled, isNotNull);
      expect(shuffled!.realityPublicKey,
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
      expect(shuffled.realityShortId, 'abcdef01');
      expect(shuffled.sni, 'www.microsoft.com');
      expect(shuffled.fingerprint, 'chrome');
      expect(shuffled.flow, 'xtls-rprx-vision');
      expect(shuffled.tls, isTrue);
    });

    test('REALITY 缺 pbk：解析失败，不降级成普通 TLS', () {
      expect(
        parseNodeLink(
          'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
          '?security=reality&sid=abcdef01&sni=www.microsoft.com'
          '&fp=chrome&type=tcp&flow=xtls-rprx-vision'
          '#example-node-reality-443',
        ),
        isNull,
      );
    });

    test('SOCKS5 缺用户名或缺密码：解析失败', () {
      expect(
        parseNodeLink(
          'socks5://user1@203.0.113.1:1080#example-node-socks-1080',
        ),
        isNull,
      );
      expect(
        parseNodeLink('socks5://203.0.113.1:1080#example-node-socks-1080'),
        isNull,
      );
    });

    test('sing-box JSON：REALITY / AnyTLS / SOCKS5 三种出站都能解', () {
      final result = parseSingboxJson('''
{
  "outbounds": [
    {"type": "vless", "tag": "example-node-reality-443",
     "server": "203.0.113.1", "server_port": 443,
     "uuid": "11111111-2222-3333-4444-555555555555",
     "flow": "xtls-rprx-vision",
     "tls": {"enabled": true, "server_name": "www.microsoft.com",
             "utls": {"enabled": true, "fingerprint": "chrome"},
             "reality": {"enabled": true,
                         "public_key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                         "short_id": "abcdef01"}}},
    {"type": "anytls", "tag": "example-node-anytls-443",
     "server": "203.0.113.1", "server_port": 443,
     "password": "11111111-2222-3333-4444-555555555555",
     "tls": {"enabled": true, "server_name": "example.com"}},
    {"type": "socks", "tag": "example-node-socks-1080",
     "server": "203.0.113.1", "server_port": 1080, "version": "5",
     "username": "user1", "password": "pass1234"}
  ]
}
''');
      expect(result.nodes.length, 3);
      expect(result.failedCount, 0);
      final reality = result.nodes[0];
      expect(reality.protocol, NodeProtocol.vless);
      expect(reality.realityPublicKey,
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
      expect(reality.realityShortId, 'abcdef01');
      expect(reality.fingerprint, 'chrome');
      expect(reality.flow, 'xtls-rprx-vision');
      expect(reality.sni, 'www.microsoft.com');
      final anytls = result.nodes[1];
      expect(anytls.protocol, NodeProtocol.anytls);
      expect(anytls.tls, isTrue);
      expect(anytls.sni, 'example.com');
      final socks = result.nodes[2];
      expect(socks.protocol, NodeProtocol.socks5);
      expect(socks.username, 'user1');
      expect(socks.uuidOrPassword, 'pass1234');
    });

    test('Clash YAML：REALITY / AnyTLS / SOCKS5 三种 proxy 都能解', () {
      final result = parseClashYaml('''
proxies:
  - name: example-node-reality-443
    type: vless
    server: 203.0.113.1
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: www.microsoft.com
    fingerprint: chrome
    network: tcp
    flow: xtls-rprx-vision
    reality-opts:
      public-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      short-id: abcdef01
  - name: example-node-anytls-443
    type: anytls
    server: 203.0.113.1
    port: 443
    password: 11111111-2222-3333-4444-555555555555
    sni: example.com
  - name: example-node-socks-1080
    type: socks5
    server: 203.0.113.1
    port: 1080
    username: user1
    password: pass1234
''');
      expect(result.nodes.length, 3);
      expect(result.failedCount, 0);
      final reality = result.nodes[0];
      expect(reality.protocol, NodeProtocol.vless);
      expect(reality.realityPublicKey,
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
      expect(reality.realityShortId, 'abcdef01');
      expect(reality.fingerprint, 'chrome');
      expect(reality.flow, 'xtls-rprx-vision');
      final anytls = result.nodes[1];
      expect(anytls.protocol, NodeProtocol.anytls);
      expect(anytls.tls, isTrue);
      expect(anytls.sni, 'example.com');
      final socks = result.nodes[2];
      expect(socks.protocol, NodeProtocol.socks5);
      expect(socks.username, 'user1');
      expect(socks.uuidOrPassword, 'pass1234');
    });
  });

  group('1.4.23：HY2/TUIC 不再被 sing-box/Clash 订阅丢掉', () {
    test('sing-box JSON：HY2 密码＋tls.alpn、TUIC uuid＋password＋congestion_control', () {
      final result = parseSingboxJson('''
{
  "outbounds": [
    {"type": "hysteria2", "tag": "example-node-hy2-443",
     "server": "203.0.113.1", "server_port": 443,
     "password": "11111111-2222-3333-4444-555555555555",
     "tls": {"enabled": true, "server_name": "example.com", "alpn": ["h3"]}},
    {"type": "tuic", "tag": "example-node-tuic-443",
     "server": "203.0.113.1", "server_port": 443,
     "uuid": "11111111-2222-3333-4444-555555555555", "password": "example-password",
     "congestion_control": "bbr",
     "tls": {"enabled": true, "server_name": "example.com", "alpn": ["h3"]}}
  ]
}
''');
      expect(result.nodes.length, 2);
      expect(result.failedCount, 0);
      final hy2 = result.nodes[0];
      expect(hy2.protocol, NodeProtocol.hysteria2);
      expect(hy2.uuidOrPassword, '11111111-2222-3333-4444-555555555555');
      expect(hy2.tls, isTrue);
      expect(hy2.transport, 'udp');
      expect(hy2.sni, 'example.com');
      expect(hy2.alpn, 'h3');
      final tuic = result.nodes[1];
      expect(tuic.protocol, NodeProtocol.tuic);
      expect(
        tuic.uuidOrPassword,
        '11111111-2222-3333-4444-555555555555:example-password',
      );
      expect(tuic.tls, isTrue);
      expect(tuic.transport, 'udp');
      expect(tuic.congestionControl, 'bbr');
      expect(tuic.alpn, 'h3');
    });

    test('sing-box JSON：TUIC 缺 password 丢掉，不生成连不上的出站', () {
      final result = parseSingboxJson('''
{
  "outbounds": [
    {"type": "tuic", "tag": "example-node-tuic-443",
     "server": "203.0.113.1", "server_port": 443,
     "uuid": "11111111-2222-3333-4444-555555555555",
     "tls": {"enabled": true, "server_name": "example.com"}}
  ]
}
''');
      expect(result.nodes, isEmpty);
      expect(result.failedCount, 1);
    });

    test('Clash YAML：HY2 alpn、TUIC congestion-controller 都保留', () {
      final result = parseClashYaml('''
proxies:
  - name: example-node-hy2-443
    type: hysteria2
    server: 203.0.113.1
    port: 443
    password: 11111111-2222-3333-4444-555555555555
    sni: example.com
    alpn: [h3]
  - name: example-node-tuic-443
    type: tuic
    server: 203.0.113.1
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    password: example-password
    congestion-controller: bbr
    sni: example.com
    alpn: [h3]
''');
      expect(result.nodes.length, 2);
      expect(result.failedCount, 0);
      final hy2 = result.nodes[0];
      expect(hy2.protocol, NodeProtocol.hysteria2);
      expect(hy2.uuidOrPassword, '11111111-2222-3333-4444-555555555555');
      expect(hy2.tls, isTrue);
      expect(hy2.alpn, 'h3');
      final tuic = result.nodes[1];
      expect(tuic.protocol, NodeProtocol.tuic);
      expect(
        tuic.uuidOrPassword,
        '11111111-2222-3333-4444-555555555555:example-password',
      );
      expect(tuic.congestionControl, 'bbr');
      expect(tuic.alpn, 'h3');
    });

    test('链接：HY2 alpn=h3、TUIC congestion_control=bbr＋alpn=h3', () {
      final parsed = parseLinkList('''
hysteria2://11111111-2222-3333-4444-555555555555@203.0.113.1:443?sni=example.com&alpn=h3#HY2-直连
tuic://11111111-2222-3333-4444-555555555555:example-password@203.0.113.1:443?sni=example.com&congestion_control=bbr&alpn=h3#TUIC-直连
''');
      expect(parsed.nodes.length, 2);
      expect(parsed.failedCount, 0);
      expect(parsed.nodes[0].alpn, 'h3');
      expect(parsed.nodes[1].congestionControl, 'bbr');
      expect(parsed.nodes[1].alpn, 'h3');
    });
  });

  group('1.4.25 twin：A/B 后缀决定来源', () {
    // 面板 1.4.25 起节点名不再写“-中转”“-直连”，改用 -A（直连）/
    // -B（中转）后缀；解析器只认旧后缀时 A/B 全被默认成直连，
    // 4 个节点全分进直连组。
    const uuid = '11111111-2222-3333-4444-555555555555';
    test('链接：-A 直连、-B 中转（VLESS 与 HY2）', () {
      final realityA = parseNodeLink(
        'vless://$uuid@203.0.113.1:443'
        '?encryption=none&security=reality'
        '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        '&sid=abcdef01&sni=www.microsoft.com&fp=chrome&type=tcp'
        '&flow=xtls-rprx-vision#测试机-reality-443-A',
      );
      expect(realityA, isNotNull);
      expect(realityA!.source, NodeSource.direct);
      final realityB = parseNodeLink(
        'vless://$uuid@cp.jiankong.cf:443'
        '?encryption=none&security=reality'
        '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        '&sid=abcdef01&sni=www.microsoft.com&fp=chrome&type=tcp'
        '&flow=xtls-rprx-vision#测试机-reality-443-B',
      );
      expect(realityB, isNotNull);
      expect(realityB!.source, NodeSource.relay);
      final hy2A = parseNodeLink(
        'hysteria2://$uuid@203.0.113.1:443?sni=example.com&alpn=h3#测试机-hy2-443-A',
      );
      expect(hy2A, isNotNull);
      expect(hy2A!.source, NodeSource.direct);
      final hy2B = parseNodeLink(
        'hysteria2://$uuid@cp.jiankong.cf:443?sni=example.com&alpn=h3#测试机-hy2-443-B',
      );
      expect(hy2B, isNotNull);
      expect(hy2B!.source, NodeSource.relay);
    });

    test('旧后缀 -中转/-直连仍认', () {
      final relay = parseNodeLink(
        'vless://$uuid@203.0.113.1:443#香港-中转',
      );
      expect(relay!.source, NodeSource.relay);
      final direct = parseNodeLink(
        'vless://$uuid@203.0.113.1:443#智利-直连',
      );
      expect(direct!.source, NodeSource.direct);
    });

    test('sing-box JSON：tag 带 -A/-B', () {
      final result = parseSingboxJson('''
{
  "outbounds": [
    {"type": "vless", "tag": "测试机-reality-443-A",
     "server": "203.0.113.1", "server_port": 443, "uuid": "$uuid"},
    {"type": "vless", "tag": "测试机-reality-443-B",
     "server": "cp.jiankong.cf", "server_port": 443, "uuid": "$uuid"}
  ]
}
''');
      expect(result.nodes.length, 2);
      expect(result.nodes[0].source, NodeSource.direct);
      expect(result.nodes[1].source, NodeSource.relay);
    });
  });

  group('0.1.42，②：HY2/TUIC 解析三路都读 hop_ports', () {
    test('链接：HY2/TUIC 直连 -A 链接带 hop_ports 参数', () {
      final parsed = parseLinkList('''
hysteria2://11111111-2222-3333-4444-555555555555@203.0.113.1:443?sni=example.com&alpn=h3&hop_ports=21000-30000#测试机-hy2-443-A
tuic://11111111-2222-3333-4444-555555555555:example-password@203.0.113.1:443?sni=example.com&congestion_control=bbr&alpn=h3&hop_ports=21000-30000#测试机-tuic-443-A
''');
      expect(parsed.nodes.length, 2);
      expect(parsed.failedCount, 0);
      expect(parsed.nodes[0].hopPorts, '21000-30000');
      expect(parsed.nodes[0].hopRange, (21000, 30000));
      expect(parsed.nodes[1].hopPorts, '21000-30000');
      expect(parsed.nodes[1].hopRange, (21000, 30000));
    });

    test('链接：v6 链接（域名＋-v6- 名字）同样带 hop_ports，不误判来源', () {
      final node = parseNodeLink(
        'hysteria2://11111111-2222-3333-4444-555555555555@hy2test.example.com:443?sni=hy2test.example.com&alpn=h3&hop_ports=21000-30000#测试机-hy2-443-v6-A',
      );
      expect(node, isNotNull);
      expect(node!.hopPorts, '21000-30000');
      // 0.1.41 的教训：-v6-A 尾巴仍是直连 A，不能误判成中转。
      expect(node.source, NodeSource.direct);
      expect(isIPv6Node(node), isTrue);
    });

    test('链接：不带 hop_ports 的 HY2 节点 hopPorts 为 null', () {
      final node = parseNodeLink(
        'hysteria2://11111111-2222-3333-4444-555555555555@203.0.113.1:443?sni=example.com&alpn=h3#HY2-直连',
      );
      expect(node, isNotNull);
      expect(node!.hopPorts, isNull);
      expect(node.hopRange, isNull);
    });

    test('链接：不合规的 hop_ports 当作没有（节点不丢）', () {
      for (final bad in [
        'hop_ports=abc',
        'hop_ports=30000-21000',
        'hop_ports=21000-21000',
        'hop_ports=10000-30000',
        'hop_ports=0-100',
        'hop_ports=21000-70000',
      ]) {
        final node = parseNodeLink(
          'hysteria2://11111111-2222-3333-4444-555555555555@203.0.113.1:443?sni=example.com&alpn=h3&$bad#HY2-直连',
        );
        expect(node, isNotNull, reason: bad);
        expect(node!.hopPorts, isNull, reason: bad);
      }
    });

    test('sing-box JSON：HY2/TUIC 出站的 hop_ports 字段', () {
      final result = parseSingboxJson('''
{
  "outbounds": [
    {"type": "hysteria2", "tag": "测试机-hy2-443-A",
     "server": "203.0.113.1", "server_port": 443,
     "password": "11111111-2222-3333-4444-555555555555",
     "hop_ports": "21000-30000",
     "tls": {"enabled": true, "server_name": "example.com", "alpn": ["h3"]}},
    {"type": "tuic", "tag": "测试机-tuic-443-A",
     "server": "203.0.113.1", "server_port": 443,
     "uuid": "11111111-2222-3333-4444-555555555555", "password": "example-password",
     "hop_ports": "21000-30000",
     "tls": {"enabled": true, "server_name": "example.com", "alpn": ["h3"]}},
    {"type": "vless", "tag": "测试机-reality-443-A",
     "server": "203.0.113.1", "server_port": 443,
     "uuid": "11111111-2222-3333-4444-555555555555",
     "hop_ports": "21000-30000"}
  ]
}
''');
      expect(result.nodes.length, 3);
      expect(result.nodes[0].hopPorts, '21000-30000');
      expect(result.nodes[1].hopPorts, '21000-30000');
      // VLESS 即使带了 hop_ports 也不认（面板只给 HY2/TUIC 下发）。
      expect(result.nodes[2].hopPorts, isNull);
    });

    test('Clash YAML：HY2/TUIC proxy 的 hop_ports 字段', () {
      final result = parseClashYaml('''
proxies:
  - name: 测试机-hy2-443-A
    type: hysteria2
    server: 203.0.113.1
    port: 443
    password: example-hy2-password
    sni: example.com
    alpn: [h3]
    hop_ports: 21000-30000
  - name: 测试机-tuic-443-A
    type: tuic
    server: 203.0.113.1
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    password: example-tuic-password
    sni: example.com
    hop_ports: 21000-30000
''');
      expect(result.nodes.length, 2);
      expect(result.nodes[0].hopPorts, '21000-30000');
      expect(result.nodes[1].hopPorts, '21000-30000');
    });
  });

  group('0.1.60：三路解析都读 egress_ip_version（入站出口 IP 版本档位）', () {
    test('sing-box JSON：每条出站顶层的 egress_ip_version 字段，全部协议都读', () {
      final result = parseSingboxJson('''
{"outbounds": [
  {"type": "vless", "tag": "美国01-reality-443-A", "server": "203.0.113.1", "server_port": 443,
   "uuid": "11111111-2222-3333-4444-555555555555", "egress_ip_version": "v4",
   "tls": {"enabled": true, "server_name": "example.com"}},
  {"type": "hysteria2", "tag": "美国01-hy2-443-A", "server": "203.0.113.1", "server_port": 443,
   "password": "example-password", "egress_ip_version": "auto",
   "tls": {"enabled": true, "server_name": "example.com"}},
  {"type": "trojan", "tag": "美国01-trojan-A", "server": "203.0.113.1", "server_port": 443,
   "password": "example-password", "egress_ip_version": "v6"},
  {"type": "vless", "tag": "日本-直连", "server": "203.0.113.2", "server_port": 443,
   "uuid": "11111111-2222-3333-4444-555555555555",
   "tls": {"enabled": true, "server_name": "example.com"}},
  {"type": "vless", "tag": "韩国-直连", "server": "203.0.113.3", "server_port": 443,
   "uuid": "11111111-2222-3333-4444-555555555555", "egress_ip_version": "bogus",
   "tls": {"enabled": true, "server_name": "example.com"}}
]}
''');
      expect(result.nodes.length, 5);
      expect(result.failedCount, 0);
      // VLESS 也读（与只 HY2/TUIC 读的 hop_ports 不同——上游能配
      // 在任何协议的入站上）。
      expect(
        result.nodes[0].egressIpVersion,
        EgressIpVersion.v4,
      );
      expect(
        result.nodes[1].egressIpVersion,
        EgressIpVersion.auto,
      );
      expect(
        result.nodes[2].egressIpVersion,
        EgressIpVersion.v6,
      );
      // 不带字段 → null（没有档位，不当成 auto）。
      expect(result.nodes[3].egressIpVersion, isNull);
      // 不认得的值 → null，节点不丢。
      expect(result.nodes[4].egressIpVersion, isNull);
    });

    test('Clash YAML：每条 proxy 顶层的 egress_ip_version 字段', () {
      final result = parseClashYaml('''
proxies:
  - name: 美国01-reality-443-A
    type: vless
    server: 203.0.113.1
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: example.com
    egress_ip_version: v4
  - name: 美国01-hy2-443-A
    type: hysteria2
    server: 203.0.113.1
    port: 443
    password: example-hy2-password
    sni: example.com
    egress_ip_version: auto
  - name: 日本-直连
    type: vless
    server: 203.0.113.2
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: example.com
''');
      expect(result.nodes.length, 3);
      expect(
        result.nodes[0].egressIpVersion,
        EgressIpVersion.v4,
      );
      expect(
        result.nodes[1].egressIpVersion,
        EgressIpVersion.auto,
      );
      expect(result.nodes[2].egressIpVersion, isNull);
    });

    test('链接：vless/trojan/hy2/tuic/anytls/socks5 读查询参数，vmess 读 JSON 字段', () {
      final vless = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=example.com&egress_ip_version=v4#美国01-reality-443-A',
      );
      expect(vless?.egressIpVersion, EgressIpVersion.v4);
      final hy2 = parseNodeLink(
        'hysteria2://example-password@203.0.113.1:443?sni=example.com&egress_ip_version=auto#美国01-hy2-443-A',
      );
      expect(hy2?.egressIpVersion, EgressIpVersion.auto);
      final trojan = parseNodeLink(
        'trojan://example-password@203.0.113.1:443?sni=example.com&egress_ip_version=v6#美国01-trojan-A',
      );
      expect(trojan?.egressIpVersion, EgressIpVersion.v6);
      // vmess：档位在 base64 的 JSON 里（链接本身没有查询参数）。
      final vmessFields = <String, Object?>{
        'v': '2',
        'ps': '日本-直连',
        'add': '203.0.113.12',
        'port': '8080',
        'id': '11111111-2222-3333-4444-555555555555',
        'aid': '0',
        'net': 'ws',
        'type': 'none',
        'host': 'jp.example.com',
        'path': '/example-path2',
        'tls': '',
        'egress_ip_version': 'v4',
      };
      final vmess = parseNodeLink(
        'vmess://${base64Encode(utf8.encode(jsonEncode(vmessFields))).replaceAll('=', '')}',
      );
      expect(vmess?.egressIpVersion, EgressIpVersion.v4);
      // 不带参数 → null；非法值 → null，节点不丢。
      final plain = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=example.com#日本-直连',
      );
      expect(plain?.egressIpVersion, isNull);
      final bogus = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=example.com&egress_ip_version=bogus#日本-直连',
      );
      expect(bogus?.egressIpVersion, isNull);
      // SS 链接没有放查询参数的位置（方法:密码@host:port 结构），
      // 不读档位——SS 入站的档位只走 JSON／Clash 两路订阅。
      final ss = parseNodeLink(
        'ss://YWVzLTI1Ni1nY206ZXhhbXBsZS1wYXNzd29yZA==@203.0.113.1:8388#日本-ss-直连',
      );
      expect(ss, isNotNull);
      expect(ss?.egressIpVersion, isNull);
    });
  });

  group('格式猜测', () {
    test('JSON → singbox；含 proxies: → clash；其他 → base64', () {
      expect(detectFormat('{"outbounds": []}'), SubscriptionFormat.singbox);
      expect(detectFormat('proxies:\n  - name: x\n'), SubscriptionFormat.clash);
      expect(detectFormat('dmxlc3M6Ly9hYmM='), SubscriptionFormat.base64);
    });
  });

  group('0.1.56：vmess:// 链接带 #名字 也能解析', () {
    // 面板订阅转换生成的 VMess 链接是 vmess://<base64>#<名字>：名字在
    // base64 的 JSON（ps 字段）里，面板又在后面拼了一个 #名字。修前
    // _nodeFromVmessLink 把 # 后面的部分也拿去 base64 解码，# 不是
    // base64 字符，整条失败（真数据：34 条带 # 的 VMess，修前 0 条
    // 能解析，去掉 # 后 34/34 成功且字段齐全）。修法：解码前去掉第一
    // 个 # 及后面的部分，名字仍从 ps 取。
    String vmessLink(Map<String, Object?> fields) {
      final b64 =
          base64Encode(utf8.encode(jsonEncode(fields))).replaceAll('=', '');
      return 'vmess://$b64';
    }

    const vmessFields = <String, Object?>{
      'v': '2',
      'ps': '日本-直连',
      'add': '203.0.113.12',
      'port': '8080',
      'id': '11111111-2222-3333-4444-555555555555',
      'aid': '0',
      'net': 'ws',
      'type': 'none',
      'host': 'jp.example.com',
      'path': '/example-path2',
      'tls': '',
    };

    void expectVmess(Node? node) {
      expect(node, isNotNull);
      expect(node!.name, '日本-直连');
      expect(node.protocol, NodeProtocol.vmess);
      expect(node.address, '203.0.113.12');
      expect(node.port, 8080);
      expect(node.uuidOrPassword, '11111111-2222-3333-4444-555555555555');
      expect(node.transport, 'ws');
      expect(node.tls, isFalse);
      expect(node.isPlainText, isTrue);
      expect(node.wsPath, '/example-path2');
      expect(node.wsHost, 'jp.example.com');
    }

    test('带 # 的 vmess:// 链接能解析，且与不带 # 的同一条完全一致', () {
      final plain = vmessLink(vmessFields);
      // 面板拼的 #名字是 encodeURIComponent 后的：中文名变成 % 编码。
      final withFrag = '$plain#${Uri.encodeComponent('机场前缀-日本-直连')}';
      final a = parseNodeLink(plain);
      final b = parseNodeLink(withFrag);
      expectVmess(a);
      expectVmess(b);
      // 名字从 JSON 的 ps 取，# 后面的部分不参与解析，两条结果一致。
      expect(b!.name, a!.name);
      expect(b.address, a.address);
      expect(b.port, a.port);
      expect(b.uuidOrPassword, a.uuidOrPassword);
      expect(b.transport, a.transport);
      expect(b.tls, a.tls);
      expect(b.wsPath, a.wsPath);
      expect(b.wsHost, a.wsHost);
      expect(b.sni, a.sni);
      expect(b.source, a.source);
    });

    test('不带 # 的 vmess:// 链接解析结果与修前一字不差（全部字段）', () {
      final node = parseNodeLink(vmessLink(vmessFields));
      expectVmess(node);
      expect(node!.source, NodeSource.direct);
      expect(node.sni, 'jp.example.com');
    });

    test('空 #（只有 #、后面没名字）也能解析', () {
      final node = parseNodeLink('${vmessLink(vmessFields)}#');
      expectVmess(node);
    });

    test('畸形 vmess 仍解析失败', () {
      // base64 解不出来。
      expect(parseNodeLink('vmess://!!!not-base64!!!'), isNull);
      // base64 能解，但 JSON 缺 id。
      final noId = vmessLink({...vmessFields}..remove('id'));
      expect(parseNodeLink(noId), isNull);
      // base64 能解，但名字为空。
      final noName = vmessLink({...vmessFields, 'ps': ''});
      expect(parseNodeLink(noName), isNull);
      // 带 # 的畸形也一样失败（先去 # 再判，不是无条件放行）。
      expect(
        parseNodeLink('$noId#${Uri.encodeComponent('机场前缀')}'),
        isNull,
      );
    });

    test('订阅列表里带 # 的 vmess 与 trojan 混排：全解析、0 失败', () {
      final body =
          '${vmessLink(vmessFields)}#${Uri.encodeComponent('机场前缀-日本-直连')}\n'
          'trojan://example-trojan-password@203.0.113.11:443?sni=example.com#香港-直连\n';
      final result = parseLinkList(body);
      expect(result.nodes.length, 2);
      expect(result.failedCount, 0);
      expect(result.nodes[0].protocol, NodeProtocol.vmess);
      expect(result.nodes[1].protocol, NodeProtocol.trojan);
    });
  });
}

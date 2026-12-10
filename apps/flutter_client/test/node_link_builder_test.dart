// 0.1.61：节点链接拼回去（长按菜单“复制链接”用）。
//
// 往返测试：按模型字段拼出的链接，再经 parseNodeLink 解析，
// 解析器读到的字段要与原节点一致。密码/UUID 只出现在测试固件里
// （11111111-2222-3333-4444-555555555555 是假 UUID，
// test 固件通用写法），不贴真实订阅内容。
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/services/node_link_builder.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';

const _uuid = '11111111-2222-3333-4444-555555555555';

void main() {
  group('buildNodeLink 往返（0.1.61）', () {
    test('VLESS+REALITY：全字段拼回去再解析回来一致', () {
      final node = Node(
        name: '美国01-reality-443-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'tcp',
        tls: true,
        sni: 'example.com',
        realityPublicKey: 'test-public-key',
        realityShortId: 'abcdef',
        fingerprint: 'chrome',
        flow: 'xtls-rprx-vision',
        egressIpVersion: EgressIpVersion.v4,
      );
      final link = buildNodeLink(node);
      expect(link, isNotNull);
      final back = parseNodeLink(link!);
      expect(back, isNotNull);
      expect(back!.name, node.name);
      expect(back.protocol, node.protocol);
      expect(back.address, node.address);
      expect(back.port, node.port);
      expect(back.uuidOrPassword, node.uuidOrPassword);
      expect(back.transport, node.transport);
      expect(back.tls, node.tls);
      expect(back.sni, node.sni);
      expect(back.realityPublicKey, node.realityPublicKey);
      expect(back.realityShortId, node.realityShortId);
      expect(back.fingerprint, node.fingerprint);
      expect(back.flow, node.flow);
      expect(back.egressIpVersion, node.egressIpVersion);
    });

    test('VLESS+WS：type/path/host 拼回去再解析回来一致', () {
      final node = Node(
        name: '测试机-xhttp-443-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'ws',
        tls: true,
        sni: 'example.com',
        wsPath: '/xhttp-path',
        wsHost: 'ws.example.com',
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.transport, 'ws');
      expect(back.wsPath, '/xhttp-path');
      expect(back.wsHost, 'ws.example.com');
      expect(back.sni, 'example.com');
      expect(back.tls, isTrue);
    });

    test('VMess：JSON 往返一致，档位也在 JSON 里', () {
      final node = Node(
        name: '测试机-vmess-443-A',
        protocol: NodeProtocol.vmess,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'ws',
        tls: true,
        sni: 'example.com',
        wsPath: '/vmess-path',
        wsHost: 'ws.example.com',
        egressIpVersion: EgressIpVersion.auto,
      );
      final link = buildNodeLink(node);
      expect(link, startsWith('vmess://'));
      final back = parseNodeLink(link!);
      expect(back, isNotNull);
      expect(back!.name, node.name);
      expect(back.protocol, node.protocol);
      expect(back.address, node.address);
      expect(back.port, node.port);
      expect(back.uuidOrPassword, node.uuidOrPassword);
      expect(back.transport, 'ws');
      expect(back.tls, isTrue);
      expect(back.sni, 'example.com');
      expect(back.wsPath, '/vmess-path');
      expect(back.wsHost, 'ws.example.com');
      expect(back.egressIpVersion, EgressIpVersion.auto);
    });

    test('Trojan：默认 tcp 不写 type，解析回来还是 tcp', () {
      final node = Node(
        name: '测试机-trojan-20050-A',
        protocol: NodeProtocol.trojan,
        address: '203.0.113.1',
        port: 20050,
        source: NodeSource.direct,
        uuidOrPassword: 'test-trojan-password',
        transport: 'tcp',
        tls: true,
        sni: 'example.com',
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.trojan);
      expect(back.transport, 'tcp');
      expect(back.tls, isTrue);
      expect(back.sni, 'example.com');
      expect(back.uuidOrPassword, 'test-trojan-password');
    });

    test('SS：method:password 往返一致，档位带不回去（链接没位置放）', () {
      final node = Node(
        name: '测试机-ss-8388-A',
        protocol: NodeProtocol.shadowsocks,
        address: '203.0.113.1',
        port: 8388,
        source: NodeSource.direct,
        uuidOrPassword: 'test-ss-password',
        transport: 'tcp',
        tls: false,
        method: 'aes-256-gcm',
        isPlainText: true,
        egressIpVersion: EgressIpVersion.v4,
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.shadowsocks);
      expect(back.address, node.address);
      expect(back.port, node.port);
      expect(back.uuidOrPassword, 'test-ss-password');
      expect(back.method, 'aes-256-gcm');
      // SS 链接没有放查询参数的位置，档位在往返里丢了——
      // 与 0.1.60 解析器的结论一致，不是拼链接的 bug。
      expect(back.egressIpVersion, isNull);
    });

    test('HY2：sni/alpn/跳跃段/档位往返一致', () {
      final node = Node(
        name: '美国01-hy2-443-A',
        protocol: NodeProtocol.hysteria2,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: 'test-hy2-password',
        transport: 'udp',
        tls: true,
        sni: 'example.com',
        alpn: 'h3',
        congestionControl: 'bbr',
        hopPorts: '21000-30000',
        egressIpVersion: EgressIpVersion.auto,
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.hysteria2);
      expect(back.uuidOrPassword, 'test-hy2-password');
      expect(back.sni, 'example.com');
      expect(back.alpn, 'h3');
      expect(back.congestionControl, 'bbr');
      expect(back.hopPorts, '21000-30000');
      expect(back.egressIpVersion, EgressIpVersion.auto);
    });

    test('TUIC：uuid:password 整串往返一致', () {
      final node = Node(
        name: '美国01-tuic-443-A',
        protocol: NodeProtocol.tuic,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '$_uuid:test-tuic-password',
        transport: 'udp',
        tls: true,
        sni: 'example.com',
        alpn: 'h3',
        hopPorts: '21000-30000',
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.tuic);
      expect(back.uuidOrPassword, '$_uuid:test-tuic-password');
      expect(back.sni, 'example.com');
      expect(back.alpn, 'h3');
      expect(back.hopPorts, '21000-30000');
    });

    test('AnyTLS：sni 往返一致', () {
      final node = Node(
        name: '美国01-anytls-443-A',
        protocol: NodeProtocol.anytls,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'tcp',
        tls: true,
        sni: 'example.com',
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.anytls);
      expect(back.uuidOrPassword, _uuid);
      expect(back.sni, 'example.com');
    });

    test('SOCKS5：用户名:密码往返一致', () {
      final node = Node(
        name: '测试机-socks5-A',
        protocol: NodeProtocol.socks5,
        address: '203.0.113.1',
        port: 1080,
        source: NodeSource.direct,
        uuidOrPassword: 'test-socks-password',
        transport: 'tcp',
        tls: false,
        username: 'test-user',
        isPlainText: true,
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.protocol, NodeProtocol.socks5);
      expect(back.username, 'test-user');
      expect(back.uuidOrPassword, 'test-socks-password');
    });

    test('不支持的拼不出来：unknown 协议／SS 缺 method／SOCKS5 缺用户名／没凭证', () {
      final unknown = Node(
        name: '未知-A',
        protocol: NodeProtocol.unknown,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'tcp',
        tls: false,
      );
      expect(buildNodeLink(unknown), isNull);
      final ssNoMethod = Node(
        name: 'ss-A',
        protocol: NodeProtocol.shadowsocks,
        address: '203.0.113.1',
        port: 8388,
        source: NodeSource.direct,
        uuidOrPassword: 'test-ss-password',
        transport: 'tcp',
        tls: false,
      );
      expect(buildNodeLink(ssNoMethod), isNull);
      final socksNoUser = Node(
        name: 'socks-A',
        protocol: NodeProtocol.socks5,
        address: '203.0.113.1',
        port: 1080,
        source: NodeSource.direct,
        uuidOrPassword: 'test-socks-password',
        transport: 'tcp',
        tls: false,
      );
      expect(buildNodeLink(socksNoUser), isNull);
      final noCredential = Node(
        name: 'vless-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: null,
        transport: 'tcp',
        tls: true,
      );
      expect(buildNodeLink(noCredential), isNull);
    });

    test('名字带中文与空格：编码后解析回来还是原名', () {
      final node = Node(
        name: '美国 洛杉矶 9929-A',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: _uuid,
        transport: 'tcp',
        tls: true,
        sni: 'example.com',
      );
      final back = parseNodeLink(buildNodeLink(node)!);
      expect(back, isNotNull);
      expect(back!.name, '美国 洛杉矶 9929-A');
    });
  });
}

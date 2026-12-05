// 0.1.41，③ IPv6 客户端侧：SS 字面量 IPv6 去括号、v6 节点判定、
// 本机无 v6 时隐藏、DNS prefer_ipv6 回归（0.1.46：默认改成
// prefer_ipv4，选中 v6 入站时仍是 prefer_ipv6，见下）。
//
// 背景：面板出的 v6 链接用域名（域名＋AAAA 路线，不用字面量
// IPv6），名字带 `-v6-`（放 A/B 前，如 `…-hy2-443-v6-A`）；
// 字面量 IPv6 只出现在 SS 链接的 host 里，
// `[2001:db8::1]:8388` 的括号不能带进 Node.address。
// TUN 的 v6 地址段这次不做。

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/ipv6_support.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_config.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';

void main() {
  group('SS 字面量 IPv6 去括号', () {
    test('明文形式：地址不带括号、端口正确', () {
      final node = parseNodeLink(
        'ss://aes-256-gcm:example-ss-password@[2001:db8::1]:8388#测试-v6-A',
      );
      expect(node, isNotNull);
      expect(node!.address, '2001:db8::1');
      expect(node.port, 8388);
      expect(node.protocol, NodeProtocol.shadowsocks);
    });

    test('base64 形式：地址不带括号、端口正确', () {
      final node = parseNodeLink(
        'ss://YWVzLTI1Ni1nY206ZXhhbXBsZS1zcy1wYXNzd29yZEBbMjAwMTpkYjg6OjFdOjgzODg=#测试-v6-A',
      );
      expect(node, isNotNull);
      expect(node!.address, '2001:db8::1');
      expect(node.port, 8388);
    });

    test('VLESS 字面量 IPv6：Uri.host 本来就去括号', () {
      final node = parseNodeLink(
        'vless://11111111-2222-3333-4444-555555555555@[2001:db8::1]:443#测试-v6-A',
      );
      expect(node, isNotNull);
      expect(node!.address, '2001:db8::1');
      expect(node.port, 443);
    });
  });

  group('isIPv6Node 判定', () {
    Node v6Literal() => Node(
      name: '测试-v6-A',
      protocol: NodeProtocol.shadowsocks,
      address: '2001:db8::1',
      port: 8388,
      source: NodeSource.direct,
    );
    Node v6ByName() => Node(
      name: '美国01-hy2-443-v6-A',
      protocol: NodeProtocol.hysteria2,
      address: 'hy2ceshi.930327.xyz',
      port: 443,
      source: NodeSource.direct,
    );
    Node v4() => Node(
      name: '美国01-reality-443-A',
      protocol: NodeProtocol.vless,
      address: '23.129.180.189',
      port: 443,
      source: NodeSource.direct,
    );

    test('字面量地址含冒号 → v6', () {
      expect(isIPv6Node(v6Literal()), isTrue);
    });

    test('面板域名型 v6 链接：名字含 -v6- → v6', () {
      expect(isIPv6Node(v6ByName()), isTrue);
    });

    test('v4 节点 → 不是 v6', () {
      expect(isIPv6Node(v4()), isFalse);
    });

    test('-v6- 只认名字里的，名字尾巴 -A/-B 不影响来源判定', () {
      // -v6-A 的来源仍是直连 A（_sourceFromName 只看尾巴），
      // 这里只确认谓词不把 -A 误认成 v6。
      expect(isIPv6Node(v4()), isFalse);
      expect(v6ByName().name.endsWith('-A'), isTrue);
    });
  });

  group('filterIPv6Nodes', () {
    final v6 = Node(
      name: '美国01-hy2-443-v6-A',
      protocol: NodeProtocol.hysteria2,
      address: 'hy2ceshi.930327.xyz',
      port: 443,
      source: NodeSource.direct,
    );
    final v4 = Node(
      name: '美国01-reality-443-A',
      protocol: NodeProtocol.vless,
      address: '23.129.180.189',
      port: 443,
      source: NodeSource.direct,
    );

    test('本机有 v6：原样返回', () {
      expect(filterIPv6Nodes([v6, v4], true), [v6, v4]);
    });

    test('本机无 v6：藏起 v6 节点，v4 节点保留', () {
      expect(filterIPv6Nodes([v6, v4], false), [v4]);
    });

    test('全是 v6 且本机无 v6：返回空表', () {
      expect(filterIPv6Nodes([v6], false), isEmpty);
    });
  });

  group('deviceHasIPv6 覆盖点', () {
    tearDown(() => debugSetIPv6Available(null));

    test('覆盖 false → 返回 false', () async {
      debugSetIPv6Available(false);
      expect(await deviceHasIPv6(), isFalse);
    });

    test('覆盖 true → 返回 true', () async {
      debugSetIPv6Available(true);
      expect(await deviceHasIPv6(), isTrue);
    });

    test('覆盖点清掉后走真实检测，只断言返回 bool', () async {
      debugSetIPv6Available(null);
      expect(await deviceHasIPv6(), isA<bool>());
    });
  });

  group('含 v6 节点的配置生成', () {
    test('选中 v6 入站：DNS prefer_ipv6、v6 出站 server 不带括号、校验通过', () {
      final nodes = [
        Node(
          name: '美国01-hy2-443-v6-A',
          protocol: NodeProtocol.hysteria2,
          address: 'hy2ceshi.930327.xyz',
          port: 443,
          source: NodeSource.direct,
          uuidOrPassword: 'example-hy2-password',
        ),
        Node(
          name: '美国01-reality-443-A',
          protocol: NodeProtocol.vless,
          address: '23.129.180.189',
          port: 443,
          source: NodeSource.direct,
          uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        ),
      ];
      // 0.1.46，P2-5：没选中节点时默认是 prefer_ipv4——这个测试的
      // 本意是“v6 节点被选中时 DNS 是 prefer_ipv6”，所以这里显式
      // 选中 v6 入站；不选中时默认 prefer_ipv4 见 singbox_config_test
      // 的 DNS 组。
      final result = SingboxConfigBuilder.build(
        nodes,
        selectedNodeName: '美国01-hy2-443-v6-A',
      );
      expect(result.skipped, isEmpty);
      final dns = result.config['dns'] as Map<String, dynamic>;
      expect(dns['strategy'], 'prefer_ipv6');
      final outbounds = result.config['outbounds'] as List<dynamic>;
      final v6 = outbounds.firstWhere(
        (o) => (o as Map<String, dynamic>)['tag'] == '美国01-hy2-443-v6-A',
      ) as Map<String, dynamic>;
      expect(v6['server'], 'hy2ceshi.930327.xyz');
      // 生成的配置必须过自带的结构校验（生成器与校验器须一致）。
      expect(
        SingBoxSchemaConfigValidator.structuralErrors(result.config),
        isEmpty,
      );
    });
  });
}

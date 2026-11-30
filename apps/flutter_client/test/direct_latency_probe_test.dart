// 0.1.31：直连延迟探测（开关关着时移动端测速的兜底）的测试。
//
// 真本机 TCP 服务器实测：能连上回小毫秒数；端口没监听回 null；
// 挂起的连接器＋短超时回 null（不挂住）。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/services/direct_latency_probe.dart';

Node _node(String address, int port) => Node(
  name: 'probe-$address:$port',
  protocol: NodeProtocol.vless,
  address: address,
  port: port,
  source: NodeSource.direct,
);

void main() {
  test('能连上：回握手毫秒数（本机，小于 1 秒）', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    // 有人连上来就关掉（只量握手，不发数据）。
    server.listen((socket) => socket.destroy());
    final probe = DirectLatencyProbe();
    final ms = await probe.probe(
      _node('127.0.0.1', server.port),
      timeout: const Duration(seconds: 5),
    );
    expect(ms, isNotNull);
    expect(ms!, greaterThanOrEqualTo(0));
    expect(ms, lessThan(1000));
  });

  test('端口没监听：连接被拒，回 null', () async {
    // 先占一个端口再关掉，保证它当前没监听。
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    final probe = DirectLatencyProbe();
    final ms = await probe.probe(
      _node('127.0.0.1', port),
      timeout: const Duration(seconds: 5),
    );
    expect(ms, isNull);
  });

  test('连接器抛错（DNS 失败/拒绝连接都走这条）：回 null', () async {
    // 沙箱 DNS 通配所有域名（nonexistent.invalid 也解析得出），
    // 真 DNS 失败在这里测不了；用注入的抛错连接器测同一条 catch 路。
    final probe = DirectLatencyProbe(
      connect: (_, _, {Duration? timeout}) =>
          throw const SocketException('Failed host lookup'),
    );
    final ms = await probe.probe(
      _node('nonexistent.invalid', 443),
      timeout: const Duration(seconds: 5),
    );
    expect(ms, isNull);
  });

  test('连接器挂起：外层超时兜底回 null，不挂住', () async {
    final probe = DirectLatencyProbe(
      connect: (_, _, {Duration? timeout}) => Completer<Socket>().future,
    );
    final stopwatch = Stopwatch()..start();
    final ms = await probe.probe(
      _node('127.0.0.1', 1),
      timeout: const Duration(milliseconds: 200),
    );
    stopwatch.stop();
    expect(ms, isNull);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}

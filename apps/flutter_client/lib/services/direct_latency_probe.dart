// 直连延迟探测（0.1.31）：开关关着时移动端测速的兜底。
//
// 背景：0.1.29 把测速统一成核心的真实端到端拨测（代理延迟）后，
// 开关关着时移动端测不了——起核心＝起系统 VPN（Android 上
// flutter_sing_box 的 startVpn 走 VpnService.prepare＋
// BoxService.start，会弹 VPN 授权框、改流量走向；iOS 同样是
// NetworkExtension 隧道），插件没有无副作用拉起的路。
// Windows 有测量核心（另起 sing-box 子进程、不碰 VPN），移动端没有。
//
// 兜底：直连 TCP 握手量到节点服务器的往返（Socket.connect，
// 量 connect 完成的时间）。它量的是“到这台服务器的直连往返”，
// 不是代理延迟：不经过节点协议、不走核心，UDP 协议（HY2/TUIC）
// 的端口本来就没有 TCP 监听——TCP 握手探的是同一主机同一端口的
// TCP 监听（自家节点 TCP 443 本来就开着，量到的就是到这台服务器
// 的直连往返；换一台只有 UDP 监听的服务器就探不通、标失败）。
// 本机有其他代理（Clash TUN 等）在跑时，握手会被本机接掉、数会
// 偏小——0.1.30 之前那套 0–5ms 假延迟就是这么来的。
//
// 所以这条路只标“直连延迟”，不叫“代理延迟”：
// - 节点行 tooltip 与节点页横幅都写明是直连量的、仅供参考；
// - 结果不落盘（[SpeedResultStore] 只存代理延迟，直连数写进去
//   会污染自动选择）；
// - “代理延迟”只留给核心真实端到端拨测。
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/node_model.dart';

/// 直连延迟探测：TCP 握手到节点地址:端口，量往返毫秒；
///
/// 探不通（超时、DNS 失败、拒绝连接）返回 null。
/// [connect] 可注入（测试用假连接，不真拨号）。
class DirectLatencyProbe {
  DirectLatencyProbe({
    this.connect = Socket.connect,
  });

  final Future<Socket> Function(String host, int port, {Duration? timeout})
  connect;

  Future<int?> probe(
    Node node, {
    required Duration timeout,
  }) async {
    final stopwatch = Stopwatch()..start();
    Socket? socket;
    try {
      // 超时两层：传给 connect 的 timeout 管真拨号；外层 .timeout
      // 管注入的连接器（测试 fake）忽略 timeout 参数也不挂住。
      socket = await connect(
        node.address,
        node.port,
        timeout: timeout,
      ).timeout(timeout);
      stopwatch.stop();
      return stopwatch.elapsedMilliseconds;
    } catch (_) {
      return null;
    } finally {
      // 只量握手，不发数据：连上就关掉。
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }
}

/// 全项目共用的直连探测器（测速兜底读它，测试可 override）。
final directLatencyProbeProvider = Provider<DirectLatencyProbe>((ref) {
  return DirectLatencyProbe();
});

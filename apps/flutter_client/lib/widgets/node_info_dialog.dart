import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_tokens.dart';
import '../core/ipv6_support.dart';
import '../core/node_ipv6_egress.dart';
import '../core/node_model.dart';
import '../services/egress_check.dart';
import '../services/node_address_resolver.dart';
import '../services/nodes_notifier.dart';
import '../services/single_node_store.dart';
import '../services/subscription_store.dart';
import 'app_icon.dart';
import 'ip_copy_row.dart';
import '../l10n/l10n.dart';

/// 节点页协议圆圈点开的节点详情弹窗（0.1.48）。
///
/// 只关于被点的节点，不切节点、不碰 selector：点行其他地方照常
/// 选节点，点圆圈只看详情。标题就是节点完整全名（允许换行、
/// 不省略——这就是 0.1.48 要解决的问题）。
///
/// 出口 IP（0.1.48，2026-12-06 用户当场纠正的定法）：
/// - 被点节点正好是当前选中节点、且首页已有一次有效的自检结果时，
///   优先用实测的自检结果（应该和解析结果一致）；
/// - 否则解析被点节点的服务器地址：直连条目解析出来的就是出口；
///   中转（名字以 -B 结尾）条目解析同节点同入站的直连兄弟条目
///   （-B 换 -A）的地址，出口是落地的；找不到兄弟条目时出口栏写
///   “未知（无直连条目可查）”，不擅自切节点去测；
/// - 解析中显示“检测中…”；哪个族解析不到显示“无”，各带复制按钮。
///
/// UUID/密码不进弹窗：详情页（铅笔）里本来就有、可编辑；弹窗是
/// 只读速查，敏感凭证不该多一个复制出口。地址和端口可以复制。
class NodeInfoDialog extends ConsumerStatefulWidget {
  const NodeInfoDialog({super.key, required this.node, this.resolveEgress});

  final Node node;

  /// 解析出口 IP 的函数（只给测试注入 fake；平时不传，走真实 DNS）。
  final Future<({String? ipv4, String? ipv6})> Function(String address)?
      resolveEgress;

  @override
  ConsumerState<NodeInfoDialog> createState() => _NodeInfoDialogState();
}

class _NodeInfoDialogState extends ConsumerState<NodeInfoDialog> {
  /// 出口解析中（解析域名时）。
  bool _resolving = false;

  /// 解析出的出口（直连条目解自己、中转条目解 -A 兄弟）。
  ({String? ipv4, String? ipv6})? _resolved;

  /// 中转条目且找不到 -A 兄弟条目。
  bool _noSibling = false;

  @override
  void initState() {
    super.initState();
    final nodesState = ref.read(nodesProvider);
    final egress = ref.read(egressCheckProvider);
    final node = widget.node;
    final isSelected = nodesState.selectedNodeName == node.name;
    // 被点节点正好是当前选中节点、且有有效的自检结果：优先用实测，
    // 不用再解析。
    if (isSelected && egressResultValid(egress, node.dedupKey)) return;
    final target = _resolveTargetAddress(node, nodesState.nodes);
    if (target == null) {
      _noSibling = true;
      return;
    }
    _resolving = true;
    _resolve(target);
  }

  /// 出口要解析哪个地址：直连条目解自己；中转（名字以 -B 结尾）
  /// 条目解同节点同入站的直连兄弟（-B 换 -A）的地址；找不到兄弟
  /// 返回 null（出口栏写“未知（无直连条目可查）”，不切节点去测）。
  static String? _resolveTargetAddress(Node node, List<Node> nodes) {
    if (node.name.endsWith('-B')) {
      final siblingName = '${node.name.substring(0, node.name.length - 2)}-A';
      final sibling = nodes.where((n) => n.name == siblingName).firstOrNull;
      if (sibling == null) return null;
      return sibling.address;
    }
    return node.address;
  }

  Future<void> _resolve(String address) async {
    final resolve = widget.resolveEgress ?? resolveNodeEgressIPs;
    final result = await resolve(address);
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _resolved = result;
    });
  }

  /// 订阅来源：与首页节点选择器分组标题同一口径（订阅名／手动添加／
  /// 订阅 id／未命名订阅）。
  static String _subscriptionSource(Node node) {
    final name = node.subscriptionName?.trim();
    if (name != null && name.isNotEmpty) {
      // 系统默认名走翻译（0.1.78），用户改过的名字原样。
      return subscriptionDisplayName(
        name,
        isPrimary: node.subscriptionId == SubscriptionEntry.primaryId,
      );
    }
    if (node.subscriptionId == SingleNodeStore.singleNodesId) {
      return subscriptionDisplayName(
        SingleNodeStore.singleNodesName,
        isPrimary: false,
      );
    }
    if (node.subscriptionId != null && node.subscriptionId!.isNotEmpty) {
      return node.subscriptionId!;
    }
    return tr('未命名订阅');
  }

  Future<void> _copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('已复制'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final nodesState = ref.watch(nodesProvider);
    final egress = ref.watch(egressCheckProvider);
    final isSelected = nodesState.selectedNodeName == node.name;
    // 被点节点正好是当前选中节点、且有有效的自检结果：优先用实测。
    final measured =
        isSelected && egressResultValid(egress, node.dedupKey)
            ? egress.result
            : null;
    final isRelay = node.name.endsWith('-B');
    final latencyText = node.latencyFailed
        ? tr('测速失败')
        : node.latencyMs != null
            ? '${node.latencyMs}ms'
            : tr('未测速');
    final egressProbeText = switch (node.ipv6Egress) {
      NodeIPv6Egress.hasIPv6 => tr('有'),
      NodeIPv6Egress.noIPv6 => tr('无'),
      NodeIPv6Egress.unknown => tr('未测'),
    };
    return AlertDialog(
      // 标题就是节点完整全名：允许换行、不省略。
      title: Text(node.name),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow(label: tr('协议'), value: node.protocol.label),
            _InfoRow(
              label: tr('服务器地址'),
              value: node.address,
              onCopy: () => _copy(context, node.address),
            ),
            _InfoRow(
              label: tr('端口'),
              value: '${node.port}',
              onCopy: () => _copy(context, '${node.port}'),
            ),
            _InfoRow(label: tr('延迟'), value: latencyText),
            _InfoRow(
              label: tr('IPv6 入站'),
              value: isIPv6Node(node) ? tr('有') : tr('无'),
            ),
            _InfoRow(label: tr('IPv6 出口'), value: egressProbeText),
            _InfoRow(label: tr('订阅来源'), value: _subscriptionSource(node)),
            _InfoRow(label: tr('跳跃端口'), value: node.hopPorts ?? tr('未设置')),
            Divider(),
            // 出口 IP：实测优先，其次解析；中转条目解析的是落地。
            if (measured != null) ...[
              IpCopyRow(label: 'IPv4', ip: measured.ipv4),
              IpCopyRow(label: 'IPv6', ip: measured.ipv6),
            ] else if (_noSibling)
              Text(tr('出口 IP：未知（无直连条目可查）'))
            else if (_resolving)
              Text(tr('出口 IP：检测中…'))
            else if (_resolved != null) ...[
              IpCopyRow(label: 'IPv4', ip: _resolved!.ipv4),
              IpCopyRow(label: 'IPv6', ip: _resolved!.ipv6),
              if (isRelay)
                Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    tr('出口为落地节点 IP（由直连条目解析）'),
                    style: TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('关闭')),
        ),
      ],
    );
  }
}

/// 一行“标签＋值（＋复制按钮）”：值允许换行、不省略。
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.onCopy});

  final String label;
  final String value;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 88,
            child: Text(label),
          ),
          Expanded(
            child: Text(value),
          ),
          if (onCopy != null)
            IconButton(
              icon: AppIcon(icon: AppIcons.copy, size: AppIconSize.sm),
              tooltip: tr('复制'),
              onPressed: onCopy,
            ),
        ],
      ),
    );
  }
}

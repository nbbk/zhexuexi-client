import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../services/egress_check.dart';
import '../services/nodes_notifier.dart';
import 'ip_copy_row.dart';
import '../l10n/l10n.dart';

/// 首页“当前出口”卡片点开的详情弹窗（0.1.48）。
///
/// 卡片本身保持单行省略不动；弹窗里看全量：顶上是当前节点全名
/// （允许换行、不省略——这就是 0.1.48 要解决的问题）＋口径
/// （经隧道/直连）；下面 v4 一行、v6 一行，各带复制按钮；
/// 没有的那族显示“无”，不给复制。
///
/// 内容读共享的 [egressCheckProvider]：结果只在“测出它时选中的
/// 节点＝当前选中节点”时有效（见 [egressResultValid]），切节点
/// 后旧结果不复用；还没测过时写明去点卡片上的“检测”。
class EgressDetailDialog extends ConsumerWidget {
  const EgressDetailDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(nodesProvider.select((s) => s.selectedNode));
    final egress = ref.watch(egressCheckProvider);
    final valid = egressResultValid(egress, selected?.dedupKey);
    final result = valid ? egress.result : null;
    // 口径只在有有效结果时写（没结果时没有口径可标）。
    final scope = result == null ? null : (result.viaTunnel ? tr('经隧道') : tr('直连'));
    return AlertDialog(
      title: Text(tr('当前出口')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 当前节点全名：允许换行、不省略。
          Text(
            trf('当前节点：{0}{1}', [selected?.name ?? tr('未选择'), scope == null ? '' : ' · $scope']),
          ),
          SizedBox(height: 12),
          if (result == null)
            Text(tr('还没检测，点卡片上的检测先测一次'))
          else ...[
            IpCopyRow(label: 'IPv4', ip: result.ipv4),
            IpCopyRow(label: 'IPv6', ip: result.ipv6),
          ],
        ],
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

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_tokens.dart';
import 'app_icon.dart';
import '../l10n/l10n.dart';

/// 一行“标签＋IP＋复制按钮”（0.1.48，两个详情弹窗共用）。
///
/// 有 IP 时给复制按钮，复制后 Toast“已复制”；没有（null）时
/// 显示“无”，不给复制按钮（没东西可复制）。IP 很长（v6 39 位）
/// 时允许换行，不省略——看全才是这个弹窗存在的意义。
class IpCopyRow extends StatelessWidget {
  const IpCopyRow({super.key, required this.label, required this.ip});

  final String label;

  /// 要显示的 IP；null＝没有，显示“无”。
  final String? ip;

  @override
  Widget build(BuildContext context) {
    final value = ip;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 44,
          child: Text(label),
        ),
        Expanded(
          child: Text(value ?? tr('无')),
        ),
        if (value != null)
          IconButton(
            icon: AppIcon(icon: AppIcons.copy, size: AppIconSize.sm),
            tooltip: tr('复制'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('已复制'))),
                );
              }
            },
          ),
      ],
    );
  }
}

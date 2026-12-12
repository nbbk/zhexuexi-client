import 'package:material_ui/material_ui.dart';

/// 点输入框以外的区域收起键盘／失焦（0.1.69）：包在 MaterialApp builder
/// 外层，覆盖全部页面与弹窗。
///
/// 为什么不用 GestureDetector.onTap：手势竞技场里内层手势优先，点按钮／
/// 列表行时按钮的手势赢、外层 onTap 根本不触发，键盘就还留在原地——
/// 用户报的正是“点别处也不走”。Listener.onPointerDown 绕过竞技场，
/// 任何点下都会收到：点空白、点按钮、点列表行都会失焦。
///
/// 点在当前焦点输入框里时不失焦：点位落在焦点输入框的渲染框内就放过，
/// 这样框内点按（定位光标）与框内拖选（长按选词、拖动选区）都不受影响；
/// 点另一个输入框时先失焦旧框、再由新框的 tap 正常获得焦点。
/// 点弹窗外遮罩时遮罩照常关弹窗，同时失焦（路由弹出后焦点本来也会
/// 跟着销毁，这里先失焦一步）。
class DismissKeyboard extends StatelessWidget {
  const DismissKeyboard({super.key, required this.child});

  final Widget child;

  void _onPointerDown(PointerDownEvent event) {
    final FocusNode? focus = FocusManager.instance.primaryFocus;
    if (focus == null) {
      return;
    }
    final RenderObject? renderObject = focus.context?.findRenderObject();
    if (renderObject is RenderBox) {
      final Rect rect =
          renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (rect.contains(event.position)) {
        // 点在当前焦点输入框里：不失焦，框内点按／拖选照常。
        return;
      }
    }
    focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // translucent：任何点下都收到 hit，不挡 child 的手势。
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      child: child,
    );
  }
}

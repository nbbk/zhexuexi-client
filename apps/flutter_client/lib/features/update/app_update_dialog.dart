import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_motion.dart';
import '../../services/app_update/app_updater.dart';
import '../../services/app_update/external_link_opener.dart';
import '../../services/app_update/update_source.dart';
import '../../l10n/l10n.dart';

/// 新版提示弹窗（启动安静查与设置页手动查共用）。
///
/// 安卓流程：显示新版本号 + Release 说明（截断 500 字）→ 点“立即更新”
/// 自动下载（带进度条）→ 下完核 SHA-256（对不上不安装、报错；
/// 源没给校验值时先如实提示“无校验值”，由用户决定是否继续）
/// → 调系统安装确认（侧载必须要点确认，做不到静默安装）。
///
/// Windows 流程（0.1.26，0.1.22 只给下载链接）：点“立即更新”下载
/// windows-<版本>.zip（带进度条，下载中可点“取消下载”，取消后删掉
/// 下了一半的文件、回提示相）→ 下完核 SHA-256（对不上删文件不更新；
/// 源没给校验值时先如实提示，由用户决定是否继续）→ 解压到 staging
/// 并校验包齐不齐 → 写 updater 脚本、调起脚本、应用退出，脚本等主
/// 进程退出后替换整个安装文件夹并拉起新版。替换失败脚本会回滚旧版。
/// 点“更新并重启”后应用立即退出，没法再取消，文案里写明。
///
/// macOS 流程（0.1.89）：点“立即更新”下载对应架构 DMG（带进度、
/// 可取消）→ 下完核 SHA-256 → 挂载取 .app 校验、清隔离属性 →
/// 停核心恢复系统代理/DNS → 脚本交换 bundle 并拉起新版，失败
/// 回滚旧版。源上没有 macOS 包时仍是打开下载页手动下载。
///
/// 已下载过同一版本时（[alreadyDownloaded] 非空）：直接进
/// “已下载”相，点“安装”（Windows 是“更新并重启”）直接走安装，
/// 不用重新下载；点“重新下载”才走下载流程。下载完校验通过后待安
/// 装记录已持久化，弹窗关了、安装提示错过了也能在设置页重调安装。
Future<void> showAppUpdateDialog({
  required BuildContext context,
  required AppUpdater updater,
  required UpdateReleaseInfo info,
  DownloadedApk? alreadyDownloaded,
  ExternalLinkOpener? linkOpener,
}) {
  return showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _AppUpdateDialog(
      updater: updater,
      info: info,
      alreadyDownloaded: alreadyDownloaded,
      linkOpener: linkOpener ?? const WindowsExternalLinkOpener(),
    ),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.updater,
    required this.info,
    this.alreadyDownloaded,
    required this.linkOpener,
  });

  final AppUpdater updater;
  final UpdateReleaseInfo info;

  /// 已下载好的安装包（校验通过）；非空时弹窗直接给安装入口。
  final DownloadedApk? alreadyDownloaded;

  /// Windows 分支开下载页的接口（可注入 fake 做测试）。
  final ExternalLinkOpener linkOpener;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _Phase {
  prompt,
  downloading,
  noChecksumConfirm,
  installing,
  done,
  error,

  /// 安装包已下载好（不用重下）：给“安装 / 重新下载”两个选择。
  readyToInstall,
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  _Phase _phase = _Phase.prompt;
  double _progress = 0;
  String? _error;

  /// 取消下载后回提示相时显示的一行提示（如“已取消下载”）。
  String? _notice;
  DownloadedApk? _downloaded;

  /// 下载中的取消令牌（“取消下载”按钮调它；下载完/失败后置空）。
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    if (widget.alreadyDownloaded != null) {
      _downloaded = widget.alreadyDownloaded;
      _phase = _Phase.readyToInstall;
    }
  }

  /// 桌面自更新（Windows zip / macOS DMG）：文案口径一致，
  /// 都是下载完自动替换并重启。
  bool get _selfUpdate => widget.info.isWindowsZip || widget.info.isMacosDmg;

  String get _notes {
    final notes = widget.info.releaseNotes.trim();
    if (notes.isEmpty) return tr('本次更新没有附说明。');
    if (notes.length <= 500) return notes;
    return '${notes.substring(0, 500)}……';
  }

  Future<void> _startDownload() async {
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = null;
      _notice = null;
    });
    try {
      final apk = await widget.updater.download(
        widget.info,
        cancelToken: token,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      _cancelToken = null;
      if (!mounted) return;
      if (!apk.sha256Verified) {
        // 源没给校验值：如实提示，由用户决定是否继续，不悄悄跳过校验。
        setState(() {
          _downloaded = apk;
          _phase = _Phase.noChecksumConfirm;
        });
        return;
      }
      await _install(apk);
    } on UpdateException catch (e) {
      _cancelToken = null;
      if (!mounted) return;
      if (e.kind == UpdateFailureKind.cancelled) {
        // 取消不是失败：回提示相，给一行提示，安装包已删干净。
        setState(() {
          _notice = e.message;
          _phase = _Phase.prompt;
        });
        return;
      }
      setState(() {
        _error = e.message;
        _phase = _Phase.error;
      });
    } catch (e) {
      _cancelToken = null;
      if (mounted) {
        setState(() {
          _error = trf('下载失败：{0}', [e]);
          _phase = _Phase.error;
        });
      }
    }
  }

  /// 下载中点“取消下载”：取消令牌，下载抛 cancelled 后回提示相。
  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  /// Windows 分支（0.1.22）：在系统浏览器里打开下载页，不下载。
  /// 打开成功进 done 相；打不开进 error 相，错误里带上下载地址
  /// 原文，让用户手动打开。打开中按钮不可点（_openingLink）。
  bool _openingLink = false;

  Future<void> _openDownloadPage() async {
    setState(() {
      _openingLink = true;
      _error = null;
    });
    try {
      await widget.linkOpener.open(widget.info.downloadUrl);
      if (!mounted) return;
      setState(() {
        _openingLink = false;
        _phase = _Phase.done;
      });
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _openingLink = false;
          _error = e.message;
          _phase = _Phase.error;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _openingLink = false;
          _error = trf('打不开浏览器，请手动打开：{0}', [widget.info.downloadUrl]);
          _phase = _Phase.error;
        });
      }
    }
  }

  Future<void> _install(DownloadedApk apk) async {
    setState(() => _phase = _Phase.installing);
    try {
      await widget.updater.install(apk);
      if (mounted) setState(() => _phase = _Phase.done);
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _phase = _Phase.error;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = trf('调起安装失败：{0}', [e]);
          _phase = _Phase.error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    return AlertDialog(
      title: Text(trf('发现新版本 v{0}', [info.version])),
      content: switch (_phase) {
        _Phase.prompt => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info.openExternally
                      ? (Platform.isMacOS
                          ? trf('来自{0}，点“去下载”在浏览器里打开 macOS 安装包下载页。', [info.sourceName])
                          : trf('来自{0}，点“去下载”在浏览器里打开 Windows 安装包下载页。', [info.sourceName]))
                      : _selfUpdate
                          ? trf('来自{0}，点“立即更新”下载新版，下载完自动替换并重启应用。', [info.sourceName])
                          : trf('来自{0}，点“立即更新”下载安装。', [info.sourceName]),
                ),
                SizedBox(height: 8),
                Text(_notes),
                if (_notice != null) ...[
                  SizedBox(height: 8),
                  Text(_notice!),
                ],
              ],
            ),
          ),
        _Phase.downloading => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: _progress),
              SizedBox(height: 8),
              Text(trf('正在下载… {0}%', [(_progress * 100).toStringAsFixed(0)])),
            ],
          ),
        _Phase.noChecksumConfirm => Text(
            _selfUpdate
                ? tr('这个版本没有提供校验值（SHA-256），无法核对安装包有没有被改过。确定要继续更新吗？（将替换应用文件并重启）')
                : tr('这个版本没有提供校验值（SHA-256），无法核对安装包有没有被改过。确定要继续安装吗？'),
          ),
        _Phase.installing => Text(
            _selfUpdate
                ? tr('正在准备重启更新，应用即将退出并自动拉起新版…')
                : tr('正在调起系统安装…'),
          ),
        _Phase.readyToInstall => Text(
            _selfUpdate
                ? trf('已下载 v{0}，无需重新下载。\n点“更新并重启”直接替换并重启应用，点后立即退出、没法取消。', [info.version])
                : trf('已下载 v{0}，无需重新下载。\n点“安装”直接调起系统安装。', [info.version]),
          ),
        _Phase.done => Text(
            info.openExternally
                ? (Platform.isMacOS
                    ? tr('已在浏览器打开下载页，下载 DMG 后打开，把应用拖进「应用程序」文件夹即可。')
                    : tr('已在浏览器打开下载页，下载 Windows 安装包后解压，双击 哲学系.exe 即可运行。'))
                : _selfUpdate
                    ? tr('已拉起更新程序，应用即将退出并自动重启为新版。')
                    : tr('已调起系统安装，请在系统安装界面点“安装”完成更新。安装完成后重新打开客户端即可。'),
          ),
        _Phase.error => Text(_error ?? tr('更新失败，请稍后重试。')),
      },
      actions: switch (_phase) {
        _Phase.prompt => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('稍后')),
            ),
            if (info.openExternally)
              TextButton(
                onPressed: _openingLink ? null : _openDownloadPage,
                child: Text(tr('去下载')),
              )
            else
              TextButton(
                onPressed: _startDownload,
                child: Text(tr('立即更新')),
              ),
          ],
        _Phase.downloading => [
            TextButton(
              onPressed: _cancelDownload,
              child: Text(tr('取消下载')),
            ),
          ],
        _Phase.installing => [],
        _Phase.readyToInstall => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('取消')),
            ),
            TextButton(
              onPressed: _startDownload,
              child: Text(tr('重新下载')),
            ),
            TextButton(
              onPressed: () => _install(_downloaded!),
              child: Text(_selfUpdate ? tr('更新并重启') : tr('安装')),
            ),
          ],
        _Phase.noChecksumConfirm => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('取消')),
            ),
            TextButton(
              onPressed: () => _install(_downloaded!),
              child: Text(_selfUpdate ? tr('仍要更新') : tr('仍要安装')),
            ),
          ],
        _Phase.done => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('知道了')),
            ),
          ],
        _Phase.error => [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('关闭')),
            ),
            TextButton(
              // Windows 分支重试是再开一次下载页，不是重新下载。
              onPressed:
                  info.openExternally ? _openDownloadPage : _startDownload,
              child: Text(tr('重试')),
            ),
          ],
      },
    );
  }
}

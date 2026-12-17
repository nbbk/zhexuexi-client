// 数据备份导出（0.1.89）：设置页入口，把订阅、手动节点与
// 偏好设置导出成一个 JSON 文件，方便换机迁移/留底。
//
// 凭证口径（安全）：
// - 订阅链接与手动节点链接本身含令牌/节点凭证，备份文件
//   含它们才有迁移价值——导出前界面必须明确警告「文件含
//   订阅链接等敏感信息，不要发给别人」，文件落盘后 unix
//   上 chmod 600 只给本人读。
// - 登录令牌/登录密码、局域网代理密码不进备份（换机重新
//   登录、局域网密码重新生成），文件里明示 excluded。
// - 不做加密：明文 JSON＋警告＋600 权限是本版口径，记录
//   在案；要加密须先定口令 UX，不在本批硬塞。

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/custom_rule.dart';
import '../core/routing_mode.dart';
import 'favorite_store.dart';
import 'lan_proxy_notifier.dart';
import 'settings_notifier.dart';
import 'subscription_store.dart';

/// 备份文件格式版本（导入功能后续按它认）。
const int dataBackupFormatVersion = 1;

/// 组装备份内容（纯逻辑，可单测）：只收已读好的状态，
/// 不碰存储。敏感字段按文件头口径排除。
Map<String, dynamic> buildDataBackup({
  required DateTime exportedAt,
  required String appVersion,
  required SettingsState settings,
  required LanProxyState lanProxy,
  required RoutingMode mode,
  required List<SubscriptionEntry> subscriptions,
  required List<String> singleNodeTexts,
  required List<CustomRule> customRules,
  required String? selectedNodeName,
  required String themeId,
  List<FavoriteRecord> favorites = const [],
}) {
  return {
    'format': 'zhexuexi-backup',
    'formatVersion': dataBackupFormatVersion,
    'exportedAt': exportedAt.toIso8601String(),
    'appVersion': appVersion,
    'settings': {
      'autoUpdate': settings.autoUpdate,
      'notifications': settings.notifications,
      'autoStart': settings.autoStart,
      'keepAlive': settings.keepAlive,
      'tun': settings.tun,
      'macosTun': settings.macosTun,
      'systemProxy': settings.systemProxy,
      'hideDockWhenHidden': settings.hideDockWhenHidden,
      'statusBarSpeed': settings.statusBarSpeed,
      'updateChannel': settings.updateChannel.key,
      'egressPreference': settings.egressPreference.key,
      'locale': settings.locale.name,
      'themeId': themeId,
      'routingMode': mode.storageValue,
      'selectedNodeName': selectedNodeName,
    },
    'lanProxy': {
      'enabled': lanProxy.enabled,
      'port': lanProxy.port,
      'authEnabled': lanProxy.authEnabled,
      'username': lanProxy.username,
      // 密码不进备份（见文件头口径）。
    },
    'subscriptions': [
      for (final entry in subscriptions)
        {
          'name': entry.name,
          'url': entry.url,
          'enabled': entry.enabled,
          'isPrimary': entry.isPrimary,
        },
    ],
    'singleNodes': singleNodeTexts,
    'customRules': [
      for (final rule in customRules)
        {
          'domain': rule.domain,
          'action': rule.action.name,
          'enabled': rule.enabled,
        },
    ],
    // 收藏记录（0.1.93）：哈希键不含凭证，可安全导出。
    'favorites': [for (final r in favorites) r.toJson()],
    'excluded': ['loginToken', 'loginPassword', 'lanProxyPassword'],
  };
}

/// 备份文件名（带时间戳，不覆盖旧备份）。
String dataBackupFileName(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'zhexuexi-backup-${at.year}${two(at.month)}${two(at.day)}'
      '-${two(at.hour)}${two(at.minute)}${two(at.second)}.json';
}

/// 写备份文件到应用支持目录 `backups/` 下，返回文件路径。
/// unix 上 chmod 600（文件含订阅链接）。[supportDir]
/// 可注入测试。
Future<String> writeDataBackup(
  Map<String, dynamic> backup, {
  Directory? supportDir,
  DateTime? at,
}) async {
  final support = supportDir ?? await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'backups'));
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, dataBackupFileName(at ?? DateTime.now())));
  await file.writeAsString(
    const JsonEncoder.withIndent('  ').convert(backup),
    flush: true,
  );
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {
      // chmod 失败不让导出本身失败；警告文案已提醒保管。
    }
  }
  return file.path;
}

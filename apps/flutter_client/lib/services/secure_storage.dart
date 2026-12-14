import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 全应用统一的安全存储实例（0.1.83）。
///
/// macOS 未签名 DMG 没有 provisioning profile，默认的 data
/// protection keychain 要求 keychain-access-groups entitlement，
/// 缺了写入会失败或看似成功实际没存（登录令牌、订阅令牌都中招：
/// 登录报「稍后再试」、导入订阅没反应）。macOS 改走 legacy
/// keychain，不需要 entitlement 与签名；其它平台保持默认口径。
FlutterSecureStorage createSecureStorage({bool? isMacOS}) {
  final mac = isMacOS ?? Platform.isMacOS;
  return mac
      ? const FlutterSecureStorage(
          mOptions: MacOsOptions(usesDataProtectionKeychain: false),
        )
      : const FlutterSecureStorage();
}

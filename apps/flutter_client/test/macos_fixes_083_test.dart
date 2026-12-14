// 0.1.83 macOS 修复定向测试：扫码平台显隐口径、安全存储
// legacy keychain、缺协议头订阅链接归一、登录钥匙串错误分型。
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/platform_support.dart';
import 'package:zhexuexi_client/services/auth_service.dart';
import 'package:zhexuexi_client/services/content_intake.dart';
import 'package:zhexuexi_client/services/secure_storage.dart';

class _ThrowingStorage extends FlutterSecureStorage {
  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async {
    throw PlatformException(code: '-34018', message: 'missing entitlement');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('扫码平台支持', () {
    test('Android/iOS/macOS 支持，Windows/Linux 隐藏', () {
      expect(scanSupportedFor(TargetPlatform.android), isTrue);
      expect(scanSupportedFor(TargetPlatform.iOS), isTrue);
      expect(scanSupportedFor(TargetPlatform.macOS), isTrue);
      expect(scanSupportedFor(TargetPlatform.windows), isFalse);
      expect(scanSupportedFor(TargetPlatform.linux), isFalse);
    });
  });

  group('安全存储口径', () {
    test('macOS 走 legacy keychain，其它平台保持默认', () {
      expect(
        createSecureStorage(isMacOS: true).mOptions.toMap()
            ['usesDataProtectionKeychain'],
        'false',
      );
      expect(
        createSecureStorage(isMacOS: false).mOptions.toMap()
            ['usesDataProtectionKeychain'],
        'true',
      );
    });
  });

  group('订阅链接归一', () {
    test('缺协议头的第三方链接补 https 并按手动订阅分类', () {
      const raw = 'example.com/link/abc123?clash=1';
      expect(
        normalizeSubscriptionUrlInput(raw),
        'https://example.com/link/abc123?clash=1',
      );
      expect(classifyContent(raw), ScannedContentKind.subscriptionUrl);
    });

    test('缺协议头的主订阅链接仍进主订阅绑定', () {
      expect(
        classifyContent('example.com/x9f2/sub_0123456789abcdef'),
        ScannedContentKind.primarySubscriptionUrl,
      );
    });

    test('节点链接与普通文本不误补协议', () {
      expect(
        normalizeSubscriptionUrlInput('vless://u@example.com:443'),
        'vless://u@example.com:443',
      );
      expect(normalizeSubscriptionUrlInput('随便一句话'), '随便一句话');
    });
  });

  group('登录错误分型', () {
    test('钥匙串保存失败报 storageError，不报稍后再试', () async {
      SharedPreferences.setMockInitialValues({});
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data:
                    '{"token":"sess_0123456789abcdef","username":"u1"}',
              ),
            );
          },
        ),
      );
      final service = AuthService(dio: dio, storage: _ThrowingStorage());
      await expectLater(
        service.login(
          panelDomain: 'panel.example.com',
          username: 'u1',
          password: 'example-password',
        ),
        throwsA(
          isA<AuthException>()
              .having((e) => e.kind, 'kind', AuthErrorKind.storageError)
              .having((e) => e.message, 'message', contains('钥匙串')),
        ),
      );
    });
  });
}

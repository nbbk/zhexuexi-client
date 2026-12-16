// macOS 第一批（0.1.77）纯逻辑测试：networksetup 输出解析、
// 命令拼装、mixed 入站抠取、日志级别、更新通道 macOS 分支。
// 真机行为（DMG、系统代理生效）靠真机验，这里只钉逻辑。
import 'package:flutter_sing_box/flutter_sing_box_macos.dart';
import 'package:flutter_sing_box/src/macos/macos_system_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/app_update/github_update_source.dart';
import 'package:zhexuexi_client/services/app_update/version_json_update_source.dart';

void main() {
  group('networksetup 解析', () {
    test('服务列表：跳说明行与停用服务', () {
      const out =
          'An asterisk (*) denotes that a network service is disabled.\n'
          'Wi-Fi\n'
          '*Thunderbolt Bridge\n'
          'USB 10/100/1000 LAN\n';
      expect(MacosSystemProxyService.parseNetworkServices(out), [
        'Wi-Fi',
        'USB 10/100/1000 LAN',
      ]);
    });

    test('代理条目：开/关/鉴权', () {
      const on =
          'Enabled: Yes\nServer: 127.0.0.1\nPort: 2080\n'
          'Authenticated Proxy Enabled: 0\n';
      final e = MacosSystemProxyService.parseProxyEntry(on);
      expect(e.enabled, isTrue);
      expect(e.server, '127.0.0.1');
      expect(e.port, 2080);
      expect(e.authenticated, isFalse);

      const off =
          'Enabled: No\nServer: proxy.example.com\nPort: 8080\n'
          'Authenticated Proxy Enabled: 1\nUsername: alice\n';
      final e2 = MacosSystemProxyService.parseProxyEntry(off);
      expect(e2.enabled, isFalse);
      expect(e2.authenticated, isTrue);
      expect(e2.username, 'alice');
    });

    test('设置命令：无鉴权与带鉴权', () {
      expect(
        MacosSystemProxyService.setProxyArgs('web', 'Wi-Fi', '127.0.0.1', 2080),
        ['-setwebproxy', 'Wi-Fi', '127.0.0.1', '2080', 'off'],
      );
      expect(
        MacosSystemProxyService.setProxyArgs(
          'socks',
          'Wi-Fi',
          '127.0.0.1',
          2080,
          username: 'zhexuexi',
          password: 'secret',
        ),
        [
          '-setsocksfirewallproxy',
          'Wi-Fi',
          '127.0.0.1',
          '2080',
          'on',
          'zhexuexi',
          'secret',
        ],
      );
    });

    test('恢复命令：有原地址先写地址再定开关，没地址只关', () {
      const entry = MacosProxyEntry(
        enabled: true,
        server: 'proxy.example.com',
        port: 8080,
      );
      expect(
        MacosSystemProxyService.restoreProxyArgs('secureweb', 'Wi-Fi', entry),
        [
          ['-setsecurewebproxy', 'Wi-Fi', 'proxy.example.com', '8080', 'off'],
          ['-setsecurewebproxystate', 'Wi-Fi', 'on'],
        ],
      );
      const empty = MacosProxyEntry(enabled: false);
      expect(MacosSystemProxyService.restoreProxyArgs('web', 'Wi-Fi', empty), [
        ['-setwebproxystate', 'Wi-Fi', 'off'],
      ]);
    });
  });

  group('核心接线纯逻辑', () {
    test('mixed 入站端口与鉴权抠取', () {
      const cfg =
          '{"inbounds":[{"type":"tun","tag":"tun-in"},'
          '{"type":"mixed","tag":"mixed-in","listen_port":18080,'
          '"users":[{"username":"u","password":"p"}]}]}';
      final m = FlutterSingBoxMacOS.parseMixedInbound(cfg);
      expect(m.port, 18080);
      expect(m.username, 'u');
      expect(m.password, 'p');
    });

    test('mixed 入站缺失/配置坏 → 回落 2080 无鉴权', () {
      expect(FlutterSingBoxMacOS.parseMixedInbound('{}').port, 2080);
      expect(FlutterSingBoxMacOS.parseMixedInbound('not json').port, 2080);
    });

    test('日志级别解析', () {
      expect(FlutterSingBoxMacOS.parseLogLevel('+0800 2026-12-13 INFO x'), 4);
      expect(FlutterSingBoxMacOS.parseLogLevel('+0800 x WARN y'), 3);
      expect(FlutterSingBoxMacOS.parseLogLevel('+0800 x ERROR y'), 2);
      expect(FlutterSingBoxMacOS.parseLogLevel('plain line'), 4);
    });
  });

  group('更新通道 macOS 分支', () {
    test('GitHub：只给 Release 页、openExternally', () {
      final info = GitHubUpdateSource.parseReleaseJsonMacos({
        'tag_name': 'v0.1.78',
        'html_url':
            'https://github.com/nbbk/zhexuexi-client/releases/tag/v0.1.78',
        'body': 'notes',
        'assets': [],
      });
      expect(info, isNotNull);
      expect(info!.version, '0.1.78');
      expect(info.openExternally, isTrue);
      expect(info.downloadUrl, contains('/releases/tag/v0.1.78'));
    });

    test('version.json：不取 APK 地址、给下载页', () {
      final info = VersionJsonUpdateSource.parseVersionJson(
        {
          'version': '0.1.78',
          'download_url': 'https://example.com/app.apk',
          'release_notes': 'n',
        },
        windows: false,
        macos: true,
        macosReleasePageUrl: 'https://example.com/releases/latest',
        sourceName: '自托管',
      );
      expect(info, isNotNull);
      expect(info!.openExternally, isTrue);
      expect(info.downloadUrl, 'https://example.com/releases/latest');
    });
  });
}

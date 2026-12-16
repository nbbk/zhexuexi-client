// 0.1.85 macOS 系统代理管理员授权的定向测试：授权脚本拼接与转义、
// 取消/授权失败分型、直调成功不弹授权、直调无权限整批一次授权。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假执行器：networksetup 写命令按 [directWriteOk] 成败；
/// osascript 按 [osascriptResult] 返回，成功时把状态切到已应用。
class FakeRunner {
  FakeRunner({this.directWriteOk = false, this.osascriptResult});

  final bool directWriteOk;

  /// null 表示授权成功；否则原样返回这个结果。
  final ProcessResult? osascriptResult;

  int osascriptCalls = 0;
  String? lastOsascript;

  // 当前系统代理状态（读命令据此回答）。
  bool applied = false;

  Future<ProcessResult> run(String exe, List<String> args) async {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (exe == '/usr/bin/id') return ProcessResult(0, 0, '501\n', '');
    if (exe == '/usr/bin/osascript') {
      osascriptCalls++;
      lastOsascript = args.last;
      final scripted = osascriptResult;
      if (scripted != null) return scripted;
      applied = !applied;
      return ok('');
    }
    final cmd = args.first;
    // 0.1.86：未知命令非零退出（模拟真机），错命令名不再被放过。
    const known = {
      '-listallnetworkservices',
      '-getwebproxy',
      '-getsecurewebproxy',
      '-getsocksfirewallproxy',
      '-getautoproxyurl',
      '-setwebproxy',
      '-setsecurewebproxy',
      '-setsocksfirewallproxy',
      '-setwebproxystate',
      '-setsecurewebproxystate',
      '-setsocksfirewallproxystate',
      '-setautoproxyurl',
      '-setautoproxystate',
      '-getproxybypassdomains',
      '-setproxybypassdomains',
      '-getdnsservers',
      '-setdnsservers',
    };
    if (!known.contains(cmd)) {
      return ProcessResult(0, 1, '', 'unknown command $cmd');
    }
    if (cmd == '-listallnetworkservices') {
      return ok(
        'An asterisk (*) denotes that a network service is disabled.\nWi-Fi\n',
      );
    }
    if (cmd == '-getautoproxyurl') {
      return ok('URL: (null)\nEnabled: No\n');
    }
    if (cmd == '-getproxybypassdomains') {
      return ok("There aren't any bypass domains set on Wi-Fi.\n");
    }
    if (cmd == '-getdnsservers') {
      return ok("There aren't any DNS Servers set on Wi-Fi.\n");
    }
    if (cmd.startsWith('-get')) {
      return ok(
        applied
            ? 'Enabled: Yes\nServer: 127.0.0.1\nPort: 2080\n'
                  'Authenticated Proxy Enabled: 0\n'
            : 'Enabled: No\nServer: \nPort: 0\n'
                  'Authenticated Proxy Enabled: 0\n',
      );
    }
    // 写命令
    if (!directWriteOk) {
      return ProcessResult(0, 14, '', 'AuthorizationCreate() failed');
    }
    if (cmd == '-setwebproxy' && args[2] == '127.0.0.1') applied = true;
    return ok('');
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    CsSettingsStorage.mockInit();
    dir = await Directory.systemTemp.createTemp('macos085');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  group('授权脚本拼接与转义', () {
    test('shellQuote：空格/单引号/注入字符按字面量', () {
      expect(MacosSystemProxyService.shellQuote('Wi-Fi 5G'), "'Wi-Fi 5G'");
      expect(MacosSystemProxyService.shellQuote("a'b"), r"'a'\''b'");
      expect(
        MacosSystemProxyService.shellQuote(r'$(rm -rf ~);`id`'),
        r"'$(rm -rf ~);`id`'",
      );
    });

    test('buildShellScript：逐条引用、失败汇总退出码', () {
      final script = MacosSystemProxyService.buildShellScript([
        ['-setwebproxy', 'Wi-Fi 5G', '127.0.0.1', '2080', 'off'],
        ['-setwebproxystate', 'Wi-Fi 5G', 'on'],
      ]);
      expect(script, contains('fail=0'));
      expect(
        script,
        contains(
          "/usr/sbin/networksetup '-setwebproxy' 'Wi-Fi 5G' "
          "'127.0.0.1' '2080' 'off' || fail=1",
        ),
      );
      expect(script.trimRight(), endsWith('exit \$fail'));
    });

    test('buildOsascript：base64 可解回原脚本，带授权与提示', () {
      final commands = [
        [
          '-setwebproxy',
          "O'Brien Wi-Fi",
          '127.0.0.1',
          '2080',
          'on',
          'u',
          'p"\\\n',
        ],
      ];
      final script = MacosSystemProxyService.buildOsascript(
        commands,
        '设置系统代理需要管理员授权',
      );
      expect(script, contains('with administrator privileges'));
      expect(script, contains('with prompt "设置系统代理需要管理员授权"'));
      final encoded = RegExp(r"'([A-Za-z0-9+/=]+)'")
          .firstMatch(script)!
          .group(1)!;
      final decoded = utf8.decode(base64Decode(encoded));
      expect(decoded, MacosSystemProxyService.buildShellScript(commands));
      expect(decoded, contains(r"'O'\''Brien Wi-Fi'"));
    });
  });

  group('osascript 结果分型', () {
    test('成功/取消/授权失败/其他失败', () {
      expect(
        MacosSystemProxyService.classifyOsascriptResult(0, ''),
        MacosProxyResult.ok,
      );
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'execution error: User canceled. (-128)',
        ),
        MacosProxyResult.cancelled,
      );
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'execution error: (-60007)',
        ),
        MacosProxyResult.authFailed,
      );
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'execution error: (1)',
        ),
        MacosProxyResult.failed,
      );
    });
  });

  group('授权流程', () {
    test('直调成功不弹授权', () async {
      final fake = FakeRunner(directWriteOk: true);
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 0);
      expect(CsSettingsStorage().systemProxyActive, isTrue);
    });

    test('直调无权限：整批一次授权完成 enable，disable 同样一次', () async {
      final fake = FakeRunner();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 1);
      expect(fake.lastOsascript, contains('设置系统代理需要管理员授权'));
      expect(CsSettingsStorage().systemProxyActive, isTrue);

      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 2);
      expect(fake.lastOsascript, contains('恢复系统代理需要管理员授权'));
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });

    test('连续两次开关：每次都走授权，不缓存授权状态短路', () async {
      final fake = FakeRunner();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      // 第一轮开/关
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 2);
      // 第二轮开/关：授权不缓存，照样每次弹窗授权
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 4);
    });

    test('取消授权：返回 cancelled，不置标志、备份清掉', () async {
      final fake = FakeRunner(
        osascriptResult: ProcessResult(
          0,
          1,
          '',
          'execution error: User canceled. (-128)',
        ),
      );
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.cancelled);
      expect(fake.osascriptCalls, 1);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
      final leftovers = await dir.list().toList();
      expect(leftovers.where((e) => e.path.contains('backup')), isEmpty);
    });

    test('授权失败：返回 authFailed，不置标志', () async {
      final fake = FakeRunner(
        osascriptResult: ProcessResult(0, 1, '', 'execution error: (-60007)'),
      );
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.authFailed);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });
  });

  group('特权助手', () {
    test('命令白名单：固定命令集放行，任意命令与坏参数拒绝', () {
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setwebproxy',
          'Wi-Fi',
          '127.0.0.1',
          '2080',
          'off',
        ]),
        isTrue,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setautoproxyurl',
          'Wi-Fi',
          'https://example.com/a.pac',
        ]),
        isTrue,
      );
      // 白名单外命令（-setdnsservers 已于 0.1.89 入白名单，
      // 这里用仍在白名单外的命令验拒绝）
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setnetworkserviceenabled',
          'Wi-Fi',
          'off',
        ]),
        isFalse,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed(['-setwebproxy']),
        isFalse,
      );
      // 坏 host / 坏端口 / 坏状态
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setwebproxy',
          'Wi-Fi',
          'evil.com;rm',
          '2080',
          'off',
        ]),
        isFalse,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setwebproxy',
          'Wi-Fi',
          '127.0.0.1',
          '99999',
          'off',
        ]),
        isFalse,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setwebproxystate',
          'Wi-Fi',
          'maybe',
        ]),
        isFalse,
      );
    });

    test('安装脚本：装助手＋plist＋绑定 uid＋执行本批', () {
      final script = MacosSystemProxyService.buildInstallScript([
        ['-setwebproxy', 'Wi-Fi', '127.0.0.1', '2080', 'off'],
      ], 501);
      expect(script, contains('PrivilegedHelperTools'));
      expect(script, contains('LaunchDaemons'));
      expect(script, contains('chown 501'));
      expect(script, contains('chmod 700'));
      expect(script, contains('launchctl bootstrap system'));
      expect(script, contains("'-setwebproxy' 'Wi-Fi' '127.0.0.1'"));
      final helper = MacosSystemProxyService.buildHelperScript(501);
      expect(helper, contains('OWNER_UID=501'));
      expect(
        helper,
        contains('-setwebproxy|-setsecurewebproxy|-setsocksfirewallproxy'),
      );
      expect(
        MacosSystemProxyService.buildHelperPlist(),
        contains('WatchPaths'),
      );
    });

    test('助手在位：直调无权限经助手执行，不弹授权', () async {
      final helperDir = await Directory.systemTemp.createTemp('helper085');
      addTearDown(() => helperDir.delete(recursive: true));
      await Directory('${helperDir.path}/requests').create();
      await Directory('${helperDir.path}/responses').create();
      await File('${helperDir.path}/version')
          .writeAsString(MacosSystemProxyService.helperVersion);
      final fake = FakeRunner();
      // 假助手：盯请求目录，收到请求就回 ok 并切状态。
      final timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
        final reqs = Directory('${helperDir.path}/requests')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.req'));
        for (final req in reqs) {
          final id = req.uri.pathSegments.last.replaceAll('.req', '');
          req.deleteSync();
          fake.applied = !fake.applied;
          File('${helperDir.path}/responses/$id.res').writeAsStringSync('ok');
        }
      });
      addTearDown(timer.cancel);
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: helperDir.path,
        helperTimeout: const Duration(seconds: 3),
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 0);
    });

    test('助手不可用：回退 osascript 授权（装助手＋执行）', () async {
      final fake = FakeRunner();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
        helperTimeout: const Duration(milliseconds: 300),
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 1);
      // 授权脚本是安装版（解码后含 launchctl），不是一次性执行版
      final encoded = RegExp(r"'([A-Za-z0-9+/=]+)'")
          .firstMatch(fake.lastOsascript!)!
          .group(1)!;
      expect(
        utf8.decode(base64Decode(encoded)),
        contains('launchctl bootstrap'),
      );
    });
  });
}

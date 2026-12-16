// 0.1.86 macOS 系统代理命令名修复的定向测试：SOCKS 命令中缀是
// socksfirewall（此前拼出不存在的 -getsocksproxy 等，备份阶段
// 直接失败、走不到授权路径）。假执行器对未知 networksetup 命令
// 返回非零（模拟真机），错命令名再也混不过去。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';

/// 真机存在的 networksetup 命令全集（本应用用到的）。
const knownCommands = {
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

/// 严格假执行器：未知命令非零；直调写命令无权限失败，
/// osascript 授权成功并切状态（或按 [osascriptResult] 返回）。
class StrictFakeRunner {
  StrictFakeRunner({this.osascriptResult});

  final ProcessResult? osascriptResult;
  int osascriptCalls = 0;
  bool applied = false;
  final List<String> seenCommands = [];

  Future<ProcessResult> run(String exe, List<String> args) async {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (exe == '/usr/bin/id') return ProcessResult(0, 0, '501\n', '');
    if (exe == '/usr/bin/osascript') {
      osascriptCalls++;
      final scripted = osascriptResult;
      if (scripted != null) return scripted;
      applied = !applied;
      return ok('');
    }
    final cmd = args.first;
    seenCommands.add(cmd);
    if (!knownCommands.contains(cmd)) {
      return ProcessResult(0, 1, '', '** Error: $cmd is not a valid command');
    }
    if (cmd == '-listallnetworkservices') {
      return ok(
        'An asterisk (*) denotes that a network service is disabled.\nWi-Fi\n',
      );
    }
    if (cmd == '-getautoproxyurl') return ok('URL: (null)\nEnabled: No\n');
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
    // 写命令直调无权限（标准账号真机行为）。
    return ProcessResult(0, 14, '', 'AuthorizationCreate() failed');
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    CsSettingsStorage.mockInit();
    dir = await Directory.systemTemp.createTemp('macos086');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  group('命令全名钉死', () {
    test('kind→中缀映射与三类 get/set/state 全名', () {
      expect(MacosSystemProxyService.commandInfix('web'), 'web');
      expect(MacosSystemProxyService.commandInfix('secureweb'), 'secureweb');
      expect(MacosSystemProxyService.commandInfix('socks'), 'socksfirewall');
      const expected = {
        'web': ('-getwebproxy', '-setwebproxy', '-setwebproxystate'),
        'secureweb': (
          '-getsecurewebproxy',
          '-setsecurewebproxy',
          '-setsecurewebproxystate',
        ),
        'socks': (
          '-getsocksfirewallproxy',
          '-setsocksfirewallproxy',
          '-setsocksfirewallproxystate',
        ),
      };
      for (final kind in expected.keys) {
        final (get, set, state) = expected[kind]!;
        expect('-get${MacosSystemProxyService.commandInfix(kind)}proxy', get);
        expect(
          MacosSystemProxyService.setProxyArgs(
            kind,
            'Wi-Fi',
            '127.0.0.1',
            2080,
          ).first,
          set,
        );
        const entry = MacosProxyEntry(
          enabled: true,
          server: 'proxy.example.com',
          port: 8080,
        );
        final restore = MacosSystemProxyService.restoreProxyArgs(
          kind,
          'Wi-Fi',
          entry,
        );
        expect(restore[0].first, set);
        expect(restore[1].first, state);
      }
    });

    test('助手白名单认新名、拒旧错名；助手脚本同口径；版本升 2', () {
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setsocksfirewallproxy',
          'Wi-Fi',
          '127.0.0.1',
          '2080',
          'off',
        ]),
        isTrue,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setsocksfirewallproxystate',
          'Wi-Fi',
          'on',
        ]),
        isTrue,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setsocksproxy',
          'Wi-Fi',
          '127.0.0.1',
          '2080',
          'off',
        ]),
        isFalse,
      );
      expect(
        MacosSystemProxyService.isHelperCommandAllowed([
          '-setsocksproxystate',
          'Wi-Fi',
          'on',
        ]),
        isFalse,
      );
      final helper = MacosSystemProxyService.buildHelperScript(501);
      expect(
        helper,
        contains('-setwebproxy|-setsecurewebproxy|-setsocksfirewallproxy'),
      );
      expect(
        helper,
        contains(
          '-setwebproxystate|-setsecurewebproxystate|'
          '-setsocksfirewallproxystate|-setautoproxystate',
        ),
      );
      expect(helper, isNot(contains('-setsocksproxy')));
      expect(MacosSystemProxyService.helperVersion, '3');
    });
  });

  group('严格假执行器下走通授权路径', () {
    test('enable 备份读三类成功、直调无权限后一次授权；disable 同样', () async {
      final fake = StrictFakeRunner();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 1);
      // 备份阶段真读了 SOCKS（新命令名），且全程无未知命令。
      expect(fake.seenCommands, contains('-getsocksfirewallproxy'));
      expect(fake.seenCommands.every(knownCommands.contains), isTrue);
      // 备份 JSON 键保持 'socks'（兼容已落盘备份）。
      final backupFile = await dir
          .list()
          .where((e) => e.path.contains('backup'))
          .cast<File>()
          .first;
      final backup =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      final perKind = backup['Wi-Fi'] as Map<String, dynamic>;
      expect(perKind.keys, containsAll(['web', 'secureweb', 'socks']));

      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 2);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });

    test('旧错名读命令会被严格假执行器拒（防再犯前提）', () async {
      final fake = StrictFakeRunner();
      final r = await fake.run('/usr/sbin/networksetup', [
        '-getsocksproxy',
        'Wi-Fi',
      ]);
      expect(r.exitCode, isNot(0));
    });
  });

  group('分型补全', () {
    test('-1743 归 denied，安装标记归 helperFailed，命令标记归 failed', () {
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'execution error: Not authorized to send Apple events to System Events. (-1743)',
        ),
        MacosProxyResult.denied,
      );
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'IH_HELPER_INSTALL_FAIL\nIH_PROXY_CMD_FAIL\nexecution error: (1)',
        ),
        MacosProxyResult.helperFailed,
      );
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'IH_PROXY_CMD_FAIL\nexecution error: (1)',
        ),
        MacosProxyResult.failed,
      );
      // 取消优先于其他标记。
      expect(
        MacosSystemProxyService.classifyOsascriptResult(
          1,
          'execution error: User canceled. (-128)',
        ),
        MacosProxyResult.cancelled,
      );
    });

    test('安装脚本区分安装/命令失败标记，命令失败才非零退出', () {
      final script = MacosSystemProxyService.buildInstallScript([
        ['-setsocksfirewallproxy', 'Wi-Fi', '127.0.0.1', '2080', 'off'],
      ], 501);
      expect(script, contains('installFail=0'));
      expect(script, contains('cmdFail=0'));
      expect(script, contains('echo IH_HELPER_INSTALL_FAIL >&2'));
      expect(script, contains('echo IH_PROXY_CMD_FAIL >&2'));
      expect(script, contains("'-setsocksfirewallproxy'"));
      expect(script.trimRight(), endsWith('exit \$cmdFail'));
      final shell = MacosSystemProxyService.buildShellScript([
        ['-setwebproxy', 'Wi-Fi', '127.0.0.1', '2080', 'off'],
      ]);
      expect(shell, contains('echo IH_PROXY_CMD_FAIL >&2'));
    });

    test('denied：返回分型、不置标志、备份清掉、不回滚再弹', () async {
      final fake = StrictFakeRunner(
        osascriptResult: ProcessResult(
          0,
          1,
          '',
          'execution error: Not authorized to send Apple events. (-1743)',
        ),
      );
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.denied);
      expect(fake.osascriptCalls, 1);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });
  });

  group('日志不吞没且脱敏', () {
    test('失败命令记 exit 与 stderr，密码不进日志', () async {
      final logs = <String>[];
      final fake = StrictFakeRunner(
        osascriptResult: ProcessResult(
          0,
          1,
          '',
          'execution error: boom secretpw (-60007)',
        ),
      );
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        onLog: logs.add,
      );
      final result = await svc.enable(
        port: 2080,
        username: 'zhexuexi',
        password: 'secretpw',
      );
      expect(result, MacosProxyResult.authFailed);
      expect(logs, isNotEmpty);
      expect(logs.join('\n'), contains('exit='));
      expect(logs.join('\n'), contains('AuthorizationCreate'));
      expect(logs.join('\n'), isNot(contains('secretpw')));
    });

    test('summarizeOutput 压行、截断、抹密码', () {
      expect(
        MacosSystemProxyService.summarizeOutput(
          'a\n b\tc secretpw',
          secrets: ['secretpw'],
        ),
        'a b c ***',
      );
      final long = MacosSystemProxyService.summarizeOutput('x' * 400);
      expect(long.length, 301);
      expect(long, endsWith('…'));
    });
  });
}

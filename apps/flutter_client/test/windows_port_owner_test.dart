// 0.1.31：端口归属诊断（bind 失败时查谁占了端口）的测试。
//
// 解析器是纯函数（canned 输出断言）；findOwner / killPid 用注入
// 的假 runner（不跑真 netstat / taskkill）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/windows_port_owner.dart';

const _netstatOutput = '''
Active Connections

  Proto  Local Address          Foreign Address        State           PID
  TCP    127.0.0.1:2080         0.0.0.0:0              LISTENING       9999
  TCP    0.0.0.0:9090           0.0.0.0:0              LISTENING       8888
  TCP    127.0.0.1:9090         127.0.0.1:50000        ESTABLISHED     7777
  TCP    [::]:2080              [::]:0                 LISTENING       6666
''';

void main() {
  group('parseNetstatPid', () {
    test('127.0.0.1 的监听端口能找到 PID', () {
      expect(WindowsPortOwner.parseNetstatPid(_netstatOutput, 2080), 9999);
    });

    test('0.0.0.0 的监听也算（局域网代理开着时 mixed 听 0.0.0.0）', () {
      const output = '''
  TCP    0.0.0.0:2080           0.0.0.0:0              LISTENING       5555
''';
      expect(WindowsPortOwner.parseNetstatPid(output, 2080), 5555);
    });

    test('ESTABLISHED 的不算、没监听的端口返回 null', () {
      // 9090 上只有一条 ESTABLISHED（7777）与一条 0.0.0.0 LISTENING
      //（8888）：ESTABLISHED 那条不算，但 LISTENING 那条算。
      expect(WindowsPortOwner.parseNetstatPid(_netstatOutput, 9090), 8888);
      expect(WindowsPortOwner.parseNetstatPid(_netstatOutput, 1234), isNull);
    });

    test('空输出返回 null', () {
      expect(WindowsPortOwner.parseNetstatPid('', 2080), isNull);
    });
  });

  group('parseTasklistImage', () {
    test('CSV 首列就是镜像名', () {
      expect(
        WindowsPortOwner.parseTasklistImage(
          '"sing-box.exe","9999","Console","1","12,345 K"\r\n',
        ),
        'sing-box.exe',
      );
    });

    test('INFO 行（没有匹配任务）返回 null', () {
      expect(
        WindowsPortOwner.parseTasklistImage(
          'INFO: No tasks are running which match the specified criteria.\r\n',
        ),
        isNull,
      );
    });
  });

  group('findOwner / killPid（假 runner）', () {
    PortCommandRunner cannedRunner(
      Map<String, (int, String)> outputs,
    ) {
      return (String executable, List<String> args) async {
        final key = ([executable, ...args]).join(' ');
        final hit = outputs[key];
        if (hit == null) return ProcessResult(0, 1, '', '');
        return ProcessResult(0, hit.$1, hit.$2, '');
      };
    }

    test('占着 2080 的 sing-box 能查到 PID 与镜像名', () async {
      final owner = WindowsPortOwner(
        isWindows: true,
        runner: cannedRunner({
          'netstat -ano -p TCP': (0, _netstatOutput),
          'tasklist /FI PID eq 9999 /FO CSV /NH': (
            0,
            '"sing-box.exe","9999","Console","1","12,345 K"\r\n',
          ),
        }),
      );
      final found = await owner.findOwner(2080);
      expect(found, isNotNull);
      expect(found!.pid, 9999);
      expect(found.imageName, 'sing-box.exe');
      expect(found.isSingBox, isTrue);
    });

    test('没人占时返回 null', () async {
      final owner = WindowsPortOwner(
        isWindows: true,
        runner: cannedRunner({
          'netstat -ano -p TCP': (0, 'Active Connections\r\n'),
        }),
      );
      expect(await owner.findOwner(2080), isNull);
    });

    test('非 Windows 直接返回 null（不跑命令）', () async {
      var ran = false;
      final owner = WindowsPortOwner(
        isWindows: false,
        runner: (e, a) async {
          ran = true;
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(await owner.findOwner(2080), isNull);
      expect(ran, isFalse);
    });

    test('killPid：exit 0 成功、非 0 失败', () async {
      final ok = WindowsPortOwner(
        isWindows: true,
        runner: (_, _) async => ProcessResult(0, 0, '', ''),
      );
      expect(await ok.killPid(9999), isTrue);
      final denied = WindowsPortOwner(
        isWindows: true,
        runner: (_, _) async => ProcessResult(0, 1, '', '拒绝访问'),
      );
      expect(await denied.killPid(9999), isFalse);
    });
  });
}

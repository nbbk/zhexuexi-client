// 0.1.88 Windows 系统代理模式（TUN 改可选）定向测试：
// 注册表备份恢复（含 PAC/不存在项/原类型）、已有备份不污染、
// 无备份不抹用户代理、残留自愈判定、enable 失败不置位、
// 托盘勾选真实状态、设置默认值与持久化、强制 TUN 口径。
// 注册表经假 applier 注入，插件存储走 MemoryStorage。
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

/// 假注册表：内存 map＋可注入失败。
class _FakeRegistry implements SystemProxyApplier {
  final Map<String, WinRegistryValue> values = {};
  int notifyCalls = 0;

  /// 命中这些名字时 write 抛错（模拟注册表写失败）。
  final Set<String> failWrites = {};

  /// read 全抛错（模拟读失败）。
  bool failReads = false;

  @override
  Future<WinRegistryValue?> read(String name) async {
    if (failReads) throw StateError('read failed');
    return values[name];
  }

  @override
  Future<void> write(String name, WinRegistryValue value) async {
    if (failWrites.contains(name)) throw StateError('write failed');
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    values.remove(name);
  }

  @override
  Future<void> notify() async => notifyCalls++;
}

WinRegistryValue _sz(String v) =>
    WinRegistryValue(WinRegistryValue.typeString, v);
WinRegistryValue _dword(int v) =>
    WinRegistryValue(WinRegistryValue.typeDword, v);

void main() {
  late _FakeRegistry registry;
  late SystemProxyService service;

  setUp(() {
    CsSettingsStorage.mockInit();
    CsSettingsStorage().clear();
    registry = _FakeRegistry();
    service = SystemProxyService(applier: registry);
  });

  group('enable/disable 备份恢复', () {
    test('原有代理+PAC：enable 写 ours 并删 PAC，disable 逐项恢复', () async {
      registry.values['ProxyEnable'] = _dword(1);
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      registry.values['ProxyOverride'] = _sz('*.example.com');
      registry.values['AutoConfigURL'] = _sz('http://example.com/pac');

      expect(await service.enable(2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(1));
      expect(registry.values['ProxyServer'], _sz('127.0.0.1:2080'));
      expect(
        registry.values['ProxyOverride']!.value,
        SystemProxyService.localBypass,
      );
      expect(registry.values.containsKey('AutoConfigURL'), isFalse);
      expect(CsSettingsStorage().systemProxyActive, isTrue);
      expect(CsSettingsStorage().systemProxyBackup, isNotNull);
      expect(await service.isApplied(2080), isTrue);
      expect(await service.isApplied(8890), isFalse);

      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(1));
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
      expect(registry.values['ProxyOverride'], _sz('*.example.com'));
      expect(
        registry.values['AutoConfigURL'],
        _sz('http://example.com/pac'),
      );
      expect(CsSettingsStorage().systemProxyActive, isFalse);
      expect(CsSettingsStorage().systemProxyBackup, isNull);
    });

    test('原设置不存在：disable 后四项全删，不留 ours 残值', () async {
      expect(await service.enable(2080), isTrue);
      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values, isEmpty);
      expect(CsSettingsStorage().systemProxyBackup, isNull);
    });

    test('REG_EXPAND_SZ 原类型恢复不降级成 REG_SZ', () async {
      registry.values['AutoConfigURL'] = const WinRegistryValue(
        WinRegistryValue.typeExpandString,
        '%USERPROFILE%\\pac.js',
      );
      expect(await service.enable(2080), isTrue);
      expect(await service.disable(port: 2080), isTrue);
      expect(
        registry.values['AutoConfigURL']!.type,
        WinRegistryValue.typeExpandString,
      );
    });

    test('已有备份不重复备份：二次 enable 不污染原设置', () async {
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      expect(await service.enable(2080), isTrue);
      // 核心重载再次 started → 再次 enable（换端口）。
      expect(await service.enable(2090), isTrue);
      expect(registry.values['ProxyServer'], _sz('127.0.0.1:2090'));
      expect(await service.disable(port: 2090), isTrue);
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
    });
  });

  group('无备份 disable 不抹用户代理', () {
    test('ProxyServer 指向别人：不动任何值', () async {
      registry.values['ProxyEnable'] = _dword(1);
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(1));
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
    });

    test('ProxyServer 指向 ours 残留：只清 ProxyEnable', () async {
      registry.values['ProxyEnable'] = _dword(1);
      registry.values['ProxyServer'] = _sz('127.0.0.1:2080');
      registry.values['ProxyOverride'] = _sz('<local>');
      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(0));
      expect(registry.values['ProxyServer'], _sz('127.0.0.1:2080'));
    });
  });

  group('失败不假置位', () {
    test('enable 写失败：返回 false、不置标志、备份保留可恢复', () async {
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      registry.failWrites.add('ProxyServer');
      expect(await service.enable(2080), isFalse);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
      expect(CsSettingsStorage().systemProxyBackup, isNotNull);
      registry.failWrites.clear();
      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
    });

    test('disable 恢复写失败：保留备份与标志待重试', () async {
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      expect(await service.enable(2080), isTrue);
      registry.failWrites.add('ProxyServer');
      expect(await service.disable(port: 2080), isFalse);
      expect(CsSettingsStorage().systemProxyActive, isTrue);
      expect(CsSettingsStorage().systemProxyBackup, isNotNull);
      registry.failWrites.clear();
      expect(await service.disable(port: 2080), isTrue);
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
    });

    test('isApplied 读失败按未生效', () async {
      registry.failReads = true;
      expect(await service.isApplied(2080), isFalse);
    });
  });

  group('healResidual 残留判定', () {
    test('标志丢了但注册表指向 ours：恢复原设置', () async {
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      expect(await service.enable(2080), isTrue);
      CsSettingsStorage().systemProxyActive = false; // 模拟标志丢失
      expect(await service.healResidual(2080), isTrue);
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
      expect(CsSettingsStorage().systemProxyBackup, isNull);
    });

    test('无标志无备份且注册表是用户自己的：不动', () async {
      registry.values['ProxyEnable'] = _dword(1);
      registry.values['ProxyServer'] = _sz('10.0.0.2:8080');
      expect(await service.healResidual(2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(1));
      expect(registry.values['ProxyServer'], _sz('10.0.0.2:8080'));
      expect(registry.notifyCalls, 0);
    });

    test('无备份残留指向 ours：清 ProxyEnable', () async {
      registry.values['ProxyEnable'] = _dword(1);
      registry.values['ProxyServer'] = _sz('127.0.0.1:2080');
      expect(await service.healResidual(2080), isTrue);
      expect(registry.values['ProxyEnable'], _dword(0));
    });
  });

  group('托盘勾选真实状态', () {
    test('Windows：勾选看 applied，不等同大开关', () {
      const runningNotApplied = TrayMenuState(
        proxyRunning: true,
        systemProxyApplied: false,
      );
      expect(runningNotApplied.systemProxyChecked, isFalse);
      const stoppedResidual = TrayMenuState(
        proxyRunning: false,
        systemProxyApplied: true,
      );
      expect(stoppedResidual.systemProxyChecked, isTrue);
    });

    test('macOS：applied 为 null 时回落大开关口径', () {
      const running = TrayMenuState(proxyRunning: true);
      expect(running.systemProxyChecked, isTrue);
      const stopped = TrayMenuState();
      expect(stopped.systemProxyChecked, isFalse);
    });
  });

  group('设置默认值与持久化', () {
    test('SettingsState.systemProxy 默认开', () {
      expect(const SettingsState().systemProxy, isTrue);
      expect(const SettingsState().tun, isTrue);
    });

    test('CsSettingsStorage.systemProxyEnabled 默认开、可写', () {
      expect(CsSettingsStorage().systemProxyEnabled, isTrue);
      CsSettingsStorage().systemProxyEnabled = false;
      expect(CsSettingsStorage().systemProxyEnabled, isFalse);
    });

    test('setSystemProxy 持久化到 shared_preferences', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // 触发 build 异步读回，等它完成再改，避免覆盖竞态。
      container.read(settingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await container.read(settingsProvider.notifier).setSystemProxy(false);
      expect(container.read(settingsProvider).systemProxy, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_system_proxy'), isFalse);
    });
  });

  group('强制 TUN 与双关口径', () {
    test('只有安卓强制 TUN', () {
      expect(forceTunOnStart(isAndroid: true, tun: false), isTrue);
      expect(forceTunOnStart(isAndroid: true, tun: true), isFalse);
      expect(forceTunOnStart(isAndroid: false, tun: false), isFalse);
    });

    test('双关判定只在 Windows', () {
      expect(
        noTrafficTakeover(isWindows: true, tun: false, systemProxy: false),
        isTrue,
      );
      expect(
        noTrafficTakeover(isWindows: true, tun: true, systemProxy: false),
        isFalse,
      );
      expect(
        noTrafficTakeover(isWindows: true, tun: false, systemProxy: true),
        isFalse,
      );
      expect(
        noTrafficTakeover(isWindows: false, tun: false, systemProxy: false),
        isFalse,
      );
    });

    test('RoutingMode 引用 sanity（托盘状态默认规则模式）', () {
      expect(const TrayMenuState().mode, RoutingMode.rule);
      expect(Platform.isWindows, isFalse); // 测试机非 Windows
    });
  });
}

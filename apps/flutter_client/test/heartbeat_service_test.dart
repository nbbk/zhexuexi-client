// 0.1.81：登录会话保活上报测试（触发条件 / device_id 持久化 /
// 失败静默 / 请求体字段）。不碰真面板：Dio 拦截器捕获请求。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/services/heartbeat_service.dart';

class _Capture {
  final requests = <RequestOptions>[];
  bool fail = false;
  int status = 200;

  Dio get dio {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (fail) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                error: 'Connection refused',
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: status,
              data: {'ok': true, 'recorded': true},
            ),
          );
        },
      ),
    );
    return dio;
  }
}

HeartbeatService _service(
  _Capture capture, {
  String? token = 'sess_test',
  String? domain = 'panel.example.com',
  int? port = 9876,
  Duration interval = const Duration(milliseconds: 30),
}) {
  return HeartbeatService(
    dio: capture.dio,
    readToken: () async => token,
    readDomain: () async => domain,
    readPort: () async => port,
    platform: 'android_phone',
    appVersionValue: '0.1.81',
    period: interval,
  );
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('请求体字段与鉴权头正确', () async {
    final capture = _Capture();
    final service = _service(capture);
    await service.sendOnce();
    expect(capture.requests, hasLength(1));
    final req = capture.requests.single;
    expect(req.uri.toString(),
        'https://panel.example.com:9876/api/v1/client/heartbeat');
    expect(req.headers['Authorization'], 'Bearer sess_test');
    final body = req.data as Map<String, dynamic>;
    expect(body['platform'], 'android_phone');
    expect(body['app_version'], '0.1.81');
    expect(body['device_id'], matches(RegExp(r'^[A-Za-z0-9_-]{8,64}$')));
    service.dispose();
  });

  test('未登录不报', () async {
    final capture = _Capture();
    final service = _service(capture, token: null);
    await service.sendOnce();
    expect(capture.requests, isEmpty);
    service.dispose();
  });

  test('域名未知不报', () async {
    final capture = _Capture();
    final service = _service(capture, domain: '');
    await service.sendOnce();
    expect(capture.requests, isEmpty);
    service.dispose();
  });

  test('device_id 生成后持久化复用', () async {
    final capture = _Capture();
    final first = await _service(capture).deviceId();
    final second = await _service(capture).deviceId();
    expect(second, first);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(HeartbeatService.deviceIdKey), first);
  });

  test('存量 device_id 不合法时重新生成', () async {
    SharedPreferences.setMockInitialValues({
      HeartbeatService.deviceIdKey: 'bad id!',
    });
    final capture = _Capture();
    final id = await _service(capture).deviceId();
    expect(id, isNot('bad id!'));
    expect(id, matches(RegExp(r'^[A-Za-z0-9_-]{8,64}$')));
  });

  test('失败静默不抛（连接失败与 401）', () async {
    final capture = _Capture()..fail = true;
    final service = _service(capture);
    await expectLater(service.sendOnce(), completes);
    capture.fail = false;
    capture.status = 401;
    await expectLater(service.sendOnce(), completes);
    service.dispose();
  });

  test('代理开启立即报一次并周期上报，关停即停', () async {
    final capture = _Capture();
    final service = _service(capture);
    service.setProxyRunning(true);
    await _settle();
    expect(capture.requests.length, greaterThanOrEqualTo(1));
    // 周期 30ms，等两个周期应有更多请求。
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final whileRunning = capture.requests.length;
    expect(whileRunning, greaterThanOrEqualTo(3));
    service.setProxyRunning(false);
    await _settle();
    final afterStop = capture.requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(capture.requests.length, afterStop);
    service.dispose();
  });

  test('平台归类：手机/平板按最小宽度 600dp 分界', () {
    String name(String os, double dp) =>
        HeartbeatService.platformNameFor(os: os, shortestSideDp: dp);
    expect(name('android', 390), 'android_phone');
    expect(name('android', 599), 'android_phone');
    expect(name('android', 600), 'android_tablet');
    expect(name('android', 800), 'android_tablet');
    expect(name('ios', 390), 'ios_phone');
    expect(name('ios', 820), 'ios_tablet');
    expect(name('windows', 390), 'windows');
    expect(name('macos', 1440), 'macos');
    expect(name('linux', 800), 'linux');
    expect(name('fuchsia', 800), 'other');
  });

  test('重复 setProxyRunning 同状态不重复建周期', () async {
    final capture = _Capture();
    final service = _service(capture);
    service.setProxyRunning(true);
    service.setProxyRunning(true);
    await _settle();
    expect(capture.requests, hasLength(1));
    service.dispose();
  });
}

// 切片 3：Clash API /traffic 流式读取的回归测试。
//
// 用本机真 HttpServer 伪造 sing-box 的 Clash API。
// 注意两个已实测的坑（不要按直觉改回）：
// - dart:io 的 HttpServer 会把 body 块缓冲到响应关闭才发出，
//   “写帧不关”的假流式服务器永远到不了客户端；所以假服务器
//   写完帧就关响应（流保持打开的性质已由阶段 0 对真 sing-box 验证）；
// - `Stream.timeout` 对 async* 源流不触发超时，超时逻辑在
//   ClashApiClient.trafficSample 里用手动 Timer 实现。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';

void main() {
  late HttpServer server;

  tearDown(() async {
    await server.close(force: true);
  });

  /// 起一个 /traffic 服务器：推两帧有效数据，中间夹一行坏数据，
  /// 然后关闭响应（见文件头注释：不关客户端收不到）。
  Future<String> startTrafficServer() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        if (request.uri.path != '/traffic') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final response = request.response;
        response.headers.contentType = ContentType.json;
        response.write('{"up":100,"down":200}\n');
        response.write('this is not json\n');
        response.write('{"up":300,"down":400}\n');
        await response.close();
      } catch (_) {
        // 测试结束时 tearDown 强制关服务器，写响应可能抛错，忽略。
      }
    });
    return 'http://127.0.0.1:${server.port}';
  }

  test('流式读取：逐帧出数，坏行跳过不中断', () async {
    final baseUrl = await startTrafficServer();
    final client = ClashApiClient(baseUrl: baseUrl);
    final samples = await client.trafficStream().toList().timeout(
      const Duration(seconds: 5),
    );
    expect(samples.length, 2);
    expect(samples[0].up, 100);
    expect(samples[0].down, 200);
    expect(samples[1].up, 300);
    expect(samples[1].down, 400);
  });

  test('trafficSample 只取一帧就关连接', () async {
    final baseUrl = await startTrafficServer();
    final client = ClashApiClient(baseUrl: baseUrl);
    final sample = await client.trafficSample();
    expect(sample.up, 100);
    expect(sample.down, 200);
  });

  test('/traffic 非 200 时流以错误结束', () async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
    await expectLater(
      client.trafficStream().toList(),
      throwsA(isA<HttpException>()),
    );
  });

  test('核心没启动（端口连不上）时流以错误结束', () async {
    // 先占一个端口再关掉，拿到一个当前没人监听的端口。
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final client = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
    await expectLater(
      client.trafficStream().toList(),
      throwsA(isA<SocketException>()),
    );
  });

  test('trafficSample 超时无帧时抛 TimeoutException', () async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        // 发响应头（写一个空行，客户端跳过）后一直不推帧。
        request.response.write('\n');
        await request.response.flush();
        // 500ms 后正常关响应：让 trafficStream 的生成器在测试还在跑时
        // 干净走完，避免 tearDown 强关服务器时错误在测试结束后才冒出来
        // （测试框架会把它算成“测试完成后失败”）。
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await request.response.close();
      } catch (_) {
        // tearDown 强制关服务器时写响应可能抛错，忽略。
      }
    });
    final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
    await expectLater(
      client.trafficSample(timeout: const Duration(milliseconds: 200)),
      throwsA(isA<TimeoutException>()),
    );
    // 等服务器自己关响应、流走完再结束测试。
    await Future<void>.delayed(const Duration(seconds: 1));
  });

  group('proxyDelay / selectProxy / selectedProxy（切片 4）', () {
    /// 延迟/切换的假服务器：delay 按名字给数，PUT 记录 body。
    Future<(String, List<String>)> startProxyServer() async {
      final puts = <String>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final segments = request.uri.pathSegments;
          if (request.method == 'GET' &&
              segments.length == 3 &&
              segments[0] == 'proxies' &&
              segments[2] == 'delay') {
            // 注意：pathSegments 已经是 percent 解码后的，中文名直接就是原文，
            // 再调 Uri.decodeComponent 会对 raw 非 ASCII 抛错（见复现）。
            final name = segments[1];
            final response = request.response;
            response.headers.contentType = ContentType.json;
            if (name == 'good-node') {
              response.write('{"delay":123}');
            } else if (name == '香港-中转') {
              // 中文名：客户端必须 URL 编码，编错了核心会 404。
              response.write('{"delay":88}');
            } else if (name == 'zero-node') {
              // delay 为 0 是 sing-box 的错误信号，不是 0 毫秒。
              response.write('{"delay":0}');
            } else if (name == 'missing-node') {
              response.statusCode = HttpStatus.notFound;
              response.write('{"message":"Resource not found"}');
            } else {
              response.statusCode = HttpStatus.serviceUnavailable;
              response.write(
                '{"message":"An error occurred in the delay test"}',
              );
            }
            await response.close();
            return;
          }
          if (request.method == 'PUT' &&
              segments.length == 2 &&
              segments[0] == 'proxies') {
            final body = await utf8.decoder.bind(request).join();
            puts.add(body);
            request.response.statusCode = HttpStatus.noContent;
            await request.response.close();
            return;
          }
          if (request.method == 'GET' &&
              segments.length == 2 &&
              segments[0] == 'proxies') {
            request.response.headers.contentType = ContentType.json;
            request.response.write('{"now":"good-node"}');
            await request.response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {
          // tearDown 强制关服务器，写响应可能抛错，忽略。
        }
      });
      return ('http://127.0.0.1:${server.port}', puts);
    }

    test('proxyDelay：200 返回延迟，404/503/0 都是 null 不抛错', () async {
      final (baseUrl, _) = await startProxyServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      expect(await client.proxyDelay('good-node'), 123);
      expect(await client.proxyDelay('missing-node'), isNull);
      expect(await client.proxyDelay('bad-node'), isNull);
      expect(await client.proxyDelay('zero-node'), isNull);
    });

    test('proxyDelay：中文名要 URL 编码，核心连不上返回 null', () async {
      final (baseUrl, _) = await startProxyServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      // 名字里有中文：编码错了核心会 404，测不到。
      expect(await client.proxyDelay('香港-中转'), 88);

      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      expect(await down.proxyDelay('good-node'), isNull);
    });

    test('selectProxy：PUT body 是 {"name": ...}，204 返回 true', () async {
      final (baseUrl, puts) = await startProxyServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      expect(await client.selectProxy('Proxy', 'good-node'), isTrue);
      expect(puts, ['{"name":"good-node"}']);
    });

    test('selectProxy：核心连不上返回 false 不抛错', () async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      expect(await client.selectProxy('Proxy', 'good-node'), isFalse);
    });

    test('selectedProxy：读 now 字段；非 200 返回 null', () async {
      final (baseUrl, _) = await startProxyServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      expect(await client.selectedProxy('Proxy'), 'good-node');

      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      expect(await down.selectedProxy('Proxy'), isNull);
    });
  });

  group('proxyDelayPool（0.1.47：备用池）', () {
    /// 假服务器：delay 结果按 url 参数走——first 死（503）、
    /// second 通（55ms）、third 通（99ms）、timeout 挂起（504）、
    /// missing 不存在（404）。记每次试了哪个 url（顺序）。
    Future<(String, List<String>)> startPoolServer() async {
      final tried = <String>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final segments = request.uri.pathSegments;
          if (request.method == 'GET' &&
              segments.length == 3 &&
              segments[0] == 'proxies' &&
              segments[2] == 'delay') {
            final url = request.uri.queryParameters['url'] ?? '';
            tried.add(url);
            final response = request.response;
            response.headers.contentType = ContentType.json;
            if (url.contains('second.example')) {
              response.write('{"delay":55}');
            } else if (url.contains('third.example')) {
              response.write('{"delay":99}');
            } else if (url.contains('timeout.example')) {
              response.statusCode = HttpStatus.gatewayTimeout;
              response.write('{"message":"Timeout"}');
            } else if (url.contains('missing.example')) {
              response.statusCode = HttpStatus.notFound;
              response.write('{"message":"Resource not found"}');
            } else {
              response.statusCode = HttpStatus.serviceUnavailable;
              response.write(
                '{"message":"An error occurred in the delay test"}',
              );
            }
            await response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {}
      });
      return ('http://127.0.0.1:${server.port}', tried);
    }

    const first = 'https://first.example/generate_204';
    const second = 'https://second.example/generate_204';
    const third = 'https://third.example/generate_204';
    const timeoutUrl = 'https://timeout.example/generate_204';
    const missing = 'https://missing.example/generate_204';

    test('首地址通了就一次过，不多试', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [second, third],
      );
      // 池子返回的是 ProxyDelayResult（不是裸延迟毫秒数）。
      expect(result.delay, 55);
      expect(result.ok, isTrue);
      expect(allFailed, isFalse);
      expect(attempts, 1);
      expect(tried, [second]);
    });

    test('首地址 503 就试下一个，通了就停', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [first, second, third],
      );
      expect(result.delay, 55);
      expect(result.ok, isTrue);
      expect(allFailed, isFalse);
      expect(attempts, 2);
      expect(tried, [first, second]);
    });

    test('全部 503 才 allFailed（判无 v6 的唯一条件）', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'bad-node',
        [first, first, first],
      );
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.failed);
      expect(allFailed, isTrue);
      expect(attempts, 3);
      expect(tried.length, 3);
    });

    test('混着超时不判 allFailed（说不清，不写缓存）', () async {
      final (baseUrl, _) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [first, timeoutUrl, first],
      );
      expect(result.ok, isFalse);
      expect(allFailed, isFalse);
      expect(attempts, 3);
    });

    test('404 立即短路：出站不存在，再试别的地址也没用', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [missing, second],
      );
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.notFound);
      expect(allFailed, isFalse);
      expect(attempts, 1);
      expect(tried, [missing]);
    });

    test('核心连不上立即短路，不判 allFailed', () async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [first, second],
      );
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.apiUnreachable);
      expect(allFailed, isFalse);
      expect(attempts, 1);
    });

    test('maxAttempts 限最多试 N 个（0.1.103 批量传 2）：第 3 个通也不试', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      // 前两个 503、第三个通：批量上限 2 时判定失败，不试第三个。
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [first, first, second],
        maxAttempts: 2,
      );
      expect(result.ok, isFalse);
      expect(attempts, 2);
      expect(tried, [first, first]);
      // 试过的两次全 503，allFailed 按试过的算。
      expect(allFailed, isTrue);
    });

    test('不传 maxAttempts 走完整池子（单点／v6 语义不变）', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [first, first, second],
      );
      expect(result.delay, 55);
      expect(allFailed, isFalse);
      expect(attempts, 3);
      expect(tried, [first, first, second]);
    });

    test('maxAttempts 超出池长按池长、小于 1 按 1', () async {
      final (baseUrl, tried) = await startPoolServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final over = await client.proxyDelayPool('good-node', [
        first,
        second,
      ], maxAttempts: 99);
      expect(over.result.delay, 55);
      expect(over.attempts, 2);
      final under = await client.proxyDelayPool('good-node', [
        first,
        second,
      ], maxAttempts: 0);
      expect(under.attempts, 1);
      expect(tried, [first, second, first]);
    });
  });

  group('proxyDelayPool 按次超时（0.1.52）', () {
    /// 假服务器：按 url 子串配行为（延迟毫秒，状态码，body），并按
    /// 请求的 timeout 参数模拟真 sing-box 的服务端超时——响应晚于
    /// timeout 就回 408，不等到 body 写出来。记每次试了哪个 url、
    /// 每个请求带的 timeout（毫秒）。
    Future<(String, List<String>, List<String>)> startTimedPoolServer(
      Map<String, (int delayMs, int status, String body)> behavior,
    ) async {
      final tried = <String>[];
      final timeouts = <String>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final segments = request.uri.pathSegments;
          if (request.method == 'GET' &&
              segments.length == 3 &&
              segments[0] == 'proxies' &&
              segments[2] == 'delay') {
            final url = request.uri.queryParameters['url'] ?? '';
            final requestedTimeoutMs =
                int.tryParse(request.uri.queryParameters['timeout'] ?? '') ?? 0;
            tried.add(url);
            timeouts.add(request.uri.queryParameters['timeout'] ?? '');
            MapEntry<String, (int, int, String)>? hit;
            for (final entry in behavior.entries) {
              if (url.contains(entry.key)) {
                hit = entry;
                break;
              }
            }
            final (delayMs, status, body) =
                hit?.value ??
                (0, HttpStatus.serviceUnavailable, '{"message":"err"}');
            final waitMs = delayMs > requestedTimeoutMs
                ? requestedTimeoutMs
                : delayMs;
            await Future<void>.delayed(Duration(milliseconds: waitMs));
            final response = request.response;
            response.headers.contentType = ContentType.json;
            if (delayMs > requestedTimeoutMs) {
              response.statusCode = HttpStatus.requestTimeout;
              response.write('{"message":"Timeout"}');
            } else {
              response.statusCode = status;
              response.write(body);
            }
            await response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {}
      });
      return ('http://127.0.0.1:${server.port}', tried, timeouts);
    }

    const slowOk = 'https://slow-ok.example/generate_204';
    const slowDead = 'https://slow-dead.example/generate_204';
    const fastOk = 'https://fast-ok.example/generate_204';

    test('第 1 次用 5 秒、第 2 次起用 3 秒（看 timeout 参数）', () async {
      final (baseUrl, tried, timeouts) = await startTimedPoolServer({
        'slow-dead.example': (
          0,
          HttpStatus.serviceUnavailable,
          '{"message":"err"}',
        ),
        'fast-ok.example': (0, HttpStatus.ok, '{"delay":55}'),
      });
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [slowDead, fastOk],
      );
      expect(result.delay, 55);
      expect(result.ok, isTrue);
      expect(allFailed, isFalse);
      expect(attempts, 2);
      expect(tried, [slowDead, fastOk]);
      expect(timeouts, ['5000', '3000']);
    });

    test('第 1 次 4 秒才回也等（冷拨号多给 2 秒）', () async {
      final (baseUrl, _, _) = await startTimedPoolServer({
        'slow-ok.example': (4000, HttpStatus.ok, '{"delay":77}'),
      });
      final client = ClashApiClient(baseUrl: baseUrl);
      final stopwatch = Stopwatch()..start();
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [slowOk],
      );
      stopwatch.stop();
      // 旧的 3 秒会在 3 秒时 408；5 秒等到了 4 秒的响应。
      expect(result.delay, 77);
      expect(result.ok, isTrue);
      expect(attempts, 1);
      expect(stopwatch.elapsed >= const Duration(seconds: 4), isTrue);
    });

    test('第 2 次起仍是 3 秒（4 秒才回就 408）', () async {
      final (baseUrl, _, _) = await startTimedPoolServer({
        'slow-dead.example': (
          4000,
          HttpStatus.serviceUnavailable,
          '{"message":"err"}',
        ),
        'slow-ok.example': (4000, HttpStatus.ok, '{"delay":77}'),
      });
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        [slowDead, slowOk],
      );
      // 第 1 次 5 秒：4 秒拿到 503，试下一个；第 2 次 3 秒：4 秒
      // 的响应没等到就 408，池子走完判超时。
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.timeout);
      expect(attempts, 2);
    });
  });

  group('getProxiesHistory（0.1.53 方案 A：整表读组扫测 history）', () {
    /// 假服务器：`GET /proxies` 按给定的 body／状态码回；其他路回 404。
    Future<String> startProxiesServer({
      required String body,
      int status = HttpStatus.ok,
    }) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          if (request.method == 'GET' && request.uri.path == '/proxies') {
            final response = request.response;
            response.headers.contentType = ContentType.json;
            response.statusCode = status;
            response.write(body);
            await response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {}
      });
      return 'http://127.0.0.1:${server.port}';
    }

    test('解析整表：只要有延迟＋有效时间戳的最新一条', () async {
      const body = '''
{
  "proxies": {
    "Proxy": {"type": "Selector", "history": []},
    "good-a": {"history": [{"time": "2026-12-06T12:00:00Z", "delay": 123}]},
    "good-b": {"history": [{"time": "2026-12-06T12:05:00+08:00", "delay": 45}]},
    "zero-delay": {"history": [{"time": "2026-12-06T12:00:00Z", "delay": 0}]},
    "bad-time": {"history": [{"time": "not-a-time", "delay": 99}]},
    "empty-history": {"history": []},
    "no-history": {}
  }
}
''';
      final baseUrl = await startProxiesServer(body: body);
      final history = await ClashApiClient(baseUrl: baseUrl)
          .getProxiesHistory();
      expect(history, isNotNull);
      // 只有两条有效：delay 为 0（sing-box 错误信号）、时间戳坏的、
      // history 为空／没有 history 的都丢掉。
      expect(history!.length, 2);
      expect(history['good-a']!.delayMs, 123);
      expect(
        history['good-a']!.measuredAt.isAtSameMomentAs(
          DateTime.utc(2026, 12, 6, 12),
        ),
        isTrue,
      );
      expect(history['good-b']!.delayMs, 45);
      expect(
        history['good-b']!.measuredAt.isAtSameMomentAs(
          DateTime.parse('2026-12-06T12:05:00+08:00'),
        ),
        isTrue,
      );
      expect(history.containsKey('zero-delay'), isFalse);
      expect(history.containsKey('bad-time'), isFalse);
      expect(history.containsKey('empty-history'), isFalse);
      expect(history.containsKey('no-history'), isFalse);
      expect(history.containsKey('Proxy'), isFalse);
    });

    test('非 200／结构不对／不是 JSON 时返回 null（调用方当没有组扫测处理）', () async {
      final badStatus = await startProxiesServer(
        body: '{"proxies": {}}',
        status: HttpStatus.internalServerError,
      );
      expect(
        await ClashApiClient(baseUrl: badStatus).getProxiesHistory(),
        isNull,
      );

      final badShape = await startProxiesServer(body: '{"proxies": []}');
      expect(
        await ClashApiClient(baseUrl: badShape).getProxiesHistory(),
        isNull,
      );

      final notJson = await startProxiesServer(body: 'not json');
      expect(
        await ClashApiClient(baseUrl: notJson).getProxiesHistory(),
        isNull,
      );
    });

    test('接口挂起 3 秒就放弃（0.1.103 三段超时 10→3 秒）', () async {
      // 三段共用同一个 3 秒常量。
      expect(ClashApiClient.proxiesHistoryTimeout, const Duration(seconds: 3));
      // 服务器接了请求但迟迟不回响应头：等响应那段 3 秒超时，
      // 返回 null（调用方全部现拨），不在开批前干等 10 秒。
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await Future<void>.delayed(const Duration(seconds: 10));
        try {
          request.response.write('{"proxies": {}}');
          await request.response.close();
        } catch (_) {}
      });
      final stopwatch = Stopwatch()..start();
      final history = await ClashApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
      ).getProxiesHistory();
      stopwatch.stop();
      expect(history, isNull);
      expect(
        stopwatch.elapsed >= const Duration(seconds: 3),
        isTrue,
        reason: '等满 3 秒才放弃，不是立刻报错',
      );
      expect(
        stopwatch.elapsed < const Duration(seconds: 6),
        isTrue,
        reason: '3 秒量级放弃，不是旧的 10 秒',
      );
    });
  });

  group('selectProxyDetailed / proxyDelayDetailed（问题 7）', () {
    /// 假服务器：PUT 到 MissingGroup 回 404（组本身不存在）、
    /// PUT body 名字是 not-in-group 回 400（sing-box 对组里没有的
    /// 名字就是这么回的，见真核复现）；delay 按名字给状态码。
    Future<String> startDetailedServer() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final segments = request.uri.pathSegments;
          if (request.method == 'GET' &&
              segments.length == 3 &&
              segments[0] == 'proxies' &&
              segments[2] == 'delay') {
            final name = segments[1];
            final response = request.response;
            response.headers.contentType = ContentType.json;
            if (name == 'good-node') {
              response.write('{"delay":123}');
            } else if (name == 'missing-node') {
              response.statusCode = HttpStatus.notFound;
              response.write('{"message":"Resource not found"}');
            } else if (name == 'slow-node') {
              response.statusCode = HttpStatus.gatewayTimeout;
              response.write('{"message":"Timeout"}');
            } else {
              response.statusCode = HttpStatus.serviceUnavailable;
              response.write(
                '{"message":"An error occurred in the delay test"}',
              );
            }
            await response.close();
            return;
          }
          if (request.method == 'PUT' &&
              segments.length == 2 &&
              segments[0] == 'proxies') {
            final body = await utf8.decoder.bind(request).join();
            final parsed = jsonDecode(body) as Map<String, dynamic>;
            if (segments[1] == 'MissingGroup') {
              request.response.statusCode = HttpStatus.notFound;
            } else if (parsed['name'] == 'not-in-group') {
              request.response.statusCode = HttpStatus.badRequest;
              request.response.write(
                '{"message":"Selector update error: not found"}',
              );
            } else {
              request.response.statusCode = HttpStatus.noContent;
            }
            await request.response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {}
      });
      return 'http://127.0.0.1:${server.port}';
    }

    test('selectProxyDetailed：204 是 ok；400/404 是 notInGroup', () async {
      final baseUrl = await startDetailedServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final ok = await client.selectProxyDetailed('Proxy', 'good-node');
      expect(ok.ok, isTrue);
      expect(ok.failure, isNull);
      expect(ok.statusCode, HttpStatus.noContent);

      final notInGroup = await client.selectProxyDetailed(
        'Proxy',
        'not-in-group',
      );
      expect(notInGroup.ok, isFalse);
      expect(notInGroup.failure, ProxySelectFailure.notInGroup);
      expect(notInGroup.statusCode, HttpStatus.badRequest);

      final missingGroup = await client.selectProxyDetailed(
        'MissingGroup',
        'good-node',
      );
      expect(missingGroup.ok, isFalse);
      expect(missingGroup.failure, ProxySelectFailure.notInGroup);
      expect(missingGroup.statusCode, HttpStatus.notFound);
    });

    test('selectProxyDetailed：核心连不上是 apiUnreachable', () async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      final result = await down.selectProxyDetailed('Proxy', 'good-node');
      expect(result.ok, isFalse);
      expect(result.failure, ProxySelectFailure.apiUnreachable);
      expect(result.statusCode, isNull);
    });

    test('proxyDelayDetailed：200/404/504/503 各有原因', () async {
      final baseUrl = await startDetailedServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final ok = await client.proxyDelayDetailed('good-node');
      expect(ok.delay, 123);
      expect(ok.failure, isNull);
      expect(ok.ok, isTrue);

      final missing = await client.proxyDelayDetailed('missing-node');
      expect(missing.delay, isNull);
      expect(missing.failure, ProxyDelayFailure.notFound);

      final slow = await client.proxyDelayDetailed('slow-node');
      expect(slow.delay, isNull);
      expect(slow.failure, ProxyDelayFailure.timeout);

      final bad = await client.proxyDelayDetailed('bad-node');
      expect(bad.delay, isNull);
      expect(bad.failure, ProxyDelayFailure.failed);
    });

    test('proxyDelayDetailed：核心连不上是 apiUnreachable', () async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      final result = await down.proxyDelayDetailed('good-node');
      expect(result.delay, isNull);
      expect(result.failure, ProxyDelayFailure.apiUnreachable);
    });
  });

  group('proxyDelayDetailed 失败分类（0.1.51）', () {
    /// 假服务器：接了请求但永远不回——Dart 侧超时（预算＋5 秒）
    /// 先断，记 apiTimeout，不是 apiUnreachable。
    Future<String> startSilentServer() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        // 故意不回：让客户端的 .timeout 先断。
      });
      return 'http://127.0.0.1:${server.port}';
    }

    /// 假服务器：200 但 body 不是 JSON——jsonDecode 抛错，
    /// 记 apiError，不是 apiUnreachable（接口回了，只是回了怪东西）。
    Future<String> startGarbageServer() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          request.response.headers.contentType = ContentType.json;
          request.response.write('not-json');
          await request.response.close();
        } catch (_) {}
      });
      return 'http://127.0.0.1:${server.port}';
    }

    test('Dart 侧超时是 apiTimeout（不是 apiUnreachable）', () async {
      final baseUrl = await startSilentServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      // 预算 100ms → Dart 侧 5.1 秒断；不要把预算设大，不然测试等太久。
      final result = await client.proxyDelayDetailed(
        'good-node',
        timeout: const Duration(milliseconds: 100),
      );
      expect(result.delay, isNull);
      expect(result.failure, ProxyDelayFailure.apiTimeout);
    });

    test('响应体不是 JSON 是 apiError（不是 apiUnreachable）', () async {
      final baseUrl = await startGarbageServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final result = await client.proxyDelayDetailed('good-node');
      expect(result.delay, isNull);
      expect(result.failure, ProxyDelayFailure.apiError);
    });

    test('池子：apiError 立即短路，不重试别的地址', () async {
      final baseUrl = await startGarbageServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        ['https://first.example/', 'https://second.example/'],
      );
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.apiError);
      expect(allFailed, isFalse);
      expect(attempts, 1);
    });

    test('池子：apiTimeout 立即短路，不重试别的地址', () async {
      final baseUrl = await startSilentServer();
      final client = ClashApiClient(baseUrl: baseUrl);
      final (:result, :allFailed, :attempts) = await client.proxyDelayPool(
        'good-node',
        ['https://first.example/', 'https://second.example/'],
        timeout: const Duration(milliseconds: 100),
      );
      expect(result.ok, isFalse);
      expect(result.failure, ProxyDelayFailure.apiTimeout);
      expect(allFailed, isFalse);
      expect(attempts, 1);
    });
  });

  group('0.1.2：10 秒预算、getConnections', () {
    test('proxyDelayDetailed：timeout=10000 发给服务端，Dart 侧等 15 秒', () async {
      // 服务端 11 秒后才回 200：Dart 侧超时是预算＋5 秒（15 秒），
      // 不会先超时误报 apiUnreachable；旧写法（预算＋5 秒按 5 秒算
      // 出 10 秒）会在 10 秒时先断。
      String? seenTimeout;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          seenTimeout = request.uri.queryParameters['timeout'];
          await Future<void>.delayed(const Duration(seconds: 11));
          request.response.headers.contentType = ContentType.json;
          request.response.write('{"delay":123}');
          await request.response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final result = await client.proxyDelayDetailed(
        'good-node',
        timeout: const Duration(seconds: 10),
      );
      expect(seenTimeout, '10000');
      expect(result.delay, 123);
      expect(result.failure, isNull);
    });

    test('getConnections：chain 拼成字符串；404/连不上返回空列表', () async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final response = request.response;
          response.headers.contentType = ContentType.json;
          if (request.uri.path == '/connections') {
            response.write(
              '{"connections": ['
              '{"metadata": {"host": "example.com"}, "chains": ["Proxy", "直连节点", "direct"]}, '
              '{"metadata": {"host": "other.com"}, "chains": ["direct"]}, '
              '{"metadata": {"host": "nochain.com"}}'
              ']}',
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          await response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      expect(await client.getConnections(), [
        'Proxy → 直连节点 → direct',
        'direct',
      ]);

      // 非 200：空列表，不抛错。
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      expect(await down.getConnections(), isEmpty);
    });
  });

  group('0.1.9：getConnectionEntries / queryDns（采样时序）', () {
    test('getConnectionEntries：chain＋累计上下行；空 chain 丢掉', () async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final response = request.response;
          response.headers.contentType = ContentType.json;
          if (request.uri.path == '/connections') {
            response.write(
              '{"connections": ['
              '{"chains": ["美国01-hy2-443-A", "美国01", "Proxy"], "upload": 1000, "download": 2000}, '
              '{"chains": ["美国01-hy2-443-A", "美国01", "Proxy"], "upload": 500, "download": 700}, '
              '{"chains": ["direct"], "upload": 10, "download": 20}, '
              '{"upload": 1, "download": 1}'
              ']}',
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          await response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final entries = await client.getConnectionEntries();
      expect(entries.length, 3);
      expect(entries[0].chains.first, '美国01-hy2-443-A');
      expect(entries[0].upload, 1000);
      expect(entries[0].download, 2000);
      expect(entries[2].chains, ['direct']);
      // getConnections 仍是 chain 拼串（兼容 0.1.2）。
      expect(await client.getConnections(), [
        '美国01-hy2-443-A → 美国01 → Proxy',
        '美国01-hy2-443-A → 美国01 → Proxy',
        'direct',
      ]);
    });

    test('0.1.10：getConnectionEntries 解析 metadata.network / type', () async {
      // TUN 证据的输入：`metadata.network`（tcp/udp）与
      // `metadata.type`（tun/mixed）要进 ConnectionEntry；没有
      // metadata 的条目不丢，两字段为 null（采样器当“未知”）。
      // 0.1.11 修正：夹具必须用上游真实形状 `"tun/tun-in"`（裸 "tun"
      // 是凭空想的，0.1.10 的 bug 就是夹具没写真形状而漏网的）。
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final response = request.response;
          response.headers.contentType = ContentType.json;
          if (request.uri.path == '/connections') {
            response.write(
              '{"connections": ['
              '{"metadata": {"network": "tcp", "type": "tun/tun-in"}, "chains": ["Proxy"], "upload": 100, "download": 0}, '
              '{"metadata": {"network": "udp", "type": "tun/tun-in"}, "chains": ["direct"], "upload": 50, "download": 200}, '
              '{"metadata": {"network": "tcp", "type": "mixed/mixed-in"}, "chains": ["direct"], "upload": 1, "download": 2}, '
              '{"chains": ["direct"], "upload": 3, "download": 4}'
              ']}',
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          await response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final entries = await client.getConnectionEntries();
      expect(entries.length, 4);
      expect(entries[0].network, 'tcp');
      expect(entries[0].inboundType, 'tun');
      expect(entries[1].network, 'udp');
      expect(entries[1].inboundType, 'tun');
      expect(entries[2].inboundType, 'mixed');
      expect(entries[3].network, isNull);
      expect(entries[3].inboundType, isNull);
    });

    test('0.1.11：metadata.type 是 `<type>/<tag>` 形状，要取首段', () async {
      // 根因（021-invest/root-cause.md）：上游 connections.go
      // MarshalJSON 把 type 写成 `InboundType + "/" + Inbound`
      // （tag 非空时），TUN 入站真实值是 "tun/tun-in"，不是裸 "tun"。
      // 0.1.10 的解析原样抄 type，采样器 `== 'tun'` 全跳过，TUN 段
      // 7 次印“无连接”。修前本测试失败（inboundType 为 "tun/tun-in"）。
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final response = request.response;
          response.headers.contentType = ContentType.json;
          if (request.uri.path == '/connections') {
            response.write(
              '{"connections": ['
              '{"metadata": {"network": "tcp", "type": "tun/tun-in"}, "chains": ["测试机-hy2-443-A", "测试机", "Proxy"], "upload": 392900, "download": 5200000}, '
              '{"metadata": {"network": "udp", "type": "tun/tun-in"}, "chains": ["direct"], "upload": 50, "download": 200}, '
              '{"metadata": {"network": "tcp", "type": "mixed/mixed-in"}, "chains": ["direct"], "upload": 1, "download": 2}, '
              '{"metadata": {"network": "tcp", "type": "tun"}, "chains": ["direct"], "upload": 3, "download": 4}, '
              '{"chains": ["direct"], "upload": 5, "download": 6}'
              ']}',
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          await response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final entries = await client.getConnectionEntries();
      expect(entries.length, 5);
      expect(entries[0].network, 'tcp');
      expect(entries[0].inboundType, 'tun');
      expect(entries[1].network, 'udp');
      expect(entries[1].inboundType, 'tun');
      expect(entries[2].inboundType, 'mixed');
      expect(entries[3].inboundType, 'tun');
      expect(entries[4].network, isNull);
      expect(entries[4].inboundType, isNull);
    });

    test('queryDns：200 且 Status 0 算通过并记延迟；Rcode 非 0/500 算失败', () async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          final response = request.response;
          response.headers.contentType = ContentType.json;
          final name = request.uri.queryParameters['name'];
          if (request.uri.path != '/dns/query') {
            response.statusCode = HttpStatus.notFound;
          } else if (name == 'www.baidu.com') {
            response.write(
              '{"Status": 0, "Answer": [{"name": "www.baidu.com.", "type": 1, "TTL": 60, "data": "203.0.113.1"}]}',
            );
          } else if (name == 'www.youtube.com') {
            response.write('{"Status": 2}');
          } else {
            response.statusCode = HttpStatus.internalServerError;
            response.write('{"message": "dns timeout"}');
          }
          await response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final direct = await client.queryDns('www.baidu.com');
      expect(direct.ok, isTrue);
      expect(direct.latencyMs, isNotNull);
      expect(direct.latencyMs, greaterThanOrEqualTo(0));
      final proxy = await client.queryDns('www.youtube.com');
      expect(proxy.ok, isFalse);
      expect(proxy.error, contains('Rcode 2'));
      final other = await client.queryDns('www.example.com');
      expect(other.ok, isFalse);
      expect(other.error, contains('HTTP 500'));
      // 连不上：失败不抛错。
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      final downResult = await down.queryDns('www.baidu.com');
      expect(downResult.ok, isFalse);
    });
  });

  group('ping（0.1.50：控制接口活检）', () {
    test('GET /version 回 200 时为 true', () async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          if (request.uri.path == '/version') {
            request.response.write('{"version": "1.14.4"}');
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      expect(await client.ping(), isTrue);
    });

    test('/version 非 200 与连不上时为 false，不抛错', () async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        try {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {}
      });
      final client = ClashApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      expect(await client.ping(), isFalse);
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final down = ClashApiClient(baseUrl: 'http://127.0.0.1:$port');
      expect(await down.ping(), isFalse);
    });
  });
}

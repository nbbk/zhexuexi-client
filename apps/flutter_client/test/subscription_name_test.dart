// 0.1.58：拉订阅时用服务器文件名当默认订阅名。
// 只测解析函数（纯函数，不碰网络、不碰存储）；
// 添加流程的用例在 multi_subscription_test.dart 的 0.1.58 组里。
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';

void main() {
  group('parseSubscriptionNameFromContentDisposition', () {
    test('filename*：RFC 5987，UTF-8 百分号解码', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename=\"subscription.yaml\"; filename*=UTF-8''CP%E8%B7%A8%E5%A2%83.yaml",
        ),
        'CP跨境',
      );
    });

    test('filename* 带语言标记', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename*=UTF-8'en'%E4%B8%AD%E6%96%87.yaml",
        ),
        '中文',
      );
    });

    test('只有 filename=：去引号、去后缀', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="myairport.yaml"',
        ),
        'myairport',
      );
    });

    test('filename= 不带引号', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename=myairport.json',
        ),
        'myairport',
      );
    });

    test('两者都有：filename* 优先', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename=\"plain.yaml\"; filename*=UTF-8''%E5%A5%BD%E7%94%A8.yaml",
        ),
        '好用',
      );
    });

    test('没有文件名：返回 null', () {
      expect(parseSubscriptionNameFromContentDisposition('attachment'), isNull);
      expect(parseSubscriptionNameFromContentDisposition(''), isNull);
      expect(parseSubscriptionNameFromContentDisposition(null), isNull);
    });

    test('通用名 subscription：回落 null', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="subscription.yaml"',
        ),
        isNull,
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename*=UTF-8''subscription.yaml",
        ),
        isNull,
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="Subscription.TXT"',
        ),
        isNull,
      );
    });

    test('带引号、带空格的文件名', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="My Airport.yaml"',
        ),
        'My Airport',
      );
    });

    test('filename= 里直接写非 ASCII', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="少数派.yaml"',
        ),
        '少数派',
      );
    });

    test('后缀：.json/.txt/.yml 去掉，没有后缀原样', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="a.json"',
        ),
        'a',
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="a.txt"',
        ),
        'a',
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="a.yml"',
        ),
        'a',
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="a.YAML"',
        ),
        'a',
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="abc"',
        ),
        'abc',
      );
    });

    test('filename* 字符集不是 UTF-8：回落 filename=', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename=\"plain.yaml\"; filename*=ISO-8859-1''abc.yaml",
        ),
        'plain',
      );
    });

    test('filename* 百分号坏了：回落 filename=', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename=\"plain.yaml\"; filename*=UTF-8''%ZZ.yaml",
        ),
        'plain',
      );
    });

    test('filename* 格式不对：回落 filename=', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; filename=\"plain.yaml\"; filename*=UTF-8",
        ),
        'plain',
      );
    });

    test('参数名大小写不敏感', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; FILENAME="upper.yaml"',
        ),
        'upper',
      );
      expect(
        parseSubscriptionNameFromContentDisposition(
          "attachment; Filename*=UTF-8''%E4%B8%AD%E6%96%87.yaml",
        ),
        '中文',
      );
    });

    test('引号里的分号不切分', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename="a;b.yaml"',
        ),
        'a;b',
      );
    });

    test('只有后缀：返回 null', () {
      expect(
        parseSubscriptionNameFromContentDisposition(
          'attachment; filename=".yaml"',
        ),
        isNull,
      );
    });
  });
}

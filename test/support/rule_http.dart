import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// 仅测试进程将两个示例域名送到回环服务器，应用仍仅接受 HTTPS。
class LocalRuleHttp extends HttpOverrides {
  LocalRuleHttp(this.port);
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _Client(super.createHttpClient(context), port);
}

class _Client implements HttpClient {
  _Client(this.client, this.port);
  final HttpClient client;
  final int port;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.scheme, 'https');
    expect(url.host, isIn(['media.example.org', 'player.example.org']));
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  set autoUncompress(bool value) => client.autoUncompress = value;
  @override
  set connectionTimeout(Duration? timeout) =>
      client.connectionTimeout = timeout;
  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:starveil/dlna.dart';
import 'package:starveil/player_sheets.dart';
import 'package:starveil/syncplay.dart';
import 'package:xml/xml.dart';

const _av = 'urn:schemas-upnp-org:service:AVTransport:1';
const _wait = Duration(seconds: 4);
final _loop = InternetAddress.loopbackIPv4;

// Widget 测试绑定默认拦截 HTTP，网络测试限定在回环地址。
class _LocalHttp extends HttpOverrides {}

void _httpTest(String name, Future<void> Function() body) =>
    test(name, () => HttpOverrides.runWithHttpOverrides(body, _LocalHttp()));

String _description(String control, {String base = '', String service = _av}) =>
    '''
<root xmlns="urn:schemas-upnp-org:device-1-0">$base<device>
<friendlyName>投影 &amp; 电视</friendlyName><UDN>uuid:one</UDN>
<serviceList><service><serviceType>$service</serviceType>
<controlURL>$control</controlURL></service></serviceList></device></root>''';

Future<File> _video() async {
  final dir = await Directory('build').createTemp('dlna-');
  final file = File('${dir.path}/测试 影片.mkv');
  addTearDown(() async {
    if (await file.exists()) await file.delete();
    await dir.delete();
  });
  return file.writeAsString('0123456789');
}

Future<({HttpServer server, DlnaDevice tv})> _tv() async {
  final server = await HttpServer.bind(_loop, 0);
  addTearDown(() => server.close(force: true));
  return (
    server: server,
    tv: DlnaDevice(
      '电视',
      'uuid:test',
      Uri.parse('http://127.0.0.1:${server.port}/control'),
    ),
  );
}

String _value(XmlDocument doc, String name) =>
    doc.descendantElements.firstWhere((e) => e.name.local == name).innerText;

void main() {
  test('描述按 LOCATION、URLBase 或绝对地址解析，过滤非 AVTransport 并拒绝 DTD 和超限 XML', () {
    final location = Uri.parse('http://192.168.1.3:1400/path/desc.xml');
    final tv = DlnaDevice.parse(_description('control'), location)!;
    expect(tv.controlUrl, location.resolve('control'));
    expect(tv.friendlyName, '投影 & 电视');
    expect(tv.udn, 'uuid:one');
    final base = '<URLBase>http://192.168.1.3:7000/upnp/</URLBase>';
    expect(
      DlnaDevice.parse(
        _description('AV', base: base),
        location,
      )!.controlUrl.toString(),
      'http://192.168.1.3:7000/upnp/AV',
    );
    expect(
      DlnaDevice.parse(_description('/AV'), location)!.controlUrl,
      location.resolve('/AV'),
    );
    const absolute = 'http://192.168.1.3:5555/soap';
    expect(
      DlnaDevice.parse(
        _description(absolute, base: base),
        location,
      )!.controlUrl.toString(),
      absolute,
    );
    expect(
      DlnaDevice.parse(_description('/x', service: 'Other'), location),
      isNull,
    );
    expect(DlnaDevice.parse(_description('file:///x'), location), isNull);
    expect(
      () => DlnaDevice.parse('<!DOCTYPE root>${_description('/x')}', location),
      throwsFormatException,
    );
    expect(
      () => DlnaDevice.parse(_description('x' * 524288), location),
      throwsFormatException,
    );
  });

  test('扫描去重 LOCATION 和 UDN，忽略异常描述与跨主机控制地址', () async {
    final root = Uri.parse('http://192.168.0.8/');
    var fetched = 0;
    final discovery = DlnaDiscovery(
      discover: () async => [
        root,
        root,
        for (final path in ['a', 'b', 'c', 'd']) root.resolve(path),
      ],
      fetch: (uri) async {
        fetched++;
        return switch (uri.path) {
          '/a' => '<!DOCTYPE root>',
          '/b' => _description(
            'http://192.168.0.9/soap',
          ).replaceFirst('one', 'two'),
          '/c' => _description('x', service: 'Other'),
          _ => _description('/av'),
        };
      },
    );
    addTearDown(discovery.close);
    final devices = await discovery.scan();
    expect(fetched, 5);
    expect(devices.single.udn, 'uuid:one');
  });

  _httpTest('SOAP 动作、DIDL 双层转义、进度和 HTTP / Fault 异常', () async {
    final (:server, :tv) = await _tv();
    final requests = <String, XmlDocument>{};
    var code = 200;
    var fault = false;
    server.listen((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/control');
      final header = request.headers.value('SOAPAction')!;
      expect(header, startsWith('"$_av#'));
      final action = header.split('#').last.replaceAll('"', '');
      final doc = XmlDocument.parse(await utf8.decoder.bind(request).join());
      requests[action] = doc;
      expect(doc.descendantElements.any((e) => e.name.local == action), isTrue);
      expect(_value(doc, 'InstanceID'), '0');
      request.response.statusCode = code;
      request.response.write(
        fault
            ? '<Fault><faultstring>UPnPError</faultstring><detail><errorDescription>拒绝播放</errorDescription></detail></Fault>'
            : code == 200
            ? '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
                  '<u:${action}Response xmlns:u="$_av"><RelTime>00:01:12.250</RelTime>'
                  '<TrackDuration>02:03:04</TrackDuration></u:${action}Response></s:Body></s:Envelope>'
            : 'unavailable',
      );
      await request.response.close();
    });
    final controller = DlnaController(tv);
    addTearDown(controller.close);
    final uri = Uri.parse('https://media.example.org/a.mp4?k=1&b=2');
    const title = '第 1 集 <序> & "你好"';
    await controller.setMediaUri(uri, title: title, mimeType: 'video/webm');
    final set = requests['SetAVTransportURI']!;
    expect(_value(set, 'CurrentURI'), uri.toString());
    final metadata = XmlDocument.parse(_value(set, 'CurrentURIMetaData'));
    expect(metadata.rootElement.name.local, 'DIDL-Lite');
    expect(_value(metadata, 'title'), title);
    expect(_value(metadata, 'res'), uri.toString());
    expect(
      metadata.findAllElements('res').single.getAttribute('protocolInfo'),
      'http-get:*:video/webm:*',
    );
    await controller.play();
    await controller.pause();
    await controller.seek(const Duration(hours: 2, minutes: 3, seconds: 4));
    expect(_value(requests['Seek']!, 'Target'), '02:03:04');
    expect(_value(requests['Seek']!, 'Unit'), 'REL_TIME');
    final info = await controller.getPositionInfo();
    expect(info.position, const Duration(milliseconds: 72250));
    expect(info.duration, const Duration(hours: 2, minutes: 3, seconds: 4));
    await controller.stop();
    expect(requests.keys, [
      'SetAVTransportURI',
      'Play',
      'Pause',
      'Seek',
      'GetPositionInfo',
      'Stop',
    ]);
    fault = true;
    code = 500;
    await expectLater(
      controller.play(),
      throwsA(
        isA<DlnaException>().having((e) => e.message, '说明', contains('拒绝播放')),
      ),
    );
    fault = false;
    code = 503;
    await expectLater(
      controller.play(),
      throwsA(
        isA<DlnaException>().having(
          (e) => e.message,
          '说明',
          contains('HTTP 503'),
        ),
      ),
    );
  });

  _httpTest('真实单文件服务只允许令牌匹配的 GET、HEAD 和单区间，关闭后拒绝连接', () async {
    final file = await _video();
    final server = await LocalMediaServer.start(file, receiver: _loop);
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final uri = server.uri;
    expect(uri.path, matches(r'^/media/[a-zA-Z0-9_-]{32}/video\.mkv$'));
    Future<({int status, String body, HttpHeaders headers})> request({
      String method = 'GET',
      Uri? url,
      String? range,
    }) async {
      final req = await client.openUrl(method, url ?? uri);
      if (range != null) req.headers.set('Range', range);
      final response = await req.close();
      return (
        status: response.statusCode,
        body: await utf8.decoder.bind(response).join(),
        headers: response.headers,
      );
    }

    final full = await request();
    expect(full.status, 200);
    expect(full.body, '0123456789');
    expect(full.headers.value('content-type'), 'video/x-matroska');
    final head = await request(method: 'HEAD');
    expect(head.status, 200);
    expect(head.body, isEmpty);
    expect(head.headers.contentLength, 10);
    expect(head.headers.value('accept-ranges'), 'bytes');
    final part = await request(range: 'bytes=2-5');
    expect(part.status, 206);
    expect(part.body, '2345');
    expect(part.headers.contentLength, 4);
    expect(part.headers.value('content-range'), 'bytes 2-5/10');
    expect((await request(range: 'bytes=-2')).body, '89');
    expect((await request(range: 'bytes=6-')).body, '6789');
    expect((await request(range: 'bytes=8-20')).body, '89');
    for (final value in ['10-', '3-1', '0-1,4-6', '-0', '-', 'a-b']) {
      final invalid = await request(range: 'bytes=$value');
      expect(invalid.status, 416);
      expect(invalid.headers.value('content-range'), 'bytes */10');
    }
    for (final url in [
      '/media/bad/video.mkv',
      '/',
      '../video.mkv',
      'other.mkv',
      '?q=1',
    ]) {
      expect((await request(url: uri.resolve(url))).status, 404);
    }
    expect((await request(method: 'POST')).status, 405);
    await server.close();
    await expectLater(
      Socket.connect(_loop, uri.port, timeout: _wait),
      throwsA(isA<SocketException>()),
    );
  });

  _httpTest('播放页停止或销毁投屏会撤销文件地址，重新投屏生成新令牌', () async {
    final (:server, :tv) = await _tv();
    final file = await _video();
    final urls = <Uri>[];
    var stops = 0;
    final stopped = Completer<void>();
    server.listen((request) async {
      final doc = XmlDocument.parse(await utf8.decoder.bind(request).join());
      if (doc.findAllElements('CurrentURI').isNotEmpty) {
        urls.add(Uri.parse(_value(doc, 'CurrentURI')));
      }
      if (request.headers.value('SOAPAction')!.contains('#Stop')) stops++;
      request.response.write('<OK/>');
      await request.response.close();
      if (stops == 2 && !stopped.isCompleted) stopped.complete();
    });
    var starts = 0;
    final session = DlnaSession(
      media: file.absolute.uri,
      title: '测试',
      duration: const Duration(seconds: 40),
      readPosition: () => Duration.zero,
      onStarted: () => starts++,
    );
    await session.start(tv);
    expect(starts, 1);
    await session.control();
    expect(session.paused, isTrue);
    await session.control(target: const Duration(seconds: 5));
    expect(session.position.inSeconds, 5);
    await session.stop();
    expect(stops, 1);
    await expectLater(
      Socket.connect(_loop, urls.first.port, timeout: _wait),
      throwsA(isA<SocketException>()),
    );
    await session.start(tv);
    session.dispose();
    await stopped.future.timeout(_wait);
    expect(urls.last.path, isNot(urls.first.path));
    await expectLater(
      Socket.connect(_loop, urls.last.port, timeout: _wait),
      throwsA(isA<SocketException>()),
    );
  });

  test('SyncPlay 回环握手、成员、心跳、阈值、防回环、手动操作、聊天和断开', () async {
    final server = await ServerSocket.bind(_loop, 0);
    addTearDown(server.close);
    final incoming = server.first;
    final commands = <SyncCommand>[];
    final chats = <SyncChat>[];
    final errors = <String>[];
    final applied = StreamController<SyncCommand>.broadcast();
    addTearDown(applied.close);
    late final SyncPlayClient client;
    client = SyncPlayClient(
      onError: errors.add,
      onChat: chats.add,
      onRemote: (command) async {
        commands.add(command);
        await Future<void>.delayed(Duration.zero);
        // 模拟播放器异步回调，不能将远端指令再发回服务端。
        client.updateLocalState(
          position: command.seekTo ?? Duration.zero,
          paused: command.paused,
          doSeek: true,
        );
        applied.add(command);
      },
    );
    addTearDown(client.dispose);
    client.updateFile(
      name: r'C:\媒体\影片.mp4',
      duration: const Duration(seconds: 70),
    );
    client.updateLocalState(
      position: const Duration(seconds: 2),
      paused: false,
    );
    await client.connect(
      server: '127.0.0.1:${server.port}',
      room: '放映室',
      username: '星',
      password: '测试密码',
    );
    final peer = await incoming.timeout(_wait);
    addTearDown(peer.destroy);
    final lines = StreamIterator(_frames(peer));
    addTearDown(lines.cancel);
    Future<Map<String, dynamic>> next() async {
      expect(await lines.moveNext().timeout(_wait), isTrue);
      return lines.current;
    }

    void send(Map<String, dynamic> frame) =>
        peer.add(utf8.encode('${jsonEncode(frame)}\r\n'));
    Future<void> received(Map<String, dynamic> frame) async {
      final changed = client.changes.first;
      send(frame);
      await changed.timeout(_wait);
    }

    final hello = (await next())['Hello'];
    expect(hello['username'], '星');
    expect(hello['room']['name'], '放映室');
    expect(hello['password'], md5.convert(utf8.encode('测试密码')).toString());
    expect(hello['features']['chat'], isTrue);
    expect(hello['version'], isNotEmpty);
    send({
      'Set': {
        'ready': {'username': '星2', 'isReady': false},
      },
    });
    send({
      'Set': {
        'playlistIndex': {'index': 0},
      },
    });
    send({'List': {}});
    await received({
      'Hello': {
        'username': '星2',
        'room': {'name': '放映室'},
        'version': '1.7.4',
      },
    });
    expect(client.connected, isTrue);
    expect(client.username, '星2');
    final settings = (await next())['Set'];
    expect(settings['ready']['isReady'], isTrue);
    expect(settings['file']['name'], '影片.mp4');
    expect(settings['file']['duration'], 70);
    expect(await next(), {'List': null});
    await received({
      'List': {
        '放映室': {
          '月': {
            'isReady': false,
            'file': {'name': '月.mkv', 'duration': 12.5},
          },
          '星2': {'isReady': true},
        },
        '其他': {'陌生人': {}},
      },
    });
    expect(client.members.keys, ['月', '星2']);
    expect(client.members['月']?.duration?.inMilliseconds, 12500);
    await received({
      'Set': {
        'user': {
          '月': {
            'room': {'name': '放映室'},
            'file': {'name': '新.mkv', 'duration': 70},
          },
        },
        'ready': {'username': '月', 'isReady': true},
      },
    });
    expect(client.members['月']?.file, '新.mkv');
    expect(client.members['月']?.ready, isTrue);
    await received({
      'Set': {
        'user': {
          '月': {
            'event': {'left': true},
          },
        },
      },
    });
    expect(client.members.keys, ['星2']);
    send({
      'State': {
        'ping': {'latencyCalculation': 123.45, 'serverRtt': 0.01},
        'ignoringOnTheFly': {'server': 3},
      },
    });
    final pong = (await next())['State'];
    expect(pong['ping']['clientRtt'], isA<num>());
    expect(pong['ping']['latencyCalculation'], 123.45);
    expect(pong['ping']['clientLatencyCalculation'], isPositive);
    expect(pong['ignoringOnTheFly']['server'], 3);
    expect(pong.containsKey('playstate'), isFalse);
    Future<SyncCommand> remote(double seconds, bool paused) {
      final result = applied.stream.first;
      send({
        'State': {
          'playstate': {
            'position': seconds,
            'paused': paused,
            'doSeek': true,
            'setBy': '月',
          },
        },
      });
      return result.timeout(_wait);
    }

    final pause = await remote(6.5, true);
    expect(pause.seekTo?.inMilliseconds, 6500);
    expect(pause.paused, isTrue);
    expect(pause.setBy, '月');
    final play = await remote(8, false);
    expect(play.paused, isFalse);
    expect(play.seekTo, isNull);
    send({
      'State': {
        'playstate': {
          'position': 7,
          'paused': false,
          'doSeek': false,
          'setBy': '月',
        },
      },
    });
    await received({
      'Chat': {'username': '月', 'message': '你好'},
    });
    expect(chats.single.message, '你好');
    expect(client.messages.single.username, '月');
    expect(commands, hasLength(2));
    client.sendChat(' 收到 ');
    // 下一帧必须直接是聊天，不能夹带任何远端触发的 State。
    expect(await next(), {'Chat': '收到'});
    client.updateLocalState(
      position: const Duration(milliseconds: 9050),
      paused: true,
      doSeek: true,
    );
    final local = (await next())['State'];
    expect(local['playstate'], {
      'position': 9.05,
      'paused': true,
      'doSeek': true,
    });
    client.updateLocalState(
      position: const Duration(seconds: 10),
      paused: false,
    );
    expect((await next())['State']['playstate']['doSeek'], isFalse);
    send({
      'State': {
        'ping': {'latencyCalculation': 200},
        'playstate': {
          'position': 9.05,
          'paused': true,
          'doSeek': true,
          'setBy': '星2',
        },
        'ignoringOnTheFly': {'client': 1, 'server': 4},
      },
    });
    final ack = (await next())['State'];
    expect(ack['ignoringOnTheFly']['server'], 4);
    expect(ack.containsKey('playstate'), isFalse);
    expect(commands, hasLength(2));
    client.updateFile(name: 'next.mkv', duration: const Duration(seconds: 20));
    expect((await next())['Set']['file']['name'], 'next.mkv');
    expect(await next(), {'List': null});
    await client.disconnect();
    expect(await lines.moveNext().timeout(_wait), isFalse);
    expect(client.connected, isFalse);
    expect(client.members, isEmpty);
    expect(errors, isEmpty);
    await client.disconnect();
  });

  test('无密码省略字段，默认端口为 8999，握手断线可观察且不重连', () async {
    final server = await ServerSocket.bind(_loop, 0);
    addTearDown(server.close);
    final incoming = server.first;
    var count = 0;
    final error = Completer<String>();
    final client = SyncPlayClient(
      socketFactory: (host, port) {
        expect(host, 'localhost');
        expect(port, 8999);
        count++;
        return Socket.connect(_loop, server.port);
      },
      onError: error.complete,
    );
    addTearDown(client.dispose);
    await client.connect(server: 'localhost', room: 'r', username: 'n');
    final peer = await incoming;
    addTearDown(peer.destroy);
    final hello = (await _frames(peer).first)['Hello'];
    expect(hello.containsKey('password'), isFalse);
    await peer.close();
    expect(await error.future.timeout(_wait), contains('断开'));
    expect(client.connecting || client.connected, isFalse);
    expect(count, 1);
  });

  test('正常播放轮询仅报告时钟，强制纠偏仅应答心跳，非法消息安全断开', () async {
    final server = await ServerSocket.bind(_loop, 0);
    addTearDown(server.close);
    final incoming = server.first;
    final applied = Completer<SyncCommand>();
    final failure = Completer<String>();
    final client = SyncPlayClient(
      readLocal: () => (position: const Duration(seconds: 30), paused: false),
      onRemote: applied.complete,
      onError: failure.complete,
    );
    addTearDown(client.dispose);
    await client.connect(
      server: '127.0.0.1:${server.port}',
      room: '房间',
      username: '甲',
    );
    final peer = await incoming;
    addTearDown(peer.destroy);
    final frames = StreamIterator(_frames(peer));
    addTearDown(frames.cancel);
    Future<Map<String, dynamic>> next() async {
      expect(await frames.moveNext().timeout(_wait), isTrue);
      return frames.current;
    }

    expect((await next()).keys, ['Hello']);
    final welcome = utf8.encode(
      '{"Hello":{"username":"甲","room":{"name":"房间"}}}\r\n',
    );
    final split = welcome.indexWhere((byte) => byte >= 128) + 1;
    peer.add(welcome.sublist(0, split));
    await peer.flush();
    peer.add(welcome.sublist(split));
    expect((await next()).keys, ['Set']);
    expect((await next()).keys, ['List']);
    peer.write(
      '{"State":{"ping":{"latencyCalculation":42},"playstate":{"position":30.5,"paused":false,"doSeek":false}}}\r\n'
      '{"State":{"ping":{"latencyCalculation":43},"playstate":{"position":48,"paused":true,"doSeek":true}}}\r\n',
    );
    expect((await next())['State']['playstate'], {'position': 30.0});
    final reply = (await next())['State'];
    expect(reply['ping']['latencyCalculation'], 43);
    expect(reply.containsKey('playstate'), isFalse);
    expect(
      (await applied.future.timeout(_wait)).seekTo,
      const Duration(seconds: 48),
    );
    peer.write('broken\r\n');
    expect(await failure.future.timeout(_wait), contains('格式无效'));
    expect(client.connected, isFalse);
    expect(await frames.moveNext().timeout(_wait), isFalse);
  });

  test('连接途中取消，迟到的套接字立即关闭且不发送 Hello', () async {
    final server = await ServerSocket.bind(_loop, 0);
    addTearDown(server.close);
    final incoming = server.first;
    final socket = Completer<Socket>();
    final client = SyncPlayClient(socketFactory: (_, _) => socket.future);
    addTearDown(client.dispose);
    final attempt = client.connect(room: 'r', username: 'n');
    await client.disconnect();
    socket.complete(await Socket.connect(_loop, server.port));
    final peer = await incoming;
    addTearDown(peer.destroy);
    await attempt;
    expect(await peer.isEmpty.timeout(_wait), isTrue);
    expect(client.connecting || client.connected, isFalse);
    expect(client.error, isNull);
  });

  testWidgets('已连接房间在窄屏可阅读成员和消息、切换聊天提示并断开', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = SyncPlayClient();
    addTearDown(client.dispose);
    await tester.runAsync(() async {
      final server = await ServerSocket.bind(_loop, 0);
      addTearDown(server.close);
      final incoming = server.first;
      await client.connect(
        server: '127.0.0.1:${server.port}',
        room: '放映室',
        username: '甲',
      );
      final peer = await incoming;
      addTearDown(peer.destroy);
      final ready = client.changes.firstWhere(
        (_) => client.messages.isNotEmpty,
      );
      peer.add(
        utf8.encode(
          '{"Hello":{"username":"甲","room":{"name":"放映室"}}}\r\n'
          '{"List":{"放映室":{"乙":{"isReady":true,"file":{"name":"影片.mkv","duration":62}}}}}\r\n'
          '{"Chat":{"username":"乙","message":"开始吧"}}\r\n',
        ),
      );
      await ready.timeout(_wait);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SyncPlayPanel(client: client)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已准备'), findsOneWidget);
    expect(find.textContaining('影片.mkv'), findsOneWidget);
    expect(find.text('乙：开始吧'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(client.showChat, isFalse);
    await tester.ensureVisible(find.text('断开连接'));
    await tester.tap(find.text('断开连接'));
    await tester.pumpAndSettle();
    expect(client.connected, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('窄屏打开 DLNA 面板不自动扫描，点击后显示设备和自定义 Header 提示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var scans = 0;
    final session = DlnaSession(
      media: Uri.parse('https://example.org/a.mp4'),
      title: '测试视频',
      duration: const Duration(seconds: 40),
      readPosition: () => Duration.zero,
      onStarted: () {},
      hasHeaders: true,
    );
    addTearDown(session.dispose);
    final discovery = DlnaDiscovery(
      discover: () async {
        scans++;
        return [Uri.parse('http://127.0.0.1/d.xml')];
      },
      fetch: (_) async => _description('/control'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DlnaPanel(session: session, discovery: discovery),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scans, 0);
    expect(find.textContaining('Header'), findsOneWidget);
    await tester.ensureVisible(find.text('扫描'));
    await tester.tap(find.text('扫描'));
    await tester.pumpAndSettle();
    expect(scans, 1);
    expect(find.text('投屏'), findsOneWidget);
    expect(session.device, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('打开 SyncPlay 面板不自动连接，窄屏填写、校验和连接失败不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var connects = 0;
    final client = SyncPlayClient(
      socketFactory: (host, port) async {
        connects++;
        throw const SocketException('离线');
      },
    );
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SyncPlayPanel(client: client)),
      ),
    );
    await tester.pumpAndSettle();
    expect(connects, 0);
    Future<void> connect() async {
      await tester.ensureVisible(find.text('连接'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连接'));
      await tester.pumpAndSettle();
    }

    await connect();
    expect(connects, 0);
    expect(find.textContaining('请填写'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '一起看');
    await tester.enterText(fields.at(2), '甲');
    await tester.enterText(fields.at(3), '短期密码');
    expect(connects, 0);
    await connect();
    expect(connects, 1);
    expect(find.textContaining('无法连接'), findsOneWidget);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

Stream<Map<String, dynamic>> _frames(Socket socket) async* {
  var pending = '';
  await for (final chunk in utf8.decoder.bind(socket)) {
    pending += chunk;
    while (pending.contains('\n')) {
      final end = pending.indexOf('\n');
      expect(pending[end - 1], '\r');
      yield jsonDecode(pending.substring(0, end - 1)) as Map<String, dynamic>;
      pending = pending.substring(end + 1);
    }
  }
  expect(pending, isEmpty);
}

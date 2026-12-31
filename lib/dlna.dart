import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:xml/xml.dart';

const _transport = 'urn:schemas-upnp-org:service:AVTransport:1';
const _maxXml = 512 * 1024;
const _timeout = Duration(seconds: 6);

class DlnaException implements Exception {
  const DlnaException(this.message);
  final String message;
  @override
  String toString() => message;
}

bool _http(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;

XmlDocument _xml(String text) {
  if (text.length > _maxXml ||
      utf8.encode(text).length > _maxXml ||
      RegExp(r'<!\s*(DOCTYPE|ENTITY)', caseSensitive: false).hasMatch(text)) {
    throw const FormatException('设备 XML 含 DTD 或超过 512 KiB');
  }
  return XmlDocument.parse(text);
}

Future<String> _read(HttpClientResponse response) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maxXml) {
      throw const FormatException('设备响应过大');
    }
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes());
}

String _field(XmlNode node, String name) =>
    node.childElements
        .where((e) => e.name.local == name)
        .firstOrNull
        ?.innerText
        .trim() ??
    '';

class DlnaDevice {
  const DlnaDevice(this.friendlyName, this.udn, this.controlUrl);
  final String friendlyName, udn;
  final Uri controlUrl;

  static DlnaDevice? parse(String text, Uri location) {
    final doc = _xml(text);
    final base = location.resolve(_field(doc.rootElement, 'URLBase'));
    for (final device in doc.descendantElements.where(
      (e) => e.name.local == 'device',
    )) {
      final name = _field(device, 'friendlyName');
      final id = _field(device, 'UDN');
      if (name.isEmpty || id.isEmpty) continue;
      for (final list in device.childElements.where(
        (e) => e.name.local == 'serviceList',
      )) {
        for (final service in list.childElements) {
          if (_field(service, 'serviceType') != _transport) continue;
          final path = _field(service, 'controlURL');
          if (path.isEmpty) continue;
          final url = base.resolve(path);
          if (_http(url)) return DlnaDevice(name, id, url);
        }
      }
    }
    return null;
  }
}

/// 只有显式调用 scan 才绑定 UDP 套接字。关闭面板时中止未完成的请求。
class DlnaDiscovery {
  DlnaDiscovery({this.discover, this.fetch});
  final Future<Iterable<Uri>> Function()? discover;
  final Future<String> Function(Uri)? fetch;
  final _sockets = <RawDatagramSocket>[];
  final _clients = <HttpClient>{};
  final _closed = Completer<void>();

  Future<Iterable<Uri>> _search() async {
    final locations = <Uri>{};
    final group = InternetAddress('239.255.255.250');
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      if (_closed.isCompleted) break;
      try {
        final socket = await RawDatagramSocket.bind(
          interface.addresses.first,
          0,
        );
        if (_closed.isCompleted) {
          socket.close();
          break;
        }
        _sockets.add(socket);
        socket.writeEventsEnabled = false;
        socket.listen((event) {
          if (event != RawSocketEvent.read) return;
          final packet = socket.receive();
          if (packet == null || locations.length >= 32) return;
          final reply = latin1.decode(packet.data);
          final header = RegExp(
            r'^location:[ \t]*([^\r\n]+)',
            caseSensitive: false,
            multiLine: true,
          ).firstMatch(reply);
          final uri = Uri.tryParse(header?.group(1)?.trim() ?? '');
          // 不跟随其他主机的地址、重定向或代理，避免扫描触发外网请求。
          if (uri != null && _http(uri) && uri.host == packet.address.address) {
            locations.add(uri);
          }
        }, onError: (_) => socket.close());
        for (final target in [_transport, 'ssdp:all']) {
          socket.send(
            ascii.encode(
              'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n'
              'MAN: "ssdp:discover"\r\nMX: 2\r\nST: $target\r\n\r\n',
            ),
            group,
            1900,
          );
        }
      } on SocketException {
        // 部分虚拟网卡不支持组播，继续尝试其他网卡。
      }
    }
    if (_sockets.isEmpty && !_closed.isCompleted) {
      throw const DlnaException('没有可用于扫描的局域网网卡');
    }
    await Future.any([
      Future<void>.delayed(const Duration(seconds: 3)),
      _closed.future,
    ]);
    return locations;
  }

  Future<String> _fetch(Uri location) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    Future<String> request() async {
      final req = await client.getUrl(location);
      req.followRedirects = false;
      final response = await req.close();
      if (response.statusCode != 200) throw const DlnaException('无法读取设备信息');
      return _read(response);
    }

    try {
      return await request().timeout(_timeout);
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<List<DlnaDevice>> scan() async {
    if (_closed.isCompleted) return [];
    final Iterable<Uri> locations;
    try {
      locations = await (discover ?? _search)();
    } finally {
      _closeSockets();
    }
    final devices = <String, DlnaDevice>{};
    await Future.wait(
      locations.where(_http).toSet().take(32).map((location) async {
        if (_closed.isCompleted) return;
        try {
          final xml = await (fetch ?? _fetch)(location);
          final device = DlnaDevice.parse(xml, location);
          if (device != null && device.controlUrl.host == location.host) {
            devices.putIfAbsent(device.udn.toLowerCase(), () => device);
          }
        } on Exception {
          // 单台设备超时、描述无效或不受支持，不影响其他接收端。
        }
      }),
    );
    return devices.values.toList();
  }

  void _closeSockets() {
    for (final socket in _sockets) {
      socket.close();
    }
    _sockets.clear();
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
    _closeSockets();
    for (final client in _clients) {
      client.close(force: true);
    }
  }
}

/// 每次投屏独立的随机路径，请求中的路径从不用于查找文件。
class LocalMediaServer {
  LocalMediaServer._(this._server, this._file, this.uri, this._length);
  final HttpServer _server;
  final File _file;
  final Uri uri;
  final int _length;
  bool _closed = false;

  static Future<InternetAddress> _address(InternetAddress? receiver) async {
    if (receiver?.isLoopback == true) return InternetAddress.loopbackIPv4;
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final addresses = interfaces.expand((i) => i.addresses).toList();
    if (addresses.isEmpty) throw const DlnaException('未找到局域网 IPv4 地址');
    if (receiver != null) {
      // 多网卡时优先选择与接收端共同前缀最长的地址。
      int distance(InternetAddress ip) =>
          ByteData.sublistView(ip.rawAddress).getUint32(0) ^
          ByteData.sublistView(receiver.rawAddress).getUint32(0);
      addresses.sort((a, b) => distance(a).compareTo(distance(b)));
    }
    return addresses.first;
  }

  static Future<LocalMediaServer> start(
    File file, {
    InternetAddress? receiver,
  }) async {
    final length = await file.length();
    final address = await _address(receiver);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final ext = file.path.split('.').last.toLowerCase();
    final name = _mime.containsKey(ext) ? 'video.$ext' : 'video.mp4';
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    final uri = Uri(
      scheme: 'http',
      host: address.address,
      port: server.port,
      path: '/media/$token/$name',
    );
    final media = LocalMediaServer._(server, file, uri, length);
    server.listen(media._serve, onError: (_) {});
    return media;
  }

  (int, int)? _range(String value) {
    final parts = RegExp(
      r'^bytes=(\d*)-(\d*)$',
      caseSensitive: false,
    ).firstMatch(value.trim());
    if (parts == null || _length == 0) return null;
    final first = int.tryParse(parts[1]!);
    final last = int.tryParse(parts[2]!);
    if (parts[1]!.isEmpty) {
      return last == null || last == 0
          ? null
          : (max(0, _length - last), _length - 1);
    }
    if (first == null || first >= _length) return null;
    if (parts[2]!.isEmpty) return (first, _length - 1);
    if (last == null || last < first) return null;
    return (first, min(last, _length - 1));
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      if (_closed || request.uri.toString() != uri.path) {
        response.statusCode = HttpStatus.notFound;
      } else if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set('Allow', 'GET, HEAD');
      } else {
        response.headers.set('Accept-Ranges', 'bytes');
        response.headers.set('Content-Type', videoMimeType(uri));
        response.headers.set('Cache-Control', 'no-store');
        final range = request.headers['range']?.join(',');
        final bounds = range == null ? (0, _length - 1) : _range(range);
        if (bounds == null) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set('Content-Range', 'bytes */$_length');
        } else {
          final (first, last) = bounds;
          if (range != null) {
            response.statusCode = HttpStatus.partialContent;
            response.headers.set(
              'Content-Range',
              'bytes $first-$last/$_length',
            );
          }
          response.contentLength = last - first + 1;
          if (request.method == 'GET' && _length > 0) {
            await response.addStream(_file.openRead(first, last + 1));
          }
        }
      }
      await response.close();
    } catch (_) {
      // 接收端拖动时常直接断开前一个 Range 请求。
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close(force: true);
  }
}

const _mime = {
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mkv': 'video/x-matroska',
  'webm': 'video/webm',
  'mov': 'video/quicktime',
  'ts': 'video/mp2t',
  'm3u8': 'application/vnd.apple.mpegurl',
  'avi': 'video/x-msvideo',
  'flv': 'video/x-flv',
};

String videoMimeType(Uri uri) =>
    _mime[uri.path.split('.').last.toLowerCase()] ?? 'video/mp4';

String _time(Duration value) {
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(value.inHours)}:${pad(value.inMinutes % 60)}:${pad(value.inSeconds % 60)}';
}

Duration _duration(String value) {
  final parts = RegExp(r'^(\d{1,6}):([0-5]\d):([0-5]\d)(?:\.(\d+))?$')
      .firstMatch(value);
  if (parts == null) return Duration.zero;
  return Duration(
    hours: int.parse(parts[1]!),
    minutes: int.parse(parts[2]!),
    seconds: int.parse(parts[3]!),
    milliseconds: int.parse((parts[4] ?? '').padRight(3, '0').substring(0, 3)),
  );
}

class DlnaController {
  DlnaController(this.device);
  final DlnaDevice device;
  final _clients = <HttpClient>{};
  bool _closed = false;

  Future<XmlDocument?> _call(
    String action, [
    Map<String, String> args = const {},
  ]) async {
    if (_closed) throw const DlnaException('投屏已结束');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    Future<XmlDocument?> send() async {
      final request = await client.postUrl(device.controlUrl);
      request.followRedirects = false;
      request.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      request.headers.set('SOAPAction', '"$_transport#$action"');
      final envelope = XmlBuilder();
      envelope.element(
        's:Envelope',
        attributes: {
          'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
          's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
        },
        nest: () {
          envelope.element(
            's:Body',
            nest: () {
              envelope.element(
                'u:$action',
                attributes: {'xmlns:u': _transport},
                nest: () {
                  envelope.element('InstanceID', nest: '0');
                  args.forEach(
                    (key, value) => envelope.element(key, nest: value),
                  );
                },
              );
            },
          );
        },
      );
      final body = utf8.encode(envelope.buildDocument().toXmlString());
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      final code = response.statusCode;
      final failed = code < 200 || code >= 300;
      XmlDocument? doc;
      try {
        final text = await _read(response);
        if (text.trim().isNotEmpty) doc = _xml(text);
      } on Exception {
        if (!failed) throw const DlnaException('投屏设备返回无效 XML');
      }
      final fault = doc?.descendantElements
          .where((e) => e.name.local == 'Fault')
          .firstOrNull;
      if (fault != null) {
        final reason =
            fault.descendantElements
                .where((e) => e.name.local == 'errorDescription')
                .firstOrNull
                ?.innerText ??
            _field(fault, 'faultstring');
        throw DlnaException('$action 失败 · SOAP Fault $reason');
      }
      if (failed) throw DlnaException('$action 失败 · HTTP $code');
      return doc;
    }

    try {
      return await send().timeout(_timeout);
    } on TimeoutException {
      throw DlnaException('$action 超时，请检查接收端');
    } on IOException {
      throw DlnaException('$action 失败，请检查设备连接');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<void> setMediaUri(
    Uri uri, {
    required String title,
    String? mimeType,
  }) async {
    if (!_http(uri)) throw const DlnaException('仅支持 HTTP(S) 媒体地址');
    final mime = mimeType ?? videoMimeType(uri);
    final metadata = XmlBuilder();
    metadata.element(
      'DIDL-Lite',
      attributes: {
        'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
        'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
        'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
      },
      nest: () {
        metadata.element(
          'item',
          attributes: {'id': '0', 'parentID': '-1', 'restricted': '1'},
          nest: () {
            metadata.element('dc:title', nest: title);
            metadata.element('upnp:class', nest: 'object.item.videoItem');
            metadata.element(
              'res',
              attributes: {'protocolInfo': 'http-get:*:$mime:*'},
              nest: uri.toString(),
            );
          },
        );
      },
    );
    await _call('SetAVTransportURI', {
      'CurrentURI': uri.toString(),
      'CurrentURIMetaData': metadata.buildDocument().toXmlString(),
    });
  }

  Future<void> play() async => _call('Play', {'Speed': '1'});
  Future<void> pause() async => _call('Pause');
  Future<void> seek(Duration position) async => _call('Seek', {
    'Unit': 'REL_TIME',
    'Target': _time(position.isNegative ? Duration.zero : position),
  });
  Future<void> stop() async => _call('Stop');

  Future<({Duration position, Duration duration})> getPositionInfo() async {
    final doc = await _call('GetPositionInfo');
    final result = doc?.descendantElements
        .where((e) => e.name.local == 'GetPositionInfoResponse')
        .firstOrNull;
    if (result == null) throw const DlnaException('无法读取投屏进度');
    return (
      position: _duration(_field(result, 'RelTime')),
      duration: _duration(_field(result, 'TrackDuration')),
    );
  }

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
  }
}

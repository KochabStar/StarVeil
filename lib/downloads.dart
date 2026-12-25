import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

import 'catalog.dart';

const _androidDownloadChannel = MethodChannel('app.starveil/system');

enum TaskStatus { waiting, downloading, paused, failed, complete }

class DownloadTask {
  DownloadTask(this.line);
  final Binding line;
  String get id => sha256
      .convert(utf8.encode(jsonEncode([line.item, line.key, line.cut])))
      .toString();
  TaskStatus status = TaskStatus.waiting;
  int received = 0, total = 0, segments = 0, segmentCount = 0;
  String? validator, error;
  String extension = 'mp4';
  bool subtitle = false;
  double? get progress => segmentCount > 0
      ? segments / segmentCount
      : total > 0
      ? (received / total).clamp(0, 1)
      : null;
  Json get data => {
    'line': {...line.snapshot, 'comments': line.comments}
      ..remove('subtitleUrl'),
    'status': status.name,
    'received': received,
    'total': total,
    'validator': validator,
    'extension': extension,
    'segments': segments,
    'count': segmentCount,
    'subtitle': subtitle,
    'error': error,
  };
  factory DownloadTask.restore(Json data) {
    final t = DownloadTask(Binding(data['line']));
    t.status = TaskStatus.values.byName(data['status']);
    if (t.status == TaskStatus.waiting || t.status == TaskStatus.downloading) {
      t.status = TaskStatus.paused;
    }
    t.received = data['received'];
    t.total = data['total'];
    t.validator = data['validator'];
    t.error = data['error'];
    t.segments = data['segments'];
    t.segmentCount = data['count'];
    t.extension = data['extension'];
    t.subtitle = data['subtitle'];
    return t;
  }
}

typedef ResolveDownload = Future<Binding> Function(Binding line);

/// 单任务写入。持久化的是条目标识，重启时由启用的来源重新解析地址。
class DownloadQueue extends ChangeNotifier {
  DownloadQueue(
    this.db,
    this.directory,
    this.resolve, {
    this.allowLoopback = false,
    this.cacheComments = true,
  }) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS downloads(id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
    );
    for (final row in db.select(
      'SELECT payload FROM downloads ORDER BY rowid',
    )) {
      final job = DownloadTask.restore(jsonDecode(row['payload']));
      if (job.status == TaskStatus.complete &&
          (!file(job).existsSync() || file(job).lengthSync() != job.received)) {
        job.status = TaskStatus.failed;
        job.error = '离线文件缺失或大小变化';
      }
      tasks[job.id] = job;
    }
  }
  final Database db;
  final Directory? directory;
  final ResolveDownload resolve;
  final bool allowLoopback;
  bool cacheComments;
  final tasks = <String, DownloadTask>{};
  DownloadTask? _active;
  HttpClient? _client;
  bool _disposed = false;
  bool get available => directory != null;
  bool busy(DownloadTask t) => identical(_active, t);
  File file(DownloadTask t, [String? suffix]) =>
      File('${directory!.path}/${t.id}.${suffix ?? t.extension}');
  Iterable<Binding> get copies sync* {
    for (final t in tasks.values) {
      if (t.status != TaskStatus.complete) continue;
      yield Binding({
        ...t.line.data,
        'key': 'offline:${t.id}',
        'originalKey': t.line.key,
        'offline': true,
        'url': file(t).path,
        'sourceName': '离线 · ${t.line.sourceName}',
        if (t.subtitle) 'localSubtitle': file(t, 'subtitle').path,
      });
    }
  }

  bool _serviceRunning = false;
  int _lastNotifiedPct = -2;

  void _syncForegroundService() {
    if (!Platform.isAndroid) return;
    final active = _active;
    if (active == null || _disposed) {
      if (!_serviceRunning) return;
      _serviceRunning = false;
      _lastNotifiedPct = -2;
      unawaited(
        _androidDownloadChannel
            .invokeMethod<void>('stopDownloadService')
            .catchError((_) {}),
      );
      return;
    }
    final pct = active.progress == null
        ? -1
        : (active.progress! * 100).round().clamp(0, 100);
    if (_serviceRunning && pct == _lastNotifiedPct) return;
    _serviceRunning = true;
    _lastNotifiedPct = pct;
    final pending = tasks.values
        .where(
          (t) =>
              t.status == TaskStatus.waiting ||
              t.status == TaskStatus.downloading,
        )
        .length;
    final title = pending > 1
        ? '${active.line.title} · ${active.line.label}（共 $pending 项）'
        : '${active.line.title} · ${active.line.label}';
    unawaited(
      _androidDownloadChannel
          .invokeMethod<void>('startDownloadService', {
            'title': title,
            'progress': pct,
          })
          .catchError((_) {}),
    );
  }

  void _save(DownloadTask t) {
    if (_disposed) return;
    db.execute('INSERT OR REPLACE INTO downloads VALUES(?,?)', [
      t.id,
      jsonEncode(t.data),
    ]);
    _syncForegroundService();
    notifyListeners();
  }

  DownloadTask add(Binding line) {
    if (!available ||
        line.local ||
        line.offline ||
        line.pending ||
        line.entry ||
        line.kind == 'subject') {
      throw const FormatException('需要已确认的在线分集');
    }
    final t = DownloadTask(
      cacheComments ? line : Binding({...line.data}..remove('comments')),
    );
    if (tasks.containsKey(t.id)) return tasks[t.id]!;
    tasks[t.id] = t;
    _save(t);
    _pump();
    return t;
  }

  void pause(DownloadTask t) {
    if (![TaskStatus.waiting, TaskStatus.downloading].contains(t.status)) {
      return;
    }
    t.status = TaskStatus.paused;
    if (busy(t)) _client?.close(force: true);
    _save(t);
  }

  void resume(DownloadTask t) {
    if (busy(t) || ![TaskStatus.failed, TaskStatus.paused].contains(t.status)) {
      return;
    }
    t.status = TaskStatus.waiting;
    t.error = null;
    _save(t);
    _pump();
  }

  Future<void> remove(DownloadTask t) async {
    if (busy(t)) return;
    for (final suffix in [
      'part',
      'mp4',
      'mkv',
      'webm',
      'm4v',
      'ts',
      'subtitle',
    ]) {
      final f = file(t, suffix);
      if (await f.exists()) await f.delete();
    }
    if (_disposed) return;
    db.execute('DELETE FROM downloads WHERE id=?', [t.id]);
    tasks.remove(t.id);
    notifyListeners();
  }

  void _check(DownloadTask t) {
    if (_disposed || t.status != TaskStatus.downloading) {
      throw const HttpException('任务已暂停');
    }
  }

  void _pump() {
    if (_disposed || _active != null) return;
    final job = tasks.values
        .where((t) => t.status == TaskStatus.waiting)
        .firstOrNull;
    if (job == null) {
      _syncForegroundService();
      return;
    }
    _active = job;
    unawaited(_run(job));
  }

  Future<void> _run(DownloadTask t) async {
    t.status = TaskStatus.downloading;
    _save(t);
    _client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      await directory!.create(recursive: true);
      final b = await resolve(t.line);
      _check(t);
      if (b.key != t.line.key || b.item != t.line.item || b.cut != t.line.cut) {
        throw const FormatException('来源版本已变化，请重新选择');
      }
      final uri = Uri.parse(b.url);
      final ext = uri.path.split('.').last.toLowerCase();
      if (ext == 'm3u8') {
        await _hls(t, uri);
      } else {
        t.extension = ['mkv', 'webm', 'm4v', 'ts'].contains(ext) ? ext : 'mp4';
        await _direct(t, uri);
      }
      _check(t);
      if (t.received <= 0 || await file(t, 'part').length() != t.received) {
        throw const FormatException('离线文件长度异常');
      }
      if (b.data['subtitleUrl'] case final String address) {
        try {
          final text = await _text(t, Uri.parse(address));
          if (text.trim().isNotEmpty) {
            await file(t, 'subtitle').writeAsString(text, flush: true);
            t.subtitle = true;
          }
        } catch (_) {
          t.error = '视频已完成，外挂字幕不可用';
        }
      }
      _check(t);
      await file(t, 'part').rename(file(t).path);
      t.status = TaskStatus.complete;
    } catch (e) {
      if (t.status != TaskStatus.paused) {
        t.status = TaskStatus.failed;
        t.error = e is FormatException
            ? e.message
            : e is FileSystemException
            ? '存储空间或文件访问异常'
            : '下载中断，请检查网络或来源';
      }
    } finally {
      _client?.close(force: true);
      _client = null;
      _active = null;
      _save(t);
      _pump();
    }
  }

  Future<HttpClientResponse> _get(
    DownloadTask t,
    Uri uri, {
    int start = 0,
  }) async {
    var current = uri;
    for (var hop = 0; hop <= 3; hop++) {
      _check(t);
      if (!(allowLoopback &&
          current.scheme == 'http' &&
          current.host == '127.0.0.1')) {
        https(current.toString());
      }
      final request = await _client!
          .getUrl(current)
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (start > 0) {
        request.headers.set('Range', 'bytes=$start-');
        request.headers.set('If-Range', t.validator!);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || location.trim().isEmpty || hop == 3) {
          throw const FormatException('下载重定向次数过多或无效');
        }
        current = current.resolve(location.trim());
        continue;
      }
      return response;
    }
    throw const FormatException('下载请求失败');
  }

  Future<String> _text(DownloadTask t, Uri uri) async {
    final res = await _get(t, uri);
    if (res.statusCode != 200) throw const FormatException('无法读取清单或字幕');
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 15))) {
      _check(t);
      if (bytes.length + chunk.length > 2 * 1024 * 1024) {
        throw const FormatException('清单或字幕过大');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  Future<void> _direct(DownloadTask t, Uri uri) async {
    final partial = file(t, 'part');
    var offset =
        t.validator != null && t.segmentCount == 0 && await partial.exists()
        ? await partial.length()
        : 0;
    if (offset >= t.total) offset = 0;
    var res = await _get(t, uri, start: offset);
    if (res.statusCode == 206 && offset > 0) {
      final range = res.headers.value('content-range');
      if (range != 'bytes $offset-${t.total - 1}/${t.total}' ||
          _validator(res) != t.validator) {
        await res.listen((_) {}).cancel();
        res = await _get(t, uri);
        offset = 0;
      }
    } else if (res.statusCode == 416 && offset > 0) {
      await res.listen((_) {}).cancel();
      res = await _get(t, uri);
      offset = 0;
    }
    if (res.statusCode == 200) {
      offset = 0;
    } else if (res.statusCode != 206 || offset == 0) {
      throw FormatException('下载请求失败（${res.statusCode}）');
    }
    if (res.contentLength <= 0 ||
        res.headers.contentType?.primaryType == 'text' ||
        res.headers.contentType?.mimeType == 'application/json') {
      throw const FormatException('需要有明确长度的视频直链');
    }
    if (offset > 0 && offset + res.contentLength != t.total) {
      throw const FormatException('续传数据长度异常');
    }
    _check(t);
    final sink = await partial.open(
      mode: offset == 0 ? FileMode.write : FileMode.append,
    );
    try {
      t.received = offset;
      t.total = offset + res.contentLength;
      t.segments = t.segmentCount = 0;
      t.validator = _validator(res);
      _save(t);
      final clock = Stopwatch()..start();
      final persistClock = Stopwatch()..start();
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        _check(t);
        await sink.writeFrom(chunk);
        t.received += chunk.length;
        if (persistClock.elapsedMilliseconds >= 2000 && !_disposed) {
          await sink.flush();
          _save(t);
          persistClock.reset();
          clock.reset();
        } else if (clock.elapsedMilliseconds >= 250 && !_disposed) {
          _syncForegroundService();
          notifyListeners();
          clock.reset();
        }
      }
      if (t.received != t.total) throw const FormatException('文件不完整，请重试');
    } finally {
      await sink.close();
    }
  }

  String? _validator(HttpClientResponse res) {
    final etag = res.headers.value('etag');
    return etag != null && !etag.startsWith('W/')
        ? etag
        : res.headers.value('last-modified');
  }

  Uri? _pickMasterVariant(Uri base, List<String> lines) {
    Uri? bestUri;
    var bestBandwidth = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bw = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
      for (var j = i + 1; j < lines.length; j++) {
        if (!lines[j].startsWith('#')) {
          if (bw >= bestBandwidth) {
            bestBandwidth = bw;
            bestUri = base.resolve(lines[j]);
          }
          break;
        }
      }
    }
    return bestUri;
  }

  Future<void> _hls(DownloadTask t, Uri uri) async {
    var mediaUri = uri;
    var manifest = await _text(t, mediaUri);
    var lines = const LineSplitter()
        .convert(manifest)
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty)
        .toList();
    if (lines.firstOrNull == '#EXTM3U' &&
        lines.any((v) => v.startsWith('#EXT-X-STREAM-INF:'))) {
      final variant = _pickMasterVariant(mediaUri, lines);
      if (variant == null) throw const FormatException('无法解析主播放列表');
      mediaUri = variant;
      manifest = await _text(t, mediaUri);
      lines = const LineSplitter()
          .convert(manifest)
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toList();
    }
    if (lines.firstOrNull != '#EXTM3U' ||
        !lines.contains('#EXT-X-ENDLIST') ||
        lines.any(
          (v) => RegExp(
            '^#EXT-X-(KEY|MAP|BYTERANGE|STREAM-INF|GAP|PART|MEDIA:)',
          ).hasMatch(v),
        )) {
      throw const FormatException('仅支持未加密的 MPEG-TS 点播清单');
    }
    final urls = lines
        .where((l) => !l.startsWith('#'))
        .map(mediaUri.resolve)
        .toList();
    if (urls.isEmpty ||
        urls.length > 10000 ||
        urls.length != lines.where((l) => l.startsWith('#EXTINF:')).length) {
      throw const FormatException('分片清单不完整');
    }
    final tag = sha256.convert(utf8.encode('$mediaUri\n$manifest')).toString();
    final partial = file(t, 'part');
    if (t.validator != tag ||
        !await partial.exists() ||
        await partial.length() < t.received) {
      t.segments = 0;
      t.received = 0;
    }
    t.validator = tag;
    t.segmentCount = urls.length;
    t.extension = 'ts';
    t.total = 0;
    final sink = await partial.open(mode: FileMode.append);
    try {
      await sink.truncate(t.received);
      await sink.setPosition(t.received);
      _save(t);
      final persistClock = Stopwatch()..start();
      var unsavedSegments = 0;
      while (t.segments < urls.length) {
        final res = await _get(t, urls[t.segments]);
        if (res.statusCode != 200) throw const FormatException('分片下载失败');
        int bytes = 0;
        var synced = false;
        await for (final chunk in res.timeout(const Duration(seconds: 20))) {
          _check(t);
          if (chunk.isEmpty) continue;
          if (!synced) {
            // 部分源会在 TS 包前伪装 PNG/BMP 头，定位首个 0x47 同步字节（最多扫描前 512 字节）。
            final limit = chunk.length < 512 ? chunk.length : 512;
            var offset = -1;
            for (var i = 0; i < limit; i++) {
              if (chunk[i] == 0x47 &&
                  (i + 188 >= chunk.length || chunk[i + 188] == 0x47)) {
                offset = i;
                break;
              }
            }
            if (offset < 0) throw const FormatException('非 MPEG-TS 分片');
            synced = true;
            final payload = offset == 0 ? chunk : chunk.sublist(offset);
            await sink.writeFrom(payload);
            bytes += payload.length;
          } else {
            await sink.writeFrom(chunk);
            bytes += chunk.length;
          }
        }
        if (bytes == 0 || bytes % 188 != 0) {
          throw const FormatException('分片不完整');
        }
        t.received += bytes;
        t.segments++;
        unsavedSegments++;
        if (unsavedSegments >= 4 ||
            persistClock.elapsedMilliseconds >= 1500 ||
            t.segments == urls.length) {
          await sink.flush();
          _save(t);
          unsavedSegments = 0;
          persistClock.reset();
        } else if (!_disposed) {
          _syncForegroundService();
          notifyListeners();
        }
      }
      t.total = t.received;
    } finally {
      await sink.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _client?.close(force: true);
    super.dispose();
  }
}

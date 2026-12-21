import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'window_frame.dart';

const _channel = MethodChannel('app.starveil/site_player');
int _sequence = 0;

/// 仅在当前播放会话内存中使用，不写入片库历史、备份、规则或日志。
class ResolvedMedia {
  const ResolvedMedia(
    this.uri, {
    this.format = 'auto',
    this.headers = const {},
  });

  final Uri uri;
  final String format;
  final Map<String, String> headers;

  bool get isHls =>
      format == 'hls' || uri.path.toLowerCase().endsWith('.m3u8');
}

bool _validMediaTarget(Uri target, {bool allowLoopback = false}) {
  if (target.host.isEmpty ||
      target.userInfo.isNotEmpty ||
      target.hasFragment) {
    return false;
  }
  if (target.scheme == 'https') return isMediaDomain(target);
  return allowLoopback &&
      kDebugMode &&
      target.scheme == 'http' &&
      target.host == '127.0.0.1' &&
      target.hasPort;
}

ResolvedMedia? dynamicSiteMedia(
  Uri page,
  Object? raw, {
  bool allowLoopback = false,
}) {
  String? url;
  var format = 'auto';
  String? referer;
  String? ua;
  if (raw is String) {
    url = raw;
  } else if (raw is Map) {
    if (raw['url'] is String) url = raw['url'] as String;
    if (raw['format'] case final String f when const {'hls', 'video', 'auto'}
        .contains(f)) {
      format = f;
    }
    if (raw['referer'] is String) referer = raw['referer'] as String;
    if (raw['userAgent'] is String) ua = raw['userAgent'] as String;
  }
  if (url == null ||
      url.isEmpty ||
      url.length > 4096 ||
      url.contains(RegExp(r'[\x00-\x20\\]'))) {
    return null;
  }
  final target = Uri.tryParse(url);
  if (target == null ||
      !_validMediaTarget(target, allowLoopback: allowLoopback) ||
      target == page) {
    return null;
  }
  final headers = <String, String>{};
  if (referer != null &&
      referer.isNotEmpty &&
      referer.length <= 2048 &&
      !referer.contains(RegExp(r'[\x00-\x20\\]'))) {
    final refUri = Uri.tryParse(referer);
    if (refUri != null &&
        _validMediaTarget(refUri, allowLoopback: allowLoopback)) {
      headers['Referer'] = referer;
    }
  }
  if (ua != null &&
      ua.isNotEmpty &&
      ua.length <= 512 &&
      !ua.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    headers['User-Agent'] = ua;
  }
  return ResolvedMedia(target, format: format, headers: headers);
}

// 与交互网页使用不同的方法。旧版宿主不认识 resolve 时直接失败，不显示网页。
class NativeMediaResolver {
  final int _id = ++_sequence;
  bool _closed = false;

  Future<ResolvedMedia?> resolve(
    Source source,
    Uri page, {
    @visibleForTesting bool allowLoopback = false,
  }) async {
    final validPage =
        page.host.isNotEmpty &&
        page.userInfo.isEmpty &&
        ((page.scheme == 'https' &&
                source.rule!.origins.contains(page.origin)) ||
            (allowLoopback &&
                kDebugMode &&
                page.scheme == 'http' &&
                page.host == '127.0.0.1' &&
                page.hasPort));
    if (_closed || source.rule?.dynamicMedia != true || !validPage) {
      return null;
    }
    try {
      await _channel
          .invokeMethod<void>('resolve', {
            'id': _id,
            'profile': siteProfile(source),
            'url': page.toString(),
          })
          .timeout(const Duration(seconds: 5));
      for (var i = 0; !_closed && i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (_closed) return null;
        final value = await _channel
            .invokeMethod<Object>('resource', {'id': _id})
            .timeout(const Duration(seconds: 1));
        if (_closed || value == null) continue;
        final media = dynamicSiteMedia(
          page,
          value,
          allowLoopback: allowLoopback,
        );
        if (media != null) return media;
        return null;
      }
    } on Exception {
      return null;
    } finally {
      await close();
    }
    return null;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _channel
          .invokeMethod<void>('close', {'id': _id})
          .timeout(const Duration(seconds: 1));
    } on Exception {
      // 已释放的窗口不再接收方法调用。
    }
  }
}

// 只在点按切换时查看当前集的可播放视频。原站登录页面不执行此查询。
// 先确认可见播放器唯一，再从它所在的文档读取地址。跨站授权统一由 Dart 检查。
const _currentVideo = r'''(() => {
  const visible = element => {
    const box = element.getBoundingClientRect();
    const style = element.ownerDocument.defaultView.getComputedStyle(element);
    return box.width > 0 && box.height > 0 &&
      style.visibility === 'visible' && style.opacity !== '0';
  };
  const pages = [document];
  for (const f of document.querySelectorAll('iframe')) {
    try {
      if (visible(f) && f.contentDocument) pages.push(f.contentDocument);
    } catch (_) {}
  }
  const videos = pages.flatMap(p => [...p.querySelectorAll('video')])
    .filter(v => visible(v) && !v.error && v.readyState >= 2 && v.videoWidth);
  if (videos.length !== 1) return null;
  const video = videos[0];
  let address = video.currentSrc;
  if (address.startsWith('blob:')) {
    const timing = video.ownerDocument.defaultView.performance;
    const lists = new Set();
    for (const e of timing.getEntriesByType('resource')) {
      if (/\.m3u8(?:[?#]|$)/i.test(e.name) &&
          ['fetch','xmlhttprequest','video'].includes(e.initiatorType))
        lists.add(e.name);
    }
    if (lists.size !== 1) return null;
    address = [...lists][0];
  }
  try {
    const u = new URL(address);
    if (u.protocol === 'https:' && !u.username && !u.password &&
        !/[?#]/.test(u.href) && /\.(mp4|m3u8|webm|m4v)$/i.test(u.pathname))
      return u.href;
  } catch (_) {}
  return null;
})()''';

Uri? publicSiteMedia(Uri page, String? value, {String? mediaOrigin}) {
  if (value == null ||
      value.length > 4096 ||
      page.scheme != 'https' ||
      page.host.isEmpty ||
      page.userInfo.isNotEmpty ||
      value.contains(RegExp(r'[\x00-\x20\\]'))) {
    return null;
  }
  final target = Uri.tryParse(value);
  if (target == null ||
      target.scheme != 'https' ||
      target.host.isEmpty ||
      target.userInfo.isNotEmpty ||
      target.hasQuery ||
      target.hasFragment ||
      (target.origin != page.origin && target.origin != mediaOrigin) ||
      target == page ||
      !RegExp(
        r'\.(mp4|m3u8|webm|m4v)$',
        caseSensitive: false,
      ).hasMatch(target.path)) {
    return null;
  }
  return target;
}

/// 页面地址和结果只在本次交互中使用，登录视图由原生端拒绝查询。
Future<Uri?> currentSiteMedia(int id, Uri page, {String? mediaOrigin}) async {
  final result = await _channel
      .invokeMethod<Object>('video', {'id': id, 'script': _currentVideo})
      .timeout(const Duration(seconds: 4));
  if (result is! String || result.length >= 8192) return null;
  final value = jsonDecode(result);
  return publicSiteMedia(
    page,
    value is String ? value : null,
    mediaOrigin: mediaOrigin,
  );
}

// 来源标识和首页来源同时参与分区，修改域名后不沿用旧站点的身份。
String siteProfile(Source source) =>
    'sv${sha256.convert(utf8.encode(jsonEncode([source.id, source.rule!.base.origin])))}';

Future<void> clearSiteData(
  BuildContext context,
  Library lib,
  Source source,
) async {
  final clear = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: const Text('清除本站网页数据？'),
      content: Text(
        '将退出 ${source.name} 的应用内网页登录，并清除该来源网页的本机存储与缓存。片库记录和系统浏览器不受影响。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('确认清除'),
        ),
      ],
    ),
  );
  if (clear != true || !context.mounted || lib.sources[source.id] != source) {
    return;
  }
  String notice;
  try {
    await _channel
        .invokeMethod<void>('clear', {'profile': siteProfile(source)})
        .timeout(const Duration(seconds: 30));
    notice = '已清除本站网页数据';
  } on Exception {
    notice = '未能清除网页数据，请关闭站内页面并检查系统 WebView';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice)));
  }
}

/// 可交互网页和离线解析器使用各自的原生视图。只在用户确认打开后创建。
class SitePlayer extends StatefulWidget {
  const SitePlayer(
    this.lib,
    this.source,
    this.uri, {
    super.key,
    this.playback = false,
    this.onChooseLine,
    this.onOpenBrowser,
    this.routeName,
    this.onTestReady,
  });
  final Library lib;
  final Source source;
  final Uri uri;
  final bool playback;
  final VoidCallback? onChooseLine;
  final VoidCallback? onOpenBrowser;
  final String? routeName;
  @visibleForTesting
  final ValueChanged<int>? onTestReady;

  @override
  State<SitePlayer> createState() => _SitePlayerState();
}

class _SitePlayerState extends State<SitePlayer> with WidgetsBindingObserver {
  final surface = GlobalKey();
  int id = ++_sequence;
  Rect? bounds;
  bool ready = false, closed = false;
  String? error;
  String? status;
  bool switching = false;

  bool get valid =>
      !closed && widget.lib.current(widget.source) && !widget.lib.private;
  @override
  void initState() {
    super.initState();
    widget.lib.addListener(check);
    WidgetsBinding.instance.addObserver(this);
  }

  void check() {
    if (widget.lib.current(widget.source) && !widget.lib.private) return;
    close();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (valid && bounds != null) {
        close();
        if (mounted) setState(() => error = '网页已暂停，重新打开后可继续操作');
      }
    }
  }

  Future<T?> send<T>(String method, [Map<String, Object> data = const {}]) =>
      _channel.invokeMethod<T>(method, {'id': id, ...data});

  void close() {
    if (closed) return;
    closed = true;
    if (bounds != null) unawaited(send<void>('close').catchError((_) {}));
  }

  @override
  void dispose() {
    widget.lib.removeListener(check);
    WidgetsBinding.instance.removeObserver(this);
    close();
    super.dispose();
  }

  void fail(String message) {
    close();
    setState(() => error = message);
  }

  Future<void> layout() async {
    if (!mounted || !valid) return;
    final box = surface.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) return;
    final scale = View.of(context).devicePixelRatio;
    final rect = box.localToGlobal(Offset.zero) * scale & (box.size * scale);
    if (bounds == rect) return;
    final first = bounds == null;
    bounds = rect;
    final request = id;
    try {
      await send<void>(first ? 'open' : 'bounds', {
        if (first) ...{
          'profile': siteProfile(widget.source),
          'url': widget.uri.toString(),
          'playback': widget.playback,
          if (kDebugMode && widget.onTestReady != null) 'testPrivate': true,
        },
        'x': rect.left.round(),
        'y': rect.top.round(),
        'width': rect.width.round(),
        'height': rect.height.round(),
      }).timeout(const Duration(seconds: 20));
      if (mounted && valid && request == id && first) {
        setState(() => ready = true);
        if (kDebugMode) widget.onTestReady?.call(id);
      }
    } on Exception catch (e) {
      if (mounted && valid && request == id) {
        fail(
          e is PlatformException && e.code == 'unsupported'
              ? '当前 WebView 不支持独立网页环境或数据清理，请更新系统 WebView'
              : '无法打开独立网页，请更新系统 WebView 或改用系统浏览器',
        );
      }
    }
  }

  Future<void> useNativePlayer() async {
    if (!valid || !ready || switching || !widget.playback) return;
    final request = id;
    setState(() {
      switching = true;
      status = '正在检查当前视频';
    });
    Uri? target;
    try {
      target = await currentSiteMedia(
        id,
        widget.uri,
        mediaOrigin: widget.source.rule?.siteMediaOrigin,
      );
    } on Exception {
      target = null;
    }
    if (!mounted || request != id || !valid) return;
    if (target != null && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, target);
      return;
    }
    setState(() {
      switching = false;
      status = '未找到唯一且符合来源限制的视频，请在网页中继续播放';
    });
  }

  Future<void> control(String method) async {
    final request = id;
    try {
      final ok = await send<Object>(method).timeout(const Duration(seconds: 4));
      if (ok is! bool || (method == 'reload' && !ok)) {
        throw const FormatException();
      }
      if (mounted &&
          valid &&
          request == id &&
          ok == false &&
          method == 'back') {
        Navigator.pop(context);
      }
    } on Exception {
      if (mounted && valid && request == id) fail('网页已关闭，可以重新打开');
    }
  }

  void reopen() {
    if (!widget.lib.current(widget.source) || widget.lib.private) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      id = ++_sequence;
      closed = false;
      bounds = null;
      ready = false;
      switching = false;
      status = null;
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) close();
    },
    child: Scaffold(
      appBar: windowBar(
        leading: IconButton(
          tooltip: '关闭网页',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.playback ? widget.routeName ?? '站内播放' : '站内登录与验证',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, height: 1.25),
              ),
              if (MediaQuery.textScalerOf(context).scale(16) <= 22)
                Text(
                  widget.uri.authority,
                  style: const TextStyle(fontSize: 12, height: 1.25),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        actions: [
          if (widget.onChooseLine != null)
            IconButton(
              tooltip: '网页换线',
              icon: const Icon(Icons.swap_horiz),
              onPressed: switching
                  ? null
                  : () {
                      widget.onChooseLine!();
                      Navigator.pop(context);
                    },
            ),
          if (widget.playback)
            IconButton(
              tooltip: '切换到原生播放器',
              icon: const Icon(Icons.smart_display_outlined),
              onPressed: ready && !closed && !switching
                  ? useNativePlayer
                  : null,
            ),
          IconButton(
            tooltip: '网页后退',
            icon: const Icon(Icons.arrow_back),
            onPressed: ready && !closed && !switching
                ? () => control('back')
                : null,
          ),
          IconButton(
            tooltip: '刷新网页',
            icon: const Icon(Icons.refresh),
            onPressed: ready && !closed && !switching
                ? () => control('reload')
                : null,
          ),
        ],
        bottom: status == null || closed
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(46),
                child: SizedBox(
                  height: 46,
                  child: Center(
                    child: Text(
                      status!,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
      ),
      body: SafeArea(
        child: error != null
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: reopen,
                        child: const Text('重新打开'),
                      ),
                      if (widget.onOpenBrowser case final open?) ...[
                        const SizedBox(height: 12),
                        const Text('系统浏览器会打开原始页面，可能保存访问记录。'),
                        TextButton(onPressed: open, child: const Text('打开浏览器')),
                      ],
                    ],
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (c, constraints) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    unawaited(layout());
                  });
                  return SizedBox.expand(
                    key: surface,
                    child: const Center(child: Text('正在载入原站…')),
                  );
                },
              ),
      ),
    ),
  );
}

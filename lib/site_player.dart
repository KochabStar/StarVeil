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

// 只在点按切换时查看当前集的可播放视频。原站登录页面不执行此查询。
// 站内 MSE 使用 blob 时，仅尝试同源页面中唯一的公开 HLS 清单。
const _currentVideo = r'''(() => {
  const candidates = new Set();
  const pages = [document];
  for (const f of document.querySelectorAll('iframe')) {
    try { if (f.contentDocument) pages.push(f.contentDocument); } catch (_) {}
  }
  for (const page of pages) {
    const visible = [...page.querySelectorAll('video')].filter(
      v => v.readyState >= 2 && v.videoWidth && v.getClientRects().length);
    for (const video of visible) {
      const raw = video.currentSrc;
      const sources = raw.startsWith('blob:') ?
        page.defaultView.performance.getEntriesByType('resource')
          .filter(e => /\.m3u8$/i.test(e.name)).map(e => e.name) : [raw];
      for (const address of sources) {
        try {
          const u = new URL(address);
          if (u.origin === location.origin && !u.search && !u.hash &&
              !u.username && !u.password && /\.(mp4|m3u8|webm|m4v)$/i.test(u.pathname))
            candidates.add(u.href);
        } catch (_) {}
      }
    }
  }
  return candidates.size === 1 ? [...candidates][0] : null;
})()''';

Uri? publicSiteMedia(Uri page, String? value) {
  if (value == null ||
      value.length > 4096 ||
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
      target.origin != page.origin ||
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
Future<Uri?> currentSiteMedia(int id, Uri page) async {
  final result = await _channel
      .invokeMethod<String>('video', {'id': id, 'script': _currentVideo})
      .timeout(const Duration(seconds: 4));
  final value = result == null ? null : jsonDecode(result);
  return publicSiteMedia(page, value is String ? value : null);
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
    this.routeName,
    this.onTestReady,
  });
  final Library lib;
  final Source source;
  final Uri uri;
  final bool playback;
  final VoidCallback? onChooseLine;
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
    if (valid || closed) return;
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
    } on Exception {
      if (mounted && valid && request == id) {
        fail('无法打开独立网页，请更新系统 WebView 或改用系统浏览器');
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
      target = await currentSiteMedia(id, widget.uri);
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
      status = '未找到唯一的公开同源视频，请在网页中继续播放';
    });
  }

  Future<void> control(String method) async {
    final request = id;
    try {
      final ok = await send<bool>(method);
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
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.playback ? widget.routeName ?? '站内播放' : '站内登录与验证',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
            Text(
              widget.uri.authority,
              style: const TextStyle(fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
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
            onPressed: ready && !closed ? () => control('back') : null,
          ),
          IconButton(
            tooltip: '刷新网页',
            icon: const Icon(Icons.refresh),
            onPressed: ready && !closed ? () => control('reload') : null,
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
                child: Padding(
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

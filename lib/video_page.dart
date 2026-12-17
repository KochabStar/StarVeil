import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';

/// 一次授权只处理已读取的一份 HTML。原生端使用临时页面并禁用网络访问。
class VideoPageResolver {
  static const _channel = MethodChannel('app.starveil/video_page');
  static const _prefix = '''<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; connect-src 'none'; media-src 'none'">
<meta http-equiv="x-dns-prefetch-control" content="off">''';
  static int _next = 0;
  final int _id = ++_next;
  bool _closed = false;

  Future<String> resolve(UnresolvedVideoPage page) async {
    final html = '$_prefix${page.html}';
    if (html.contains('\x00') || utf8.encode(html).length > 1024 * 1024) {
      throw const FormatException('此页面包含无效字符或超过网页解析的 1 MiB 限制');
    }
    try {
      return await _read(page, html).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const FormatException('未找到视频。仅支持由页面内联脚本生成的同源视频地址');
    } on MissingPluginException {
      throw const FormatException('当前平台不支持网页解析');
    } on PlatformException {
      throw const FormatException('系统 WebView 不可用或已关闭');
    } finally {
      await close();
    }
  }

  Future<String> _read(UnresolvedVideoPage page, String html) async {
    if (!_closed) {
      await _channel.invokeMethod<void>('open', {'id': _id, 'html': html});
    }
    while (!_closed) {
      final json = await _channel.invokeMethod<String>('read', {'id': _id});
      if (_closed) break;
      if (json != null && json.isNotEmpty && json != 'null') {
        final value = jsonDecode(json);
        if (value is String && value.trim().isNotEmpty) {
          return page.media(value);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const FormatException('已取消网页解析');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _channel.invokeMethod<void>('close', {'id': _id});
    } on PlatformException {
      // 原生窗口可能已随应用关闭。
    } on MissingPluginException {
      // 不支持此功能的平台没有原生窗口。
    }
  }
}

Future<String?> showVideoPage(
  BuildContext context,
  Library lib,
  Source source,
  UnresolvedVideoPage page,
) => showDialog<String>(
  context: context,
  builder: (_) => _Approval(lib, source, page),
);

class _Approval extends StatefulWidget {
  const _Approval(this.lib, this.source, this.page);
  final Library lib;
  final Source source;
  final UnresolvedVideoPage page;

  @override
  State<_Approval> createState() => _ApprovalState();
}

class _ApprovalState extends State<_Approval> with WidgetsBindingObserver {
  VideoPageResolver? active;
  String? error;
  bool get valid =>
      widget.lib.current(widget.source) &&
      widget.source.rule == widget.page.rule;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lib.addListener(checkSource);
  }

  void checkSource() {
    if (!valid) cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && active != null) cancel();
  }

  void cancel() {
    final request = active;
    active = null;
    if (request != null) unawaited(request.close());
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Future<void> allow() async {
    if (active != null) return;
    if (!valid) return cancel();
    final request = VideoPageResolver();
    setState(() => active = request);
    try {
      final address = await request.resolve(widget.page);
      if (mounted &&
          active == request &&
          valid &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, address);
      }
    } on FormatException catch (e) {
      if (mounted && active == request) {
        setState(() {
          active = null;
          error = e.message;
        });
      }
    }
  }

  @override
  void dispose() {
    widget.lib.removeListener(checkSource);
    WidgetsBinding.instance.removeObserver(this);
    if (active case final request?) unawaited(request.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(active == null ? '允许本次网页解析？' : '正在解析播放页'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.page.uri.origin,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        const Text(
          '系统 WebView 将运行已读取页面里的内联脚本，最多等待 10 秒。解析时会拦截网页网络请求，仅把同源 HTTPS 视频地址交给播放器。',
        ),
        const SizedBox(height: 12),
        if (active != null)
          const LinearProgressIndicator()
        else if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          )
        else
          const Text('仅对可信来源使用。关闭后销毁页面，下次仍需确认。'),
      ],
    ),
    actions: [
      TextButton(onPressed: cancel, child: const Text('取消')),
      if (active == null)
        FilledButton(onPressed: allow, child: const Text('仅本次允许')),
    ],
  );
}

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'site_player.dart';

bool supportsSite(Library lib, Binding line) {
  final source = lib.sources[line.source];
  return source != null &&
      lib.current(source) &&
      siteDestination(source, line: line) != null;
}

// 只有可选线路均使用站内播放时才改变默认入口，优先保留离线下载和直接媒体。
bool preferSite(Library lib, Episode episode) {
  if (lib.private || episode.lines.isEmpty) return false;
  final previous = lib.history[episode.id]?.line;
  var found = false;
  for (final line in episode.lines) {
    if (previous != null && !line.sameCut(previous)) continue;
    if (lib.sources[line.source]?.data['preferSitePlayer'] != true ||
        !supportsSite(lib, line)) {
      return false;
    }
    found = true;
  }
  return found;
}

Future<({Binding line, Uri media})?> playFromSite(
  BuildContext context,
  Library lib,
  Episode episode,
) async {
  final lines = candidates(
    episode,
    lib.history[episode.id]?.line,
    lib.preferred[episode.info.group],
  ).where((line) => supportsSite(lib, line)).toList();
  final versions = {
    for (final line in lines) line.source: lib.sources[line.source],
  };
  Binding? previous;
  while (context.mounted) {
    lines.removeWhere(
      (line) =>
          versions[line.source] != lib.sources[line.source] ||
          !supportsSite(lib, line),
    );
    if (lines.isEmpty) return null;
    final selected = lines.length == 1 && previous == null
        ? lines.first
        : await showModalBottomSheet<Binding>(
            context: context,
            showDragHandle: true,
            builder: (c) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final b in lines)
                    ListTile(
                      selected: b == previous,
                      leading: const Icon(Icons.language),
                      title: Text(b.routeName),
                      subtitle: Text(Uri.parse(b.url).authority),
                      onTap: () => Navigator.pop(c, b),
                    ),
                ],
              ),
            ),
          );
    if (selected == null ||
        !context.mounted ||
        !supportsSite(lib, selected) ||
        versions[selected.source] != lib.sources[selected.source]) {
      return null;
    }
    final source = lib.sources[selected.source]!;
    var change = false;
    final media = await showSourceSite(
      context,
      lib,
      source,
      line: selected,
      onChooseLine: lines.length > 1 ? () => change = true : null,
    );
    if (change) {
      previous = selected;
      continue;
    }
    if (media == null ||
        !context.mounted ||
        !lib.current(source) ||
        lib.private) {
      return null;
    }
    return (line: selected, media: media);
  }
  return null;
}

/// 只打开当前来源的站点首页或已声明的分集页面。浏览器自行管理登录状态。
Uri? siteDestination(Source source, {Binding? line}) {
  final rule = source.rule;
  if (rule == null) return null;
  if (line == null) return Uri.parse('${rule.base.origin}/');
  if (line.source != source.id ||
      line.local ||
      line.offline ||
      rule.data['directMedia'] == true) {
    return null;
  }
  final raw = line.data['url'];
  if (raw is! String ||
      raw.length > 8192 ||
      raw.contains(RegExp(r'[\x00-\x1f\\]'))) {
    return null;
  }
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.toString().length > 8192 ||
      !rule.origins.contains(uri.origin) ||
      CatalogRule.isMedia(uri)) {
    return null;
  }
  return uri;
}

Future<Uri?> showSourceSite(
  BuildContext context,
  Library lib,
  Source source, {
  Binding? line,
  String? reason,
  VoidCallback? onChooseLine,
}) async {
  final uri = siteDestination(source, line: line);
  if (uri == null || !lib.current(source)) return null;
  final allow = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text(line == null ? '在哪里打开原站？' : '在哪里播放本集？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reason != null) Text(reason),
          Text(uri.origin, style: Theme.of(c).textTheme.titleMedium),
          const SizedBox(height: 12),
          Text(
            line == null
                ? '将打开站点首页。请在原站手动登录或完成验证。'
                : '将打开完整的分集页面，地址可能包含临时参数。网页进度不会写回片库。',
          ),
          const SizedBox(height: 8),
          if (lib.private)
            const Text('无痕观看期间不使用站内网页。系统浏览器仍可能保存访问记录。')
          else
            const Text('站内网页会加载原站脚本及第三方资源，按来源保存登录状态。可在规则管理清除本站网页数据。仅对可信站点使用。'),
          const SizedBox(height: 8),
          const Text('网页登录仅在所选环境中生效，不会同步到规则请求。'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('打开浏览器'),
        ),
        if (!lib.private)
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(line == null ? '站内打开' : '站内播放'),
          ),
      ],
    ),
  );
  if (allow == null ||
      !context.mounted ||
      !lib.current(source) ||
      siteDestination(source, line: line) != uri) {
    return null;
  }
  if (allow) {
    if (lib.private) return null;
    return Navigator.of(context).push(
      PageRouteBuilder<Uri>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => SitePlayer(
          lib,
          source,
          uri,
          playback: line != null,
          routeName: line?.data['road'] as String?,
          onChooseLine: onChooseLine,
        ),
      ),
    );
  }
  try {
    await const MethodChannel('app.starveil/video_page')
        .invokeMethod<void>('openBrowser', {'url': uri.toString()});
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法打开系统浏览器，请检查默认浏览器设置')));
    }
  }
  return null;
}

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'window_frame.dart';

const videoType = XTypeGroup(
  label: '视频',
  extensions: ['mp4', 'mkv', 'webm', 'avi', 'mov', 'm4v', 'ts', 'flv'],
  mimeTypes: ['video/*'],
);

Stream<Binding> scanVideos(Directory root) async* {
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    if (entry is! File) continue;
    final name = entry.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    if (dot > 0 &&
        videoType.extensions!.contains(name.substring(dot + 1).toLowerCase())) {
      yield Binding.local(entry.path, name);
    }
  }
}

class LocalVideos extends StatefulWidget {
  const LocalVideos(this.lib, this.play, {super.key});
  final Library lib;
  final Future<void> Function(Binding) play;

  @override
  State<LocalVideos> createState() => _LocalVideosState();
}

class _LocalVideosState extends State<LocalVideos> {
  bool busy = false;
  String query = '';

  void notice(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> pick(bool folder) async {
    setState(() => busy = true);
    try {
      final pending = <String, Binding>{};
      final saved = widget.lib.videos;
      if (folder) {
        final path = await getDirectoryPath();
        if (path == null || !mounted) return;
        await for (final b in scanVideos(Directory(path))) {
          if (!mounted) return;
          if (!saved.containsKey(b.url)) pending[b.url] = b;
        }
      } else {
        final files = await openFiles(acceptedTypeGroups: const [videoType]);
        if (files.isEmpty || !mounted) return;
        for (final file in files) {
          if (!saved.containsKey(file.path)) {
            pending[file.path] = Binding.local(file.path, file.name);
          }
        }
      }
      if (!mounted) return;
      if (pending.isEmpty) {
        notice('没有找到可新增的视频');
        return;
      }
      final items = pending.values.toList();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('添加 ${items.length} 个视频？'),
          content: SizedBox(
            width: 420,
            height: 300,
            child: Column(
              children: [
                const Text('文件名和路径会保存在本机，无痕模式下也会保留。'),
                Expanded(
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(items[i].title),
                      subtitle: Text(items[i].url),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('添加到片库'),
            ),
          ],
        ),
      );
      if (mounted && confirmed == true) {
        widget.lib.addVideos(items);
        notice('已添加 ${items.length} 个视频');
      }
    } catch (_) {
      if (mounted) notice('添加失败，请检查文件访问权限和可用空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(Binding b) async {
    final available = await File(b.url).exists();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (!available) {
      notice('文件已移动或无法访问，请重新选择视频');
      return;
    }
    await widget.play(b);
  }

  @override
  Widget build(BuildContext context) {
    final files =
        widget.lib.videos.values.where((b) => b.matches(query)).toList()
          ..sort((a, b) => a.title.compareTo(b.title));
    return Scaffold(
      appBar: windowBar(title: const Text('本地视频')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : () => pick(false),
                    icon: const Icon(Icons.video_library),
                    label: const Text('选择视频'),
                  ),
                  if (Platform.isWindows)
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => pick(true),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('扫描目录'),
                    ),
                ],
              ),
              if (Platform.isAndroid) const Text('选择视频会占用缓存空间。清理缓存后需重新选择。'),
              if (busy) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => query = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '搜索本地视频',
                ),
              ),
              Expanded(
                child: files.isEmpty
                    ? Center(
                        child: Text(
                          query.isEmpty ? '添加视频后，点按文件即可播放' : '没有匹配的视频',
                        ),
                      )
                    : ListView.builder(
                        itemCount: files.length,
                        itemBuilder: (_, i) {
                          final b = files[i];
                          return ListTile(
                            title: Text(b.title),
                            subtitle: Text(
                              b.url,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => open(b),
                            trailing: IconButton(
                              tooltip: '移出片库，保留文件',
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: busy
                                  ? null
                                  : () {
                                      setState(
                                        () => widget.lib.removeVideo(b.url),
                                      );
                                      notice('已移出片库，原文件与观看记录仍保留');
                                    },
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

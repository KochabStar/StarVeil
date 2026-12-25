import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'downloads.dart';
import 'theme.dart';
import 'window_frame.dart';

class DownloadButton extends StatelessWidget {
  const DownloadButton(this.queue, this.episode, {super.key});
  final DownloadQueue queue;
  final Episode episode;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '下载本集',
    icon: const Icon(Icons.download_outlined),
    onPressed: () async {
      final entry = await showDialog<Binding>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text('下载 · ${episode.info.label}'),
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                '请选择允许离线保存的线路。下载在应用运行期间进行。',
                style: TextStyle(color: context.muted),
              ),
            ),
            for (final b in episode.lines.where(
              (b) => !b.local && !b.offline && !b.pending,
            ))
              ListTile(
                title: Text(b.routeName),
                subtitle: Text(b.cut.isEmpty ? '版本未标注' : b.cut),
                trailing: const Icon(Icons.download),
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      );
      if (entry == null || !context.mounted) return;
      final job = queue.add(entry);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${job.line.label} · ${statusText(job.status)}，可在片库查看'),
        ),
      );
    },
  );
}

String statusText(TaskStatus status) => switch (status) {
  TaskStatus.waiting => '排队中',
  TaskStatus.paused => '已暂停',
  TaskStatus.downloading => '下载中',
  TaskStatus.failed => '下载失败',
  TaskStatus.complete => '已完成',
};
String bytes(int size) => '${(size / 1048576).toStringAsFixed(1)} MB';

class DownloadPage extends StatelessWidget {
  const DownloadPage(this.queue, this.onPlay, {super.key});
  final DownloadQueue queue;
  final ValueChanged<Binding> onPlay;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: windowBar(title: const Text('离线下载')),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        if (queue.tasks.isEmpty) {
          return const Center(child: Text('还没有下载任务，请在作品详情中选择分集下载。'));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final job in queue.tasks.values)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${job.line.title} · ${job.line.label}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${job.line.routeName} · ${statusText(job.status)}',
                        style: TextStyle(color: context.muted),
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: job.progress ?? (queue.busy(job) ? null : 0),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          bytes(job.received),
                          if (job.segmentCount > 0)
                            '${job.segments}/${job.segmentCount} 片'
                          else if (job.total > 0)
                            '共 ${bytes(job.total)}',
                          if (job.subtitle) '含外挂字幕',
                          if (job.line.comments.isNotEmpty) '含规则弹幕',
                        ].join(' · '),
                      ),
                      if (job.error != null)
                        Text(
                          job.error!,
                          style: TextStyle(color: context.amberInk),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (job.status == TaskStatus.complete)
                            FilledButton.icon(
                              onPressed: () => onPlay(
                                queue.copies.firstWhere(
                                  (b) => b.key == 'offline:${job.id}',
                                ),
                              ),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('离线播放'),
                            ),
                          if ([
                            TaskStatus.waiting,
                            TaskStatus.downloading,
                          ].contains(job.status))
                            TextButton(
                              onPressed: () => queue.pause(job),
                              child: const Text('暂停'),
                            ),
                          if ([
                            TaskStatus.paused,
                            TaskStatus.failed,
                          ].contains(job.status))
                            TextButton(
                              onPressed: queue.busy(job)
                                  ? null
                                  : () => queue.resume(job),
                              child: Text(
                                job.status == TaskStatus.failed ? '重试' : '继续',
                              ),
                            ),
                          if (!queue.busy(job) &&
                              job.status != TaskStatus.waiting)
                            TextButton(
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (c) => AlertDialog(
                                    title: const Text('移除下载？'),
                                    content: const Text(
                                      '移除此任务和已下载的本机副本，保留收藏与观看进度。',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(c),
                                        child: const Text('取消'),
                                      ),
                                      FilledButton(
                                        onPressed: () => Navigator.pop(c, true),
                                        child: const Text('移除'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm == true && context.mounted) {
                                  try {
                                    await queue.remove(job);
                                  } catch (_) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text('移除失败，请确认文件未被占用。'),
                                            ),
                                          );
                                    }
                                  }
                                }
                              },
                              child: const Text('移除'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
    ),
  );
}

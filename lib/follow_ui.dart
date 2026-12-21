import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'follow.dart';
import 'library.dart';
import 'theme.dart';

class FollowActions extends StatelessWidget {
  const FollowActions(this.lib, this.work, {super.key, required this.favorite});
  final Library lib;
  final Binding work;
  final Widget favorite;

  @override
  Widget build(BuildContext context) {
    final saved = lib.favorites.containsKey(work.work);
    final statusButton = saved
        ? PopupMenuButton<WatchStatus>(
            tooltip: '切换追番状态',
            initialValue: lib.statusOf(work.work),
            onSelected: (status) => lib.setWatchStatus(work, status),
            itemBuilder: (_) => [
              for (final s in WatchStatus.values)
                PopupMenuItem(
                  value: s,
                  child: Row(
                    children: [
                      if (lib.statusOf(work.work) == s)
                        Icon(Icons.check_rounded, size: 18, color: context.mint)
                      else
                        const SizedBox(width: 18),
                      const SizedBox(width: 8),
                      Text(s.label),
                    ],
                  ),
                ),
            ],
            child: IgnorePointer(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () {},
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(lib.statusOf(work.work).label),
                    const SizedBox(width: 2),
                    const Icon(Icons.arrow_drop_down_rounded, size: 18),
                  ],
                ),
              ),
            ),
          )
        : null;
    if (work.local) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [favorite, ?statusButton],
      );
    }
    final follow = lib.follows[work.work];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        favorite,
        ?statusButton,
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
          icon: Icon(follow == null ? Icons.add : Icons.check),
          label: Text(follow == null ? '追更' : '已追更'),
          onPressed: () => lib.setFollowing(work, follow == null),
        ),
        if (follow != null) _ReminderButton(lib, follow),
      ],
    );
  }
}

class _ReminderButton extends StatelessWidget {
  const _ReminderButton(this.lib, this.follow);
  final Library lib;
  final Follow follow;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: follow.notify ? '关闭首页提醒' : '开启首页提醒',
    icon: Icon(
      follow.notify
          ? Icons.notifications_active_outlined
          : Icons.notifications_off_outlined,
      color: follow.notify ? context.mint : context.muted,
    ),
    onPressed: () => lib.setNotifications(follow.id, !follow.notify),
  );
}

class FollowCard extends StatelessWidget {
  const FollowCard(this.lib, this.status, {super.key, required this.onTap});
  final Library lib;
  final FollowStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final follow = status.follow;
    final work = follow.ref;
    final news = [
      if (status.today) '今日播出',
      if (status.updates.length == 1) '新增 ${status.updates.single.label}',
      if (status.updates.length > 1) '新增 ${status.updates.length} 集',
    ];
    final progress = [
      if (status.available == 0) '暂无正片资源' else '已有资源 ${status.available} 集',
      if (status.unwatched > 0) '尚未观看 ${status.unwatched} 集',
      if (status.inProgress > 0) '观看中 ${status.inProgress} 集',
      if (status.available > 0 && status.unwatched + status.inProgress == 0)
        '全部看完',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: context.panel,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(
                work.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      if (work.year != null) '${work.year}',
                      if (follow.id.startsWith('bgm:'))
                        'Bangumi #${follow.id.substring(4)}'
                      else
                        work.sourceName,
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: context.muted),
                  ),
                  if (news.isNotEmpty)
                    Text(
                      news.join(' · '),
                      style: TextStyle(color: context.mint),
                    ),
                  Text(
                    progress.join(' · '),
                    style: TextStyle(color: context.muted),
                  ),
                ],
              ),
              trailing: _ReminderButton(lib, follow),
              onTap: onTap,
            ),
            if (status.updates.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: TextButton.icon(
                  icon: const Icon(Icons.done_all, size: 18),
                  label: const Text('标为已读'),
                  onPressed: () => lib.markUpdatesRead(work.work),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

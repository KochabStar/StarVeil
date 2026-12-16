import 'catalog.dart';

/// 按正片条目标识保存首次发现时间，换线路、停用再启用都不重复提醒。
class Follow {
  Follow(
    this.ref, {
    this.notify = true,
    this.firstSeen = const {},
    this.unread = const {},
  });

  final Binding ref;
  String get id => ref.work;
  final bool notify;
  final Map<String, int> firstSeen;
  final Set<String> unread;

  factory Follow.fromJson(Json data) => Follow(
    Binding(data['work']),
    notify: data['notify'],
    firstSeen: Map<String, int>.from(data['firstSeen']),
    unread: Set<String>.from(data['unread']),
  );

  Json get json => {
    'work': ref.snapshot,
    'notify': notify,
    'firstSeen': firstSeen,
    'unread': unread.toList(),
  };

  Follow discover(Iterable<String> items, {bool baseline = false}) {
    final added = items.where((id) => !firstSeen.containsKey(id)).toSet();
    if (added.isEmpty) return this;
    final now = DateTime.now().millisecondsSinceEpoch;
    return Follow(
      ref,
      notify: notify,
      firstSeen: {...firstSeen, for (final id in added) id: now},
      unread: baseline || !notify ? unread : {...unread, ...added},
    );
  }

  Follow clearUpdates({bool? notify}) =>
      Follow(ref, notify: notify ?? this.notify, firstSeen: firstSeen);
}

/// 可用性来自当前目录，观看状态来自历史，两者都不由放送表推断。
class FollowStatus {
  const FollowStatus({
    required this.follow,
    required this.today,
    required this.available,
    required this.unwatched,
    required this.inProgress,
    required this.updates,
  });

  final Follow follow;
  final bool today;
  final int available, unwatched, inProgress;
  final List<Binding> updates;

  bool get remind => follow.notify && (today || updates.isNotEmpty);
  int get lastUpdate => updates.fold(0, (latest, episode) {
    final time = follow.firstSeen[episode.item]!;
    return time > latest ? time : latest;
  });
}

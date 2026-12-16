import 'package:flutter/foundation.dart' show listEquals;

import 'bangumi.dart';
import 'catalog.dart';
import 'library.dart';

typedef _Chapter = ({int id, int status});
typedef MatchedEpisode = ({Binding line, int chapter});

int? _number(Object? value) {
  if (value is! num || !value.isFinite || value < 1 || value != value.toInt()) {
    return null;
  }
  return value.toInt();
}

// 同一集号、章节 ID 均须唯一。两个编号互相冲突时，两边都不能拿来匹配。
Map<int, _Chapter> _chapters(int subject, List<Json> rows) {
  final result = <int, _Chapter>{};
  final ids = <int>{}, repeated = <int>{}, blocked = <int>{};
  for (final row in rows) {
    final ep = row['episode'];
    if (ep is! Json || ep['type'] != 0) continue;
    final id = ep['id'], status = row['type'];
    final sort = _number(ep['sort']);
    final number = ep['ep'] == null ? sort : _number(ep['ep']);
    if (id is int && !ids.add(id)) repeated.add(id);
    if (id is! int ||
        id <= 0 ||
        status is! int ||
        status < 0 ||
        status > 3 ||
        ep['subject_id'] != null && ep['subject_id'] != subject ||
        sort == null ||
        number != sort ||
        result.containsKey(sort)) {
      if (sort != null) blocked.add(sort);
      if (number != null) blocked.add(number);
      continue;
    }
    result[sort] = (id: id, status: status);
  }
  result.removeWhere(
    (n, ep) => blocked.contains(n) || repeated.contains(ep.id),
  );
  return result;
}

enum CloudChange { none, wish, watching, startWatching, episodes }

class SyncPreview {
  SyncPreview._({
    required this.account,
    required this.id,
    required this.collection,
    required this.addFavorite,
    required this.addFollow,
    required this.change,
    required this.downloads,
    required this.uploads,
    required this.skipped,
  });

  final BangumiAccount account;
  final int id;
  final CollectionEntry collection;
  final bool addFavorite, addFollow;
  final CloudChange change;
  final List<MatchedEpisode> downloads, uploads;
  final Map<String, int> skipped;

  bool get canImport => addFavorite || addFollow || downloads.isNotEmpty;

  bool _sameChanges(SyncPreview next) {
    List<(String, int)> keys(List<MatchedEpisode> items) => [
      for (final e in items) (e.line.item, e.chapter),
    ];
    return account == next.account &&
        id == next.id &&
        collection.type == next.collection.type &&
        collection.private == next.collection.private &&
        addFavorite == next.addFavorite &&
        addFollow == next.addFollow &&
        change == next.change &&
        listEquals(keys(downloads), keys(next.downloads)) &&
        listEquals(keys(uploads), keys(next.uploads));
  }
}

class BangumiSync {
  BangumiSync(this.lib);
  final Library lib;

  BangumiAccount get _account {
    final account = lib.account;
    if (account == null || lib.private) {
      throw const FormatException('请先连接 Bangumi 账号');
    }
    return account;
  }

  /// 只列出用户有意保留的作品，不从搜索缓存或标题推断收藏关系。
  List<Binding> get localWorks => {
    for (final b in [
      ...lib.recent.map((w) => w.line),
      ...lib.favorites.values,
      ...lib.follows.values.map((f) => f.ref),
    ])
      if (b.work.startsWith('bgm:')) b.work: b,
  }.values.toList();

  Future<SyncPreview> compare(Binding ref) async {
    final account = _account;
    final id = ref.work.startsWith('bgm:')
        ? int.tryParse(ref.work.substring(4))
        : null;
    if (id == null || id <= 0 || ref.work != 'bgm:$id') {
      throw const FormatException('作品未绑定有效的 Bangumi 编号');
    }
    var entry = await account.collection(id, ref);
    if (entry == null) {
      // 收藏接口的 404 也可能代表无权查看，先核实条目身份再展示创建选项。
      final subject = await lib.bangumi.subject(
        id,
        refresh: true,
        persist: false,
      );
      if (subject.offline) throw const FormatException('无法在线核实条目，请稍后重试');
      entry = CollectionEntry(subject.data.reference, 0, true);
    }
    final chapters =
        entry.type == 0 ||
            !lib.episodes(ref).any((e) => e.info.kind == 'regular')
        ? <int, _Chapter>{}
        : _chapters(id, await account.episodes(id));
    if (_account != account) throw const FormatException('账号已变更');

    final following = lib.follows.containsKey(ref.work);
    final episodes = lib.episodes(ref);
    final seasons = {
      for (final e in episodes)
        if (e.info.kind == 'regular') e.info.season,
    };
    final skipped = <String, int>{};
    void skip(String reason) =>
        skipped.update(reason, (n) => n + 1, ifAbsent: () => 1);
    final downloads = <MatchedEpisode>[], uploads = <MatchedEpisode>[];
    for (final local in episodes) {
      final line = local.info;
      if (line.kind != 'regular') {
        skip('非正片');
        continue;
      }
      if (entry.type == 0) continue;
      final chapter = chapters[line.number];
      if (seasons.length != 1 || chapter == null) {
        skip('跨季、缺集或章节编号不唯一');
        continue;
      }
      final watch = lib.history[local.id];
      final binding = watch?.line ?? line;
      if (binding.pending ||
          binding.item != local.id ||
          !lib.hasValidSeriesLink(binding)) {
        skip('来源关联待核对');
        continue;
      }
      if (chapter.status == 2) {
        if (watch == null && local.lines.isNotEmpty) {
          downloads.add((line: line, chapter: chapter.id));
        } else if (watch != null && !watch.done) {
          skip('保留本机续播位置');
        }
      } else if (watch?.done == true) {
        if (entry.type == 3 && chapter.status != 3) {
          uploads.add((line: line, chapter: chapter.id));
        } else {
          skip('保留云端收藏状态');
        }
      }
    }
    final watching =
        following ||
        lib.history.values.any(
          (w) =>
              w.line.work == ref.work &&
              w.line.kind == 'regular' &&
              lib.hasValidSeriesLink(w.line),
        );
    final change = switch (entry.type) {
      0 => watching ? CloudChange.watching : CloudChange.wish,
      1 when watching => CloudChange.startWatching,
      3 when uploads.isNotEmpty => CloudChange.episodes,
      _ => CloudChange.none,
    };
    return SyncPreview._(
      account: account,
      id: id,
      collection: entry,
      addFavorite:
          entry.type >= 1 &&
          entry.type <= 3 &&
          !lib.favorites.containsKey(ref.work),
      addFollow: entry.type == 3 && !following,
      change: change,
      downloads: List.unmodifiable(downloads),
      uploads: List.unmodifiable(uploads),
      skipped: Map.unmodifiable(skipped),
    );
  }

  // 确认后重新核对账号、双方状态和章节映射。每次操作最多一次远端写入。
  Future<void> apply(SyncPreview preview, {required bool upload}) async {
    if (_account != preview.account) throw const FormatException('账号已变更，请重新预览');
    final latest = await compare(preview.collection.ref);
    if (!preview._sameChanges(latest) || _account != preview.account) {
      throw const FormatException('本机或云端状态已变更，请重新预览');
    }
    final account = latest.account;
    if (!upload) {
      if (!latest.canImport) return;
      lib.importBangumi(
        account,
        latest.collection.ref,
        favorite: latest.addFavorite,
        follow: latest.addFollow,
        watched: latest.downloads.map((e) => e.line),
      );
      return;
    }
    switch (latest.change) {
      case CloudChange.wish:
      case CloudChange.watching:
        await account.addCollection(
          latest.id,
          watching: latest.change == CloudChange.watching,
        );
      case CloudChange.startWatching:
        await account.startWatching(latest.id);
      case CloudChange.episodes:
        await account.markWatched(
          latest.id,
          latest.uploads.map((e) => e.chapter).toList(),
        );
      case CloudChange.none:
        return;
    }
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'downloads.dart';
import 'enhancement.dart';
import 'playback_options.dart';
import 'player_gestures.dart';
import 'rule_debug.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:sqlite3/sqlite3.dart';

import 'backup.dart';
import 'backup_store.dart';
import 'bangumi.dart';
import 'catalog.dart';
import 'danmaku.dart';
import 'follow.dart';
import 'placeholder_card.dart';
import 'series_match.dart';
import 'series_title.dart';
import 'theme.dart';

export 'player_gestures.dart' show DoubleTapMode, longPressRates;

enum WatchStatus {
  watching('在看'),
  wish('想看'),
  watched('看过'),
  onHold('搁置'),
  dropped('抛弃');

  const WatchStatus(this.label);
  final String label;

  static WatchStatus? parse(Object? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

class Watch {
  Watch(this.item, this.line, this.position, this.duration, this.done);
  final String item;
  final Binding line;
  final Duration position, duration;
  final bool done;
  Json get json => {
    'item': item,
    'line': line.snapshot,
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
    'done': done,
  };
  factory Watch.fromJson(Json data) => Watch(
    data['item'],
    Binding(data['line']),
    Duration(milliseconds: data['position']),
    Duration(milliseconds: data['duration']),
    data['done'],
  );
}

class Library extends ChangeNotifier {
  Library(
    this.db, {
    PublicRequest? bangumiRequest,
    this._accountRequest,
    this.shaderDirectory,
    Directory? downloadDir,
    bool allowLoopback = false,
  }) : bangumi = Bangumi(db, request: bangumiRequest) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS library (category TEXT, id TEXT, data TEXT NOT NULL, PRIMARY KEY(category,id))',
    );
    _loadRecords();
    downloads = DownloadQueue(
      db,
      downloadDir,
      _resolveDownload,
      allowLoopback: allowLoopback,
      cacheComments: cacheComments,
    );
    downloads.addListener(_downloadChanged);
    _copyCount = downloads.copies.length;
    _observeEpisodes(active);
    _refreshSchedule();
  }

  late final backupStore = BackupStore(db, _reloadAfterRestore);

  void _reloadAfterRestore() {
    favorites.clear();
    follows.clear();
    history.clear();
    preferred.clear();
    playbackOptions.clear();
    commentMatches.clear();
    commentStyle = CommentStyle();
    links.clear();
    seriesLinks.clear();
    subscriptions.clear();
    repositories.clear();
    _loadRecords(restored: true);
    _invalidateHistoryIndex();
    remote.removeWhere((_, b) => !hasValidSeriesLink(b));
    _refreshSchedule();
    notifyListeners();
  }

  void _loadRecords({bool restored = false}) {
    for (final row in db.select(
      "SELECT * FROM library WHERE category!='restorePoint' ORDER BY rowid",
    )) {
      if (restored && !backupCategories.containsKey(row['category'])) continue;
      final id = row['id'] as String;
      final value = jsonDecode(row['data']);
      switch (row['category']) {
        case 'video':
          videos[id] = Binding.local(id, value);
        case 'device':
          if (id == 'upscale') upscale = UpscaleMode.parse(value);
          if (id == 'hardwareDecode') hardwareDecode = value != false;
          if (id == 'backgroundAudio') backgroundAudio = value == true;
          if (id == 'pauseOnHeadphoneDisconnect') {
            pauseOnHeadphoneDisconnect = value != false;
          }
          if (id == 'cacheComments') cacheComments = value != false;
          if (id == 'dark') dark.value = value != false;
          if (id == 'oledDark') oledDark = value == true;
          if (id == 'themeAccent') themeAccent = ThemeAccent.parse(value);
          if (id == 'externalPlayerPath' && value is String) {
            externalPlayerPath = value;
          }
          if (id == 'largePosters') largePosters = value == true;
          if (id == 'showWindowControls') showWindowControls = value == true;
          if (id == 'placeholderStyle') {
            placeholderStyle = PosterPlaceholderStyle.parse(value);
          }
          if (id == 'customPlaceholderPath' && value is String) {
            customPlaceholderPath = value;
          }
          if (id == 'startTab' &&
              value is int &&
              value >= 0 &&
              value < tabLabels.length) {
            startTab = value;
          }
          if (id == 'seekSeconds' &&
              value is int &&
              seekChoices.contains(value)) {
            seekSeconds = value;
          }
          if (id == 'longPressRate' && value is num && longPressRates.contains(value)) {
            longPressRate = value.toDouble();
          }
          if (id == 'longPressHaptic' && value is bool) longPressHaptic = value;
          if (id == 'doubleTapMode') {
            doubleTapMode = DoubleTapMode.values.where((mode) => mode.name == value).firstOrNull ??
                DoubleTapMode.playPauseAndSeek;
          }
          if (id == 'playback') defaults = PlaybackOptions.fromJson(value);
        case 'playbackOptions':
          playbackOptions[id] = PlaybackOptions.fromJson(value);
        case 'danmakuStyle':
          commentStyle = CommentStyle.fromJson(value);
        case 'danmakuMatch':
          commentMatches[id] = EpisodeMatch(
            value['id'],
            value['series'],
            value['episode'],
          );
        case 'source':
          // 旧规则可能不满足新版校验。保留原文供修正，不影响其余片库。
          try {
            sources[id] = Source.parse(row['data']);
          } on FormatException {
            incompatibleSources[id] = value;
          }
        case 'seriesLink':
          seriesLinks[id] = value;
        case 'unlinkedSeries':
          _unlinkedSeries[id] = value;
        case 'subscription':
          subscriptions[id] = Uri.parse(value);
        case 'repository':
          repositories.add(Uri.parse(value));
        case 'backup':
          backups[id] = value;
        case 'off':
          disabled.add(id);
        case 'favorite':
          favorites[id] = Binding(value);
        case 'status':
          final parsed = WatchStatus.parse(value);
          if (parsed != null) statuses[id] = parsed;
        case 'follow':
          follows[id] = Follow.fromJson(value);
        case 'watch':
          history[id] = Watch.fromJson(value);
        case 'link':
          links[id] = value;
        case 'preference':
          preferred[id] = value;
      }
    }
  }

  int _copyCount = 0;
  late final DownloadQueue downloads;
  final Directory? shaderDirectory;
  UpscaleMode upscale = UpscaleMode.off;
  bool hardwareDecode = true,
      cacheComments = true,
      largePosters = false,
      showWindowControls = false,
      oledDark = false;
  ThemeAccent themeAccent = ThemeAccent.mint;
  String externalPlayerPath = '';
  PosterPlaceholderStyle placeholderStyle = PosterPlaceholderStyle.skeleton;
  String customPlaceholderPath = '';
  static const tabLabels = ['首页', '搜索', '片库', '我的'];
  final dark = ValueNotifier(true);
  final appearance = ValueNotifier<int>(0);

  void _notifyAppearance() => appearance.value++;

  void setDark(bool enabled) {
    _write('device', 'dark', enabled);
    dark.value = enabled;
    _notifyAppearance();
  }

  void setOledDark(bool enabled) {
    _write('device', 'oledDark', enabled);
    oledDark = enabled;
    _notifyAppearance();
    notifyListeners();
  }

  void setThemeAccent(ThemeAccent accent) {
    _write('device', 'themeAccent', accent.name);
    themeAccent = accent;
    _notifyAppearance();
    notifyListeners();
  }

  void setExternalPlayerPath(String path) {
    _write('device', 'externalPlayerPath', path);
    externalPlayerPath = path;
    notifyListeners();
  }

  static const seekChoices = [5, 10, 15, 30];
  int startTab = 0, seekSeconds = 10;
  double longPressRate = 2.0;
  bool longPressHaptic = true;
  bool backgroundAudio = false;
  bool pauseOnHeadphoneDisconnect = true;
  DoubleTapMode doubleTapMode = DoubleTapMode.playPauseAndSeek;

  void setStartTab(int tab) {
    _write('device', 'startTab', tab);
    startTab = tab;
    notifyListeners();
  }

  void setLargePosters(bool large) {
    _write('device', 'largePosters', large);
    largePosters = large;
    notifyListeners();
  }

  void setShowWindowControls(bool show) {
    _write('device', 'showWindowControls', show);
    showWindowControls = show;
    _notifyAppearance();
    notifyListeners();
  }

  void setPlaceholderStyle(PosterPlaceholderStyle style) {
    _write('device', 'placeholderStyle', style.name);
    placeholderStyle = style;
    _notifyAppearance();
    notifyListeners();
  }

  void setCustomPlaceholderPath(String path) {
    _write('device', 'customPlaceholderPath', path);
    customPlaceholderPath = path;
    _notifyAppearance();
    notifyListeners();
  }

  void setCacheComments(bool enabled) {
    _write('device', 'cacheComments', enabled);
    downloads.cacheComments = cacheComments = enabled;
    notifyListeners();
  }

  void setSeekSeconds(int seconds) {
    _write('device', 'seekSeconds', seconds);
    seekSeconds = seconds;
    notifyListeners();
  }

  void setLongPressRate(double rate) {
    if (!longPressRates.contains(rate)) return;
    if (!private) _write('device', 'longPressRate', rate);
    longPressRate = rate;
    notifyListeners();
  }

  void setLongPressHaptic(bool enabled) {
    if (!private) _write('device', 'longPressHaptic', enabled);
    longPressHaptic = enabled;
    notifyListeners();
  }

  void setDoubleTapMode(DoubleTapMode mode) {
    if (!private) _write('device', 'doubleTapMode', mode.name);
    doubleTapMode = mode;
    notifyListeners();
  }

  PlaybackOptions defaults = const PlaybackOptions();
  final playbackOptions = <String, PlaybackOptions>{};

  void setBackgroundAudio(bool enabled) {
    if (!private) _write('device', 'backgroundAudio', enabled);
    backgroundAudio = enabled;
    notifyListeners();
  }

  void setPauseOnHeadphoneDisconnect(bool enabled) {
    if (!private) _write('device', 'pauseOnHeadphoneDisconnect', enabled);
    pauseOnHeadphoneDisconnect = enabled;
    notifyListeners();
  }

  void setUpscale(UpscaleMode mode) {
    _write('device', 'upscale', mode.name);
    upscale = mode;
    notifyListeners();
  }

  void setHardwareDecode(bool enabled) {
    _write('device', 'hardwareDecode', enabled);
    hardwareDecode = enabled;
    notifyListeners();
  }

  void setDefaults(PlaybackOptions options) {
    if (private) return;
    _write('device', 'playback', options.data);
    defaults = options;
    notifyListeners();
  }

  PlaybackOptions optionsFor(String group) =>
      playbackOptions[group] ?? defaults;

  void setPlaybackOptions(String group, PlaybackOptions options) {
    if (private) return;
    playbackOptions[group] = options;
    _write('playbackOptions', group, options.data);
  }

  void _downloadChanged() {
    final count = downloads.copies.length;
    if (count == _copyCount) return;
    _copyCount = count;
    _observeEpisodes(downloads.copies);
    notifyListeners();
  }

  Future<String> address(Binding b) async {
    if (b.local || b.offline) return Uri.file(b.url).toString();
    if (disabled.contains(b.source)) throw const FormatException('来源已停用');
    if (incompatibleSources.containsKey(b.source)) {
      throw const FormatException('请先在规则设置中修正此来源');
    }
    final source = sources[b.source];
    if (source == null || source.rule == null) return b.url;
    void checkSourceVersion() {
      if (!current(source)) throw const FormatException('来源已更改，请重新选择线路');
    }

    final address = await source.rule!.resolve(b, (request) async {
      checkSourceVersion();
      final body = await readRule(request);
      checkSourceVersion();
      return body;
    });
    checkSourceVersion();
    return address;
  }

  Future<Binding> _resolveDownload(Binding ref) async {
    Binding? find() =>
        active.where((b) => !b.offline && b.key == ref.key).firstOrNull;
    var current = find();
    if (current == null && await refresh(ref)) {
      current = find();
    }
    if (current == null) throw const FormatException('请启用来源并刷新分集后重试');
    final url = await address(current);
    return Binding({...current.data, 'url': url});
  }

  final Database db;
  final Bangumi bangumi;
  final AccountRequest? _accountRequest;
  BangumiAccount? _account;
  BangumiAccount? get account => _account;
  int _login = 0;

  Future<void> connectBangumi(String token) async {
    if (private || _closed) throw const FormatException('当前无法连接账号');
    final ticket = ++_login;
    final next = await BangumiAccount.connect(token, request: _accountRequest);
    if (_closed || private || ticket != _login) {
      next.close();
      return;
    }
    _account?.close();
    _account = next;
    notifyListeners();
  }

  void disconnectBangumi() {
    _login++;
    _account?.close();
    _account = null;
    notifyListeners();
  }

  DandanClient? dandan;
  CommentStyle commentStyle = CommentStyle();
  final commentMatches = <String, EpisodeMatch>{};

  void saveCommentStyle(CommentStyle style) {
    if (private) return;
    _write('danmakuStyle', 'default', style.data);
    commentStyle = CommentStyle.fromJson(style.data);
  }

  void matchComments(String item, EpisodeMatch? match) {
    if (private) return;
    _write(
      'danmakuMatch',
      item,
      match == null
          ? null
          : {'id': match.id, 'series': match.series, 'episode': match.episode},
    );
    if (match == null) {
      commentMatches.remove(item);
    } else {
      commentMatches[item] = match;
    }
  }

  final sources = <String, Source>{};
  final incompatibleSources = <String, Json>{};
  final disabled = <String>{};
  final seriesLinks = <String, Json>{};
  final _unlinkedSeries = <String, String>{};
  final subscriptions = <String, Uri>{};
  final repositories = <Uri>{};
  final backups = <String, Json>{};
  final checks = <String, String>{};
  final health = <String, SourceHealth>{};
  final _checkTickets = <String, Object>{};
  bool _closed = false;
  final remote = <String, Binding>{};
  final favorites = <String, Binding>{};
  final statuses = <String, WatchStatus>{};
  final follows = <String, Follow>{};
  final history = <String, Watch>{};
  final links = <String, String>{};
  final preferred = <String, String>{};
  bool private = false;
  void _write(String category, String id, Object? value) {
    if (value == null) {
      db.execute('DELETE FROM library WHERE category=? AND id=?', [
        category,
        id,
      ]);
    } else {
      db.execute('INSERT OR REPLACE INTO library VALUES(?,?,?)', [
        category,
        id,
        jsonEncode(value),
      ]);
    }
  }

  final videos = <String, Binding>{};

  void addVideos(Iterable<Binding> files) {
    final added = {
      for (final b in files)
        if (b.local && !videos.containsKey(b.url)) b.url: b,
    };
    if (added.isEmpty) return;
    db.execute('BEGIN');
    try {
      for (final b in added.values) {
        _write('video', b.url, b.title);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    videos.addAll(added);
    notifyListeners();
  }

  void removeVideo(String path) {
    _write('video', path, null);
    videos.remove(path);
    notifyListeners();
  }

  void privacy(bool value) {
    _checkTickets.clear();
    private = value;
    if (value) {
      disconnectBangumi();
    } else {
      // 退出无痕模式时清理内存中的临时搜索/检测缓存与图片缓存。
      remote.removeWhere((_, b) => !hasValidSeriesLink(b));
      checks.clear();
      try {
        PaintingBinding.instance.imageCache.clear();
      } catch (_) {
        // 纯 Dart 单元测试未初始化 Flutter Binding 时忽略。
      }
      notifyListeners();
    }
  }

  void rememberRepository(Uri uri) {
    _write('repository', uri.toString(), uri.toString());
    repositories.add(uri);
    notifyListeners();
  }

  void install(Source source, {Uri? subscription}) {
    final id = source.id;
    final old = sources[id];
    final previous = old == null
        ? null
        : <String, dynamic>{
            'source': old.data,
            'url': subscriptions[id]?.toString(),
          };
    db.execute('BEGIN');
    try {
      if (previous != null) _write('backup', id, previous);
      _write('source', id, source.data);
      _write('subscription', id, subscription?.toString());
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    if (previous != null) backups[id] = previous;
    if (subscription == null) {
      subscriptions.remove(id);
    } else {
      subscriptions[id] = subscription;
    }
    remote.removeWhere((_, line) => line.source == id);
    checks.remove(id);
    _checkTickets.remove(id);
    health.remove(id);
    incompatibleSources.remove(id);
    sources[id] = source;
    if (current(source)) _observeEpisodes(source.items);
    notifyListeners();
  }

  void rollback(String id) {
    final old = backups[id]!;
    install(
      Source.parse(jsonEncode(old['source'])),
      subscription: old['url'] == null ? null : Uri.parse(old['url']),
    );
  }

  bool current(Source s) =>
      !_closed && !disabled.contains(s.id) && sources[s.id] == s;

  RuleDebugger checkSource(
    Source source, {
    ReadRule read = readRule,
    MediaHead? head,
  }) {
    final ticket = Object();
    if (current(source)) _checkTickets[source.id] = ticket;
    bool valid() => current(source) && _checkTickets[source.id] == ticket;
    return RuleDebugger.online(
      source,
      allowed: valid,
      read: read,
      head: head,
      record: (result, elapsed) {
        if (!valid() || private) return;
        (health[source.id] ??= SourceHealth()).record(result, elapsed);
        notifyListeners();
      },
    );
  }

  Future<List<Binding>> searchSource(
    Source s,
    String query, {
    ReadRule read = readRule,
  }) async {
    if (!current(s)) return [];
    final time = Stopwatch()..start();
    try {
      final hits = await s.lookup(query, read: read);
      if (!current(s)) return [];
      checks[s.id] = '搜索成功 · ${time.elapsedMilliseconds} ms';
      return hits.map((hit) {
        final link = seriesLinks[hit.key];
        if (hit.entry &&
            !hit.work.startsWith('bgm:') &&
            link != null &&
            link['origin'] == s.rule?.base.origin) {
          return Binding({
            ...hit.data,
            'work': link['work'],
            'manualKey': hit.key,
            'displaySeason': ?link['displaySeason'],
          });
        }
        return hit;
      }).toList();
    } catch (e) {
      if (current(s)) {
        checks[s.id] = e is RuleAccessException ? e.message : '上次搜索失败';
      }
      rethrow;
    }
  }

  void enable(String id, bool value) {
    _write('off', id, value ? null : true);
    _checkTickets.remove(id);
    if (value) {
      disabled.remove(id);
      _observeEpisodes(sources[id]?.items ?? const []);
      if (!private) {
        _observeEpisodes(remote.values.where((b) => b.source == id));
      }
    } else {
      disabled.add(id);
    }
    notifyListeners();
  }

  WatchStatus statusOf(String work) {
    final explicit = statuses[work];
    if (explicit != null) return explicit;
    _ensureHistoryIndex();
    if (follows.containsKey(work) || _resumeByWork!.containsKey(work)) {
      return WatchStatus.watching;
    }
    if (_doneWorks!.contains(work)) {
      return WatchStatus.watched;
    }
    return WatchStatus.wish;
  }

  void setWatchStatus(Binding work, WatchStatus status) {
    if (private) return;
    if (!favorites.containsKey(work.work)) {
      _write('favorite', work.work, work.snapshot);
      favorites[work.work] = work;
    }
    _write('status', work.work, status.name);
    statuses[work.work] = status;
    notifyListeners();
  }

  void favorite(Binding b) {
    final remove = favorites.containsKey(b.work);
    _write('favorite', b.work, remove ? null : b.snapshot);
    if (remove) {
      favorites.remove(b.work);
      if (statuses.remove(b.work) != null) {
        _write('status', b.work, null);
      }
    } else {
      favorites[b.work] = b;
    }
    notifyListeners();
  }

  void _saveFollow(Follow follow) {
    final id = follow.id;
    _write('follow', id, follow.json);
    follows[id] = follow;
  }

  Follow _newFollow(Binding work) {
    final initial = episodes(work)
        .where((e) => e.info.kind == 'regular' && e.lines.isNotEmpty);
    return Follow(Binding(work.snapshot))
        .discover(initial.map((e) => e.id), baseline: true);
  }

  void setFollowing(Binding work, bool value) {
    if (work.local || follows.containsKey(work.work) == value) return;
    if (value) {
      _saveFollow(_newFollow(work));
    } else {
      _write('follow', work.work, null);
      follows.remove(work.work);
    }
    if (work.work.startsWith('bgm:')) _refreshSchedule();
    notifyListeners();
  }

  void setNotifications(String work, bool value) {
    final follow = follows[work];
    if (follow == null || follow.notify == value) return;
    _saveFollow(follow.clearUpdates(notify: value));
    notifyListeners();
  }

  // 从账号导入只补充缺失记录，已有续播秒数、已看状态及提醒设置始终保留。
  void importBangumi(
    BangumiAccount account,
    Binding ref, {
    required bool favorite,
    required bool follow,
    required Iterable<Binding> watched,
  }) {
    if (_closed ||
        private ||
        account != _account ||
        !ref.work.startsWith('bgm:')) {
      throw const FormatException('账号已变更，请重新预览');
    }
    final addFavorite = favorite && !favorites.containsKey(ref.work);
    final addedFollow = follow && !follows.containsKey(ref.work)
        ? _newFollow(ref)
        : null;
    final additions = {
      for (final b in watched)
        if (b.work == ref.work &&
            b.kind == 'regular' &&
            !history.containsKey(b.item))
          b.item: Watch(b.item, b, Duration.zero, Duration.zero, true),
    };
    db.execute('BEGIN');
    try {
      if (addFavorite) _write('favorite', ref.work, ref.snapshot);
      if (addedFollow != null) _write('follow', ref.work, addedFollow.json);
      for (final w in additions.values) {
        _write('watch', w.item, w.json);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    if (addFavorite) favorites[ref.work] = ref;
    if (addedFollow != null) {
      follows[ref.work] = addedFollow;
      _refreshSchedule();
    }
    history.addAll(additions);
    notifyListeners();
  }

  void markUpdatesRead(String work) {
    final follow = follows[work];
    if (follow == null || follow.unread.isEmpty) return;
    _saveFollow(follow.clearUpdates());
    notifyListeners();
  }

  void _observeEpisodes(Iterable<Binding> lines) {
    if (follows.isEmpty) return;
    final items = <String, Set<String>>{};
    for (final b in lines) {
      if (b.kind != 'regular' || !follows.containsKey(b.work)) continue;
      (items[b.work] ??= {}).add(b.item);
    }
    for (final entry in items.entries) {
      final follow = follows[entry.key]!;
      final updated = follow.discover(entry.value);
      if (updated != follow) _saveFollow(updated);
    }
  }

  // 一次遍历已启用的目录和离线副本，同一集的多条线路只计一次。
  List<FollowStatus> get followStatuses {
    if (follows.isEmpty) return [];
    final byWork = <String, Map<String, Binding>>{};
    for (final b in active) {
      if (!follows.containsKey(b.work)) continue;
      final info = b.pending ? history[links[b.key]]?.line : b;
      if (info == null || info.kind != 'regular' || info.work != b.work) {
        continue;
      }
      (byWork[b.work] ??= {})[info.item] = info;
    }
    return follows.entries.map((entry) {
      final items = byWork[entry.key] ?? const <String, Binding>{};
      final updates = <Binding>[];
      int unwatched = 0, inProgress = 0;
      for (final item in items.entries) {
        final watch = history[item.key];
        if (watch == null) {
          unwatched++;
          if (entry.value.unread.contains(item.key)) updates.add(item.value);
        } else if (!watch.done) {
          inProgress++;
        }
      }
      return FollowStatus(
        follow: entry.value,
        today: _airing?.contains(entry.key) ?? false,
        available: items.length,
        unwatched: unwatched,
        inProgress: inProgress,
        updates: updates,
      );
    }).toList();
  }

  Timer? _scheduleTimer;
  Set<String>? _airing;
  bool get hasSchedule => _airing != null;

  void _refreshSchedule() {
    _scheduleTimer?.cancel();
    _airing = null;
    if (!follows.keys.any((id) => id.startsWith('bgm:'))) return;
    final now = DateTime.now();
    final schedule = bangumi.scheduleAt(now);
    if (schedule == null) return;
    _airing = schedule.works;
    _scheduleTimer = Timer(schedule.until.difference(now), () {
      _refreshSchedule();
      notifyListeners();
    });
  }

  Future<BrowseResult<Map<int, List<Subject>>>> loadCalendar({
    bool refresh = false,
  }) async {
    final result = await bangumi.calendar(refresh: refresh, persist: !private);
    if (!_closed && follows.isNotEmpty) {
      _refreshSchedule();
      notifyListeners();
    }
    return result;
  }

  static const maxRemoteEntries = 4000;

  void cacheResults(List<Binding> results, {bool notify = true}) {
    if (results.isEmpty) return;
    for (final b in results) {
      remote.remove(b.key);
      remote[b.key] = b;
    }
    if (remote.length > maxRemoteEntries) {
      final excess = remote.length - maxRemoteEntries;
      final evict = <String>[];
      for (final entry in remote.entries) {
        if (evict.length >= excess) break;
        if (!hasValidSeriesLink(entry.value)) evict.add(entry.key);
      }
      for (final key in evict) {
        remote.remove(key);
      }
    }
    if (!private) _observeEpisodes(results);
    if (notify) notifyListeners();
  }

  // 只有一次完整、有效的查询才能替换这一来源的分集，失败时保留旧结果。
  void _replaceEpisodes(Source source, Binding ref, List<Binding> matches) {
    remote.removeWhere((_, b) => b.source == source.id && b.work == ref.work);
    cacheResults(matches);
  }

  void bind(Binding unknown, Binding? target) {
    if (!unknown.pending ||
        target != null && (target.work != unknown.work || target.pending)) {
      throw ArgumentError('只能关联同一作品的已确认分集');
    }
    _write('link', unknown.key, target?.item);
    if (target == null) {
      links.remove(unknown.key);
    } else {
      links[unknown.key] = target.item;
    }
    notifyListeners();
  }

  void record(Watch watch, {bool remember = false}) {
    if (private || watch.position <= Duration.zero && !watch.done) return;
    _write('watch', watch.item, watch.json);
    history.remove(watch.item);
    history[watch.item] = watch;
    _invalidateHistoryIndex();
    if (remember) {
      final group = watch.line.group;
      _write('preference', group, watch.line.source);
      preferred[group] = watch.line.source;
    }
    notifyListeners();
  }

  void removeWatch(String item) {
    if (!history.containsKey(item)) return;
    _write('watch', item, null);
    history.remove(item);
    _invalidateHistoryIndex();
    notifyListeners();
  }

  void clearHistory() {
    if (history.isEmpty) return;
    db.execute('DELETE FROM library WHERE category=?', ['watch']);
    history.clear();
    _invalidateHistoryIndex();
    notifyListeners();
  }

  Iterable<Source> get searchable =>
      sources.values.where((s) => s.search != null && !disabled.contains(s.id));

  // 只有用户确认的关联写入片库。
  Future<bool> linkSeries(
    Binding ref,
    Binding entry, {
    ReadRule read = readRule,
  }) async {
    final source = sources[entry.source];
    if (source == null ||
        source.rule == null ||
        !current(source) ||
        !entry.entry ||
        entry.work.startsWith('bgm:') ||
        !ref.work.startsWith('bgm:')) {
      return false;
    }
    final displaySeason =
        source.rule!.data['season'] ??
        titleSeason(ref.title) ??
        entry.displaySeason;
    final linked = Binding({
      ...entry.data,
      'work': ref.work,
      'displaySeason': displaySeason,
      'manualKey': entry.key,
    });
    if (!await refresh(linked, read: read) || !current(source)) return false;
    final record = {
      'work': ref.work,
      'source': source.id,
      'title': entry.title,
      'displaySeason': displaySeason,
      'origin': source.rule!.base.origin,
    };
    _write('seriesLink', entry.key, record);
    if (_unlinkedSeries.remove(entry.key) != null) {
      _write('unlinkedSeries', entry.key, null);
    }
    remote.remove(entry.key);
    seriesLinks[entry.key] = record;
    notifyListeners();
    return true;
  }

  void unlinkSeries(String key) {
    final work = seriesLinks[key]?['work'];
    if (work != null) {
      _unlinkedSeries[key] = work;
      _write('unlinkedSeries', key, work);
    }
    _write('seriesLink', key, null);
    seriesLinks.remove(key);
    remote.removeWhere((_, b) => b.data['manualKey'] == key);
    notifyListeners();
  }

  // 同一站点优先使用已确认的关联和明确的 ID。片名推断只用于本次加载。
  Future<({int matched, int failures})> findEpisodes(
    Binding ref, {
    Source? onlySource,
    String? keyword,
    Future<List<Binding>> Function(Source, String)? lookup,
    ReadRule read = readRule,
    void Function(Binding)? onCandidate,
    void Function(String)? onFailure,
  }) async {
    if (!ref.work.startsWith('bgm:')) return (matched: 0, failures: 0);
    var matched = 0, failures = 0;
    final titles = SeriesTitles(ref);
    final displaySeason = titleSeason(ref.title);
    final targets = searchable
        .where((s) => onlySource == null || s == onlySource)
        .toList();
    await Future.wait(
      targets.map((source) async {
        Future<List<Binding>> search(String query) =>
            lookup?.call(source, query) ??
            searchSource(source, query, read: read);
        final candidates = <Binding>[];
        var step = RuleStep.search;
        void reportFailure(Object error) {
          if (!current(source)) return;
          failures++;
          onFailure?.call(ruleFailureMessage(step, error));
        }

        try {
          final saved = seriesLinks.values
              .where(
                (link) =>
                    link['work'] == ref.work &&
                    link['source'] == source.id &&
                    link['origin'] == source.rule?.base.origin,
              )
              .firstOrNull;
          final query =
              keyword?.trim() ?? (saved?['title'] as String?) ?? ref.title;
          var items = await search(query);
          if (!current(source)) return;
          final fallback = query == ref.title ? titles.fallback : ref.title;
          if (items.isEmpty &&
              keyword == null &&
              source.rule != null &&
              fallback != null) {
            items = await search(fallback);
            if (!current(source)) return;
          }
          final hits = items.where((e) => e.source == source.id).toList();
          final identified = hits.where((e) => e.work == ref.work);
          final manual = identified.where((e) => e.data['manualKey'] != null);
          final selected = (manual.isNotEmpty ? manual : identified).toList();
          candidates.addAll(
            hits.where((e) => e.entry && !e.work.startsWith('bgm:')),
          );
          Binding? inferred;
          if (selected.isEmpty && saved == null) {
            final same = titles.uniqueEntry(
              hits,
              source.rule?.data['season'] as int?,
            );
            if (same != null && _unlinkedSeries[same.key] != ref.work) {
              inferred = same;
              selected.add(Binding({...inferred.data, 'work': ref.work}));
            }
          }
          final matches = <Binding>[];
          step = RuleStep.chapters;
          for (final hit in selected) {
            if (!hit.entry) {
              matches.add(hit);
              continue;
            }
            final entry =
                displaySeason == null || source.rule?.data['season'] != null
                ? hit
                : Binding({...hit.data, 'displaySeason': displaySeason});
            matches.addAll(await source.expand(entry, read: read));
            if (!current(source) || !hasValidSeriesLink(hit)) return;
          }
          if (matches.isNotEmpty) {
            _replaceEpisodes(source, ref, matches);
            matched += matches.length;
            if (inferred != null) candidates.remove(inferred);
          }
        } on Exception catch (e) {
          reportFailure(e);
        } on TypeError catch (e) {
          reportFailure(e);
        } finally {
          if (current(source) && onCandidate != null) {
            candidates.forEach(onCandidate);
          }
        }
      }),
    );
    return (matched: matched, failures: failures);
  }

  bool hasValidSeriesLink(Binding ref) {
    final key = ref.data['manualKey'];
    if (key == null) return true;
    final link = seriesLinks[key];
    return link != null &&
        link['work'] == ref.work &&
        link['source'] == ref.source &&
        link['origin'] == sources[ref.source]?.rule?.base.origin;
  }

  // 搜索所得的目录条目只在选中后请求分集，不能直接交给播放器。
  Future<bool> refresh(
    Binding ref, {
    ReadRule read = readRule,
    void Function(RuleAccessException)? onAccess,
  }) async {
    final source = sources[ref.source];
    if (source == null || source.search == null || !current(source)) {
      return false;
    }
    if (!ref.entry && !hasValidSeriesLink(ref)) return false;
    try {
      List<Binding> matches;
      if (source.rule != null && ref.data['ref'] != null) {
        final entry = Binding({...ref.data, 'kind': 'entry'});
        matches = await source.expand(entry, read: read);
      } else {
        final hits = await searchSource(source, ref.title, read: read);
        matches = [];
        for (final hit in hits.where((b) => b.work == ref.work)) {
          if (!current(source)) return false;
          matches.addAll(
            hit.entry ? await source.expand(hit, read: read) : [hit],
          );
        }
      }
      if (matches.isEmpty || !current(source)) return false;
      _replaceEpisodes(source, ref, matches);
      return true;
    } on RuleAccessException catch (e) {
      if (current(source)) onAccess?.call(e);
      return false;
    } on Exception {
      return false;
    } on TypeError {
      return false;
    }
  }

  List<Watch>? _recentCache;
  Watch? _latestResume;
  Map<String, Watch>? _resumeByWork;
  Set<String>? _doneWorks;
  int _historyIndexVersion = -1;
  int _historyMutationCounter = 0;

  void _invalidateHistoryIndex() {
    _historyMutationCounter++;
    _recentCache = null;
    _latestResume = null;
    _resumeByWork = null;
    _doneWorks = null;
  }

  void _ensureHistoryIndex() {
    if (_historyIndexVersion == _historyMutationCounter &&
        _recentCache != null &&
        _resumeByWork != null &&
        _doneWorks != null) {
      return;
    }
    final list = history.values.toList().reversed.toList(growable: false);
    final byWork = <String, Watch>{};
    final doneSet = <String>{};
    Watch? firstUnfinished;
    for (final w in list) {
      if (w.done) {
        doneSet.add(w.line.work);
      } else {
        firstUnfinished ??= w;
        byWork.putIfAbsent(w.line.work, () => w);
      }
    }
    _recentCache = list;
    _latestResume = firstUnfinished;
    _resumeByWork = byWork;
    _doneWorks = doneSet;
    _historyIndexVersion = _historyMutationCounter;
  }

  List<Watch> get recent {
    _ensureHistoryIndex();
    return _recentCache!;
  }

  Watch? resume([String? work]) {
    _ensureHistoryIndex();
    return work == null ? _latestResume : _resumeByWork![work];
  }
  Iterable<Binding> get active sync* {
    yield* downloads.copies;
    for (final s in sources.values) {
      if (!disabled.contains(s.id)) yield* s.items;
    }
    yield* remote.values.where((b) => !disabled.contains(b.source));
  }

  List<Binding> get works => {
    for (final b in [
      ...follows.values.map((f) => f.ref),
      ...favorites.values,
      ...history.values.map((r) => r.line),
      ...active,
    ])
      b.work: b,
  }.values.toList();
  List<Episode> episodes(Binding work) {
    final info = <String, Binding>{};
    final groups = <String, List<Binding>>{};
    for (final w in history.values.where((w) => w.line.work == work.work)) {
      if (!w.line.pending) info[w.item] = w.line;
    }
    final all = work.local
        ? [work]
        : active.where((b) => !b.entry && b.work == work.work).toList();
    for (final b in all.where((b) => !b.pending)) {
      info[b.item] = b;
      (groups[b.item] ??= []).add(b);
    }
    for (final b in all.where((b) => b.pending)) {
      final id = links[b.key];
      if (id != null && info.containsKey(id)) (groups[id] ??= []).add(b);
    }
    final list = info.values
        .map((b) => Episode(b, groups[b.item] ?? []))
        .toList();
    list.sort((a, b) {
      final x = a.info, y = b.info;
      if (x.season != y.season) return x.season.compareTo(y.season);
      if (x.kind != y.kind) return x.kind.compareTo(y.kind);
      return x.number.compareTo(y.number);
    });
    return list;
  }

  @override
  void dispose() {
    _closed = true;
    _account?.close();
    _account = null;
    _scheduleTimer?.cancel();
    dark.dispose();
    appearance.dispose();
    downloads.dispose();
    bangumi.close();
    db.close();
    super.dispose();
  }
}

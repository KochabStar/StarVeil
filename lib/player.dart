import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import 'comment_panel.dart';
import 'danmaku.dart';
import 'danmaku_overlay.dart';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'catalog.dart';
import 'download_ui.dart';
import 'enhancement.dart';
import 'playback_options.dart';
import 'library.dart';
import 'site_browser.dart';
import 'site_player.dart';
import 'theme.dart';
import 'video_page.dart';
import 'window_frame.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage(
    this.lib,
    this.episode, {
    super.key,
    this.fromSite,
    this.resolvedSite,
  });
  final Library lib;
  final Episode episode;
  final ({Binding line, Uri media})? fromSite;
  final ({Binding line, ResolvedMedia media})? resolvedSite;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  Library get lib => widget.lib;
  late Episode episode = widget.episode;
  late List<Episode> episodes;
  Player? player;
  VideoController? controller;
  Binding? line;
  Binding? original;
  Duration position = Duration.zero,
      total = Duration.zero,
      originalPosition = Duration.zero;
  Duration? dragging;
  bool ready = false, done = false, failed = false, manual = false;
  String? ruleFailure;
  Source? site;
  NativeMediaResolver? resolving;
  ({UnresolvedVideoPage page, Binding line})? webPage;
  int session = 0;
  final attempted = <String>{};
  final subscriptions = <StreamSubscription>[];
  Timer? timer, timeout;
  bool get trial => original != null;
  Episode? get next => adjacent(episode, episodes);
  late PlaybackOptions options;
  PreparedVideo? prepared;
  late UpscaleMode preferredMode = lib.upscale;
  UpscaleMode loadedMode = UpscaleMode.off;
  Size? outputSize;
  Timer? resizeTimer;
  bool triedPreload = false,
      applyingShader = false,
      skipCredits = true,
      foreground = true,
      panelOpen = true,
      fullPanelOpen = false,
      gridView = true;
  int panelTab = 0;
  String? selectedGroup;
  String? toast;
  Timer? toastTimer;
  final episodeScroll = ScrollController();
  Timer? autoTimer;

  void discardPrepared() {
    final item = prepared;
    prepared = null;
    if (item != null) unawaited(item.dispose());
  }

  Future<void> prefetch() async {
    final ep = next;
    if (ep == null ||
        triedPreload ||
        lib.private ||
        trial ||
        !options.preload ||
        !foreground) {
      return;
    }
    triedPreload = true;
    final b = candidates(
      ep,
      lib.history[ep.id]?.line,
      lib.preferred[ep.info.group],
    ).firstOrNull;
    if (b == null || b.offline || b.local) return;
    final pending = PreparedVideo(b, hardwareDecode: lib.hardwareDecode);
    prepared = pending;
    try {
      await pending.prepare(lib.address).timeout(const Duration(seconds: 18));
    } catch (_) {
      if (prepared == pending) discardPrepared();
    }
  }

  void finish({bool credits = false}) {
    if (!ready || done || trial && credits) return;
    if (credits) player?.pause();
    setState(() {
      done = true;
      position = total;
    });
    save();
    final following = next, token = session;
    if (!options.autoplay ||
        trial ||
        following == null ||
        !foreground ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    autoTimer?.cancel();
    autoTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          session == token &&
          done &&
          foreground &&
          ModalRoute.of(context)?.isCurrent == true) {
        start(following);
      }
    });
    setState(() {});
  }

  Future<void> configurePlayback() async {
    final token = session;
    final playing = player?.state.playing ?? false;
    autoTimer?.cancel();
    await player?.pause();
    if (!mounted || token != session) return;
    final result = await editPlayback(context, options);
    if (!mounted || token != session) return;
    if (result != null) {
      setState(() {
        options = result;
        skipCredits = true;
      });
      lib.setPlaybackOptions(episode.info.group, result);
      if (!result.preload) {
        discardPrepared();
        triedPreload = false;
      }
    }
    if (playing && !done) player?.play();
    reveal();
  }

  Future<void> configureUpscale() async {
    final token = session;
    final playing = player?.state.playing ?? false;
    autoTimer?.cancel();
    await player?.pause();
    if (!mounted || session != token) return;
    final mode = await chooseUpscale(
      context,
      loadedMode,
      source: sourceSize,
      output: controller!.rect,
    );
    if (!mounted || session != token) return;
    if (mode != null) {
      preferredMode = mode;
      if (mode != loadedMode) await applyUpscale(mode);
    }
    if (!mounted || session != token) return;
    if (playing && !done && foreground) player?.play();
    reveal();
  }

  Future<void> applyUpscale(UpscaleMode mode, {bool automatic = false}) async {
    final token = session;
    setState(() => applyingShader = true);
    try {
      await Anime4K.set(player!, mode, directory: lib.shaderDirectory);
      if (!mounted || token != session) return;
      loadedMode = mode;
      if (!automatic) {
        notice(
          mode == UpscaleMode.off
              ? '已关闭超分辨率'
              : '已加载 Anime4K · ${mode.label}，放大时按需超分',
        );
      }
    } catch (_) {
      if (!mounted || token != session) return;
      preferredMode = loadedMode;
      notice('着色器加载失败，保留原设置 · ${loadedMode.label}');
    } finally {
      if (mounted && token == session) setState(() => applyingShader = false);
    }
  }

  Size get sourceSize {
    final params = player!.state.videoParams;
    final rotated = params.rotate == 90 || params.rotate == 270;
    return Size(
      ((rotated ? params.dh : params.dw) ?? 0).toDouble(),
      ((rotated ? params.dw : params.dh) ?? 0).toDouble(),
    );
  }

  void sizeOutput(Size viewport) {
    if (!Platform.isWindows || !ready || controller == null) return;
    final target = loadedMode == UpscaleMode.off
        ? null
        : Anime4K.output(sourceSize, viewport);
    if (target == outputSize) return;
    outputSize = target;
    final token = session;
    resizeTimer?.cancel();
    resizeTimer = Timer(const Duration(milliseconds: 150), () async {
      if (!mounted || session != token || !ready) return;
      try {
        await controller!.setSize(
          width: target?.width.toInt(),
          height: target?.height.toInt(),
        );
      } catch (_) {
        if (mounted && token == session) notice('无法调整输出尺寸，保留当前播放画面');
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    episodes = lib.episodes(episode.info);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => save());
    start(
      episode,
      fromSite: widget.fromSite,
      resolvedSite: widget.resolvedSite,
    );
  }

  void start(
    Episode ep, {
    ({Binding line, Uri media})? fromSite,
    ({Binding line, ResolvedMedia media})? resolvedSite,
  }) {
    episode = ep;
    selectedGroup = ep.info.group;
    episodes = lib.episodes(ep.info);
    options = lib.optionsFor(ep.info.group);
    triedPreload = false;
    webPage = null;
    ruleFailure = null;
    resetComments();
    original = null;
    beforeTrial = null;
    attempted.clear();
    manual = false;
    final previous = lib.history[ep.id];
    position = previous == null || previous.done
        ? Duration.zero
        : previous.position;
    total = previous?.duration ?? Duration.zero;
    line = previous?.line;
    done = false;
    if (resolvedSite != null &&
        ep.lines.contains(resolvedSite.line) &&
        (line == null || resolvedSite.line.sameCut(line!))) {
      load(resolvedSite.line, position, resolved: resolvedSite.media);
      return;
    }
    if (fromSite != null &&
        ep.lines.contains(fromSite.line) &&
        (line == null || fromSite.line.sameCut(line!))) {
      load(fromSite.line, position, webAddress: fromSite.media.toString());
      return;
    }
    tryNext();
  }

  void tryNext() {
    final options = candidates(
      episode,
      line,
      lib.preferred[episode.info.group],
    );
    final option = options.where((b) => !attempted.contains(b.key)).firstOrNull;
    if (option == null) {
      if (webPage case final fallback?) {
        line = fallback.line;
        ruleFailure = fallback.page.needsFrame ? '播放页包含内嵌播放器' : '播放页可能需要运行脚本';
        final current = lib.sources[fallback.line.source];
        site = current?.rule == fallback.page.rule ? current : null;
      }
      failed = true;
      ready = false;
      release();
      if (mounted) setState(() {});
      return;
    }
    load(option, position);
  }

  void release() {
    session++;
    cancelResolution();
    resizeTimer?.cancel();
    outputSize = null;
    autoTimer?.cancel();
    timeout?.cancel();
    for (final sub in subscriptions) {
      sub.cancel();
    }
    subscriptions.clear();
    final old = player;
    player = null;
    controller = null;
    if (old != null) unawaited(old.dispose());
  }

  void cancelResolution() {
    final active = resolving;
    resolving = null;
    if (active != null) unawaited(active.close());
  }

  Future<ResolvedMedia> nativeMedia(Binding b, int token) async {
    final source = site;
    try {
      final address = await lib.address(b);
      final parsed = Uri.tryParse(address);
      if (parsed != null &&
          const {'http', 'https', 'file'}.contains(parsed.scheme)) {
        return ResolvedMedia(parsed);
      }
      return ResolvedMedia(Uri.file(address));
    } on FormatException catch (error) {
      if (error is RuleAccessException ||
          source == null ||
          source.rule?.dynamicMedia != true ||
          !(Platform.isWindows || Platform.isAndroid) ||
          !mounted ||
          token != session ||
          !foreground ||
          lib.private ||
          !lib.current(source)) {
        rethrow;
      }
      final page = siteDestination(source, line: b);
      if (page == null) rethrow;
      final request = NativeMediaResolver();
      setState(() => resolving = request);
      void watch() {
        if (lib.private || !lib.current(source)) unawaited(request.close());
      }

      lib.addListener(watch);
      try {
        final media = await request.resolve(source, page);
        if (!mounted ||
            token != session ||
            resolving != request ||
            !foreground ||
            lib.private ||
            !lib.current(source) ||
            media == null) {
          rethrow;
        }
        return media;
      } finally {
        lib.removeListener(watch);
        if (mounted && resolving == request) setState(() => resolving = null);
      }
    }
  }

  void save() {
    if (!ready || trial || line == null || position == Duration.zero && !done) {
      return;
    }
    lib.record(
      Watch(episode.id, line!, position, total, done),
      remember: manual,
    );
    manual = false;
  }

  void failure(int token) {
    if (!mounted || token != session || done) return;
    save();
    manual = false;
    tryNext();
  }

  Future<void> renderWebPage() async {
    final fallback = webPage, token = session;
    if (fallback == null) return;
    final page = fallback.page, selected = fallback.line;
    final source = lib.sources[selected.source];
    if (source == null || !lib.current(source) || source.rule != page.rule) {
      notice('来源已更改，请重新选择线路');
      return;
    }
    final address = await showVideoPage(context, lib, source, page);
    if (!mounted ||
        token != session ||
        address == null ||
        !foreground ||
        !lib.current(source)) {
      return;
    }
    await load(selected, position, webAddress: address);
  }

  Future<void> openSitePlayer() async {
    final selected = line, source = site, token = session;
    if (selected == null || source == null || !lib.current(source)) return;
    final address = await showSourceSite(context, lib, source, line: selected);
    if (!mounted ||
        token != session ||
        address == null ||
        lib.private ||
        !foreground ||
        !lib.current(source)) {
      return;
    }
    await load(selected, position, webAddress: address.toString());
  }

  Future<void> load(
    Binding b,
    Duration from, {
    String? webAddress,
    ResolvedMedia? resolved,
  }) async {
    release();
    final token = session;
    ruleFailure = null;
    if (attempted.isEmpty || webAddress != null || resolved != null) {
      webPage = null;
    }
    attempted.add(b.key);
    line = b;
    site = lib.sources[b.source];
    embedded = b.comments
        .map(TimedComment.parse)
        .whereType<TimedComment>()
        .toList();
    combine();
    visible = true;
    position = from;
    dragging = null;
    ready = false;
    failed = false;
    done = false;
    final warmed = prepared;
    final reuse =
        warmed != null &&
        warmed.loaded &&
        warmed.binding.key == b.key &&
        warmed.binding.item == episode.id;
    if (reuse) {
      prepared = null;
    } else {
      discardPrepared();
    }
    loadedMode = UpscaleMode.off;
    applyingShader = false;
    skipCredits = true;
    final p = reuse ? warmed.player : Player();
    player = p;
    final video = reuse
        ? warmed.video
        : videoController(p, hardwareDecode: lib.hardwareDecode);
    controller = video;
    setState(() {});
    subscriptions.add(
      p.stream.error.listen((_) {
        if (!ready || !p.state.playing) failure(token);
      }),
    );
    subscriptions.add(
      p.stream.position.listen((pos) {
        if (token != session || !ready || done || pos <= Duration.zero) return;
        setState(() {
          position = pos;
          total = p.state.duration;
        });
        if (!trial && dragging == null && foreground && p.state.playing) {
          if (options.nearEnd(pos, total) && !triedPreload && options.preload) {
            unawaited(prefetch());
          }
          if (skipCredits && options.atCredits(pos, total)) {
            finish(credits: true);
          }
        }
      }),
    );
    subscriptions.add(
      p.stream.buffering.listen((_) {
        if (mounted && ready && session == token) setState(() {});
      }),
    );
    subscriptions.add(
      p.stream.playing.listen((playing) {
        if (token != session || !ready) return;
        if (!playing) save();
        setState(() {});
      }),
    );
    subscriptions.add(
      p.stream.completed.listen((value) {
        if (token != session || !ready || !value || done) return;
        finish();
      }),
    );
    try {
      if (!reuse) {
        final media = resolved ??
            (webAddress != null
                ? ResolvedMedia(Uri.parse(webAddress))
                : await nativeMedia(b, token));
        if (!mounted || session != token) return;
        timeout = Timer(const Duration(seconds: 20), () => failure(token));
        if (media.isHls && p.platform is NativePlayer) {
          final native = p.platform as NativePlayer;
          try {
            await native.waitForPlayerInitialization;
            if (!mounted || session != token) return;
            await native.setProperty('demuxer-lavf-format', 'hls');
            await native.setProperty('demuxer-lavf-o', 'allowed_extensions=ALL');
          } catch (_) {
            // 部分平台或测试环境可能不支持自定义 demuxer 属性。
          }
        }
        await p.open(
          Media(
            media.uri.toString(),
            httpHeaders: media.headers.isEmpty ? null : media.headers,
          ),
          play: false,
        );
      } else {
        timeout = Timer(const Duration(seconds: 20), () => failure(token));
      }
      if (!mounted || session != token) return;
      if (p.state.duration == Duration.zero) {
        await p.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 12));
      }
      if (!mounted || session != token) return;
      total = p.state.duration;
      if (from >= total && from > Duration.zero) {
        failure(token);
        return;
      }
      final target = trial ? from : options.opening(from, total);
      if (target > Duration.zero) {
        await p.seek(target);
        position = target;
      }
      if (!trial && from > Duration.zero && options.atCredits(from, total)) {
        skipCredits = false;
      }
      if (!mounted || session != token) return;
      await p.play();
      await video.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 15),
      );
      if (!mounted || session != token) return;
      timeout?.cancel();
      setState(() {
        ready = true;
        webPage = null;
      });
      if (preferredMode != UpscaleMode.off) {
        unawaited(applyUpscale(preferredMode, automatic: true));
      }
      reveal();
      if (attempted.length > 1) {
        notice('已切换到 ${b.routeName} · ${clock(target)}');
      }
      if (target > from) notice('已跳过片头 · ${clock(target)}');
      if (b.data['localSubtitle'] case final String path) {
        try {
          await p.setSubtitleTrack(
            SubtitleTrack.uri(Uri.file(path).toString(), title: '离线字幕'),
          );
        } catch (_) {
          if (mounted && token == session) notice('离线字幕不可用');
        }
      }
    } on FormatException catch (e) {
      if (mounted && token == session) {
        ruleFailure = e.message;
        if (e is UnresolvedVideoPage &&
            (Platform.isWindows || Platform.isAndroid)) {
          // 先尝试同版其他线路，全部失败后再提供手动解析。
          webPage ??= (page: e, line: b);
        }
      }
      failure(token);
    } catch (_) {
      failure(token);
    }
  }

  void notice(String text) {
    if (!mounted) return;
    toastTimer?.cancel();
    setState(() => toast = text);
    toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && toast == text) setState(() => toast = null);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      if (resolving != null) {
        release();
        setState(() {
          failed = true;
          ruleFailure = '已暂停解析，请重试';
        });
      }
      autoTimer?.cancel();
      discardPrepared();
      triedPreload = false;
      save();
      player?.pause();
    }
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    toastTimer?.cancel();
    discardPrepared();
    episodeScroll.dispose();
    keyboard.dispose();
    if (full) unawaited(defaultExitNativeFullscreen());
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    release();
    super.dispose();
  }

  Future<void> seek(Duration target) async {
    final token = session;
    autoTimer?.cancel();
    skipCredits = !options.atCredits(target, total);
    await player?.seek(target);
    if (!mounted || session != token) return;
    setState(() {
      position = target;
      dragging = null;
      done = false;
    });
    save();
  }

  Future<void> chooseLine() async {
    final token = session;
    final wasPlaying = player?.state.playing ?? false;
    player?.pause();
    save();
    final choice = await showDialog<Binding>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('选择线路 · ${clock(position)}'),
        children: [
          for (final b in episode.lines)
            ListTile(
              title: Text(b.routeName),
              subtitle: Text(b.cut.isEmpty ? '版本未知' : b.cut),
              trailing: b.key == line?.key
                  ? Icon(Icons.check, color: context.mint)
                  : null,
              onTap: () => Navigator.pop(c, b),
            ),
        ],
      ),
    );
    if (!mounted || token != session) return;
    if (choice == null) {
      if (wasPlaying) player?.play();
      return;
    }
    final different = line != null && !choice.sameCut(line!);
    if (different) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('版本不同或尚未确认'),
          content: Text('从头试播，原版 ${clock(position)} 的进度会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('从头试播'),
            ),
          ],
        ),
      );
      if (!mounted || token != session) return;
      if (ok != true) {
        if (wasPlaying) player?.play();
        return;
      }
      original = line;
      originalPosition = position;
      beforeTrial = selection;
      selection = CommentSelection(CommentStyle.fromJson(selection.style.data));
    }
    attempted.clear();
    manual = true;
    load(choice, different ? Duration.zero : position);
  }

  Future<void> reselectFile() async {
    final token = session;
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '视频',
            extensions: [
              'mp4',
              'mkv',
              'webm',
              'avi',
              'mov',
              'm4v',
              'ts',
              'flv',
            ],
            mimeTypes: ['video/*'],
          ),
        ],
      );
      if (!mounted || token != session || file == null) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('确认是同一版本？'),
          content: Text('${file.name}\\n确认后从 ${clock(position)} 继续播放。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认'),
            ),
          ],
        ),
      );
      if (!mounted || token != session || ok != true) return;
      final b = Binding({...episode.info.data, 'url': file.path});
      episode = Episode(b, [b]);
      attempted.clear();
      load(b, position);
    } catch (_) {
      notice('无法读取文件');
    }
  }

  void restore() {
    final old = original!;
    original = null;
    if (beforeTrial != null) selection = beforeTrial!;
    beforeTrial = null;
    attempted.clear();
    manual = false;
    if (episode.lines.any((b) => b.key == old.key)) {
      load(episode.lines.firstWhere((b) => b.key == old.key), originalPosition);
    } else {
      line = old;
      position = originalPosition;
      tryNext();
    }
  }

  Future<void> tracks() async {
    final p = player!;
    await showDialog<void>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('音轨与字幕'),
        children: [
          for (final t in p.state.tracks.audio)
            ListTile(
              leading: const Icon(Icons.audiotrack),
              title: Text(t.title ?? t.language ?? '音轨 ${t.id}'),
              onTap: () {
                Navigator.pop(c);
                p.setAudioTrack(t);
              },
            ),
          for (final t in p.state.tracks.subtitle)
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: Text(t.title ?? t.language ?? '字幕 ${t.id}'),
              onTap: () {
                Navigator.pop(c);
                p.setSubtitleTrack(t);
              },
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('打开外挂字幕'),
            onTap: () async {
              Navigator.pop(c);
              try {
                final file = await openFile(
                  acceptedTypeGroups: const [
                    XTypeGroup(
                      label: '字幕',
                      extensions: ['srt', 'ass', 'ssa', 'vtt'],
                    ),
                  ],
                );
                if (file != null && mounted && p == player) {
                  await p.setSubtitleTrack(
                    SubtitleTrack.uri(
                      Uri.file(file.path).toString(),
                      title: file.name,
                    ),
                  );
                }
              } catch (_) {
                notice('字幕加载失败');
              }
            },
          ),
        ],
      ),
    );
  }

  bool full = false, visible = true;
  Timer? hideTimer;
  final keyboard = FocusNode();
  late CommentSelection selection;
  CommentSelection? beforeTrial;
  List<TimedComment> embedded = const [], merged = const [];
  double horizontal = 0;

  void resetComments() {
    selection = CommentSelection(
      CommentStyle.fromJson(lib.commentStyle.data),
      match: lib.private ? null : lib.commentMatches[episode.id],
    );
  }

  void combine() {
    merged = [...embedded, ...selection.extra]
      ..sort((a, b) => a.ms.compareTo(b.ms));
  }

  void toggleComments() {
    setState(() => selection.style.enabled = !selection.style.enabled);
    lib.saveCommentStyle(selection.style);
  }

  Future<void> editComments() async {
    final token = session;
    final wasPlaying = player?.state.playing ?? false;
    await player?.pause();
    if (!mounted || token != session) return;
    final picked = await showDialog<CommentSelection>(
      context: context,
      builder: (_) =>
          CommentPanel(lib, episode, selection, embedded: embedded.length),
    );
    if (!mounted || token != session) return;
    if (picked != null) {
      setState(() {
        selection = picked;
        combine();
      });
      lib.saveCommentStyle(selection.style);
      if (!trial) lib.matchComments(episode.id, selection.match);
    }
    if (wasPlaying) player?.play();
    reveal();
  }

  void reveal() {
    hideTimer?.cancel();
    if (!visible) setState(() => visible = true);
    if (full) {
      hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted &&
            full &&
            ready &&
            !trial &&
            dragging == null &&
            player?.state.playing == true) {
          setState(() => visible = false);
        }
      });
    }
  }

  void changeFullscreen() {
    setState(() => full = !full);
    if (full) {
      unawaited(defaultEnterNativeFullscreen());
    } else {
      unawaited(defaultExitNativeFullscreen());
    }
    keyboard.requestFocus();
    reveal();
  }

  void togglePlayback() {
    if (!ready) return;
    if (done) {
      attempted.clear();
      load(line!, Duration.zero);
    } else {
      player?.playOrPause();
    }
    reveal();
  }

  Duration bound(int ms) =>
      Duration(milliseconds: ms.clamp(0, total.inMilliseconds));
  void skip(int seconds) {
    if (!ready) return;
    seek(bound(position.inMilliseconds + seconds * 1000));
    reveal();
  }

  void volume(double delta) {
    if (!ready) return;
    final p = player!;
    final next = (p.state.volume + delta).clamp(0, 100).toDouble();
    p.setVolume(next);
    notice('音量 ${next.round()}%');
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && full) {
      changeFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      if (event is KeyDownEvent) changeFullscreen();
      return KeyEventResult.handled;
    }
    if (!ready) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyD) {
      if (event is KeyDownEvent) toggleComments();
      return KeyEventResult.handled;
    }
    if (!keyboard.hasPrimaryFocus) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) togglePlayback();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      skip(-lib.seekSeconds);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      skip(lib.seekSeconds);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      volume(5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      volume(-5);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget videoArea() => LayoutBuilder(
    builder: (context, box) {
      sizeOutput(box.biggest * MediaQuery.devicePixelRatioOf(context));
      return videoSurface();
    },
  );

  Widget videoSurface() {
    final p = player;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null)
            Video(
              key: ValueKey(session),
              controller: controller!,
              controls: NoVideoControls,
            ),
          if (ready && selection.style.enabled && merged.isNotEmpty && !done)
            DanmakuOverlay(
              comments: merged,
              style: selection.style,
              time: (dragging ?? position).inMilliseconds - selection.offset,
              playing:
                  dragging == null && p!.state.playing && !p.state.buffering,
              rate: p!.state.rate,
            ),
          if (!ready)
            Center(
              child: failed
                  ? Text(
                      '${ruleFailure ?? '当前版本无法播放'}\n已保留 ${clock(position)}，请重试或选择其他线路',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: const Color(0xffa1d39b),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          resolving == null ? '正在加载视频…' : '视频资源解析中',
                          style: const TextStyle(
                            color: Color(0xffc9d2c9),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
            ),
          if (ready)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                keyboard.requestFocus();
                if (full) {
                  if (visible) {
                    setState(() => visible = false);
                  } else {
                    reveal();
                  }
                } else {
                  togglePlayback();
                }
              },
              onDoubleTap: changeFullscreen,
              onHorizontalDragStart: (_) {
                horizontal = position.inMilliseconds.toDouble();
                reveal();
              },
              onHorizontalDragUpdate: (d) {
                horizontal += d.delta.dx * 250;
                setState(() => dragging = bound(horizontal.round()));
              },
              onHorizontalDragEnd: (_) {
                if (dragging != null) seek(dragging!);
                reveal();
              },
              onHorizontalDragCancel: () => setState(() => dragging = null),
              child: Center(
                child: dragging != null
                    ? ColoredBox(
                        color: Colors.black54,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            clock(dragging!),
                            style: const TextStyle(
                              fontSize: 22,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      )
                    : p!.state.playing
                    ? null
                    : const Icon(
                        Icons.play_circle_fill,
                        size: 64,
                        color: Colors.white,
                      ),
              ),
            ),
          if (toast != null)
            Positioned(
              top: 14,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xcc182018),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0x44a1d39b),
                      ),
                    ),
                    child: Text(
                      toast!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget controls({bool showSidebarControls = false}) {
    final time = dragging ?? position;
    final p = player;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              clock(time),
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12,
                  ),
                  activeTrackColor: const Color(0xffa1d39b),
                  inactiveTrackColor: Colors.white24,
                  thumbColor: const Color(0xffa1d39b),
                ),
                child: Slider(
                  value: time.inMilliseconds
                      .clamp(0, max(1, total.inMilliseconds))
                      .toDouble(),
                  max: max(1, total.inMilliseconds).toDouble(),
                  onChanged: ready
                      ? (v) => setState(
                          () => dragging = Duration(milliseconds: v.round()),
                        )
                      : null,
                  onChangeEnd: ready
                      ? (v) => seek(Duration(milliseconds: v.round()))
                      : null,
                ),
              ),
            ),
            Text(
              clock(total),
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        if (autoTimer?.isActive == true)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('即将播放 · ${next?.info.label ?? ''}'),
              TextButton(
                onPressed: () => setState(() => autoTimer?.cancel()),
                child: const Text('取消连播'),
              ),
            ],
          ),
        if (trial)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('试播中 · 保留 ${clock(originalPosition)}'),
              TextButton(onPressed: restore, child: const Text('返回原版')),
              TextButton(
                onPressed: ready
                    ? () {
                        setState(() {
                          original = null;
                          beforeTrial = null;
                        });
                        lib.matchComments(episode.id, selection.match);
                        manual = true;
                        save();
                      }
                    : null,
                child: const Text('使用此版本'),
              ),
            ],
          ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (failed)
              FilledButton(
                onPressed: () {
                  attempted.clear();
                  tryNext();
                },
                child: const Text('重试'),
              ),
            if (failed && webPage != null)
              OutlinedButton.icon(
                onPressed: renderWebPage,
                icon: const Icon(Icons.web_rounded),
                label: const Text('网页解析'),
              ),
            if (failed &&
                site != null &&
                line != null &&
                lib.current(site!) &&
                siteDestination(site!, line: line) != null)
              OutlinedButton.icon(
                onPressed: openSitePlayer,
                icon: const Icon(Icons.open_in_browser),
                label: const Text('原站播放'),
              ),
            if (failed && episode.info.local)
              OutlinedButton(
                onPressed: reselectFile,
                child: const Text('重新选择文件'),
              ),
            if (ready)
              IconButton.filled(
                tooltip: done
                    ? '重新观看'
                    : p!.state.playing
                    ? '暂停'
                    : '播放',
                onPressed: done
                    ? () {
                        attempted.clear();
                        load(line!, Duration.zero);
                      }
                    : p!.playOrPause,
                icon: Icon(
                  done
                      ? Icons.replay
                      : p!.state.playing
                      ? Icons.pause
                      : Icons.play_arrow,
                ),
              ),
            if (showSidebarControls && !trial && !episode.info.local)
              OutlinedButton(
                onPressed: chooseLine,
                child: Text('线路 · ${line?.routeName ?? '选择'}'),
              ),
            if (!trial && next != null)
              TextButton(
                onPressed: () {
                  save();
                  start(next!);
                },
                child: const Text('下一集'),
              ),
            if (showSidebarControls &&
                !trial &&
                lib.downloads.available &&
                episode.lines.any((b) => !b.local && !b.offline && !b.pending))
              DownloadButton(lib.downloads, episode),
            if (ready) ...[
              if (!trial)
                TextButton.icon(
                  onPressed: configurePlayback,
                  icon: const Icon(Icons.skip_next),
                  label: const Text('跳过与连播'),
                ),
              TextButton.icon(
                icon: const Icon(Icons.auto_fix_high_outlined),
                label: Text(
                  applyingShader ? '加载超分中…' : '超分 · ${loadedMode.label}',
                ),
                onPressed: applyingShader ? null : configureUpscale,
              ),
              PopupMenuButton<double>(
                tooltip: '倍速',
                onSelected: (v) async {
                  await p.setRate(v);
                  if (mounted) setState(() {});
                },
                itemBuilder: (_) => [
                  for (final rate in [.5, 1.0, 1.25, 1.5, 2.0])
                    PopupMenuItem(value: rate, child: Text('$rate ×')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Text('${p!.state.rate} ×'),
                ),
              ),
              TextButton(onPressed: tracks, child: const Text('音轨与字幕')),
              IconButton(
                tooltip: selection.style.enabled ? '关闭弹幕' : '开启弹幕',
                onPressed: toggleComments,
                icon: Icon(
                  Icons.subtitles_outlined,
                  color: selection.style.enabled
                      ? const Color(0xffa1d39b)
                      : Colors.white60,
                ),
              ),
              TextButton(
                onPressed: editComments,
                child: Text('弹幕设置 · ${merged.length}'),
              ),
            ],
            IconButton(
              tooltip: full ? '退出全屏' : '全屏',
              onPressed: changeFullscreen,
              icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen),
            ),
          ],
        ),
      ],
    );
  }

  String _shortEpisodeLabel(Episode ep) => switch (ep.info.kind) {
    'regular' => '第${ep.info.number.toString().padLeft(2, '0')}集',
    'special' => 'SP${ep.info.number}',
    _ => ep.info.label,
  };

  String _groupLabel(String group) {
    final sample = episodes.where((e) => e.info.group == group).firstOrNull;
    if (sample == null) return '正片';
    return sample.info.label
        .split(' · ')
        .first
        .replaceFirst(RegExp(r'特别篇 \d+'), '特别篇');
  }

  void _scrollToCurrent(List<Episode> list) {
    if (!episodeScroll.hasClients) return;
    final idx = list.indexWhere((e) => e.id == episode.id);
    if (idx < 0) return;
    final target = gridView ? (idx ~/ 4) * 48.0 : idx * 54.0;
    episodeScroll.animateTo(
      target.clamp(0.0, episodeScroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Widget _roundAction({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => Tooltip(
    message: tooltip,
    child: Material(
      color: const Color(0xff232a23),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(
            icon,
            size: 17,
            color: onPressed == null ? Colors.white30 : Colors.white70,
          ),
        ),
      ),
    ),
  );

  Widget sidePanel({required bool closable, VoidCallback? onClose}) {
    final groups = episodes.map((e) => e.info.group).toSet().toList();
    final activeGroup = groups.contains(selectedGroup)
        ? selectedGroup!
        : (groups.isEmpty ? episode.info.group : groups.first);
    final list = episodes.isEmpty
        ? [episode]
        : episodes.where((e) => e.info.group == activeGroup).toList();
    final canDownload =
        !trial &&
        lib.downloads.available &&
        episode.lines.any((b) => !b.local && !b.offline && !b.pending);
    final canSite =
        site != null &&
        line != null &&
        lib.current(site!) &&
        siteDestination(site!, line: line) != null;
    final p = player;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xff141914),
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xff1e241e),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      for (final item in const [(0, '选集'), (1, '控制')])
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => setState(() => panelTab = item.$1),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: panelTab == item.$1
                                    ? const Color(0xffa1d39b)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Text(
                                item.$2,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: panelTab == item.$1
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: panelTab == item.$1
                                      ? const Color(0xff0b3810)
                                      : Colors.white70,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (closable) ...[
                const SizedBox(width: 10),
                _roundAction(
                  tooltip: '关闭面板',
                  icon: Icons.close_rounded,
                  onPressed: onClose,
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Text(
            episode.info.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          if (panelTab == 0) ...[
            Material(
              color: const Color(0xff1d231d),
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: !trial && !episode.info.local ? chooseLine : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: const Color(0xff244727),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          episode.info.local
                              ? Icons.movie_outlined
                              : Icons.alt_route_rounded,
                          size: 19,
                          color: const Color(0xffa1d39b),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              !trial && !episode.info.local
                                  ? '线路 · ${line?.routeName ?? '选择'}'
                                  : episode.info.local
                                  ? '本地视频'
                                  : '试播中 · ${line?.routeName ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              episode.info.local
                                  ? episode.info.label
                                  : '播放线路 · 共 ${episode.lines.length} 条',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!trial && !episode.info.local)
                        const Icon(
                          Icons.unfold_more_rounded,
                          size: 18,
                          color: Colors.white60,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (groups.length > 1) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final g in groups)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(_groupLabel(g)),
                          selected: g == activeGroup,
                          onSelected: (_) => setState(() => selectedGroup = g),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Text(
                  '共 ${list.length} 集',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.white70,
                  ),
                ),
                const Spacer(),
                _roundAction(
                  tooltip: '定位当前集',
                  icon: Icons.my_location_rounded,
                  onPressed: () => _scrollToCurrent(list),
                ),
                const SizedBox(width: 8),
                _roundAction(
                  tooltip: gridView ? '列表视图' : '网格视图',
                  icon: gridView
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                  onPressed: () => setState(() => gridView = !gridView),
                ),
                if (canDownload) ...[
                  const SizedBox(width: 4),
                  DownloadButton(lib.downloads, episode),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: gridView
                  ? GridView.builder(
                      controller: episodeScroll,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 1.85,
                          ),
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final ep = list[i];
                        final current = ep.id == episode.id;
                        final available = ep.lines.isNotEmpty;
                        final watched = lib.history[ep.id];
                        return Material(
                          color: current
                              ? const Color(0xffa1d39b)
                              : const Color(0xff202620),
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: !trial && available && !current
                                ? () {
                                    save();
                                    start(ep);
                                  }
                                : null,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text(
                                    _shortEpisodeLabel(ep),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: current
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: current
                                          ? const Color(0xff0b3810)
                                          : available
                                          ? Colors.white
                                          : Colors.white30,
                                    ),
                                  ),
                                ),
                                if (!current && watched != null)
                                  Positioned(
                                    top: 5,
                                    right: 5,
                                    child: Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: watched.done
                                            ? const Color(0xffa1d39b)
                                            : const Color(0xffffbf72),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    )
                  : ListView.separated(
                      controller: episodeScroll,
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) {
                        final ep = list[i];
                        final current = ep.id == episode.id;
                        final available = ep.lines.isNotEmpty;
                        final watched = lib.history[ep.id];
                        return Material(
                          color: current
                              ? const Color(0xff244727)
                              : const Color(0xff1d231d),
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            dense: true,
                            title: Text(
                              ep.info.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: current
                                    ? const Color(0xffbcebb5)
                                    : available
                                    ? Colors.white
                                    : Colors.white38,
                                fontWeight: current
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                            subtitle: Text(
                              available
                                  ? [
                                      '${ep.lines.length} 条线路',
                                      if (watched != null)
                                        watched.done
                                            ? '已看'
                                            : clock(watched.position),
                                    ].join(' · ')
                                  : '暂无可用来源',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white54,
                              ),
                            ),
                            onTap: !trial && available && !current
                                ? () {
                                    save();
                                    start(ep);
                                  }
                                : null,
                          ),
                        );
                      },
                    ),
            ),
          ] else ...[
            Expanded(
              child: ListView(
                children: [
                  const Text(
                    '播放倍速',
                    style: TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final rate in [.5, 1.0, 1.25, 1.5, 2.0])
                        ChoiceChip(
                          label: Text('$rate ×'),
                          selected: p != null && p.state.rate == rate,
                          onSelected: ready && p != null
                              ? (_) async {
                                  await p.setRate(rate);
                                  if (mounted) setState(() {});
                                }
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示弹幕'),
                    subtitle: Text('当前已加载 ${merged.length} 条'),
                    value: selection.style.enabled,
                    onChanged: ready ? (_) => toggleComments() : null,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.tune_rounded),
                    title: const Text('弹幕样式与来源'),
                    onTap: ready ? editComments : null,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_fix_high_outlined),
                    title: const Text('超分辨率'),
                    subtitle: Text(loadedMode.label),
                    onTap: ready && !applyingShader ? configureUpscale : null,
                  ),
                  if (!trial)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.skip_next_rounded),
                      title: const Text('跳过片头片尾与连播'),
                      onTap: ready ? configurePlayback : null,
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.subtitles_outlined),
                    title: const Text('音轨与外挂字幕'),
                    onTap: ready ? tracks : null,
                  ),
                  if (canSite)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.language_rounded),
                      title: const Text('原站网页播放'),
                      subtitle: Text(Uri.parse(line!.url).authority),
                      onTap: openSitePlayer,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = '${episode.info.title} · ${episode.info.label}';
    return PopScope<void>(
      canPop: !full,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (full) changeFullscreen();
          return;
        }
        save();
        ready = false;
        timer?.cancel();
        autoTimer?.cancel();
        discardPrepared();
        timeout?.cancel();
        cancelResolution();
        session++;
        player?.pause();
      },
      child: Focus(
        focusNode: keyboard,
        autofocus: true,
        onKeyEvent: onKey,
        child: Theme(
          data: _fullscreenTheme,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: full
                ? null
                : windowBar(
                    toolbarHeight: 44,
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    title: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Colors.white70,
                      ),
                    ),
                    actions: [
                      if (lib.private)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Center(
                            child: Text(
                              '无痕',
                              style: TextStyle(color: Color(0xffa1d39b)),
                            ),
                          ),
                        ),
                      if (!panelOpen && MediaQuery.sizeOf(context).width >= 840)
                        IconButton(
                          tooltip: '展开面板',
                          icon: const Icon(Icons.view_sidebar_outlined),
                          onPressed: () => setState(() => panelOpen = true),
                        ),
                    ],
                  ),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  if (full) {
                    return MouseRegion(
                      onHover: (_) => reveal(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          videoArea(),
                          if (visible || failed || trial || done) ...[
                            Align(
                              alignment: Alignment.topLeft,
                              child: ColoredBox(
                                color: Colors.black54,
                                child: Row(
                                  children: [
                                    IconButton(
                                      tooltip: '返回窗口',
                                      onPressed: changeFullscreen,
                                      icon: const Icon(Icons.arrow_back),
                                    ),
                                    Expanded(
                                      child: Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (lib.private) const Text('无痕  '),
                                    IconButton(
                                      tooltip: fullPanelOpen ? '关闭面板' : '展开面板',
                                      icon: const Icon(
                                        Icons.view_sidebar_outlined,
                                      ),
                                      onPressed: () => setState(
                                        () => fullPanelOpen = !fullPanelOpen,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: ColoredBox(
                                color: Colors.black87,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: box.maxHeight * .48,
                                  ),
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: controls(
                                      showSidebarControls: !fullPanelOpen,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (fullPanelOpen)
                            Align(
                              alignment: Alignment.centerRight,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: SizedBox(
                                  width: min(344, box.maxWidth * .82),
                                  child: sidePanel(
                                    closable: true,
                                    onClose: () =>
                                        setState(() => fullPanelOpen = false),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  final wide = box.maxWidth >= 840;
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(child: videoArea()),
                              Container(
                                color: const Color(0xff0c0f0c),
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  2,
                                  12,
                                  8,
                                ),
                                child: controls(
                                  showSidebarControls: !panelOpen,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (panelOpen)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(0, 4, 8, 8),
                            child: SizedBox(
                              width: 344,
                              child: sidePanel(
                                closable: true,
                                onClose: () =>
                                    setState(() => panelOpen = false),
                              ),
                            ),
                          ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      SizedBox(
                        height: min(
                          box.maxHeight * .44,
                          box.maxWidth * 9 / 16,
                        ),
                        child: videoArea(),
                      ),
                      Container(
                        color: const Color(0xff0c0f0c),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: controls(showSidebarControls: false),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                          child: sidePanel(closable: false),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  static final _fullscreenTheme = appTheme(dark: true);
}

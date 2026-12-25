import 'dart:io';
import 'dart:math' show min;

import 'download_ui.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart' show MissingPluginException, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException, sqlite3;

import 'bangumi.dart';
import 'bangumi_sync_ui.dart';
import 'settings.dart';
import 'catalog.dart';
import 'details_ui.dart';
import 'discovery.dart';
import 'follow.dart';
import 'follow_ui.dart';
import 'home_ui.dart';
import 'library.dart';
import 'local_videos.dart';
import 'my_page.dart';
import 'placeholder_card.dart';
import 'player.dart';
import 'posters.dart';
import 'rule_editor.dart';
import 'series_title.dart';
import 'shelf_ui.dart';
import 'theme.dart';
import 'subscriptions.dart';
import 'site_browser.dart';
import 'window_frame.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Anime4K',
    ], await rootBundle.loadString('assets/anime4k/LICENSE'));
    yield LicenseEntryWithLineBreaks([
      'ArtCNN',
    ], await rootBundle.loadString('assets/shaders/LICENSE_ArtCNN.txt'));
    yield LicenseEntryWithLineBreaks([
      'AMD FidelityFX (FSR / CAS)',
    ], await rootBundle.loadString('assets/shaders/LICENSE_AMD.txt'));
  });
  final portable = Platform.isWindows && args.contains('--portable');
  runApp(
    LibraryStartup(() async {
      final dir = portable
          ? Directory.fromUri(
              File(Platform.resolvedExecutable).parent.uri.resolve('portable/'),
            )
          : await getApplicationSupportDirectory();
      return openLibrary(dir);
    }),
  );
}

Future<Library> openLibrary(Directory dir) async {
  await dir.create(recursive: true);
  final db = sqlite3.open('${dir.path}/starveil.db');
  try {
    // 开启 WAL 与常规同步，降低播放自动保存和下载写入对 UI 线程的阻塞。
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    db.execute('PRAGMA busy_timeout = 5000');
    db.execute('PRAGMA temp_store = MEMORY');
    // SQLite 可能以只读方式打开现有文件，启动时先验证写事务可用。
    db.execute('BEGIN IMMEDIATE');
    db.execute('ROLLBACK');
    return Library(
      db,
      downloadDir: Directory('${dir.path}/offline'),
      shaderDirectory: dir,
    );
  } catch (_) {
    db.close();
    rethrow;
  }
}

class LibraryStartup extends StatefulWidget {
  const LibraryStartup(this.open, {super.key});
  final Future<Library> Function() open;

  @override
  State<LibraryStartup> createState() => _LibraryStartupState();
}

class _LibraryStartupState extends State<LibraryStartup> {
  late Future<Library> opening = widget.open();

  // 只展示可采取的操作，不把文件路径、SQL 或片库内容带到错误页。
  String _hint(Object? error) => switch (error) {
    MissingPluginException() => '应用缺少目录插件，请使用完整的新版安装包。无需删除片库。',
    SqliteException(resultCode: 5 || 6) => '片库正被占用，请关闭其他使用此片库的程序后重试。',
    SqliteException(resultCode: 8) => '片库为只读，请检查片库目录和文件的写入权限。',
    SqliteException(resultCode: 13) => '存储空间不足，请腾出空间后重试。',
    SqliteException(resultCode: 11 || 26) => '无法读取片库格式，请保留原文件并检查备份。',
    _ => '请检查存储空间、目录写入权限和文件占用，然后重试。',
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<Library>(
    future: opening,
    builder: (context, result) {
      if (result.hasData) return StarVeil(result.requireData);
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(dark: true),
        home: Scaffold(
          appBar: Platform.isWindows
              ? windowBar(title: const SizedBox.shrink())
              : null,
          body: Center(
            child: result.hasError
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_off_outlined,
                          color: context.mint,
                          size: 38,
                        ),
                        const Section('无法打开本机片库'),
                        Text(_hint(result.error), textAlign: TextAlign.center),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: () {
                            final retry = widget.open();
                            setState(() {
                              opening = retry;
                            });
                          },
                          icon: const Icon(Icons.refresh),
                          label: const Text('重新打开片库'),
                        ),
                      ],
                    ),
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    },
  );
}

class StarVeil extends StatefulWidget {
  const StarVeil(this.library, {super.key});
  final Library library;

  @override
  State<StarVeil> createState() => _StarVeilState();
}

class _StarVeilState extends State<StarVeil> {
  bool? _lastDark;
  ThemeAccent? _lastAccent;
  bool? _lastOled;
  ThemeData? _cachedTheme;

  ThemeData _themeFor(Library library) {
    final dark = library.dark.value;
    final accent = library.themeAccent;
    final oled = library.oledDark;
    if (_cachedTheme == null ||
        _lastDark != dark ||
        _lastAccent != accent ||
        _lastOled != oled) {
      _lastDark = dark;
      _lastAccent = accent;
      _lastOled = oled;
      _cachedTheme = appTheme(dark: dark, accent: accent, oled: oled);
    }
    return _cachedTheme!;
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    return ListenableBuilder(
      listenable: Listenable.merge([library.dark, library.appearance]),
      builder: (context, _) => MaterialApp(
        title: 'StarVeil',
        debugShowCheckedModeBanner: false,
        theme: _themeFor(library),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => WindowControlsScope(
          showAll: library.showWindowControls,
          child: PosterPlaceholderScope(
            style: library.placeholderStyle,
            customImagePath: library.customPlaceholderPath,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: Home(library),
      ),
    );
  }
}

void message(BuildContext context, String text, {VoidCallback? undo}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: undo == null
            ? null
            : SnackBarAction(label: '撤销', onPressed: undo),
      ),
    );
}

Future<void> showPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

Future<void> play(BuildContext context, Library lib, Episode episode) async {
  if (episode.lines.isEmpty) {
    message(context, '暂无可用来源，请检查来源设置');
    return;
  }
  await showPage(context, PlayerPage(lib, episode));
}

Future<void> playEpisodePage(
  BuildContext context,
  Library lib,
  Episode episode,
) async {
  final result = await playFromSite(context, lib, episode);
  if (context.mounted && result != null) {
    await showPage(context, PlayerPage(lib, episode, fromSite: result));
  }
}

Future<void> resume(BuildContext context, Library lib, Watch watch) async {
  if (!watch.line.local &&
      !lib.active.any(
        (b) =>
            b.key == watch.line.key ||
            (b.offline && b.item == watch.item && b.sameCut(watch.line)),
      )) {
    await lib.refresh(watch.line);
    if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  }
  final ep = lib
      .episodes(watch.line)
      .where((e) => e.id == watch.item)
      .firstOrNull;
  if (ep == null || ep.lines.isEmpty) {
    await showPage(context, Details(lib, watch.line));
    return;
  }
  await play(context, lib, ep);
}

Future<void> openVideo(BuildContext context, Library lib) async {
  try {
    final file = await openFile(acceptedTypeGroups: const [videoType]);
    if (file == null || !context.mounted) return;
    final b = Binding.local(file.path, file.name);
    await play(context, lib, Episode(b, [b]));
  } catch (_) {
    if (context.mounted) message(context, '无法打开文件，请重新选择');
  }
}

Future<void> importSource(BuildContext context, Library lib) async {
  try {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'JSON',
          extensions: ['json'],
          mimeTypes: ['application/json', 'text/plain'],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > 2 * 1024 * 1024) {
      throw const FormatException('规则文件不能超过 2 MB');
    }
    final raw = await file.readAsString();
    if (!context.mounted) return;
    await previewRuleFile(context, lib, raw);
  } on FormatException catch (e) {
    if (context.mounted) message(context, '导入失败 · ${e.message}');
  } catch (_) {
    if (context.mounted) message(context, '读取失败，请检查规则文件');
  }
}

Future<void> previewRuleFile(
  BuildContext context,
  Library lib,
  String raw,
) async {
  final sources = readRuleText(raw);
  if (sources.length == 1) {
    await previewSource(context, lib, sources.single);
    return;
  }
  await showPage(
    context,
    RuleEditor(
      imported: sources,
      library: lib,
      preview: (c, s) => previewSource(c, lib, s),
    ),
  );
}

void discover(
  BuildContext context,
  Library lib,
  BrowseTab tab, {
  String query = '',
}) {
  showPage(
    context,
    DiscoveryPage(
      lib,
      tab,
      (s) {
        if (context.mounted) {
          showPage(context, Details(lib, s.reference, online: s));
        }
      },
      query: query,
      onPlay: (s) {
        if (context.mounted) quickPlay(context, lib, s.reference, online: s);
      },
    ),
  );
}

void showDownloads(BuildContext context, Library lib) => showPage(
  context,
  DownloadPage(lib.downloads, (b) => play(context, lib, Episode(b, [b]))),
);

void showSettings(
  BuildContext context,
  Library lib, {
  SettingsSection? initial,
}) => showPage(
  context,
  SettingsPage(
    lib,
    initial: initial,
    onImport: (c) => importSource(c, lib),
    onDownloads: (c) => showDownloads(c, lib),
  ),
);

class Home extends StatefulWidget {
  const Home(this.lib, {super.key});
  final Library lib;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late int tab = lib.startTab;
  ShelfTab shelfTab = ShelfTab.favorites;
  HomeTab homeTab = HomeTab.library;
  String? selectedHeroWork;
  int homeWeekday = DateTime.now().weekday;
  int homeFeedRequest = 0;
  bool homeFeedLoading = false;
  bool homeFeedFailed = false;
  bool homeFeedOffline = false;
  Map<int, List<Subject>> homeCalendar = const {};
  List<Subject> homeRanking = const [];
  WatchStatus? statusFilter;
  String shelfSort = 'default';
  String filter = '';
  String pendingSearch = '';
  int searchTicket = 0;
  final homeSearch = TextEditingController();
  final historySearch = TextEditingController();
  final homeScroll = ScrollController();
  bool showTopButton = false;
  Library get lib => widget.lib;
  static const labels = Library.tabLabels;
  static const icons = [
    Icons.home_outlined,
    Icons.search_outlined,
    Icons.video_library_outlined,
    Icons.settings_outlined,
  ];
  static const selectedIcons = [
    Icons.home_rounded,
    Icons.search_rounded,
    Icons.video_library_rounded,
    Icons.settings_rounded,
  ];

  @override
  void initState() {
    super.initState();
    homeScroll.addListener(_onHomeScroll);
  }

  @override
  void dispose() {
    homeScroll.removeListener(_onHomeScroll);
    homeSearch.dispose();
    historySearch.dispose();
    homeScroll.dispose();
    super.dispose();
  }

  void _onHomeScroll() {
    final next = homeScroll.hasClients && homeScroll.offset > 240;
    if (next != showTopButton && mounted) {
      setState(() => showTopButton = next);
    }
  }

  void select(int i) => setState(() => tab = i);

  void submitHomeSearch(String raw) {
    final query = raw.trim();
    homeSearch.clear();
    setState(() {
      tab = 1;
      if (query.isNotEmpty) {
        pendingSearch = query;
        searchTicket++;
      }
    });
  }

  void selectHomeTab(HomeTab next) {
    if (homeTab == next) return;
    setState(() {
      homeTab = next;
      homeFeedFailed = false;
      homeFeedOffline = false;
    });
    if (lib.private) return;
    if (next == HomeTab.calendar && homeCalendar.isEmpty) {
      _loadHomeFeed(next);
    } else if (next == HomeTab.ranking && homeRanking.isEmpty) {
      _loadHomeFeed(next);
    }
  }

  Future<void> _loadHomeFeed(HomeTab target, {bool refresh = false}) async {
    if (lib.private || target == HomeTab.library) return;
    final ticket = ++homeFeedRequest;
    setState(() {
      homeFeedLoading = true;
      homeFeedFailed = false;
      homeFeedOffline = false;
    });
    try {
      if (target == HomeTab.calendar) {
        final result = await lib.loadCalendar(refresh: refresh);
        if (!mounted || ticket != homeFeedRequest) return;
        setState(() {
          homeCalendar = result.data;
          homeFeedOffline = result.offline;
        });
      } else {
        final result = await lib.bangumi.browse(
          refresh: refresh,
          persist: !lib.private,
        );
        if (!mounted || ticket != homeFeedRequest) return;
        setState(() {
          homeRanking = result.data;
          homeFeedOffline = result.offline;
        });
      }
    } on Exception {
      if (mounted && ticket == homeFeedRequest) {
        setState(() => homeFeedFailed = true);
      }
    } finally {
      if (mounted && ticket == homeFeedRequest) {
        setState(() => homeFeedLoading = false);
      }
    }
  }

  void history() => setState(() {
    tab = 2;
    shelfTab = ShelfTab.history;
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lib,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= 720;
      final follows = lib.followStatuses;
      final mine = tab == 3;
      final bar = windowBar(
        primary: false,
        automaticallyImplyLeading: false,
        toolbarHeight: mine ? 72 : 64,
        titleSpacing: 16,
        title: mine
            ? Text(
                '我的',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              )
            : Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/icon/app_icon.png',
                      width: 34,
                      height: 34,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => CircleAvatar(
                        radius: 17,
                        backgroundColor: context.softMint,
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          color: context.mint,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Flexible(
                    child: Text(
                      'StarVeil',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
        actions: [
          if (lib.private)
            Tooltip(
              message: '无痕观看',
              child: Icon(Icons.visibility_off_outlined, color: context.mint),
            )
          else if (tab == 0 && !wide)
            IconButton(
              tooltip: '搜索作品',
              onPressed: () => select(1),
              icon: const Icon(Icons.search),
            ),
          if (mine) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: '全部设置',
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: context.palette.surfaceContainerHigh,
                  foregroundColor: context.muted,
                  minimumSize: const Size(92, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: () => showSettings(context, lib),
                icon: const Icon(Icons.tune_rounded, size: 20),
                label: const Text('设置'),
              ),
            ),
          ] else ...[
            IconButton(
              tooltip: '观看历史',
              onPressed: history,
              icon: const Icon(Icons.history_rounded),
            ),
            IconButton(
              tooltip: '来源与设置',
              onPressed: () => showSettings(context, lib),
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
          const SizedBox(width: 6),
        ],
      );
      return PopScope<void>(
        canPop: tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && tab != 0) select(0);
        },
        child: Scaffold(
          backgroundColor: wide ? context.palette.surfaceContainer : null,
        floatingActionButton: tab == 0 && showTopButton
            ? FloatingActionButton.small(
                heroTag: 'home-scroll-top',
                tooltip: '回到顶部',
                onPressed: () => homeScroll.animateTo(
                  0,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                ),
                child: const Icon(Icons.arrow_upward_rounded),
              )
            : null,
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: select,
                destinations: [
                  for (int i = 0; i < labels.length; i++)
                    NavigationDestination(
                      icon: Icon(icons[i]),
                      selectedIcon: Icon(selectedIcons[i]),
                      label: labels[i],
                    ),
                ],
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (wide)
                NavigationRail(
                  minWidth: 80,
                  backgroundColor: context.palette.surfaceContainer,
                  groupAlignment: 1,
                  leading: IconButton.filled(
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(56),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      backgroundColor: context.palette.primaryContainer,
                      foregroundColor: context.palette.onPrimaryContainer,
                    ),
                    tooltip: '搜索作品',
                    icon: const Icon(Icons.search_rounded),
                    onPressed: () => select(1),
                  ),
                  scrollable: true,
                  selectedIndex: tab,
                  onDestinationSelected: select,
                  labelType: NavigationRailLabelType.selected,
                  destinations: [
                    for (var i = 0; i < labels.length; i++)
                      NavigationRailDestination(
                        icon: Icon(icons[i]),
                        selectedIcon: Icon(selectedIcons[i]),
                        label: Text(labels[i]),
                      ),
                  ],
                ),
              Expanded(
                key: const ValueKey('pages'),
                child: Material(
                  color: context.paper,
                  borderRadius: wide
                      ? const BorderRadius.only(
                          topLeft: Radius.circular(16),
                          bottomLeft: Radius.circular(16),
                        )
                      : BorderRadius.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SizedBox(height: bar.preferredSize.height, child: bar),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: mine ? double.infinity : 1180,
                            ),
                            child: IndexedStack(
                              index: tab,
                              children: [
                                home(follows),
                                SearchPage(
                                  lib,
                                  pendingQuery: pendingSearch,
                                  searchTicket: searchTicket,
                                ),
                                shelf(follows),
                                if (mine)
                                  MyPage(
                                    lib,
                                    open: (section) => showSettings(
                                      context,
                                      lib,
                                      initial: section,
                                    ),
                                    history: history,
                                    downloads: () =>
                                        showDownloads(context, lib),
                                  )
                                else
                                  const SizedBox.shrink(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        ),
      );
    },
  );

  Widget home(List<FollowStatus> follows) {
    final recentWorks = <Watch>[];
    final seenWorks = <String>{};
    for (final item in lib.recent) {
      if (seenWorks.add(item.line.work)) {
        recentWorks.add(item);
        if (recentWorks.length >= 6) break;
      }
    }
    final w = selectedHeroWork == null
        ? lib.resume()
        : recentWorks
                  .where((item) => item.line.work == selectedHeroWork)
                  .firstOrNull ??
              lib.resume();
    final works = lib.works;
    final reminders = follows.where((f) => f.remind).toList()
      ..sort((a, b) => b.lastUpdate.compareTo(a.lastUpdate));
    final enabledSources = lib.sources.keys
        .where((id) => !lib.disabled.contains(id))
        .length;
    final today = DateTime.now().weekday;
    final header = <Widget>[
      HomeSearchBar(
        controller: homeSearch,
        sourceCount: enabledSources,
        onSubmit: submitHomeSearch,
        onSources: () =>
            showSettings(context, lib, initial: SettingsSection.sources),
      ),
      const SizedBox(height: 14),
      if (w != null || (works.isEmpty && homeTab == HomeTab.library))
        HomeHeroCard(
          resume: w,
          hasSources: lib.sources.isNotEmpty,
          recent: recentWorks,
          onSelectRecent: (item) =>
              setState(() => selectedHeroWork = item.line.work),
          onResume: () => resume(context, lib, w!),
          onDetails: () => showPage(context, Details(lib, w!.line)),
          onOpenFile: () => openVideo(context, lib),
          onSecondaryEmpty: () =>
              lib.sources.isEmpty ? importSource(context, lib) : select(1),
        ),
      if (reminders.isNotEmpty) ...[
        SectionHeader(
          '追更提醒',
          count: reminders.length,
          trailing: TextButton.icon(
            onPressed: () => setState(() {
              tab = 2;
              shelfTab = ShelfTab.follows;
            }),
            label: Text('全部追更（${follows.length}）'),
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
            iconAlignment: IconAlignment.end,
          ),
        ),
        for (final status in reminders.take(3)) followCard(status),
      ],
      HomeFeedBar(
        tab: homeTab,
        onSelect: selectHomeTab,
        libraryCount: works.length,
        weekday: homeWeekday,
        today: today,
        onWeekday: (day) => setState(() => homeWeekday = day),
        onOpenFile: () => openVideo(context, lib),
        onImportSource: () => importSource(context, lib),
        onOpenDiscovery: () => discover(
          context,
          lib,
          homeTab == HomeTab.ranking ? BrowseTab.ranking : BrowseTab.calendar,
        ),
      ),
    ];

    if (homeTab == HomeTab.library) {
      return _Works(
        lib,
        works,
        controller: homeScroll,
        header: [
          ...header,
          if (works.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '片库还没有作品，可以在上方搜索影视或番剧，或切换到「今日放送」「热门排行」浏览。',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
            ),
        ],
      );
    }

    final subjects = homeTab == HomeTab.calendar
        ? (homeCalendar[homeWeekday] ?? const <Subject>[])
        : homeRanking;
    final playable = lib.active
        .where((b) => !b.pending && !b.entry)
        .map((b) => b.work)
        .toSet();
    final feedHeader = <Widget>[
      ...header,
      if (lib.private)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            '无痕观看期间不加载在线放送表与排行榜。',
            style: TextStyle(color: context.muted, fontSize: 13),
          ),
        )
      else if (homeFeedOffline)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '暂时无法更新，正在显示上次保存的资料。',
            style: TextStyle(color: context.mint, fontSize: 13),
          ),
        )
      else if (homeFeedFailed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '暂时无法读取 Bangumi 资料。',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
              TextButton(
                onPressed: () => _loadHomeFeed(homeTab, refresh: true),
                child: const Text('重试'),
              ),
            ],
          ),
        )
      else if (!homeFeedLoading && subjects.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            homeTab == HomeTab.calendar ? '这一天暂无放送条目。' : '暂无榜单资料。',
            style: TextStyle(color: context.muted, fontSize: 13),
          ),
        ),
    ];

    final showSkeleton = !lib.private && homeFeedLoading;
    final itemCount = lib.private || homeFeedFailed
        ? 0
        : showSkeleton
        ? 10
        : subjects.length;

    return PosterList(
      controller: homeScroll,
      large: lib.largePosters,
      header: feedHeader,
      itemCount: itemCount,
      itemBuilder: (context, i) {
        if (showSkeleton) return PosterSkeletonCard(seed: i + 1);
        final s = subjects[i];
        final available = playable.contains(s.work);
        return PosterCard(
          title: s.title,
          poster: Poster(s.id, cover: s.cover, online: true, title: s.title),
          badge: homeTab == HomeTab.ranking && s.rank > 0 ? '#${s.rank}' : null,
          onTap: () => showPage(context, Details(lib, s.reference, online: s)),
          onPlay: available || lib.searchable.isNotEmpty
              ? () => quickPlay(context, lib, s.reference, online: s)
              : null,
          subtitle: Wrap(
            spacing: 5,
            children: [
              if (s.score > 0)
                Text('★ ${s.rating}', style: TextStyle(color: context.amberInk)),
              Text(
                available ? '已有来源' : '仅资料',
                style: TextStyle(
                  color: available ? context.mint : context.muted,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget followCard(FollowStatus status) => FollowCard(
    lib,
    status,
    onTap: () => showPage(context, Details(lib, status.follow.ref)),
  );

  List<Binding> _sortedFavorites() {
    final all = lib.favorites.values.toList();
    final filtered = statusFilter == null
        ? all
        : all.where((b) => lib.statusOf(b.work) == statusFilter).toList();
    if (shelfSort == 'title') {
      filtered.sort((a, b) => a.title.compareTo(b.title));
    } else if (shelfSort == 'score') {
      double scoreOf(Binding b) =>
          Subject.parse(b.data['subject'])?.score ?? 0;
      filtered.sort((a, b) => scoreOf(b).compareTo(scoreOf(a)));
    }
    return filtered;
  }

  Future<void> confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('清空观看历史？'),
        content: Text('将移除本机共 ${lib.history.length} 条观看进度记录，不影响收藏和追更。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      lib.clearHistory();
      historySearch.clear();
      setState(() => filter = '');
    }
  }

  Widget shelf(List<FollowStatus> follows) {
    final records = lib.recent.where((w) => w.line.matches(filter)).toList();
    final allFavorites = lib.favorites.values.toList();
    final favorites = shelfTab == ShelfTab.favorites
        ? _sortedFavorites()
        : const <Binding>[];
    final counts = {
      for (final s in WatchStatus.values)
        s: allFavorites.where((b) => lib.statusOf(b.work) == s).length,
    };
    return _Works(
      lib,
      favorites,
      showStatusBadge: shelfTab == ShelfTab.favorites && statusFilter == null,
      header: [
        ShelfHeaderBar(
          tab: shelfTab,
          onSelect: (next) => setState(() => shelfTab = next),
          favoriteCount: allFavorites.length,
          followCount: follows.length,
          historyCount: lib.history.length,
          localVideoCount: lib.videos.length,
          onLocalVideos: () => showPage(
            context,
            LocalVideos(lib, (b) => play(context, lib, Episode(b, [b]))),
          ),
          showDownloads: lib.downloads.available,
          downloadCount: lib.downloads.tasks.length,
          onDownloads: () => showDownloads(context, lib),
        ),
        if (shelfTab == ShelfTab.favorites && allFavorites.isNotEmpty) ...[
          ShelfFavoritesControls(
            totalCount: allFavorites.length,
            counts: counts,
            statusFilter: statusFilter,
            sort: shelfSort,
            onStatus: (next) => setState(() => statusFilter = next),
            onSort: (next) => setState(() => shelfSort = next),
          ),
          if (favorites.isEmpty)
            ShelfEmptyCard(
              icon: Icons.filter_list_off_rounded,
              title: '「${statusFilter!.label}」暂无作品',
              subtitle: '可在作品详情页切换追看状态，或查看全部收藏。',
              actionLabel: '查看全部',
              onAction: () => setState(() => statusFilter = null),
            ),
        ],
        if (shelfTab == ShelfTab.follows) ...[
          if (follows.isEmpty)
            ShelfEmptyCard(
              icon: Icons.notifications_none_rounded,
              title: '还没有追更作品',
              subtitle: '在作品详情点追更，即使暂时没有播放来源，也能在这里跟踪更新。',
              actionLabel: '去搜索作品',
              onAction: () => select(1),
            )
          else ...[
            if (follows.any((f) => f.follow.id.startsWith('bgm:')))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: context.palette.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.calendar_month_outlined,
                      color: context.mint,
                      size: 20,
                    ),
                    title: const Text(
                      '查看新番时间表',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      lib.private
                          ? '无痕观看期间不更新本机放送表'
                          : lib.hasSchedule
                          ? '已加载 Bangumi 放送表，实际资源以来源为准'
                          : '打开后按 Bangumi 放送表提示今日播出',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => discover(context, lib, BrowseTab.calendar),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '仅统计已加载的正片。导入或刷新来源后，新集会在首页提醒。',
                style: TextStyle(fontSize: 12.5, color: context.muted),
              ),
            ),
            for (final status in follows) followCard(status),
          ],
        ] else if (shelfTab == ShelfTab.history) ...[
          ShelfHistorySearchBar(
            controller: historySearch,
            hasQuery: filter.isNotEmpty,
            hasHistory: lib.history.isNotEmpty,
            onChanged: (s) => setState(() => filter = s),
            onClearQuery: () {
              historySearch.clear();
              setState(() => filter = '');
            },
            onClearAll: confirmClearHistory,
          ),
          const SizedBox(height: 14),
          if (records.isEmpty)
            ShelfEmptyCard(
              icon: Icons.history_rounded,
              title: lib.history.isEmpty ? '暂无观看记录' : '没有匹配的观看记录',
              subtitle: lib.history.isEmpty
                  ? '播放影视、番剧或本地视频后，进度会自动保存在这里。'
                  : '试试换一个片名关键词或清除筛选。',
              actionLabel: filter.isNotEmpty ? '清除筛选' : null,
              onAction: filter.isNotEmpty
                  ? () {
                      historySearch.clear();
                      setState(() => filter = '');
                    }
                  : null,
            ),
          for (final w in records)
            ShelfHistoryCard(
              watch: w,
              subject: Subject.parse(
                w.line.data['subject'] ??
                    lib.favorites[w.line.work]?.data['subject'] ??
                    lib.follows[w.line.work]?.ref.data['subject'],
              ),
              onResume: () => resume(context, lib, w),
              onDetails: () => showPage(context, Details(lib, w.line)),
              onRemove: () => lib.removeWatch(w.item),
            ),
        ] else if (lib.favorites.isEmpty)
          ShelfEmptyCard(
            icon: Icons.bookmark_border_rounded,
            title: '还没有收藏作品',
            subtitle: '在作品详情点收藏，就能按在看、想看、看过分类整理片库。',
            actionLabel: '去搜索作品',
            onAction: () => select(1),
          ),
      ],
    );
  }
}

class _Works extends StatelessWidget {
  const _Works(
    this.lib,
    this.works, {
    required this.header,
    this.localOnly = false,
    this.showStatusBadge = false,
    this.controller,
  });
  final bool localOnly;
  final bool showStatusBadge;
  final Library lib;
  final List<Binding> works;
  final List<Widget> header;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => PosterList(
    controller: controller,
    large: lib.largePosters,
    header: header,
    itemCount: works.length,
    itemBuilder: (context, i) {
      final b = works[i];
      final subject = Subject.parse(
        b.data['subject'] ??
            lib.favorites[b.work]?.data['subject'] ??
            lib.follows[b.work]?.ref.data['subject'],
      );
      final watch = lib.resume(b.work);
      final ratio = watch == null || watch.duration <= Duration.zero
          ? null
          : (watch.position.inMilliseconds / watch.duration.inMilliseconds)
                .clamp(0.0, 1.0);
      final episodeBadge = watch == null
          ? null
          : switch (watch.line.kind) {
              'regular' => '第 ${watch.line.number} 集',
              'special' => 'SP${watch.line.number}',
              _ => null,
            };
      final badge =
          episodeBadge ?? (showStatusBadge ? lib.statusOf(b.work).label : null);
      return PosterCard(
        title: b.title,
        poster: Poster(
          subject?.id ?? b.title.hashCode,
          cover: subject?.cover ?? '',
          title: b.title,
        ),
        badge: badge,
        progress: ratio,
        subtitle: Text(
          [
            if (b.year != null) '${b.year}',
            b.local ? '本地文件' : b.sourceName,
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => showPage(context, Details(lib, b, autoLoad: !localOnly)),
        onPlay: b.pending || localOnly && !b.local && !b.offline
            ? null
            : () => quickPlay(context, lib, b),
      );
    },
  );
}

class SearchPage extends StatefulWidget {
  const SearchPage(
    this.lib, {
    super.key,
    this.pendingQuery = '',
    this.searchTicket = 0,
  });
  final Library lib;
  final String pendingQuery;
  final int searchTicket;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final input = TextEditingController();
  String query = '';
  bool local = false;
  bool failuresExpanded = false;
  int generation = 0;
  final waiting = <String>{}, failed = <String>{}, found = <String>{};
  final access = <String, RuleAccessException>{};
  int count = 0;

  @override
  void initState() {
    super.initState();
    local = widget.lib.private;
    if (widget.pendingQuery.isNotEmpty) {
      input.text = widget.pendingQuery;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) search();
      });
    }
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchTicket != oldWidget.searchTicket &&
        widget.pendingQuery.isNotEmpty) {
      input.text = widget.pendingQuery;
      local = false;
      search();
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void search() {
    generation++;
    query = input.text.trim();
    waiting.clear();
    count = 0;
    failed.clear();
    access.clear();
    found.clear();
    failuresExpanded = false;
    if (!local && query.isNotEmpty) {
      final queue = widget.lib.searchable.toList();
      count = queue.length;
      for (final s in queue) {
        waiting.add(s.id);
      }
      _runBounded(queue, generation);
    }
    setState(() {});
  }

  Future<void> _runBounded(List<Source> queue, int ticket) async {
    const maxConcurrent = 5;
    var index = 0;
    Future<void> worker() async {
      while (mounted && generation == ticket && index < queue.length) {
        final s = queue[index++];
        await fetch(s, ticket);
      }
    }

    await Future.wait([
      for (var i = 0; i < min(maxConcurrent, queue.length); i++) worker(),
    ]);
  }

  Future<void> fetch(Source s, int ticket) async {
    final lib = widget.lib;
    if (mounted && generation == ticket) {
      setState(() {
        waiting.add(s.id);
        failed.remove(s.id);
        access.remove(s.id);
      });
    }
    try {
      final results = await lib.searchSource(s, query);
      if (!mounted ||
          generation != ticket ||
          lib.disabled.contains(s.id) ||
          lib.sources[s.id] != s) {
        return;
      }
      found.addAll(results.map((b) => b.work));
      lib.cacheResults(results);
    } catch (e) {
      if (mounted && generation == ticket && lib.current(s)) {
        failed.add(s.id);
        if (e is RuleAccessException) access[s.id] = e;
      }
    } finally {
      if (mounted && generation == ticket) setState(() => waiting.remove(s.id));
    }
  }

  List<Binding> _rankedHits(Library lib) {
    final raw = <String, Binding>{
      if (query.isNotEmpty)
        for (final b in lib.videos.values)
          if (b.matches(query)) b.work: b,
      for (final b in lib.works)
        if (b.matches(query) || found.contains(b.work)) b.work: b,
    }.values.toList();
    if (query.isEmpty) return raw;

    // 跨源聚合：同名非 Bangumi 结果按规范化标题去重，优先保留已收藏/续播条目，并按匹配度排序。
    final merged = <String, Binding>{};
    final sourceCount = <String, int>{};
    int priority(Binding b) =>
        (b.work.startsWith('bgm:') ? 4 : 0) +
        (lib.favorites.containsKey(b.work) ? 3 : 0) +
        (lib.resume(b.work) != null ? 2 : 0) +
        (b.local ? 1 : 0);

    for (final b in raw) {
      final groupKey = b.work.startsWith('bgm:') || b.local
          ? b.work
          : 'title:${normalizeSeriesTitle(b.title)}:${b.year ?? ''}';
      sourceCount[groupKey] = (sourceCount[groupKey] ?? 0) + 1;
      final existing = merged[groupKey];
      if (existing == null || priority(b) > priority(existing)) {
        merged[groupKey] = b;
      }
    }

    final normQuery = normalizeSeriesTitle(query);
    int relevance(Binding b) {
      final normTitle = normalizeSeriesTitle(b.title);
      if (normTitle == normQuery) return 0;
      if (normTitle.startsWith(normQuery)) return 1;
      if (normTitle.contains(normQuery)) return 2;
      return 3;
    }

    final list = merged.entries.toList()
      ..sort((a, b) {
        final r = relevance(a.value).compareTo(relevance(b.value));
        if (r != 0) return r;
        final sc = (sourceCount[b.key] ?? 1).compareTo(sourceCount[a.key] ?? 1);
        if (sc != 0) return sc;
        return priority(b.value).compareTo(priority(a.value));
      });
    return [for (final e in list) e.value];
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.lib;
    final hits = _rankedHits(lib);
    final failedSources = [
      for (final id in failed)
        if (lib.sources[id] case final source? when lib.current(source)) source,
    ];
    final collapseFailures = failedSources.length > 2;
    return _Works(
      lib,
      hits,
      localOnly: local,
      header: [
        TextField(
          controller: input,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => search(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜索影视、番剧或本地视频',
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (input.text.isNotEmpty)
                  IconButton(
                    onPressed: () {
                      input.clear();
                      search();
                    },
                    icon: const Icon(Icons.close_rounded, size: 19),
                    tooltip: '清空',
                  ),
                IconButton(
                  onPressed: search,
                  icon: const Icon(Icons.search),
                  tooltip: '搜索',
                ),
              ],
            ),
          ),
        ),
        SwitchListTile(
          value: local,
          onChanged: (v) {
            local = v;
            search();
          },
          title: const Text('仅搜索本机记录'),
          subtitle: Text(local ? '不会请求在线服务' : '已启用的在线来源将收到搜索词'),
        ),
        if (!local)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => discover(
                context,
                lib,
                BrowseTab.search,
                query: input.text.trim(),
              ),
              icon: const Icon(Icons.travel_explore),
              label: const Text('用当前关键词搜索 Bangumi'),
            ),
          ),
        if (count > 0)
          Text(
            '已完成 ${count - waiting.length} / $count 个来源 · ${failed.length} 个失败',
            style: TextStyle(color: context.muted),
          ),
        if (waiting.isNotEmpty) ...[
          const LinearProgressIndicator(),
          Text('正在搜索 ${waiting.length} 个来源'),
        ],
        if (collapseFailures) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ActionChip(
                avatar: Icon(
                  failuresExpanded
                      ? Icons.expand_less_rounded
                      : Icons.warning_amber_rounded,
                  size: 16,
                ),
                label: Text(
                  failuresExpanded
                      ? '收起 ${failedSources.length} 个失败来源'
                      : '${failedSources.length} 个来源连接失败 · 查看详情',
                ),
                onPressed: () =>
                    setState(() => failuresExpanded = !failuresExpanded),
              ),
              TextButton.icon(
                onPressed: () =>
                    _runBounded(List<Source>.of(failedSources), generation),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试全部'),
              ),
            ],
          ),
        ],
        if (!collapseFailures || failuresExpanded)
          for (final source in failedSources)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: () => fetch(source, generation),
                  child: Text(
                    '${source.name} ${access[source.id]?.message ?? '连接失败'} · 重试',
                  ),
                ),
                if (access[source.id] != null && source.rule != null)
                  TextButton.icon(
                    onPressed: () => showSourceSite(
                      context,
                      lib,
                      source,
                      reason: access[source.id]?.message,
                    ),
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('打开原站'),
                  ),
              ],
            ),
        if (hits.isEmpty && waiting.isEmpty)
          Section(query.isEmpty ? '输入片名或集号开始搜索' : '没有匹配的作品')
        else
          const SizedBox(height: 12),
      ],
    );
  }
}

void quickPlay(
  BuildContext context,
  Library lib,
  Binding work, {
  Subject? online,
}) {
  final ep = startingEpisode(lib, work, lib.episodes(work));
  if (ep != null) {
    play(context, lib, ep);
  } else {
    showPage(context, Details(lib, work, online: online, autoplay: true));
  }
}

// 从同一作品中选取可续播条目。已有进度不跨剪辑自动套用。
Episode? startingEpisode(Library lib, Binding work, List<Episode> episodes) {
  final saved = lib.resume(work.work);
  final available = episodes.where((e) => e.lines.isNotEmpty);
  if (saved != null) {
    return available
        .where(
          (e) =>
              e.id == saved.item && e.lines.any((b) => b.sameCut(saved.line)),
        )
        .firstOrNull;
  }
  final regular = available.where((e) => e.info.kind == 'regular');
  return regular.where((e) => lib.history[e.id]?.done != true).firstOrNull ??
      regular.firstOrNull ??
      available.firstOrNull;
}

class Details extends StatefulWidget {
  const Details(
    this.lib,
    this.work, {
    super.key,
    this.online,
    this.autoplay = false,
    this.autoLoad = true,
  });
  final Subject? online;
  final Library lib;
  final Binding work;
  final bool autoplay, autoLoad;
  @override
  State<Details> createState() => _DetailsState();
}

class _DetailsState extends State<Details> {
  Library get lib => widget.lib;
  Binding get work => widget.work;
  Subject? get online => widget.online;
  final lookupKey = GlobalKey<EpisodeLookupState>();
  Subject? loadedSubject;
  bool loading = false;
  bool loadingSubject = false;
  bool subjectOffline = false;
  int tab = 0;
  String? loadError;
  RuleAccessException? access;
  List<SubjectComment> comments = const [];
  bool commentsLoaded = false,
      loadingComments = false,
      loadingMoreComments = false,
      hasMoreComments = false,
      commentsFailed = false;
  int commentsOffset = 0;
  List<SubjectCharacter> characters = const [];
  bool charactersLoaded = false,
      loadingCharacters = false,
      charactersFailed = false;
  List<SubjectRelation> relations = const [];
  bool relationsLoaded = false,
      loadingRelations = false,
      relationsFailed = false;
  List<SubjectPerson> persons = const [];
  bool personsLoaded = false, loadingPersons = false, personsFailed = false;
  bool episodeGrid = false;
  bool reverseEpisodes = false;

  void _selectTab(int next) {
    setState(() => tab = next);
    final id = online?.id;
    if (id == null) return;
    if (next == 2 && !commentsLoaded && !loadingComments) {
      _loadComments(id);
    } else if (next == 3 && !charactersLoaded && !loadingCharacters) {
      _loadCharacters(id);
    } else if (next == 4 && !relationsLoaded && !loadingRelations) {
      _loadRelations(id);
    } else if (next == 5 && !personsLoaded && !loadingPersons) {
      _loadPersons(id);
    }
  }

  Future<void> _loadComments(int id, {bool more = false}) async {
    if (more && (loadingMoreComments || !hasMoreComments)) return;
    setState(() {
      if (more) {
        loadingMoreComments = true;
      } else {
        loadingComments = true;
        commentsFailed = false;
        commentsOffset = 0;
      }
    });
    try {
      final fetched = await lib.bangumi.comments(
        id,
        offset: more ? commentsOffset : 0,
      );
      if (!mounted) return;
      setState(() {
        comments = more ? [...comments, ...fetched] : fetched;
        commentsLoaded = true;
        commentsOffset = (more ? commentsOffset : 0) + Bangumi.pageSize;
        hasMoreComments = fetched.length >= Bangumi.pageSize;
      });
    } on Exception {
      if (mounted) setState(() => commentsFailed = true);
    } finally {
      if (mounted) {
        setState(() {
          loadingComments = false;
          loadingMoreComments = false;
        });
      }
    }
  }

  Future<void> _loadCharacters(int id, {bool refresh = false}) async {
    setState(() {
      loadingCharacters = true;
      charactersFailed = false;
    });
    try {
      final result = await lib.bangumi.characters(
        id,
        persist: !lib.private,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        characters = result.data;
        charactersLoaded = true;
      });
    } on Exception {
      if (mounted) setState(() => charactersFailed = true);
    } finally {
      if (mounted) setState(() => loadingCharacters = false);
    }
  }

  Future<void> _loadRelations(int id, {bool refresh = false}) async {
    setState(() {
      loadingRelations = true;
      relationsFailed = false;
    });
    try {
      final result = await lib.bangumi.relations(
        id,
        persist: !lib.private,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        relations = result.data;
        relationsLoaded = true;
      });
    } on Exception {
      if (mounted) setState(() => relationsFailed = true);
    } finally {
      if (mounted) setState(() => loadingRelations = false);
    }
  }

  Future<void> _loadPersons(int id, {bool refresh = false}) async {
    setState(() {
      loadingPersons = true;
      personsFailed = false;
    });
    try {
      final result = await lib.bangumi.persons(
        id,
        persist: !lib.private,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        persons = result.data;
        personsLoaded = true;
      });
    } on Exception {
      if (mounted) setState(() => personsFailed = true);
    } finally {
      if (mounted) setState(() => loadingPersons = false);
    }
  }

  @override
  void initState() {
    super.initState();
    loadedSubject = online;
    if (online != null) fetchSubject();
    if (!widget.autoLoad || online != null || !canRefresh) return;
    if ((work.entry || widget.autoplay) &&
        lib.episodes(work).every((e) => e.lines.isEmpty)) {
      loadEpisodes(autoplay: widget.autoplay);
    }
  }

  Future<void> fetchSubject({bool refresh = false}) async {
    final target = online;
    if (target == null) return;
    if (!loadingSubject) setState(() => loadingSubject = true);
    try {
      final result = await lib.bangumi.subject(
        target.id,
        refresh: refresh,
        persist: !lib.private,
      );
      if (!mounted) return;
      setState(() {
        loadedSubject = result.data;
        subjectOffline = result.offline;
      });
    } on Exception {
      if (mounted) setState(() => subjectOffline = true);
    } finally {
      if (mounted) setState(() => loadingSubject = false);
    }
  }

  bool get canRefresh =>
      lib.sources[work.source]?.search != null &&
      !lib.disabled.contains(work.source);

  void playLoaded() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final ep = startingEpisode(lib, work, lib.episodes(work));
    if (ep != null) play(context, lib, ep);
  }

  Future<void> loadEpisodes({bool autoplay = false}) async {
    if (loading || !canRefresh) return;
    final source = lib.sources[work.source]!;
    setState(() {
      loading = true;
      loadError = null;
      access = null;
    });
    RuleAccessException? restriction;
    final ok = await lib.refresh(work, onAccess: (e) => restriction = e);
    if (!mounted) return;
    setState(() {
      loading = false;
      if (!ok && lib.current(source)) {
        access = restriction;
        loadError = restriction?.message ?? '无法加载分集，请检查网络和选集规则';
      }
    });
    if (autoplay && ok && lib.current(source)) playLoaded();
  }

  Widget _episodeList(
    BuildContext context,
    List<Episode> episodes,
    Follow? follow,
    Iterable<Binding> pending,
    bool noLines,
    int? subjectId,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (loading) ...[
        const LinearProgressIndicator(),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('正在加载分集…'),
        ),
      ],
      if (loadError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(loadError!),
        ),
      if (access != null &&
          canRefresh &&
          lib.sources[work.source]?.rule != null)
        TextButton(
          onPressed: () => showSourceSite(
            context,
            lib,
            lib.sources[work.source]!,
            reason: access?.message,
          ),
          child: const Text('打开原站'),
        ),
      if (episodes.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Text(
                '共 ${episodes.length} 集',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.muted,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () =>
                    setState(() => reverseEpisodes = !reverseEpisodes),
                icon: Icon(
                  reverseEpisodes
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 16,
                ),
                label: Text(reverseEpisodes ? '倒序' : '正序'),
              ),
              IconButton(
                tooltip: episodeGrid ? '列表视图' : '网格选集',
                onPressed: () => setState(() => episodeGrid = !episodeGrid),
                icon: Icon(
                  episodeGrid
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      for (final group in episodes.map((ep) => ep.info.group).toSet()) ...[
        Section(
          episodes
              .firstWhere((e) => e.info.group == group)
              .info
              .label
              .split(' · ')
              .first
              .replaceFirst(RegExp(r'特别篇 \d+'), '特别篇'),
        ),
        if (episodeGrid)
          Builder(
            builder: (context) {
              final rawGroup = episodes
                  .where((e) => e.info.group == group)
                  .toList();
              final groupEps = reverseEpisodes
                  ? rawGroup.reversed.toList()
                  : rawGroup;
              final cols = MediaQuery.sizeOf(context).width >= 900
                  ? 8
                  : MediaQuery.sizeOf(context).width >= 600
                  ? 6
                  : 4;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.0,
                  ),
                  itemCount: groupEps.length,
                  itemBuilder: (context, idx) {
                    final e = groupEps[idx];
                    final available = e.lines.isNotEmpty;
                    final watched = lib.history[e.id];
                    final isUnread =
                        follow?.unread.contains(e.id) == true &&
                        watched == null;
                    final label = switch (e.info.kind) {
                      'regular' => '第${e.info.number}集',
                      'special' => 'SP${e.info.number}',
                      _ => e.info.label,
                    };
                    return Material(
                      color: watched?.done == true
                          ? context.palette.primaryContainer.withValues(
                              alpha: 0.45,
                            )
                          : context.palette.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: available ? () => play(context, lib, e) : null,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: watched != null
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: available
                                      ? context.palette.onSurface
                                      : context.muted,
                                ),
                              ),
                            ),
                            if (isUnread)
                              Positioned(
                                top: 5,
                                right: 5,
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: context.mint,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          )
        else
          for (final e in (reverseEpisodes
              ? episodes.where((e) => e.info.group == group).toList().reversed
              : episodes.where((e) => e.info.group == group)))
            Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: context.palette.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                title: Text(e.info.label),
                subtitle: Text(
                  e.lines.isEmpty
                      ? '暂无可用来源'
                      : [
                          if (follow?.unread.contains(e.id) == true &&
                              !lib.history.containsKey(e.id))
                            '新集',
                          '${e.lines.length} 条线路',
                          lib.history[e.id]?.done == true
                              ? '已看'
                              : clock(
                                  lib.history[e.id]?.position ?? Duration.zero,
                                ),
                        ].join(' · '),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (e.lines.any(
                      (b) =>
                          supportsSite(lib, b) &&
                          (lib.history[e.id] == null ||
                              b.sameCut(lib.history[e.id]!.line)),
                    ))
                      IconButton(
                        tooltip: '网页播放',
                        icon: const Icon(Icons.language),
                        onPressed: () => playEpisodePage(context, lib, e),
                      ),
                    if (lib.downloads.available &&
                        e.lines.any(
                          (b) => !b.offline && !b.local && !b.pending,
                        ))
                      DownloadButton(lib.downloads, e),
                    const Icon(Icons.play_circle_outline),
                  ],
                ),
                enabled: e.lines.isNotEmpty,
                onTap: () => play(context, lib, e),
              ),
            ),
          ),
      ],
      if (!loading &&
          (noLines || follow != null && subjectId == null) &&
          canRefresh)
        TextButton(
          onPressed: () => loadEpisodes(autoplay: widget.autoplay),
          child: Text(
            loadError != null
                ? '重试加载分集'
                : work.entry && episodes.isEmpty
                ? '加载分集'
                : '刷新在线分集',
          ),
        ),
      if (noLines && (!work.entry || lib.disabled.contains(work.source)))
        TextButton(
          onPressed: () => showSettings(
            context,
            lib,
            initial: SettingsSection.sources,
          ),
          child: const Text('暂无可用来源 · 查看设置'),
        ),
      if (pending.isNotEmpty) const Section('待核对与人工关联'),
      for (final b in pending)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: context.palette.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              title: Text('${b.sourceName} · ${b.label}'),
              trailing: TextButton(
                onPressed: () async {
                  if (lib.links.containsKey(b.key)) {
                    lib.bind(b, null);
                    return;
                  }
                  final target = await showDialog<Binding>(
                    context: context,
                    builder: (c) => SimpleDialog(
                      title: const Text('关联到此集'),
                      children: [
                        for (final e in episodes)
                          SimpleDialogOption(
                            onPressed: () => Navigator.pop(c, e.info),
                            child: Text(e.info.label),
                          ),
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('保持独立'),
                        ),
                      ],
                    ),
                  );
                  if (target != null) lib.bind(b, target);
                },
                child: Text(lib.links.containsKey(b.key) ? '撤销关联' : '核对来源'),
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lib,
    builder: (context, _) {
      final episodes = lib.episodes(work);
      final start = startingEpisode(lib, work, episodes);
      final noLines = episodes.every((e) => e.lines.isEmpty);
      final pending = lib.active.where((b) => b.work == work.work && b.pending);
      final saved = lib.favorites.containsKey(work.work);
      final follow = lib.follows[work.work];
      final subjectId = work.work.startsWith('bgm:')
          ? int.tryParse(work.work.substring(4))
          : null;
      final subject =
          loadedSubject ?? online ?? Subject.parse(work.data['subject']);
      final favorite = FilledButton.icon(
        style: FilledButton.styleFrom(shape: const StadiumBorder()),
        icon: Icon(saved ? Icons.favorite : Icons.favorite_border),
        label: Text(saved ? '已收藏' : '收藏'),
        onPressed: () {
          lib.favorite(work);
          if (saved) {
            message(
              context,
              '已取消收藏',
              undo: () {
                if (!lib.favorites.containsKey(work.work)) {
                  lib.favorite(work);
                }
              },
            );
          }
        },
      );
      final actions = FollowActions(lib, work, favorite: favorite);
      final showTabs = online != null;
      final tabs = [
        '概览',
        episodes.isEmpty ? '选集' : '选集 (${episodes.length})',
        '吐槽',
        '角色',
        '关联',
        '制作人员',
      ];
      final hasFab =
          start != null ||
          (online != null && noLines && lib.searchable.isNotEmpty);
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: windowBar(
          title: const SizedBox.shrink(),
          backgroundColor: Colors.transparent,
        ),
        floatingActionButton: start != null
            ? FloatingActionButton.extended(
                backgroundColor: context.palette.primaryContainer,
                foregroundColor: context.palette.onPrimaryContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: Text(
                    '${lib.resume(work.work) == null ? '播放' : '续播'} · ${start.info.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                onPressed: () => play(context, lib, start),
              )
            : online != null && noLines && lib.searchable.isNotEmpty
            ? FloatingActionButton.extended(
                backgroundColor: context.palette.primaryContainer,
                foregroundColor: context.palette.onPrimaryContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('开始观看'),
                onPressed: () {
                  if (tab != 0) setState(() => tab = 0);
                  lookupKey.currentState?.search();
                },
              )
            : null,
        body: ListView(
          padding: EdgeInsets.only(bottom: hasFab ? 88 : 28),
          children: [
            DetailsHero(
              seed: subject?.id ?? work.title.hashCode,
              title: subject?.title ?? work.title,
              original: subject?.original ?? '',
              cover: subject?.cover ?? '',
              online: subject != null,
              date: subject?.date ?? '',
              metaLabel: work.year != null ? '年份:' : '来源:',
              metaValue: work.year?.toString() ?? work.sourceName,
              score: subject?.score ?? 0,
              ratingTotal: subject?.ratingTotal ?? 0,
              rank: subject?.rank ?? 0,
              episodes: subject?.episodes ?? 0,
              ratingCounts: subject?.ratingCounts ?? const [],
              actions: actions,
            ),
            if (showTabs) ...[
              DetailsTabStrip(
                tabs: tabs,
                index: tab,
                onChanged: _selectTab,
              ),
              const SizedBox(height: 4),
            ],
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showTabs && tab == 0) ...[
                        SubjectOverview(
                          subject,
                          id: online!.id,
                          loading: loadingSubject,
                          offline: subjectOffline,
                          onRetry: () => fetchSubject(refresh: true),
                        ),
                        const SizedBox(height: 12),
                        if (subjectId != null && lib.searchable.isNotEmpty)
                          EpisodeLookup(
                            lib,
                            (loadedSubject ?? online)?.reference ?? work,
                            key: lookupKey,
                            onPlay: playLoaded,
                            autoSearch:
                                widget.autoplay &&
                                widget.autoLoad &&
                                noLines &&
                                (online != null || !canRefresh),
                          ),
                        if (subjectId != null && !lib.private)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: TextButton.icon(
                              onPressed: () => showPage(
                                context,
                                BangumiSyncPage(lib, work: work),
                              ),
                              icon: const Icon(Icons.sync),
                              label: const Text('同步 Bangumi 追番进度'),
                            ),
                          ),
                        if (noLines && lib.searchable.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              '暂无可搜索的播放来源。可以先收藏或追更，启用搜索来源后再查找分集。',
                              style: TextStyle(color: context.muted),
                            ),
                          ),
                      ] else if (showTabs && tab == 2) ...[
                        SubjectCommentsView(
                          comments: comments,
                          loading: loadingComments,
                          loadingMore: loadingMoreComments,
                          hasMore: hasMoreComments,
                          failed: commentsFailed,
                          onRetry: () => _loadComments(online!.id),
                          onLoadMore: () => _loadComments(online!.id, more: true),
                        ),
                      ] else if (showTabs && tab == 3) ...[
                        SubjectCharactersView(
                          characters: characters,
                          loading: loadingCharacters,
                          failed: charactersFailed,
                          onRetry: () =>
                              _loadCharacters(online!.id, refresh: true),
                        ),
                      ] else if (showTabs && tab == 4) ...[
                        SubjectRelationsView(
                          relations: relations,
                          loading: loadingRelations,
                          failed: relationsFailed,
                          onRetry: () =>
                              _loadRelations(online!.id, refresh: true),
                          onOpenAnime: (rel) {
                            final target = Subject.parse({
                              'id': rel.id,
                              'type': 2,
                              'name': rel.original,
                              'name_cn': rel.title,
                              if (rel.image.isNotEmpty)
                                'images': {'common': rel.image},
                            });
                            if (target == null) return;
                            showPage(
                              context,
                              Details(lib, target.reference, online: target),
                            );
                          },
                        ),
                      ] else if (showTabs && tab == 5) ...[
                        SubjectStaffView(
                          persons: persons,
                          loading: loadingPersons,
                          failed: personsFailed,
                          onRetry: () => _loadPersons(online!.id, refresh: true),
                        ),
                      ] else ...[
                        if (online == null &&
                            subjectId != null &&
                            lib.searchable.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: EpisodeLookup(
                              lib,
                              (loadedSubject ?? online)?.reference ?? work,
                              key: lookupKey,
                              onPlay: playLoaded,
                              autoSearch:
                                  widget.autoplay &&
                                  widget.autoLoad &&
                                  noLines &&
                                  !canRefresh,
                            ),
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (online == null && subjectId != null)
                              TextButton.icon(
                                onPressed: () => showPage(
                                  context,
                                  Details(
                                    lib,
                                    work,
                                    online:
                                        Subject.parse(work.data['subject']) ??
                                        Subject.parse({
                                          'id': subjectId,
                                          'name': work.title,
                                        }),
                                  ),
                                ),
                                icon: const Icon(Icons.info_outline),
                                label: const Text('查看 Bangumi 资料'),
                              ),
                            if (subjectId != null && !lib.private)
                              TextButton.icon(
                                onPressed: () => showPage(
                                  context,
                                  BangumiSyncPage(lib, work: work),
                                ),
                                icon: const Icon(Icons.sync),
                                label: const Text('同步 Bangumi 追番进度'),
                              ),
                          ],
                        ),
                        _episodeList(
                          context,
                          episodes,
                          follow,
                          pending,
                          noLines,
                          subjectId,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

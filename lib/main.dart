import 'dart:math' show max;
import 'dart:io';

import 'download_ui.dart';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'backup_ui.dart';
import 'bangumi.dart';
import 'bangumi_sync_ui.dart';
import 'catalog.dart';
import 'discovery.dart';
import 'follow.dart';
import 'follow_ui.dart';
import 'library.dart';
import 'local_videos.dart';
import 'player.dart';
import 'theme.dart';
import 'subscriptions.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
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
    // SQLite 可能以只读方式打开现有文件，启动时先验证写事务可用。
    db.execute('BEGIN IMMEDIATE');
    db.execute('ROLLBACK');
    return Library(db, downloadDir: Directory('${dir.path}/offline'));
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

  @override
  Widget build(BuildContext context) => FutureBuilder<Library>(
    future: opening,
    builder: (context, result) {
      if (result.hasData) return StarVeil(result.requireData);
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(),
        home: Scaffold(
          body: Center(
            child: result.hasError
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.folder_off_outlined,
                          color: mint,
                          size: 38,
                        ),
                        const Section('无法打开本机片库'),
                        const Text(
                          '请检查存储空间、目录写入权限和文件占用，然后重试。',
                          textAlign: TextAlign.center,
                        ),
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

class StarVeil extends StatelessWidget {
  const StarVeil(this.library, {super.key});
  final Library library;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'StarVeil',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Home(library),
  );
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
    final source = Source.parse(await file.readAsString());
    if (!context.mounted) return;
    await previewSource(context, lib, source);
  } on FormatException catch (e) {
    if (context.mounted) message(context, '导入失败 · ${e.message}');
  } catch (_) {
    if (context.mounted) message(context, '读取失败，请检查规则文件');
  }
}

void discover(
  BuildContext context,
  Library lib,
  BrowseTab tab, {
  String query = '',
}) {
  showPage(
    context,
    DiscoveryPage(lib, tab, (s) {
      if (context.mounted) {
        showPage(context, Details(lib, s.reference, online: s));
      }
    }, query: query),
  );
}

class SourcesPage extends StatelessWidget {
  const SourcesPage(this.lib, {super.key});
  final Library lib;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('来源与设置')),
    body: ListenableBuilder(
      listenable: lib,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(22),
        children: [
          SwitchListTile(
            title: const Text('无痕观看'),
            subtitle: const Text('不保存观看记录与线路偏好，断开 Bangumi 账号。主动收藏和追更仍会保存。'),
            value: lib.private,
            onChanged: lib.privacy,
          ),
          ListTile(
            leading: const Icon(Icons.cloud_outlined, color: mint),
            title: const Text('WebDAV 备份与恢复'),
            subtitle: const Text('手动上传、预览恢复或撤销上次恢复'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showPage(context, BackupPage(lib)),
          ),
          ListTile(
            leading: const Icon(Icons.account_circle_outlined, color: mint),
            title: const Text('Bangumi 账号与同步'),
            subtitle: Text(
              lib.private
                  ? '无痕观看期间暂停同步'
                  : lib.account == null
                  ? '连接账号，逐部同步收藏和已看集'
                  : '已连接 @${lib.account!.username}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showPage(context, BangumiSyncPage(lib)),
          ),
          const Section('番剧来源'),
          SourceManager(lib),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => importSource(context, lib),
              icon: const Icon(Icons.add),
              label: const Text('导入规则文件'),
            ),
          ),
        ],
      ),
    ),
  );
}

class Home extends StatefulWidget {
  const Home(this.lib, {super.key});
  final Library lib;
  @override
  State<Home> createState() => _HomeState();
}

enum _Shelf { favorites, follows, history }

class _HomeState extends State<Home> {
  int tab = 0;
  _Shelf shelfTab = _Shelf.favorites;
  String filter = '';
  Library get lib => widget.lib;
  static const labels = ['首页', '搜索', '片库'];
  static const icons = [
    Icons.home_rounded,
    Icons.search,
    Icons.video_library_outlined,
  ];
  void select(int i) => setState(() => tab = i);
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lib,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= 720;
      final follows = lib.followStatuses;
      return Scaffold(
        appBar: AppBar(
          toolbarHeight: 72,
          titleSpacing: 20,
          title: Row(
            children: [
              const Icon(Icons.auto_awesome, color: mint),
              const SizedBox(width: 9),
              const Text(
                'StarVeil',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              if (wide) ...[
                const Spacer(),
                for (int i = 0; i < 3; i++)
                  TextButton.icon(
                    onPressed: () => select(i),
                    icon: Icon(icons[i]),
                    style: TextButton.styleFrom(
                      foregroundColor: i == tab ? mint : muted,
                    ),
                    label: Text(labels[i]),
                  ),
                const Spacer(),
              ],
            ],
          ),
          actions: [
            if (lib.private)
              const Icon(Icons.visibility_off_outlined, color: mint),
            IconButton(
              tooltip: '来源与设置',
              onPressed: () => showPage(context, SourcesPage(lib)),
              icon: const Icon(Icons.tune),
            ),
            const SizedBox(width: 12),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: select,
                destinations: [
                  for (int i = 0; i < 3; i++)
                    NavigationDestination(
                      icon: Icon(icons[i]),
                      label: labels[i],
                    ),
                ],
              ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1210),
            child: IndexedStack(
              index: tab,
              children: [home(follows), SearchPage(lib), shelf(follows)],
            ),
          ),
        ),
      );
    },
  );
  Widget home(List<FollowStatus> follows) {
    final w = lib.resume();
    final b = w?.line;
    final reminders = follows.where((f) => f.remind).toList()
      ..sort((a, b) => b.lastUpdate.compareTo(a.lastUpdate));
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        BannerArt(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                w == null ? 'STARVEIL   /   番剧' : '继续观看   /   ${b!.label}',
                style: const TextStyle(
                  color: mint,
                  letterSpacing: 1.3,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                b?.title ?? '从一个视频开始',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: MediaQuery.sizeOf(context).width < 660 ? 29 : 43,
                  fontWeight: FontWeight.w800,
                  height: 1.26,
                ),
              ),
              const SizedBox(height: 12),
              if (w != null) ...[
                Text('${clock(w.position)}  /  ${clock(w.duration)}'),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value:
                      w.position.inMilliseconds /
                      max(1, w.duration.inMilliseconds),
                  borderRadius: BorderRadius.circular(8),
                ),
              ] else
                const Text(
                  '打开本地视频，或添加自己的番剧来源。',
                  style: TextStyle(color: Color(0xffdeebfb)),
                ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (w != null) ...[
                    FilledButton.icon(
                      onPressed: () => resume(context, lib, w),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('继续观看'),
                    ),
                    OutlinedButton(
                      onPressed: () => showPage(context, Details(lib, b!)),
                      child: const Text('查看详情'),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      onPressed: () => openVideo(context, lib),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('打开文件'),
                    ),
                    OutlinedButton(
                      onPressed: () => lib.sources.isEmpty
                          ? importSource(context, lib)
                          : select(1),
                      child: Text(lib.sources.isEmpty ? '添加来源' : '搜索作品'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (w != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => openVideo(context, lib),
                  icon: const Icon(Icons.folder_open),
                  label: const Text('打开文件'),
                ),
                TextButton.icon(
                  onPressed: () => importSource(context, lib),
                  icon: const Icon(Icons.add),
                  label: const Text('添加来源'),
                ),
              ],
            ),
          ),
        if (reminders.isNotEmpty) ...[
          const Section('追更提醒'),
          for (final status in reminders.take(3)) followCard(status),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                tab = 2;
                shelfTab = _Shelf.follows;
              }),
              label: Text('全部追更（${follows.length}）'),
              icon: const Icon(Icons.chevron_right),
            ),
          ),
        ],
        const Section('发现番剧'),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: () => discover(context, lib, BrowseTab.calendar),
              icon: const Icon(Icons.calendar_month_outlined, color: mint),
              label: const Text('新番时间表'),
            ),
            OutlinedButton.icon(
              onPressed: () => discover(context, lib, BrowseTab.ranking),
              icon: const Icon(Icons.leaderboard_outlined, color: mint),
              label: const Text('动画排行榜'),
            ),
            OutlinedButton.icon(
              onPressed: () => discover(context, lib, BrowseTab.search),
              icon: const Icon(Icons.travel_explore, color: mint),
              label: const Text('Bangumi 搜番'),
            ),
          ],
        ),
        if (lib.works.isNotEmpty) ...[
          const Section('我的番剧'),
          ...cards(context, lib, lib.works),
        ] else ...[
          const Section('开始追番'),
          ListTile(
            tileColor: panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            leading: const Icon(Icons.playlist_add, color: mint),
            title: const Text('管理番剧来源'),
            subtitle: const Text('导入规则或添加订阅，搜索番剧并选集'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showPage(context, SourcesPage(lib)),
          ),
        ],
      ],
    );
  }

  Widget followCard(FollowStatus status) => FollowCard(
    lib,
    status,
    onTap: () => showPage(context, Details(lib, status.follow.ref)),
  );

  Widget shelf(List<FollowStatus> follows) {
    final records = lib.recent.where((w) => w.line.matches(filter));
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Wrap(
          spacing: 10,
          children: [
            ActionChip(
              avatar: const Icon(Icons.folder_open, size: 18),
              label: const Text('本地视频'),
              onPressed: () => showPage(
                context,
                LocalVideos(lib, (b) => play(context, lib, Episode(b, [b]))),
              ),
            ),
            if (lib.downloads.available)
              ActionChip(
                avatar: const Icon(Icons.download_done, size: 18),
                label: const Text('离线下载'),
                onPressed: () => showPage(
                  context,
                  DownloadPage(
                    lib.downloads,
                    (b) => play(context, lib, Episode(b, [b])),
                  ),
                ),
              ),
            for (final page in _Shelf.values)
              ChoiceChip(
                label: Text(switch (page) {
                  _Shelf.favorites => '收藏',
                  _Shelf.follows => '追更',
                  _Shelf.history => '历史',
                }),
                selected: shelfTab == page,
                onSelected: (_) => setState(() => shelfTab = page),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (shelfTab == _Shelf.follows) ...[
          if (follows.isEmpty)
            const Text('在作品详情点追更，即使还没有播放来源，也能在这里找到它。')
          else ...[
            if (follows.any((f) => f.follow.id.startsWith('bgm:')))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_month_outlined, color: mint),
                title: const Text('查看新番时间表'),
                subtitle: Text(
                  lib.private
                      ? '无痕观看期间不更新本机放送表'
                      : lib.hasSchedule
                      ? '已加载 Bangumi 放送表，实际资源以来源为准'
                      : '打开后按 Bangumi 放送表提示今日播出',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => discover(context, lib, BrowseTab.calendar),
              ),
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text(
                '仅统计已加载的正片。导入或刷新来源后，新集会在首页提醒。',
                style: TextStyle(color: muted),
              ),
            ),
            for (final status in follows) followCard(status),
          ],
        ] else if (shelfTab == _Shelf.history) ...[
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索本机片名或集号',
            ),
            onChanged: (s) => setState(() => filter = s),
          ),
          if (records.isEmpty) const Section('没有匹配的观看记录'),
          for (final w in records)
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              title: Text(w.line.title),
              subtitle: Text(
                '${w.line.label} · ${w.done ? '已看' : clock(w.position)}',
              ),
              onTap: () => resume(context, lib, w),
            ),
        ] else if (lib.favorites.isEmpty)
          const Text('在作品详情点收藏，就能在这里找到它。')
        else
          ...cards(context, lib, lib.favorites.values),
      ],
    );
  }
}

List<Widget> cards(
  BuildContext context,
  Library lib,
  Iterable<Binding> works,
) => [
  for (final b in works)
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        tileColor: panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: CustomPaint(
            size: const Size(74, 53),
            painter: Coast(b.title.hashCode),
          ),
        ),
        title: Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            if (b.year != null) '${b.year}',
            b.local ? '本地文件' : b.sourceName,
          ].join(' · '),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showPage(context, Details(lib, b)),
      ),
    ),
];

class SearchPage extends StatefulWidget {
  const SearchPage(this.lib, {super.key});
  final Library lib;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final input = TextEditingController();
  String query = '';
  bool local = false;
  int generation = 0;
  final waiting = <String>{}, failed = <String>{}, found = <String>{};
  int count = 0;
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
    found.clear();
    if (!local && query.isNotEmpty) {
      for (final s in widget.lib.searchable) {
        count++;
        fetch(s, generation);
      }
    }
    setState(() {});
  }

  Future<void> fetch(Source s, int ticket) async {
    final lib = widget.lib;
    setState(() {
      waiting.add(s.id);
      failed.remove(s.id);
    });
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
    } catch (_) {
      if (mounted && generation == ticket) failed.add(s.id);
    } finally {
      if (mounted && generation == ticket) setState(() => waiting.remove(s.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.lib;
    final hits = {
      if (query.isNotEmpty)
        for (final b in lib.videos.values)
          if (b.matches(query)) b.work: b,
      for (final b in lib.works)
        if (b.matches(query) || found.contains(b.work)) b.work: b,
    }.values;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        TextField(
          controller: input,
          onSubmitted: (_) => search(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜索番剧',
            suffixIcon: IconButton(
              onPressed: search,
              icon: const Icon(Icons.search),
              tooltip: '搜索',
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
            style: const TextStyle(color: muted),
          ),
        if (waiting.isNotEmpty) ...[
          const LinearProgressIndicator(),
          Text('正在搜索 ${waiting.length} 个来源'),
        ],
        for (final id in failed)
          if (!lib.disabled.contains(id))
            TextButton(
              onPressed: () => fetch(lib.sources[id]!, generation),
              child: Text('${lib.sources[id]!.name} 连接失败 · 重试'),
            ),
        if (hits.isEmpty && waiting.isEmpty) const Section('没有匹配的作品'),
        ...cards(context, lib, hits),
      ],
    );
  }
}

class Details extends StatelessWidget {
  const Details(this.lib, this.work, {super.key, this.online});
  final Subject? online;
  final Library lib;
  final Binding work;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lib,
    builder: (context, _) {
      final episodes = lib.episodes(work);
      final noLines = episodes.every((e) => e.lines.isEmpty);
      final pending = lib.active.where((b) => b.work == work.work && b.pending);
      final saved = lib.favorites.containsKey(work.work);
      final follow = lib.follows[work.work];
      final subjectId = work.work.startsWith('bgm:')
          ? int.tryParse(work.work.substring(4))
          : null;
      final favorite = FilledButton.icon(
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
      return Scaffold(
        appBar: AppBar(title: const Text('作品详情')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                if (online != null)
                  SubjectPanel(
                    lib,
                    online!.id,
                    initial: online,
                    actions: actions,
                  )
                else
                  BannerArt(
                    color: work.title.hashCode,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          work.year?.toString() ?? work.sourceName,
                          style: const TextStyle(color: mint),
                        ),
                        Text(
                          work.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 20),
                        actions,
                      ],
                    ),
                  ),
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
                    onPressed: () =>
                        showPage(context, BangumiSyncPage(lib, work: work)),
                    icon: const Icon(Icons.sync),
                    label: const Text('同步 Bangumi 追番进度'),
                  ),
                if (online != null && noLines)
                  const Padding(
                    padding: EdgeInsets.only(top: 18),
                    child: Text(
                      '暂无匹配的播放来源。可以先收藏或追更，也可以用含同一 Bangumi ID 的来源查找分集。',
                      style: TextStyle(color: muted),
                    ),
                  ),
                if (subjectId != null && lib.searchable.isNotEmpty)
                  EpisodeLookup(lib, work),
                for (final group
                    in episodes.map((ep) => ep.info.group).toSet()) ...[
                  Section(
                    episodes
                        .firstWhere((e) => e.info.group == group)
                        .info
                        .label
                        .split(' · ')
                        .first
                        .replaceFirst(RegExp(r'特别篇 \d+'), '特别篇'),
                  ),
                  for (final e in episodes.where((e) => e.info.group == group))
                    ListTile(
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
                                        lib.history[e.id]?.position ??
                                            Duration.zero,
                                      ),
                              ].join(' · '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                ],
                if ((noLines || follow != null && subjectId == null) &&
                    lib.sources[work.source]?.search != null &&
                    !lib.disabled.contains(work.source))
                  TextButton(
                    onPressed: () async {
                      final ok = await lib.refresh(work);
                      if (!ok && context.mounted) {
                        message(context, '无法加载分集，请检查网络和选集规则');
                      }
                    },
                    child: Text(
                      work.entry && episodes.isEmpty ? '加载分集' : '刷新在线分集',
                    ),
                  ),
                if (noLines &&
                    (!work.entry || lib.disabled.contains(work.source)))
                  TextButton(
                    onPressed: () => showPage(context, SourcesPage(lib)),
                    child: const Text('暂无可用来源 · 查看设置'),
                  ),
                if (pending.isNotEmpty) const Section('待核对与人工关联'),
                for (final b in pending)
                  ListTile(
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
                      child: Text(
                        lib.links.containsKey(b.key) ? '撤销关联' : '核对来源',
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
}

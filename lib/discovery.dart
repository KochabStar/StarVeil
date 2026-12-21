import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'catalog.dart';
import 'library.dart';
import 'posters.dart';
import 'series_match.dart';
import 'theme.dart';
import 'window_frame.dart';

enum BrowseTab { calendar, ranking, search }

class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage(
    this.lib,
    this.initial,
    this.onOpen, {
    super.key,
    this.query = '',
    this.onPlay,
  });
  final Library lib;
  final BrowseTab initial;
  final String query;
  final ValueChanged<Subject> onOpen;
  final ValueChanged<Subject>? onPlay;
  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  static const days = ['一', '二', '三', '四', '五', '六', '日'];
  static const popularTags = [
    '',
    '2026',
    '2025',
    '2024',
    '奇幻',
    '日常',
    '搞笑',
    '校园',
    '恋爱',
    '科幻',
    '悬疑',
    '战斗',
    '治愈',
    '漫画改',
    '轻小说改',
    '原创',
  ];
  static const browseSorts = [
    ('rank', '按排名'),
    ('heat', '按热度'),
    ('score', '按评分'),
  ];
  static const searchSorts = [
    ('match', '按相关'),
    ('heat', '按热度'),
    ('rank', '按排名'),
    ('score', '按评分'),
  ];
  late BrowseTab tab = widget.initial;
  late final input = TextEditingController(text: widget.query);
  final scroll = ScrollController();
  int weekday = DateTime.now().weekday, requestId = 0, offset = 0;
  String submitted = '', selectedTag = '', browseSort = 'rank', searchSort = 'match';
  bool loading = false,
      loadingMore = false,
      hasMore = false,
      offline = false,
      failed = false,
      loadMoreFailed = false,
      showTopButton = false;
  Map<int, List<Subject>> calendar = {};
  List<Subject> items = [];

  @override
  void initState() {
    super.initState();
    submitted = widget.query.trim();
    scroll.addListener(_onScroll);
    load();
  }

  @override
  void dispose() {
    scroll.removeListener(_onScroll);
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!scroll.hasClients) return;
    final top = scroll.offset > 260;
    if (top != showTopButton && mounted) {
      setState(() => showTopButton = top);
    }
    if (tab != BrowseTab.calendar &&
        hasMore &&
        !loading &&
        !loadingMore &&
        !loadMoreFailed &&
        scroll.position.pixels >= scroll.position.maxScrollExtent - 280) {
      loadMore();
    }
  }

  Future<void> load({bool refresh = false}) async {
    final id = ++requestId;
    final lib = widget.lib;
    final empty = tab == BrowseTab.search && submitted.isEmpty;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      loading = !empty;
      loadingMore = false;
      loadMoreFailed = false;
      hasMore = false;
      offset = 0;
      failed = false;
      offline = false;
      items = [];
    });
    if (empty) return;
    try {
      switch (tab) {
        case BrowseTab.calendar:
          final result = await lib.loadCalendar(refresh: refresh);
          if (!mounted || id != requestId) return;
          calendar = result.data;
          offline = result.offline;
          items = calendar[weekday] ?? [];
        case BrowseTab.ranking:
          final result = await lib.bangumi.browse(
            tag: selectedTag,
            sort: browseSort,
            offset: 0,
            refresh: refresh,
            persist: !lib.private,
          );
          if (!mounted || id != requestId) return;
          items = result.data;
          offline = result.offline;
          offset = Bangumi.pageSize;
          hasMore = !offline && result.data.length >= Bangumi.pageSize;
        case BrowseTab.search:
          final result = await lib.bangumi.search(
            submitted,
            offset: 0,
            sort: searchSort,
          );
          if (!mounted || id != requestId) return;
          items = result;
          offset = Bangumi.pageSize;
          hasMore = result.length >= Bangumi.pageSize;
      }
    } on Exception {
      if (mounted && id == requestId) failed = true;
    } finally {
      if (mounted && id == requestId) setState(() => loading = false);
    }
  }

  Future<void> loadMore() async {
    if (loading || loadingMore || !hasMore || tab == BrowseTab.calendar) return;
    final id = requestId;
    final lib = widget.lib;
    setState(() {
      loadingMore = true;
      loadMoreFailed = false;
    });
    try {
      final fetched = switch (tab) {
        BrowseTab.ranking =>
          (await lib.bangumi.browse(
            tag: selectedTag,
            sort: browseSort,
            offset: offset,
            persist: !lib.private,
          )).data,
        BrowseTab.search => await lib.bangumi.search(
          submitted,
          offset: offset,
          sort: searchSort,
        ),
        BrowseTab.calendar => const <Subject>[],
      };
      if (!mounted || id != requestId) return;
      final existing = items.map((e) => e.id).toSet();
      final added = fetched.where((e) => existing.add(e.id)).toList();
      setState(() {
        items = [...items, ...added];
        offset += Bangumi.pageSize;
        hasMore = fetched.length >= Bangumi.pageSize;
      });
    } on Exception {
      if (mounted && id == requestId) {
        setState(() => loadMoreFailed = true);
      }
    } finally {
      if (mounted && id == requestId) {
        setState(() => loadingMore = false);
      }
    }
  }

  void submit() {
    submitted = input.text.trim();
    load();
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now().weekday;
    final playable = widget.lib.active
        .where((b) => !b.pending && !b.entry)
        .map((b) => b.work)
        .toSet();
    return Scaffold(
      appBar: windowBar(
        title: const Text('发现番剧'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: loading ? null : () => load(refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: showTopButton
          ? FloatingActionButton.small(
              heroTag: 'discovery-scroll-top',
              tooltip: '回到顶部',
              onPressed: () => scroll.animateTo(
                0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut,
              ),
              child: const Icon(Icons.arrow_upward_rounded),
            )
          : null,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: PosterList(
              large: widget.lib.largePosters,
              controller: scroll,
              itemCount: loading
                  ? 12
                  : failed
                  ? 0
                  : items.length,
              itemBuilder: (context, i) {
                if (loading) return PosterSkeletonCard(seed: i + 1);
                final s = items[i];
                final available = playable.contains(s.work);
                return PosterCard(
                  title: s.title,
                  poster: Poster(
                    s.id,
                    cover: s.cover,
                    online: true,
                    title: s.title,
                  ),
                  badge: tab == BrowseTab.ranking && s.rank > 0
                      ? '#${s.rank}'
                      : null,
                  onTap: () => widget.onOpen(s),
                  onPlay:
                      widget.onPlay != null &&
                          (available || widget.lib.searchable.isNotEmpty)
                      ? () => widget.onPlay!(s)
                      : null,
                  subtitle: Wrap(
                    spacing: 5,
                    children: [
                      if (s.score > 0)
                        Text(
                          '★ ${s.rating}',
                          style: TextStyle(color: context.amberInk),
                        ),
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
              header: [
                Row(
                  children: [
                    for (final t in BrowseTab.values)
                      Expanded(
                        child: _TabButton(
                          label: ['放送表', '排行榜', '搜番'][t.index],
                          selected: tab == t,
                          onPressed: () {
                            if (tab == t) return;
                            tab = t;
                            load();
                          },
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (tab == BrowseTab.calendar) ...[
                  Row(
                    children: [
                      for (int d = 1; d <= 7; d++)
                        Expanded(
                          child: _TabButton(
                            label: days[d - 1],
                            today: d == today,
                            semanticsLabel:
                                '星期${days[d - 1]}${d == today ? ' 今天' : ''}',
                            selected: weekday == d,
                            onPressed: () => setState(() {
                              weekday = d;
                              items = calendar[d] ?? [];
                            }),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ] else if (tab == BrowseTab.ranking) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final tag in popularTags)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(tag.isEmpty ? '全部' : tag),
                              selected: selectedTag == tag,
                              onSelected: (_) {
                                if (selectedTag == tag) return;
                                selectedTag = tag;
                                load();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (value, label) in browseSorts)
                        ChoiceChip(
                          label: Text(label),
                          selected: browseSort == value,
                          onSelected: (_) {
                            if (browseSort == value) return;
                            browseSort = value;
                            load();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ] else if (tab == BrowseTab.search) ...[
                  TextField(
                    controller: input,
                    autofocus: submitted.isEmpty,
                    onSubmitted: (_) => submit(),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '搜索 Bangumi 动画条目',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search),
                        tooltip: '提交搜索',
                        onPressed: submit,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (value, label) in searchSorts)
                        ChoiceChip(
                          label: Text(label),
                          selected: searchSort == value,
                          onSelected: (_) {
                            if (searchSort == value) return;
                            searchSort = value;
                            if (submitted.isNotEmpty) load();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Text(
                  tab == BrowseTab.search
                      ? '提交时将关键词发送至 Bangumi，滚动到底自动加载更多。'
                      : '资料来自 Bangumi · ${tab == BrowseTab.calendar ? '放送日不代表片源更新时间' : selectedTag.isEmpty ? '支持按标签与排序筛选，滚动可翻页' : '标签「$selectedTag」· 滚动可加载更多'}',
                  style: TextStyle(color: context.muted, fontSize: 13),
                ),
                if (offline)
                  Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                      '暂时无法更新，正在显示上次保存的资料。',
                      style: TextStyle(color: context.mint),
                    ),
                  ),
                const SizedBox(height: 16),
                if (loading)
                  const LinearProgressIndicator()
                else if (failed)
                  Center(
                    child: Column(
                      children: [
                        const Text('暂时无法读取 Bangumi 资料'),
                        TextButton.icon(
                          onPressed: () => load(refresh: true),
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试'),
                        ),
                      ],
                    ),
                  )
                else if (items.isEmpty)
                  Text(
                    tab == BrowseTab.search
                        ? (submitted.isEmpty
                              ? '输入中文名或原名查找番剧。'
                              : '没有匹配的动画，试试其他名称。')
                        : tab == BrowseTab.calendar
                        ? '这一天暂无可展示的条目。'
                        : '暂无可展示的排名。',
                  ),
              ],
              footer: [
                if (!loading && !failed && tab != BrowseTab.calendar) ...[
                  if (loadingMore)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      ),
                    )
                  else if (loadMoreFailed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: TextButton.icon(
                          onPressed: loadMore,
                          icon: const Icon(Icons.refresh),
                          label: const Text('加载更多失败 · 点此重试'),
                        ),
                      ),
                    )
                  else if (hasMore && items.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: OutlinedButton(
                          onPressed: loadMore,
                          child: const Text('加载更多'),
                        ),
                      ),
                    )
                  else if (items.length > Bangumi.pageSize)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          '已展示全部 ${items.length} 部动画',
                          style: TextStyle(color: context.muted, fontSize: 12.5),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.selected,
    required this.onPressed,
    this.semanticsLabel,
    this.today = false,
  });

  final String label;
  final bool selected, today;
  final String? semanticsLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: selected || today ? context.mint : context.muted,
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 48),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            semanticsLabel: semanticsLabel,
            style: TextStyle(
              fontWeight: selected || today
                  ? FontWeight.bold
                  : FontWeight.normal,
            ),
          ),
          const SizedBox(height: 4),
          DecoratedBox(
            decoration: BoxDecoration(
              color: selected
                  ? context.mint
                  : today
                  ? context.softMint
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
            ),
            child: SizedBox(width: selected ? 26 : 5, height: 4),
          ),
        ],
      ),
    ),
  );
}

class EpisodeLookup extends StatefulWidget {
  const EpisodeLookup(
    this.lib,
    this.work, {
    super.key,
    required this.onPlay,
    this.autoSearch = false,
  });
  final VoidCallback onPlay;
  final bool autoSearch;
  final Library lib;
  final Binding work;
  @override
  State<EpisodeLookup> createState() => EpisodeLookupState();
}

class EpisodeLookupState extends State<EpisodeLookup> {
  bool busy = false;
  String? feedback;
  final pending = <Binding>[];
  @override
  void initState() {
    super.initState();
    if (widget.autoSearch) search();
  }

  Future<void> link(Binding entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('确认是同一部番剧？'),
        content: Text(
          'Bangumi · ${widget.work.title}\n${entry.sourceName} · ${entry.title}\n\n请核对季度与版本。确认后加载分集，之后可解除关联。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('关联并播放'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => busy = true);
    final loaded = await widget.lib.linkSeries(widget.work, entry);
    if (!mounted) return;
    setState(() {
      busy = false;
      feedback = loaded ? '已关联并加载分集' : '未能解析分集，没有建立关联';
      if (loaded) pending.remove(entry);
    });
    if (loaded) widget.onPlay();
  }

  Future<void> changeKeyword() async {
    final sources = widget.lib.searchable.toList();
    if (sources.isEmpty) return;
    var selected = sources.first;
    var term = widget.work.title;
    final aliases = SeriesTitles(widget.work).names.skip(1);
    final keyword = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('换词搜索'),
        scrollable: true,
        content: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<Source>(
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '仅搜索此来源'),
                items: [
                  for (final source in sources)
                    DropdownMenuItem(value: source, child: Text(source.name)),
                ],
                onChanged: (s) {
                  if (s != null) selected = s;
                },
              ),
              TextFormField(
                initialValue: term,
                decoration: const InputDecoration(labelText: '站点关键词'),
                onChanged: (value) => term = value,
                onFieldSubmitted: (value) => Navigator.pop(c, value),
              ),
              if (aliases.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('点按原名或别名直接搜索'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final alias in aliases)
                      ActionChip(
                        label: Text(alias, overflow: TextOverflow.ellipsis),
                        onPressed: () => Navigator.pop(c, alias),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, term),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    if (!mounted ||
        keyword == null ||
        keyword.trim().isEmpty ||
        !widget.lib.current(selected)) {
      return;
    }
    await search(source: selected, keyword: keyword.trim());
  }

  Future<void> search({Source? source, String? keyword}) async {
    if (busy) return;
    setState(() {
      busy = true;
      feedback = null;
    });
    pending.removeWhere((b) => source == null || b.source == source.id);
    final candidates = <Binding>[];
    final reasons = <String, int>{};
    final result = await widget.lib.findEpisodes(
      widget.work,
      onlySource: source,
      keyword: keyword,
      onCandidate: candidates.add,
      onFailure: (reason) =>
          reasons.update(reason, (n) => n + 1, ifAbsent: () => 1),
    );
    if (!mounted) return;
    final titles = SeriesTitles(widget.work);
    final ranks = {for (final b in candidates) b: titles.rank(b.title)};
    candidates.sort((a, b) => ranks[b]!.compareTo(ranks[a]!));
    setState(() {
      pending.addAll(candidates);
      busy = false;
      feedback = [
        if (result.matched > 0)
          '匹配到 ${result.matched} 条资源'
        else if (candidates.isNotEmpty)
          '找到 ${candidates.length} 个候选，请核对季度与版本'
        else if (result.failures == 0)
          '未找到匹配资源，可换词搜索',
        for (final reason in reasons.entries)
          '${reason.value} 个来源 · ${reason.key}',
      ].join('\n');
    });
    if (result.matched > 0) widget.onPlay();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : search,
              icon: const Icon(Icons.manage_search),
              label: Text(busy ? '正在查找…' : '查找来源并播放'),
            ),
            TextButton(
              onPressed: busy ? null : changeKeyword,
              child: const Text('换词搜索'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          feedback ??
              '查找时将片名发送给 ${widget.lib.searchable.length} 个已启用的搜索来源，未搜到时可能用简称或别名重试一次。',
          style: TextStyle(color: context.muted, fontSize: 13),
        ),
        for (final pair in widget.lib.seriesLinks.entries.where(
          (p) => p.value['work'] == widget.work.work,
        ))
          ListTile(
            title: Text(pair.value['title']),
            subtitle: Text(
              widget.lib.sources[pair.value['source']]?.name ?? '手动关联',
            ),
            trailing: TextButton(
              onPressed: busy
                  ? null
                  : () {
                      widget.lib.unlinkSeries(pair.key);
                      setState(() => feedback = '已解除关联');
                    },
              child: const Text('解除关联'),
            ),
          ),
        if (!busy && pending.isNotEmpty)
          for (final source in widget.lib.searchable)
            if (pending.any((b) => b.source == source.id))
              ExpansionTile(
                key: ValueKey(source.id),
                title: Text('${source.name} · 待核对'),
                initiallyExpanded: pending.length <= 6,
                children: [
                  for (final b in pending.where((b) => b.source == source.id))
                    ListTile(
                      title: Text(b.title),
                      trailing: TextButton(
                        onPressed: () => link(b),
                        child: const Text('核对'),
                      ),
                    ),
                ],
              ),
      ],
    ),
  );
}

class SubjectPanel extends StatefulWidget {
  const SubjectPanel(
    this.lib,
    this.id, {
    super.key,
    this.initial,
    this.onLoaded,
    required this.actions,
  });
  final Library lib;
  final int id;
  final Subject? initial;
  final ValueChanged<Subject>? onLoaded;
  final Widget actions;
  @override
  State<SubjectPanel> createState() => _SubjectPanelState();
}

class _SubjectPanelState extends State<SubjectPanel> {
  late Subject? info = widget.initial;
  bool loading = true, offline = false, expanded = false;
  @override
  void initState() {
    super.initState();
    fetch();
  }

  Future<void> fetch({bool refresh = false}) async {
    if (!loading) setState(() => loading = true);
    try {
      final result = await widget.lib.bangumi.subject(
        widget.id,
        refresh: refresh,
        persist: !widget.lib.private,
      );
      if (!mounted) return;
      info = result.data;
      widget.onLoaded?.call(result.data);
      offline = result.offline;
    } on Exception {
      offline = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = info;
    final compact = MediaQuery.sizeOf(context).width < 540;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.panel,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (loading) const LinearProgressIndicator(),
            if (offline && !loading)
              TextButton.icon(
                onPressed: () => fetch(refresh: true),
                icon: const Icon(Icons.refresh),
                label: const Text('详情更新失败 · 重试'),
              ),
            if (s != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: compact ? 100 : 160,
                    child: Poster(
                      s.id,
                      cover: s.cover,
                      online: true,
                      title: s.title,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 21,
                          ),
                        ),
                        if (s.original.isNotEmpty && s.original != s.title)
                          Text(
                            s.original,
                            style: TextStyle(color: context.muted),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (s.score > 0) '★ ${s.rating}' else '暂无评分',
                            if (s.rank > 0) '排名 #${s.rank}',
                          ].join('   '),
                          style: TextStyle(
                            color: context.amberInk,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          [
                            if (s.date.isNotEmpty) s.date,
                            if (s.episodes > 0) '${s.episodes} 集',
                          ].join(' · '),
                          style: TextStyle(color: context.muted),
                        ),
                        if (!compact) ...[
                          const SizedBox(height: 12),
                          widget.actions,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (compact) ...[const SizedBox(height: 14), widget.actions],
              if (s.summary.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  s.summary,
                  maxLines: expanded ? null : 4,
                  overflow: expanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                ),
                if (s.summary.length > 65)
                  TextButton(
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Text(expanded ? '收起简介' : '展开简介'),
                  ),
              ],
            ] else
              widget.actions,
            const SizedBox(height: 10),
            Text(
              'Bangumi  ·  #${widget.id}',
              style: TextStyle(color: context.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

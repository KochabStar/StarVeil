import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'catalog.dart';
import 'library.dart';
import 'theme.dart';

enum BrowseTab { calendar, ranking, search }

class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage(
    this.lib,
    this.initial,
    this.onOpen, {
    super.key,
    this.query = '',
  });
  final Library lib;
  final BrowseTab initial;
  final String query;
  final ValueChanged<Subject> onOpen;
  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  static const days = ['一', '二', '三', '四', '五', '六', '日'];
  late BrowseTab tab = widget.initial;
  late final input = TextEditingController(text: widget.query);
  final scroll = ScrollController();
  int weekday = DateTime.now().weekday, requestId = 0;
  String submitted = '';
  bool loading = false, offline = false, failed = false;
  Map<int, List<Subject>> calendar = {};
  List<Subject> items = [];

  @override
  void initState() {
    super.initState();
    submitted = widget.query.trim();
    load();
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load({bool refresh = false}) async {
    final id = ++requestId;
    final lib = widget.lib;
    final empty = tab == BrowseTab.search && submitted.isEmpty;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      loading = !empty;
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
          final result = await lib.bangumi.ranking(
            refresh: refresh,
            persist: !lib.private,
          );
          if (!mounted || id != requestId) return;
          items = result.data;
          offline = result.offline;
        case BrowseTab.search:
          final result = await lib.bangumi.search(submitted);
          if (!mounted || id != requestId) return;
          items = result;
      }
    } on Exception {
      if (mounted && id == requestId) failed = true;
    } finally {
      if (mounted && id == requestId) setState(() => loading = false);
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
      appBar: AppBar(
        title: const Text('发现番剧'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: loading ? null : () => load(refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final t in BrowseTab.values)
                      ChoiceChip(
                        showCheckmark: false,
                        selected: tab == t,
                        label: Text(['放送表', '排行榜', '搜番'][t.index]),
                        onSelected: (_) {
                          if (t != tab) {
                            tab = t;
                            load();
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (tab == BrowseTab.calendar) ...[
                  Row(
                    children: [
                      for (int d = 1; d <= 7; d++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: TextButton(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 48),
                                backgroundColor: weekday == d ? mint : panel,
                                foregroundColor: weekday == d
                                    ? night
                                    : Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => setState(() {
                                weekday = d;
                                items = calendar[d] ?? [];
                              }),
                              child: Text(
                                today == d ? '今' : days[d - 1],
                                semanticsLabel:
                                    '星期${days[d - 1]}${today == d ? ' 今天' : ''}',
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Section('星期${days[weekday - 1]}放送'),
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
                  const SizedBox(height: 14),
                ] else
                  const Section('动画排行榜'),
                Text(
                  tab == BrowseTab.search
                      ? '提交时将关键词发送至 Bangumi，最多显示 ${Bangumi.pageSize} 项。'
                      : '资料来自 Bangumi · ${tab == BrowseTab.calendar ? '放送日不代表片源更新时间' : '展示排名靠前的 ${Bangumi.pageSize} 部动画'}',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
                if (offline)
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                      '暂时无法更新，正在显示上次保存的资料。',
                      style: TextStyle(color: mint),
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
                        : '这一天暂无可展示的条目。',
                  )
                else
                  LayoutBuilder(
                    builder: (context, box) {
                      final cols = (box.maxWidth / 170).floor().clamp(2, 6);
                      final width = (box.maxWidth - 12 * (cols - 1)) / cols;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 22,
                        children: [
                          for (final s in items)
                            SizedBox(
                              width: width,
                              child: InkWell(
                                onTap: () => widget.onOpen(s),
                                borderRadius: BorderRadius.circular(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Stack(
                                      children: [
                                        Poster(s),
                                        if (tab == BrowseTab.ranking &&
                                            s.rank > 0)
                                          Positioned(
                                            top: 8,
                                            left: 8,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: mint,
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                              ),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                child: Text(
                                                  '#${s.rank}',
                                                  style: const TextStyle(
                                                    color: night,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      s.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        Text(
                                          s.score > 0
                                              ? '★ ${s.rating}'
                                              : s.rating,
                                          style: const TextStyle(
                                            color: Color(0xffffd287),
                                            fontSize: 13,
                                          ),
                                        ),
                                        Text(
                                          playable.contains(s.work)
                                              ? '已有来源'
                                              : '仅资料',
                                          style: TextStyle(
                                            color: playable.contains(s.work)
                                                ? mint
                                                : muted,
                                            fontSize: 13,
                                          ),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster(this.subject, {super.key});
  final Subject subject;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: AspectRatio(
      aspectRatio: .708,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: Coast(subject.id)),
          if (subject.cover.isNotEmpty)
            Image.network(
              subject.cover,
              fit: BoxFit.cover,
              cacheWidth: 420,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
        ],
      ),
    ),
  );
}

class EpisodeLookup extends StatefulWidget {
  const EpisodeLookup(this.lib, this.work, {super.key});
  final Library lib;
  final Binding work;
  @override
  State<EpisodeLookup> createState() => _EpisodeLookupState();
}

class _EpisodeLookupState extends State<EpisodeLookup> {
  bool busy = false;
  String? feedback;
  final pending = <Binding>[];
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
            child: const Text('关联并加载'),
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
  }

  Future<void> search() async {
    setState(() {
      busy = true;
      feedback = null;
    });
    pending.clear();
    final result = await widget.lib.findEpisodes(
      widget.work,
      onCandidate: pending.add,
    );
    if (!mounted) return;
    setState(() {
      busy = false;
      feedback = result.matched == 0
          ? '未找到相同 Bangumi ID 的资源'
          : '匹配到 ${result.matched} 条资源';
      if (result.failures > 0) {
        feedback = '$feedback · ${result.failures} 个来源连接失败';
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: busy ? null : search,
          icon: const Icon(Icons.manage_search),
          label: Text(busy ? '正在查找…' : '查找播放来源'),
        ),
        const SizedBox(height: 6),
        Text(
          feedback ?? '点击后将片名发送给 ${widget.lib.searchable.length} 个已启用的搜索来源。',
          style: const TextStyle(color: muted, fontSize: 13),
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
        if (!busy && pending.isNotEmpty) ...[
          const Section('未标注 Bangumi ID · 请核对'),
          for (final b in pending)
            ListTile(
              title: Text(b.title),
              subtitle: Text(b.sourceName),
              trailing: TextButton(
                onPressed: () => link(b),
                child: const Text('核对'),
              ),
            ),
        ],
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
    required this.actions,
  });
  final Library lib;
  final int id;
  final Subject? initial;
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: panel,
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
                    width: MediaQuery.sizeOf(context).width < 540 ? 96 : 160,
                    child: Poster(s),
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
                            style: const TextStyle(color: muted),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (s.score > 0) '★ ${s.rating}' else '暂无评分',
                            if (s.rank > 0) '排名 #${s.rank}',
                          ].join('   '),
                          style: const TextStyle(color: Color(0xffffd287)),
                        ),
                        Text(
                          [
                            if (s.date.isNotEmpty) s.date,
                            if (s.episodes > 0) '${s.episodes} 集',
                          ].join(' · '),
                          style: const TextStyle(color: muted),
                        ),
                        const SizedBox(height: 12),
                        widget.actions,
                      ],
                    ),
                  ),
                ],
              ),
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
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

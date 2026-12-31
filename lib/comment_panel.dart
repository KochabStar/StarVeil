import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'danmaku.dart';
import 'library.dart';
import 'theme.dart';

class CommentSelection {
  CommentSelection(
    this.style, {
    this.extra = const [],
    this.description = '',
    this.offset = 0,
    this.match,
  });
  CommentStyle style;
  List<TimedComment> extra;
  int offset;
  String description;
  EpisodeMatch? match;
}

class CommentStyleEditor extends StatefulWidget {
  const CommentStyleEditor(this.style, {super.key, this.offset});
  final CommentStyle style;
  final Widget? offset;

  @override
  State<CommentStyleEditor> createState() => _CommentStyleEditorState();
}

class _CommentStyleEditorState extends State<CommentStyleEditor> {
  CommentStyle get style => widget.style;

  Widget slider(
    String label,
    double current,
    double min,
    double max,
    int steps,
    ValueChanged<double> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Slider(
        value: current,
        min: min,
        max: max,
        divisions: steps,
        onChanged: (v) => setState(() => change(v)),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('显示弹幕'),
        value: style.enabled,
        onChanged: (v) => setState(() => style.enabled = v),
      ),
      Wrap(
        spacing: 6,
        children: [
          for (final mode in CommentMode.values)
            FilterChip(
              label: Text(['滚动', '顶部', '底部'][mode.index]),
              selected: style.modes.contains(mode),
              onSelected: (on) => setState(() {
                if (on) {
                  style.modes.add(mode);
                } else {
                  style.modes.remove(mode);
                }
              }),
            ),
        ],
      ),
      const SizedBox(height: 12),
      slider(
        '透明度 · 显示 ${(style.opacity * 100).round()}%',
        style.opacity,
        .2,
        1,
        8,
        (v) => style.opacity = v,
      ),
      slider(
        '滚动速度 · ${style.speed.toStringAsFixed(2)}×',
        style.speed,
        .5,
        2,
        6,
        (v) => style.speed = v,
      ),
      slider(
        '同屏上限 · ${style.rows} 条',
        style.rows.toDouble(),
        1,
        12,
        11,
        (v) => style.rows = v.round(),
      ),
      if (widget.offset != null) widget.offset!,
      const Text('弹幕显示区域'),
      Wrap(
        spacing: 6,
        children: [
          for (final area in CommentStyle.areas)
            ChoiceChip(
              label: Text('${(area * 100).round()}%'),
              selected: style.area == area,
              onSelected: (_) => setState(() => style.area = area),
            ),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('底部防挡字幕'),
        value: style.protectSubtitle,
        onChanged: (v) => setState(() => style.protectSubtitle = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('进度条高能曲线'),
        value: style.showHeatmap,
        onChanged: (v) => setState(() => style.showHeatmap = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('合并重复刷屏弹幕'),
        subtitle: const Text('6 秒内相同弹幕合并显示为「文本 ×N」'),
        value: style.mergeDuplicates,
        onChanged: (v) => setState(() => style.mergeDuplicates = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('繁体弹幕转简体'),
        subtitle: const Text('自动将常见繁体弹幕转换为简体显示'),
        value: style.simplifyChinese,
        onChanged: (v) => setState(() => style.simplifyChinese = v),
      ),
      const SizedBox(height: 8),
      TextFormField(
        initialValue: style.blocked,
        maxLines: 2,
        maxLength: 512,
        decoration: const InputDecoration(
          labelText: '屏蔽词',
          hintText: '用逗号或换行分隔，支持 /正则/ 语法',
        ),
        onChanged: (v) => style.blocked = v,
      ),
    ],
  );
}

class CommentPanel extends StatefulWidget {
  const CommentPanel(
    this.lib,
    this.episode,
    this.selection, {
    super.key,
    required this.embedded,
  });
  final Library lib;
  final Episode episode;
  final CommentSelection selection;
  final int embedded;
  @override
  State<CommentPanel> createState() => _CommentPanelState();
}

class _CommentPanelState extends State<CommentPanel> {
  late final value = CommentSelection(
    CommentStyle.fromJson(widget.selection.style.data),
    extra: widget.selection.extra,
    description: widget.selection.description,
    offset: widget.selection.offset,
    match: widget.selection.match,
  );
  CommentStyle get style => value.style;
  bool busy = false, online = false;
  String? message;
  List<EpisodeMatch> matches = [];
  late final query = TextEditingController(
    text: widget.episode.info.local ? '' : widget.episode.info.title,
  );
  final filter = TextEditingController();
  @override
  void dispose() {
    query.dispose();
    filter.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } on FormatException {
      message = '格式不支持或内容过大，请检查弹幕数据。';
    } catch (_) {
      message = '加载失败，原有弹幕已保留。请检查文件、网络或应用授权。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importFile() => run(() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '弹幕',
          extensions: ['json', 'xml'],
          mimeTypes: [
            'application/json',
            'application/xml',
            'text/xml',
            'text/plain',
          ],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > 10 * 1024 * 1024) throw const FormatException();
    final parsed = parseCommentFile(await file.readAsString());
    if (parsed.isEmpty) throw const FormatException();
    value.extra = parsed;
    value.description = file.name;
    style.enabled = true;
    message = '已读取 ${parsed.length} 条，点「应用」显示。';
  });

  Future<void> configure() async {
    String id = '', secret = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('弹弹play 开发者配置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('仅供持有本应用审核授权的开发者使用。配置只保留到本次应用退出，不写入本地库。也可以直接导入本地弹幕。'),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(labelText: 'AppId'),
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (v) => id = v.trim(),
              ),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(labelText: 'AppSecret'),
                autocorrect: false,
                enableSuggestions: false,
                obscureText: true,
                onChanged: (v) => secret = v.trim(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('本次使用'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      setState(() {
        if (id.isEmpty || secret.isEmpty) {
          message = '请同时填写两项配置。';
          return;
        }
        widget.lib.dandan = DandanClient(id, secret);
        message = null;
      });
    }
  }

  Future<void> search() => run(() async {
    matches = [];
    filter.clear();
    if (query.text.trim().isEmpty) {
      message = '请先输入作品名。';
      return;
    }
    matches = await widget.lib.dandan!.search(
      query.text,
      cache: !widget.lib.private,
    );
    if (matches.isEmpty) message = '未找到匹配节目，请尝试其他名称。';
  });
  Future<void> select(EpisodeMatch match) => run(() async {
    final comments = await widget.lib.dandan!.comments(
      match.id,
      cache: !widget.lib.private,
    );
    if (comments.isEmpty) {
      message = '本集暂无弹幕，保留原内容。';
      return;
    }
    value.extra = comments;
    value.description = match.label;
    value.match = match;
    style.enabled = true;
    message = '已读取 ${comments.length} 条，点「应用」确认当前剧集。';
    matches = [];
  });
  Widget get timeOffset => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      IconButton(
        tooltip: '提前半秒',
        onPressed: () => setState(() => value.offset -= 500),
        icon: const Icon(Icons.remove),
      ),
      Text('本集偏移 ${value.offset / 1000} 秒'),
      IconButton(
        tooltip: '推迟半秒',
        onPressed: () => setState(() => value.offset += 500),
        icon: const Icon(Icons.add),
      ),
      TextButton(
        onPressed: () => setState(() => value.offset = 0),
        child: const Text('归零'),
      ),
    ],
  );

  List<Widget> get sources {
    final client = widget.lib.dandan;
    final visible = matches
        .where(
          (m) =>
              m.label.toLowerCase().contains(filter.text.trim().toLowerCase()),
        )
        .toList();
    return [
      Text(
        '规则内 ${widget.embedded} 条 · 额外加载 ${value.extra.length} 条',
        style: TextStyle(color: context.muted),
      ),
      if (value.description.isNotEmpty) Text(value.description),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: busy ? null : importFile,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('导入 JSON / XML'),
          ),
          if (value.extra.isNotEmpty)
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      value.extra = [];
                      value.description = '';
                      message = null;
                    }),
              child: const Text('移除额外弹幕'),
            ),
        ],
      ),
      const Section('弹弹play'),
      if (value.match case final saved?) ...[
        Text('已选 · ${saved.label}'),
        Wrap(
          children: [
            if (client != null)
              TextButton(
                onPressed: busy ? null : () => select(saved),
                child: const Text('加载已匹配弹幕'),
              ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      value.match = null;
                      value.extra = [];
                      value.description = '';
                      message = null;
                    }),
              child: const Text('解除匹配'),
            ),
          ],
        ),
      ],
      if (client == null) ...[
        const Text('尚未配置开放平台应用授权，仍可使用本地弹幕。'),
        TextButton(onPressed: configure, child: const Text('开发者配置')),
      ] else ...[
        Text(
          '仅在提交时发送输入的作品名。请选择准确的季度与集号。',
          style: TextStyle(color: context.muted),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: query,
          decoration: InputDecoration(
            labelText: '作品名',
            suffixIcon: IconButton(
              tooltip: '搜索节目',
              onPressed: busy ? null : search,
              icon: const Icon(Icons.search),
            ),
          ),
          onSubmitted: (_) => search(),
        ),
        if (matches.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextField(
            controller: filter,
            decoration: const InputDecoration(labelText: '在结果中筛选季或集号'),
            onChanged: (_) => setState(() {}),
          ),
          SizedBox(
            height: 220,
            child: ListView.builder(
              primary: false,
              itemCount: visible.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(visible[i].series),
                subtitle: Text(visible[i].episode),
                onTap: busy ? null : () => select(visible[i]),
              ),
            ),
          ),
        ],
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  widget.lib.dandan = null;
                  matches = [];
                }),
          child: const Text('清除本次授权配置'),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('弹幕设置'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final tab in [false, true])
                ChoiceChip(
                  label: Text(tab ? '来源与匹配' : '样式与过滤'),
                  selected: online == tab,
                  onSelected: busy ? null : (_) => setState(() => online = tab),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (busy) const LinearProgressIndicator(),
          if (message != null)
            Text(message!, style: TextStyle(color: context.mint)),
          if (online)
            ...sources
          else
            CommentStyleEditor(style, offset: timeOffset),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: busy ? null : () => Navigator.pop(context, value),
        child: const Text('应用'),
      ),
    ],
  );
}

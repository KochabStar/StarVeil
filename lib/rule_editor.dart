import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'rule_debug_ui.dart';
import 'rule_draft.dart';
import 'rule_form.dart';
import 'theme.dart';
import 'window_frame.dart';

/// 粘贴的内容仅在本机解码。一个链接对应一个 JSON 对象，批量安装逐条确认。
String _checkedText(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('请先填写规则');
  if (utf8.encode(text).length > ruleResponseLimit) {
    throw const FormatException('规则内容不能超过 2 MB');
  }
  return text;
}

List<Source> readRuleText(String input) {
  final text = _checkedText(input);
  final scheme = RegExp('kazumi://', caseSensitive: false);
  final links = scheme.matchAsPrefix(text) != null;
  // 聊天软件会在长链接中插入换行，只有下一段协议头才表示新规则。
  final decoded = links
      ? text.split(scheme).skip(1).toList()
      : jsonDecode(text);
  final entries = decoded is List ? decoded : [decoded];
  if (entries.isEmpty || entries.length > 100) {
    throw const FormatException('每次可预览 1 至 100 条规则');
  }
  final sources = <String, Source>{};
  for (final (i, item) in entries.indexed) {
    try {
      final String raw;
      if (links) {
        final payload = Uri.decodeComponent(item as String)
            .replaceAll(RegExp(r'\s+'), '');
        raw = utf8.decode(base64.decode(payload));
      } else {
        raw = jsonEncode(item);
      }
      final source = Source.parse(raw);
      if (sources.containsKey(source.id)) {
        throw const FormatException('来源标识重复，请分别预览');
      }
      sources[source.id] = source;
    } on FormatException catch (e) {
      throw FormatException('第 ${i + 1} 条规则无效 · ${e.message}');
    } on ArgumentError {
      throw FormatException('第 ${i + 1} 条规则的链接编码无效');
    }
  }
  return sources.values.toList();
}

/// 一次核对多条规则的域名、替换范围与订阅变更，用户确认后统一写入本机。
Future<Set<String>> previewBatchSources(
  BuildContext context,
  Library lib,
  List<({Source source, Uri? url})> items,
) async {
  if (items.isEmpty) return const {};
  final snapshot = <String, Source?>{};
  final toInstall = <({Source source, Uri? url})>[];
  var added = 0;
  var replaced = 0;
  var repaired = 0;
  var unchanged = 0;
  var disconnectsSub = false;
  final domains = <String>{};

  for (final item in items) {
    final s = item.source;
    final original = lib.sources[s.id];
    final repair = lib.incompatibleSources.containsKey(s.id);
    final same =
        original != null &&
        jsonEncode(s.data) == jsonEncode(original.data) &&
        item.url == lib.subscriptions[s.id];
    snapshot[s.id] = original;
    if (same) {
      unchanged++;
      continue;
    }
    toInstall.add(item);
    domains.addAll(s.domains);
    if (repair) {
      repaired++;
    } else if (original == null) {
      added++;
    } else {
      replaced++;
    }
    if ((original != null || repair) &&
        item.url == null &&
        lib.subscriptions.containsKey(s.id)) {
      disconnectsSub = true;
    }
  }

  final sortedDomains = domains.toList()..sort();
  final summaryParts = <String>[
    if (added > 0) '新增 $added 条',
    if (replaced > 0) '替换 $replaced 条',
    if (repaired > 0) '修复 $repaired 条',
    if (unchanged > 0) '已是当前版本 $unchanged 条',
  ];

  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(
        toInstall.isEmpty ? '全部已是当前版本' : '一键导入 ${toInstall.length} 条规则？',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(summaryParts.join(' · ')),
              if (disconnectsSub) ...[
                const SizedBox(height: 8),
                const Text('本地替换会解除对应来源的订阅。'),
              ],
              if (toInstall.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '包含来源（${toInstall.length}）',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: context.mint,
                  ),
                ),
                const SizedBox(height: 4),
                Text(toInstall.map((e) => e.source.name).join('、')),
                const SizedBox(height: 12),
                Text(
                  '涉及请求域名（${sortedDomains.length}）',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: context.mint,
                  ),
                ),
                const SizedBox(height: 4),
                Text(sortedDomains.join('\n')),
                const SizedBox(height: 12),
                const Text('尚未访问站点。请仅使用可信且有权访问的来源。'),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(toInstall.isEmpty ? '关闭' : '取消'),
        ),
        if (toInstall.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认导入全部'),
          ),
      ],
    ),
  );

  final done = <String>{
    for (final item in items)
      if (!toInstall.contains(item)) item.source.id,
  };
  if (ok == true && context.mounted) {
    for (final item in toInstall) {
      if (lib.sources[item.source.id] == snapshot[item.source.id]) {
        lib.install(item.source, subscription: item.url);
        done.add(item.source.id);
      }
    }
  }
  return done;
}

class RuleEditor extends StatefulWidget {
  const RuleEditor({
    super.key,
    this.initial,
    this.draft,
    this.trial,
    this.imported = const [],
    this.library,
    required this.preview,
  });
  final Source? initial;
  final Json? draft;
  final Source? trial;
  final List<Source> imported;
  final Library? library;
  final Future<bool> Function(BuildContext, Source) preview;

  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final original =
      widget.trial?.data ?? widget.initial?.data ?? widget.draft;
  late final input = TextEditingController(
    text: widget.imported.isNotEmpty
        ? jsonEncode(widget.imported.map((s) => s.data).toList())
        : original == null
        ? ''
        : ruleJson.convert(original),
  );
  late RuleDraft? form = widget.trial == null ? null : RuleDraft(original!);
  String? error;
  late List<Source> batch = widget.imported;
  final installed = <String>{};

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> preview(Source source) async {
    final done = await widget.preview(context, source);
    if (!mounted || !done) return;
    if (batch.isEmpty) {
      Navigator.pop(context);
    } else {
      setState(() => installed.add(source.id));
    }
  }

  Future<void> importAllBatch() async {
    final lib = widget.library;
    if (lib == null || batch.isEmpty) return;
    final remaining = batch
        .where((s) => !installed.contains(s.id))
        .map((s) => (source: s, url: null as Uri?))
        .toList();
    if (remaining.isEmpty) return;
    final done = await previewBatchSources(context, lib, remaining);
    if (!mounted || done.isEmpty) return;
    setState(() => installed.addAll(done));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已导入 ${done.length} 条规则')));
  }

  Future<void> loadExample(String file) async {
    try {
      final text = await DefaultAssetBundle.of(context)
          .loadString('examples/$file.json', cache: false);
      if (!mounted || input.text.isNotEmpty || form?.unchanged == false) return;
      input.text = text;
      setState(() {
        if (form != null) form = RuleDraft(jsonDecode(text) as Json);
        error = null;
      });
    } on FlutterError {
      if (mounted) setState(() => error = '无法打开示例，请重新安装应用');
    }
  }

  void changed() {
    if (error != null) setState(() => error = null);
  }

  void switchMode() {
    try {
      if (form != null) {
        if (!form!.unchanged) input.text = ruleJson.convert(form!.build());
        form = null;
      } else {
        final raw = input.text.trim();
        if (raw.isEmpty) {
          form = RuleDraft({});
        } else if (raw.startsWith('{')) {
          form = RuleDraft(jsonDecode(_checkedText(raw)) as Json);
        } else {
          final list = readRuleText(raw);
          if (list.length != 1) {
            throw const FormatException('表单一次编辑一条规则。批量导入请使用 JSON 模式。');
          }
          form = RuleDraft(list.single.data);
        }
      }
      setState(() => error = null);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  void parse([Future<void> Function(Source)? action]) {
    try {
      final list = readRuleText(
        form == null ? input.text : jsonEncode(form!.build()),
      );
      if (list.length == 1) {
        (action ?? preview)(list.single);
      } else if (action != null) {
        throw const FormatException('请先选择单条规则进行试调或另存。');
      } else {
        setState(() => batch = list);
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> offline(Source source) async {
    final trial = await showRuleDebug(context, source, returnTrial: true);
    if (!mounted || trial == null) return;
    setState(() {
      input.text = ruleJson.convert(trial.data);
      if (form != null) form = RuleDraft(trial.data);
      error = null;
    });
  }

  Future<void> online(Source source) async {
    final lib = widget.library!;
    final original = widget.initial;
    final existing = lib.sources[source.id];
    bool allowed() =>
        (original == null || lib.current(original)) &&
        lib.sources[source.id] == existing &&
        !lib.disabled.contains(source.id) &&
        !lib.incompatibleSources.containsKey(source.id);
    if (!allowed() || widget.draft != null) {
      setState(() => error = '来源已停用、已变更或需修正，请先使用离线试调。');
      return;
    }
    await showRuleDebug(context, source, online: lib, trialAllowed: allowed);
  }

  Future<void> saveAs(Source source) async {
    final native = source.rule == null;
    var name = '${source.name} 副本';
    var id = native ? '${source.id}.copy' : '';
    String? problem;
    final copy = await showDialog<Source>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('另存为新来源'),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('副本需使用新的来源标识，确认添加后生效。原规则及其订阅保持不变。'),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: name,
                  decoration: const InputDecoration(labelText: '副本名称'),
                  onChanged: (v) => name = v.trim(),
                ),
                if (native) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: id,
                    decoration: const InputDecoration(labelText: '副本 ID'),
                    onChanged: (v) => id = v.trim(),
                  ),
                ],
                if (problem != null)
                  Text(
                    problem!,
                    style: TextStyle(color: context.palette.error),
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
              onPressed: () {
                try {
                  final next = readRuleText(
                    jsonEncode({
                      ...source.data,
                      'name': name,
                      if (native) 'id': id,
                    }),
                  ).single;
                  if (next.id == source.id ||
                      next.id == widget.initial?.id ||
                      widget.library?.sources.containsKey(next.id) == true ||
                      widget.library?.incompatibleSources.containsKey(
                            next.id,
                          ) ==
                          true) {
                    throw FormatException(native ? '请使用新的来源 ID' : '请使用新的来源名称');
                  }
                  Navigator.pop(c, next);
                } on FormatException catch (e) {
                  update(() => problem = e.message);
                }
              },
              child: const Text('预览副本'),
            ),
          ],
        ),
      ),
    );
    if (mounted && copy != null) await preview(copy);
  }

  Future<void> copy() async {
    final source = widget.initial!;
    final raw = jsonEncode(source.data);
    final link =
        source.rule != null &&
        source.rule!.searchMode != 'css' &&
        source.rule!.chapterMode != 'css' &&
        source.rule!.playApi == null &&
        source.rule!.frameSelector == null &&
        source.rule!.siteMediaOrigin == null &&
        source.data['preferSitePlayer'] != true &&
        !source.data.containsKey('playAttribute') &&
        !source.data.containsKey('playSelector');
    final warnings = ruleShareWarnings(source.data);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(link ? '复制规则链接？' : '复制规则 JSON？'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (warnings.isNotEmpty)
              Text(
                '检测到${warnings.join('、')}，建议取消并清理后再分享。',
                style: TextStyle(color: context.palette.error),
              ),
            const Text('将已安装的完整规则复制到系统剪贴板，不包含未保存的编辑。请先确认规则内没有私人地址、口令或临时参数。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(warnings.isEmpty ? '确认复制' : '仍然复制'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await Clipboard.setData(
        ClipboardData(
          text: link ? 'kazumi://${base64Encode(utf8.encode(raw))}' : raw,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已复制规则')));
      }
    } on PlatformException {
      if (mounted) setState(() => error = '无法写入系统剪贴板');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: windowBar(
      title: Text(
        batch.isNotEmpty && widget.imported.isNotEmpty
            ? '导入规则文件'
            : widget.draft != null
            ? '修正规则'
            : widget.initial == null
            ? '新建或粘贴规则'
            : '编辑规则',
      ),
      actions: [
        if (widget.initial != null)
          IconButton(
            tooltip: '复制已安装规则',
            onPressed: copy,
            icon: const Icon(Icons.copy_outlined),
          ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  key: ValueKey((form != null, batch.isNotEmpty)),
                  padding: const EdgeInsets.all(16),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (batch.isNotEmpty) ...[
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            Text(
                              '已确认 ${installed.length} / ${batch.length} 条，可一键导入或逐条核对。',
                            ),
                            if (widget.library != null &&
                                installed.length < batch.length)
                              FilledButton.icon(
                                onPressed: importAllBatch,
                                icon: const Icon(Icons.done_all_rounded),
                                label: const Text('一键导入全部'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final source in batch)
                          ListTile(
                            title: Text(source.name),
                            subtitle: Text(source.type),
                            trailing: Icon(
                              installed.contains(source.id)
                                  ? Icons.check
                                  : Icons.chevron_right,
                            ),
                            onTap: installed.contains(source.id)
                                ? null
                                : () => preview(source),
                          ),
                        TextButton(
                          onPressed: () => setState(() {
                            batch = const [];
                            installed.clear();
                          }),
                          child: const Text('返回编辑'),
                        ),
                      ] else ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: true,
                                icon: Icon(Icons.tune),
                                label: Text('表单'),
                              ),
                              ButtonSegment(
                                value: false,
                                icon: Icon(Icons.code),
                                label: Text('JSON'),
                              ),
                            ],
                            selected: {form != null},
                            onSelectionChanged: (_) => switchMode(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (widget.initial == null && widget.draft == null)
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: input,
                            builder: (context, value, _) =>
                                value.text.isNotEmpty ||
                                    form?.unchanged == false
                                ? const SizedBox.shrink()
                                : Wrap(
                                    spacing: 8,
                                    children: [
                                      for (final template in const {
                                        'play-api': '播放接口示例',
                                        'play-page': '播放页示例',
                                        'xpath': 'XPath 模板',
                                        'css': 'CSS 模板',
                                        'api': 'API 模板',
                                        'source': 'JSON v1 模板',
                                      }.entries)
                                        TextButton(
                                          onPressed: () =>
                                              loadExample(template.key),
                                          child: Text(template.value),
                                        ),
                                    ],
                                  ),
                          ),
                        if (form case final draft?)
                          RuleForm(
                            draft,
                            key: ObjectKey(draft),
                            onChanged: draft.unchanged && input.text.isEmpty
                                ? () => setState(() => error = null)
                                : changed,
                          )
                        else ...[
                          Text(
                            '可输入单条 JSON、JSON 数组或每行一条 kazumi:// 链接。只有确认预览后才会写入本机。',
                            style: TextStyle(color: context.muted),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: input,
                            minLines: 8,
                            maxLines: 18,
                            autocorrect: false,
                            enableSuggestions: false,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                            ),
                            decoration: const InputDecoration(
                              hintText: '在这里输入或粘贴规则',
                            ),
                            onChanged: (_) => changed(),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (batch.isEmpty) ...[
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      error!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.palette.error),
                    ),
                  ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => parse(offline),
                        child: const Text('离线试调'),
                      ),
                      if (widget.library != null)
                        TextButton(
                          onPressed: () => parse(online),
                          child: const Text('在线试调'),
                        ),
                      TextButton(
                        onPressed: () => parse(saveAs),
                        child: const Text('另存为'),
                      ),
                      FilledButton.icon(
                        onPressed: () => parse(),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('校验并预览'),
                      ),
                    ],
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

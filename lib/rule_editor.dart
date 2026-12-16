import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'theme.dart';

/// 粘贴的内容仅在本机解码。一个链接对应一个 JSON 对象，批量安装逐条确认。
List<Source> readRuleText(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('请先填写规则');
  if (utf8.encode(text).length > ruleResponseLimit) {
    throw const FormatException('规则内容不能超过 2 MB');
  }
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

class RuleEditor extends StatefulWidget {
  const RuleEditor({
    super.key,
    this.initial,
    this.draft,
    required this.preview,
  });
  final Source? initial;
  final Json? draft;
  final Future<bool> Function(BuildContext, Source) preview;

  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final input = TextEditingController(
    text: widget.initial == null && widget.draft == null
        ? ''
        : const JsonEncoder.withIndent('  ')
              .convert(widget.initial?.data ?? widget.draft),
  );
  String? error;
  List<Source> batch = const [];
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

  Future<void> loadExample(String file) async {
    try {
      final text = await DefaultAssetBundle.of(context)
          .loadString('examples/$file.json', cache: false);
      if (!mounted || input.text.isNotEmpty) return;
      input.text = text;
      setState(() => error = null);
    } on FlutterError {
      if (mounted) setState(() => error = '无法打开示例，请重新安装应用');
    }
  }

  void parse() {
    try {
      final list = readRuleText(input.text);
      if (list.length == 1) {
        preview(list.single);
      } else {
        setState(() => batch = list);
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> copy() async {
    final source = widget.initial!;
    final raw = jsonEncode(source.data);
    final link =
        source.rule != null &&
        source.rule!.searchMode != 'css' &&
        source.rule!.chapterMode != 'css' &&
        source.rule!.playApi == null &&
        !source.data.containsKey('playAttribute') &&
        !source.data.containsKey('playSelector');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(link ? '复制规则链接？' : '复制规则 JSON？'),
        content: const Text(
          '将已安装的完整规则复制到系统剪贴板，不包含未保存的编辑。请先确认规则内没有私人地址、口令或临时参数。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认复制'),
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
    appBar: AppBar(
      title: Text(
        widget.draft != null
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
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (batch.isNotEmpty) ...[
                Text(
                  '已确认 ${installed.length} / ${batch.length} 条，请逐条核对域名和替换范围。',
                ),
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
                Text(
                  '可输入单条 JSON、JSON 数组或每行一条 kazumi:// 链接。只有确认预览后才会写入本机。',
                  style: TextStyle(color: context.muted),
                ),
                if (widget.initial == null && widget.draft == null)
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: input,
                    builder: (context, value, _) => value.text.isNotEmpty
                        ? const SizedBox.shrink()
                        : Wrap(
                            spacing: 8,
                            children: [
                              TextButton.icon(
                                onPressed: () => loadExample('play-api'),
                                icon: const Icon(Icons.data_object_rounded),
                                label: const Text('播放接口示例'),
                              ),
                              TextButton.icon(
                                onPressed: () => loadExample('play-page'),
                                icon: const Icon(Icons.web_rounded),
                                label: const Text('播放页示例'),
                              ),
                            ],
                          ),
                  ),
                const SizedBox(height: 14),
                TextField(
                  controller: input,
                  minLines: 8,
                  maxLines: 18,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(hintText: '在这里输入或粘贴规则'),
                  onChanged: (_) {
                    if (error != null) setState(() => error = null);
                  },
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: parse,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('校验并预览'),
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

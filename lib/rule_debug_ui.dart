import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'rule_debug.dart';
import 'theme.dart';
import 'window_frame.dart';

Future<Source?> showRuleDebug(
  BuildContext context,
  Source source, {
  Library? online,
  bool returnTrial = false,
  bool Function()? trialAllowed,
}) => Navigator.of(context).push(
  MaterialPageRoute<Source>(
    builder: (_) => RuleDebugPage(
      source,
      online: online,
      returnTrial: returnTrial,
      trialAllowed: trialAllowed,
    ),
  ),
);

class RuleDebugPage extends StatefulWidget {
  const RuleDebugPage(
    this.source, {
    super.key,
    this.online,
    this.returnTrial = false,
    this.trialAllowed,
  });
  final Source source;
  final Library? online;
  final bool returnTrial;
  final bool Function()? trialAllowed;

  @override
  State<RuleDebugPage> createState() => _RuleDebugPageState();
}

class _RuleDebugPageState extends State<RuleDebugPage> {
  late final debug = widget.trialAllowed != null
      ? RuleDebugger.online(
          widget.source,
          allowed: widget.trialAllowed!,
          record: (_, _) {},
        )
      : widget.online?.checkSource(widget.source) ??
            RuleDebugger.offline(widget.source);
  final keyword = TextEditingController();
  final playPage = TextEditingController();
  final samples = {
    for (final step in RuleStep.values.take(3)) step: TextEditingController(),
  };
  bool get busy => debug.running != null;
  bool get fixed => widget.source.search == null;

  @override
  void dispose() {
    keyword.dispose();
    playPage.dispose();
    for (final field in samples.values) {
      field.dispose();
    }
    debug.dispose();
    super.dispose();
  }

  // 固定输入与示例规则配套，不使用真实搜索记录或网页缓存。
  void fillSamples() {
    final rule = widget.source.rule;
    samples[RuleStep.search]!.text = rule == null
        ? '[{"id":"1","series":"demo","title":"样本","episode":1,"url":"https://example.org/1.mp4"}]'
        : rule.searchMode == 'api'
        ? '{"data":{"items":[{"title":"样本","id":"demo","bangumi":37}]}}'
        : '<article class="work" data-bangumi="37"><h3><a href="/demo">样本</a></h3></article>';
    samples[RuleStep.chapters]!.text = rule?.delimited == true
        ? r'{"names":"A$$$B","episodes":"01$/watch/1#02$/2.mp4$$$01$/1-b.mp4"}'
        : rule?.chapterMode == 'api'
        ? '{"slug":"demo","lines":[{"name":"A","episodes":[{"name":"01","url":"/watch/1"},{"name":"02","url":"/2.mp4"}]}]}'
        : '<ul class="episodes"><li><a href="/watch/1">第01集</a></li><li><a href="/2.mp4">第02集</a></li></ul>';
    playPage.text = rule?.frameSelector != null
        ? '<div id="player"><iframe src="${rule?.frameOrigin ?? ''}/embed/1"></iframe></div>'
        : '<div id="player" data-api="/api/play/1"></div>';
    samples[RuleStep.resolve]!.text = rule?.playApi != null
        ? '{"data":{"stream":"/1.m3u8"}}'
        : rule?.playJsonPath != null
        ? '<script id="player" type="application/json">{"streams":[{"src":"/1.m3u8"}]}</script>'
        : '<video><source src="/1.m3u8"></video>';
    debug.reset();
  }

  void execute(RuleStep step, {bool all = false}) {
    debug.run(
      step,
      keyword: keyword.text,
      samples: {for (final e in samples.entries) e.key: e.value.text},
      playPageSample: playPage.text,
      throughResolve: all,
    );
  }

  Future<void> choose({required bool work}) async {
    final count = work ? debug.workCount : debug.lineCount;
    final current = work ? debug.work : debug.line;
    final label = work ? '作品' : '资源';
    final index = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('选择$label序号'),
        content: SizedBox(
          width: 320,
          height: 320,
          child: ListView.builder(
            itemCount: count,
            itemBuilder: (_, i) => ListTile(
              selected: i == current,
              title: Text('$label ${i + 1}'),
              trailing: i == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, i),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (!mounted || index == null || index == current || !debug.available) {
      return;
    }
    if (work) {
      debug.selectWork(index);
    } else {
      debug.selectLine(index);
    }
  }

  Future<void> editSelectors(RuleStep step) async {
    final initial = debug.selectors(step);
    final changes = <String, String>{};
    final rerun =
        widget.returnTrial &&
        !debug.online &&
        debug.ready(step) &&
        (debug.results.containsKey(step) || samples[step]!.text.isNotEmpty);
    String? error;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('试调${step.label}选择器'),
          scrollable: true,
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rerun ? '仅修改试调副本，应用后用当前样本重跑此步骤。' : '仅修改试调副本。应用后请重新执行此步骤。'),
                for (final entry in initial.entries)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextFormField(
                      initialValue: entry.value,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(labelText: entry.key),
                      onChanged: (text) => changes[entry.key] = text,
                    ),
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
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
                  if (changes.isNotEmpty) {
                    debug.trySelectors(step, changes);
                    if (rerun) execute(step);
                  }
                  Navigator.pop(c);
                } on FormatException {
                  update(() => error = '请检查必填字段和选择器语法');
                }
              },
              child: const Text('临时应用'),
            ),
          ],
        ),
      ),
    );
  }

  bool needsSample(RuleStep step) =>
      !debug.online &&
      !fixed &&
      (step == RuleStep.search ||
          widget.source.rule != null && step != RuleStep.media);

  Widget sampleField(
    RuleStep step,
    TextEditingController controller,
    String label,
  ) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: TextField(
      controller: controller,
      minLines: 1,
      maxLines: 3,
      enabled: !busy,
      autocorrect: false,
      enableSuggestions: false,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        filled: true,
        fillColor: context.paper,
        labelText: label,
      ),
      onChanged: (_) => debug.reset(step),
    ),
  );

  Widget stage(RuleStep step) {
    final result = debug.results[step];
    final enabled =
        debug.ready(step) &&
        !(step == RuleStep.search &&
            debug.online &&
            !fixed &&
            keyword.text.trim().isEmpty);
    final work = step == RuleStep.search;
    final count = work ? debug.workCount : debug.lineCount;
    final position = work ? debug.work : debug.line;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.panel,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '0${step.index + 1}   ${step.label}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (debug.selectors(step).isNotEmpty)
                    IconButton(
                      tooltip: '试调${step.label}选择器',
                      onPressed: busy ? null : () => editSelectors(step),
                      icon: const Icon(Icons.tune),
                    ),
                  if (result != null)
                    Text(
                      '${result.ms} ms',
                      style: TextStyle(color: context.muted),
                    ),
                ],
              ),
              if (needsSample(step)) ...[
                if (step == RuleStep.resolve &&
                    widget.source.rule?.frameSelector != null)
                  sampleField(step, playPage, '外层播放页 HTML（包含 iframe）'),
                if (step == RuleStep.resolve &&
                    widget.source.rule?.pageBeforeApi == true)
                  sampleField(step, playPage, '播放页 HTML（先读取同源接口）'),
                sampleField(step, samples[step]!, switch (step) {
                  RuleStep.search => '搜索响应样本',
                  RuleStep.chapters => '分集响应样本',
                  RuleStep.resolve
                      when widget.source.rule?.frameSelector != null =>
                    '内嵌播放器 HTML（srcdoc 可留空）',
                  _ =>
                    widget.source.rule?.playApi != null
                        ? '播放接口 JSON（直链可留空）'
                        : '播放页 HTML（直链可留空）',
                }),
              ],
              if (step == RuleStep.media)
                Text(
                  debug.mediaHost == null
                      ? '先解析播放方案，再单独检测媒体响应。'
                      : '仅向 ${debug.mediaHost} 发送 HEAD。不下载正片，不跟随跳转，响应成功也不保证可以解码。',
                  style: TextStyle(color: context.muted),
                ),
              if (debug.running == step)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: LinearProgressIndicator(),
                ),
              if (result != null) ...[
                const SizedBox(height: 10),
                _Result(result),
              ],
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    icon: Icon(
                      result == null ? Icons.play_arrow : Icons.refresh,
                      size: 18,
                    ),
                    onPressed: enabled ? () => execute(step) : null,
                    label: Text(
                      step == RuleStep.media ? '检测媒体响应' : '执行${step.label}',
                    ),
                  ),
                  if ((work || step == RuleStep.chapters) && count > 1)
                    TextButton(
                      onPressed: busy ? null : () => choose(work: work),
                      child: Text(
                        '${work ? '作品' : '资源'} ${position + 1} / $count · 切换',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: windowBar(
      title: Text(
        widget.trialAllowed != null
            ? '在线试调'
            : debug.online
            ? '来源健康检测'
            : '规则调试',
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListenableBuilder(
          listenable: Listenable.merge([debug, widget.online]),
          builder: (context, _) {
            if (!debug.available) {
              return const Center(child: Text('来源或设置已变更，请返回后重新打开检测。'));
            }
            final ready =
                !busy &&
                (!debug.online || fixed || keyword.text.trim().isNotEmpty);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.source.type,
                    style: TextStyle(
                      color: context.mint,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (widget.trialAllowed != null)
                    Text(
                      '本次使用编辑中的规则，不计入健康统计。请核对请求域名后再执行。\n${widget.source.domains.join('\n')}',
                    ),
                  if (fixed)
                    const Text('使用已导入的 JSON 目录。前三步只在本机检查作品、分集和直链格式。')
                  else if (debug.online) ...[
                    Text(
                      '搜索关键词将发送给 ${Uri.parse(widget.source.search!).host}。连续检测会使用首部作品的首条资源，按规则请求搜索、分集和播放页或接口。媒体响应需单独检测。',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: keyword,
                      enabled: !busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(labelText: '检测关键词'),
                      onChanged: (_) => debug.reset(),
                    ),
                  ] else
                    const Text(
                      '离线运行，不联网或保存样本。请粘贴对应的 HTML 或 JSON（每步最多 2 MB）。内置样本与项目示例规则配套。',
                    ),
                  if (widget.trialAllowed == null &&
                      widget.online?.private == true)
                    const Text('无痕观看期间不计入检测统计。'),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: ready
                            ? () => execute(RuleStep.search, all: true)
                            : null,
                        icon: const Icon(Icons.play_circle_outline),
                        label: Text(debug.online ? '检测前三步' : '运行三步'),
                      ),
                      if (!debug.online && !fixed)
                        OutlinedButton(
                          onPressed: busy ? null : fillSamples,
                          child: const Text('载入示例'),
                        ),
                      if (debug.modified && widget.returnTrial)
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => Navigator.pop(context, debug.trial),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('带回编辑器'),
                        ),
                      if (debug.modified)
                        TextButton(
                          onPressed: busy ? null : debug.restoreSelectors,
                          child: const Text('恢复原选择器'),
                        ),
                      if (debug.running case final running?)
                        TextButton(
                          onPressed: () => debug.reset(running),
                          child: const Text('停止检测'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (debug.running case final step?)
                    Text(
                      '正在检测 · ${step.label}',
                      style: TextStyle(color: context.mint),
                    ),
                  for (final step in RuleStep.values)
                    if (debug.online || step != RuleStep.media) stage(step),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _Result extends StatelessWidget {
  const _Result(this.result);
  final StepResult result;

  @override
  Widget build(BuildContext context) {
    final color = switch (result.state) {
      CheckState.passed => context.mint,
      CheckState.failed => Theme.of(context).colorScheme.error,
      _ => context.amberInk,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(result.message, style: TextStyle(color: color)),
        if (result.matches.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              for (final e in result.matches.entries)
                Text(
                  '${e.key} × ${e.value}',
                  style: TextStyle(
                    color: e.value == 0 ? context.amberInk : context.muted,
                    fontSize: 13,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

import 'dart:convert';
import 'dart:math' show min;

import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'rule_debug_ui.dart';
import 'rule_editor.dart';
import 'site_browser.dart';
import 'site_player.dart';
import 'theme.dart';

class RepositoryRule {
  RepositoryRule(this.name, this.version, this.uri);
  final String name, version;
  final Uri uri;

  // Kazumi 索引只给出 name 时，文件与 index.json 同目录。
  static List<RepositoryRule> parse(Uri index, List rows) {
    final entries = <RepositoryRule>[];
    for (final row in rows.whereType<Json>()) {
      if (row['deprecated'] == true) continue;
      final name = requiredText(row, 'name');
      if (row['url'] == null &&
          !RegExp(r'^[\w.\-\u4e00-\u9fff ]+$').hasMatch(name)) {
        throw const FormatException('仓库条目名无效');
      }
      final uri = https(
        index
            .resolve(
              row['url'] as String? ?? '${Uri.encodeComponent(name)}.json',
            )
            .toString(),
      );
      if (uri.origin != index.origin) {
        throw const FormatException('索引和规则文件必须同源');
      }
      entries.add(RepositoryRule(name, '${row['version'] ?? ''}', uri));
    }
    if (entries.isEmpty) throw const FormatException('仓库没有可用条目');
    return entries;
  }
}

Future<bool> previewSource(
  BuildContext context,
  Library lib,
  Source source, {
  Uri? url,
}) async {
  final original = lib.sources[source.id];
  final repair = lib.incompatibleSources.containsKey(source.id);
  final same =
      original != null &&
      jsonEncode(source.data) == jsonEncode(original.data) &&
      url == lib.subscriptions[source.id];
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(
        same
            ? '已是当前版本'
            : repair
            ? '替换不兼容的规则？'
            : original == null
            ? '添加来源'
            : '替换已有来源？',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              source.name,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: context.mint,
              ),
            ),
            Text(
              '${source.type} · ${source.rule == null ? '${source.items.length} 条资源' : '按需加载选集'}',
            ),
            if (original != null)
              Text(
                '版本 ${original.data['version']} → ${source.data['version']}',
              ),
            if (url != null) Text('订阅自 ${url.host}'),
            if ((original != null || repair) &&
                url == null &&
                lib.subscriptions.containsKey(source.id))
              const Text('本地替换会解除这条来源的订阅。'),
            const SizedBox(height: 14),
            const Text('请求域名'),
            Text(source.domains.join('\n')),
            if (original != null &&
                source.domains.difference(original.domains).isNotEmpty)
              Text('本次更新包含新域名，请核对。', style: TextStyle(color: context.mint)),
            const SizedBox(height: 12),
            if (source.rule case final rule?) ...[
              Text(
                '搜索 · ${rule.searchMode.toUpperCase()} · ${rule.prepareSearch('example').summary}',
              ),
              Text(
                '选集 · ${rule.delimited
                    ? 'API 分隔字符串'
                    : rule.chapterMode == 'api'
                    ? 'API 嵌套数据'
                    : rule.chapterMode.toUpperCase()} · ${rule.prepareChapters('example').summary}',
              ),
              Text(
                rule.data['directMedia'] == true
                    ? '播放 · 仅直链'
                    : rule.pageBeforeApi
                    ? '播放 · 播放页 → 同源 JSON 接口 · GET'
                    : rule.playApi != null
                    ? '播放 · JSON 接口 · ${rule.preparePlay('example', 'example').summary}'
                    : rule.playJsonPath != null
                    ? '播放 · 直链或页面内嵌 JSON'
                    : '播放 · HTTPS 直链或静态视频标签',
              ),
              if (rule.data['preferSitePlayer'] == true)
                const Text('使用内置播放器。Windows 解析失败时可以在临时环境加载站点脚本，不使用登录状态。'),
              if (rule.siteMediaOrigin case final origin?)
                Text('动态解析额外允许的媒体来源 · $origin'),
              if (rule.frameSelector != null)
                Text(
                  '内嵌播放器 · 额外读取一层 iframe · ${rule.frameOrigin ?? '仅限与播放页同源'}',
                ),
              const Text('尚未访问站点。规则调试不会执行脚本。'),
              if (rule.offersWebView) const Text('常规解析失败后，可在播放器单次授权运行页面内联脚本。'),
            ],
            const Text('请仅使用可信且有权访问的来源。'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => showRuleDebug(c, source),
          child: const Text('离线调试'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(same ? '关闭' : '取消'),
        ),
        if (!same)
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(original == null && !repair ? '确认添加' : '确认替换'),
          ),
      ],
    ),
  );
  if (ok == true && context.mounted && lib.sources[source.id] == original) {
    lib.install(source, subscription: url);
    return true;
  }
  return false;
}

class SourceManager extends StatefulWidget {
  const SourceManager(this.lib, {super.key});
  final Library lib;
  @override
  State<SourceManager> createState() => _SourceManagerState();
}

class _SourceManagerState extends State<SourceManager> {
  Library get lib => widget.lib;
  bool busy = false;
  String? error;
  String? batchNotice;
  final brokenIds = <String>{};

  Future<void> checkAllSubscriptions() async {
    final entries = lib.subscriptions.entries.toList();
    if (entries.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
      batchNotice = '正在检查订阅 (0 / ${entries.length})…';
    });
    var done = 0;
    var failedCount = 0;
    final candidates = <({Source source, Uri url})>[];
    try {
      var cursor = 0;
      Future<void> worker() async {
        while (cursor < entries.length) {
          final entry = entries[cursor++];
          try {
            final raw = await readRule(RuleRequest.get(entry.value));
            final source = Source.parse(raw);
            if (source.id != entry.key) {
              failedCount++;
            } else {
              final original = lib.sources[source.id];
              final same =
                  original != null &&
                  jsonEncode(source.data) == jsonEncode(original.data);
              if (!same) {
                candidates.add((source: source, url: entry.value));
              }
            }
          } catch (_) {
            failedCount++;
          } finally {
            done++;
            if (mounted) {
              setState(() {
                batchNotice = '正在检查订阅 ($done / ${entries.length})…';
              });
            }
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < min(5, entries.length); i++) worker(),
      ]);
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    var updatedCount = 0;
    if (candidates.length == 1) {
      final item = candidates.single;
      if (await previewSource(context, lib, item.source, url: item.url)) {
        updatedCount = 1;
      }
    } else if (candidates.length > 1) {
      final result = await previewBatchSources(
        context,
        lib,
        [for (final item in candidates) (source: item.source, url: item.url)],
      );
      updatedCount = result.length;
    }
    if (mounted) {
      setState(() {
        batchNotice =
            '已检查 ${entries.length} 条订阅：发现 ${candidates.length} 条更新，已应用 $updatedCount 条${failedCount > 0 ? '，$failedCount 条失败' : ''}';
      });
    }
  }

  Future<void> checkAllSourcesHealth() async {
    final targets = lib.searchable.toList();
    if (targets.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
      brokenIds.clear();
      batchNotice = '正在批量检测来源 (0 / ${targets.length})…';
    });
    var done = 0;
    var okCount = 0;
    try {
      var cursor = 0;
      Future<void> worker() async {
        while (cursor < targets.length) {
          final s = targets[cursor++];
          final sw = Stopwatch()..start();
          try {
            await lib.searchSource(s, '星');
            sw.stop();
            okCount++;
            if (lib.current(s)) {
              lib.checks[s.id] = '可用 · ${sw.elapsedMilliseconds}ms';
            }
          } catch (_) {
            brokenIds.add(s.id);
          } finally {
            done++;
            if (mounted) {
              setState(() {
                batchNotice =
                    '正在批量检测来源 ($done / ${targets.length}) · 可用 $okCount / 异常 ${brokenIds.length}';
              });
            }
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < min(5, targets.length); i++) worker(),
      ]);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          batchNotice =
              '检测完成：共 ${targets.length} 个已启用来源，可用 $okCount 个，异常 ${brokenIds.length} 个';
        });
      }
    }
  }
  void edit({Source? source, Json? draft, Source? trial}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RuleEditor(
          initial: source,
          draft: draft,
          trial: trial,
          library: lib,
          preview: (c, edited) => previewSource(c, lib, edited),
        ),
      ),
    );
  }

  Future<void> prompt() async {
    var value = '';
    final input = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('添加订阅或仓库'),
        content: TextField(
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://…/index.json',
            helperText: '输入不含凭据的 HTTPS 规则或索引地址',
            helperMaxLines: 2,
          ),
          onChanged: (v) => value = v,
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, value),
            child: const Text('读取'),
          ),
        ],
      ),
    );
    if (mounted && input != null) await fetch(input.trim());
  }

  Future<void> fetch(String address, {String? expected}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      batchNotice = null;
    });
    try {
      var url = https(address);
      var raw = await readRule(RuleRequest.get(url));
      if (!mounted) return;
      final doc = jsonDecode(raw);
      if (doc is List && expected == null) {
        final entries = RepositoryRule.parse(url, doc);
        final selection = await showDialog<Object>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('${url.host} · ${entries.length} 条规则'),
            content: SizedBox(
              width: 440,
              height: 380,
              child: ListView.builder(
                itemCount: entries.length,
                itemBuilder: (_, i) {
                  final e = entries[i];
                  final installed = lib.subscriptions.containsValue(e.uri);
                  return ListTile(
                    title: Text(e.name),
                    subtitle: Text('${e.version} ${installed ? '· 已订阅' : ''}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(c, e),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () {
                  lib.rememberRepository(url);
                  Navigator.pop(c);
                },
                child: const Text('仅保存仓库'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, 'all'),
                child: const Text('一键导入全部'),
              ),
            ],
          ),
        );
        if (selection == null || !mounted) return;
        lib.rememberRepository(url);
        if (selection == 'all') {
          final loaded = <({Source source, Uri? url})>[];
          final seenIds = <String>{};
          var failed = 0;
          for (final entry in entries) {
            try {
              final text = await readRule(RuleRequest.get(entry.uri));
              final source = Source.parse(text);
              if (seenIds.add(source.id)) {
                loaded.add((source: source, url: entry.uri));
              }
            } catch (_) {
              failed++;
            }
          }
          if (!mounted) return;
          if (loaded.isEmpty) {
            error = '未能从仓库读取任何有效规则。';
            return;
          }
          final imported = await previewBatchSources(context, lib, loaded);
          if (mounted && (imported.isNotEmpty || failed > 0)) {
            batchNotice =
                '仓库共 ${entries.length} 条：已导入 ${imported.length} 条${failed > 0 ? '，$failed 条读取失败' : ''}';
          }
          return;
        }
        url = (selection as RepositoryRule).uri;
        raw = await readRule(RuleRequest.get(url));
      }
      final source = Source.parse(raw);
      if (expected != null && source.id != expected) {
        throw const FormatException('更新改变了来源 ID，已保留原版本');
      }
      if (mounted) await previewSource(context, lib, source, url: url);
    } on FormatException catch (e) {
      error = '无法导入 · ${e.message}';
    } catch (_) {
      error = '订阅读取失败，请检查网络、HTTPS 地址和规则格式。已有配置未变。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ListTile(
        onTap: busy ? null : prompt,
        leading: const Icon(Icons.link),
        title: const Text('添加订阅或仓库'),
        subtitle: const Text('通过 HTTPS 地址更新规则'),
        trailing: const Icon(Icons.chevron_right),
      ),
      const Divider(height: 1, indent: 56, endIndent: 16),
      ListTile(
        onTap: busy ? null : () => edit(),
        leading: const Icon(Icons.edit_note),
        title: const Text('新建或粘贴规则'),
        subtitle: const Text('表单、规则模板、JSON 或 kazumi:// 链接'),
        trailing: const Icon(Icons.chevron_right),
      ),
      if (lib.subscriptions.isNotEmpty) ...[
        const Divider(height: 1, indent: 56, endIndent: 16),
        ListTile(
          onTap: busy ? null : checkAllSubscriptions,
          leading: const Icon(Icons.sync_rounded),
          title: const Text('检查全部订阅更新'),
          subtitle: Text('并发核对 ${lib.subscriptions.length} 个已订阅规则源的更新'),
          trailing: const Icon(Icons.chevron_right),
        ),
      ],
      if (lib.searchable.isNotEmpty) ...[
        const Divider(height: 1, indent: 56, endIndent: 16),
        ListTile(
          onTap: busy ? null : checkAllSourcesHealth,
          leading: const Icon(Icons.speed_rounded),
          title: const Text('批量检测已启用来源'),
          subtitle: Text('并发测速并筛选失效源（共 ${lib.searchable.length} 个）'),
          trailing: const Icon(Icons.chevron_right),
        ),
      ],
      if (busy) const LinearProgressIndicator(),
      if (batchNotice != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(batchNotice!, style: TextStyle(color: context.mint)),
              if (!busy && brokenIds.isNotEmpty)
                ActionChip(
                  avatar: const Icon(Icons.block_rounded, size: 16),
                  label: Text('一键停用 ${brokenIds.length} 个异常源'),
                  onPressed: () {
                    for (final id in brokenIds) {
                      if (lib.sources.containsKey(id)) lib.enable(id, false);
                    }
                    setState(() {
                      batchNotice = '已停用 ${brokenIds.length} 个异常来源';
                      brokenIds.clear();
                    });
                  },
                ),
            ],
          ),
        ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final draft in lib.incompatibleSources.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(draft['name'] as String? ?? '旧版规则'),
                subtitle: const Text('规则需修正 · 已暂停，点击编辑原文'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: busy ? null : () => edit(draft: draft),
              ),
            for (final s in lib.sources.values) ...[
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.name),
                subtitle: Text(
                  [
                    s.type,
                    if (s.search != null) '在线搜索',
                    if (s.items.isNotEmpty) '${s.items.length} 条资源',
                    ?lib.checks[s.id],
                  ].join(' · '),
                ),
                value: !lib.disabled.contains(s.id),
                onChanged: (v) => lib.enable(s.id, v),
              ),
              Wrap(
                children: [
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            final trial = await showRuleDebug(
                              context,
                              s,
                              returnTrial: true,
                            );
                            if (mounted &&
                                trial != null &&
                                lib.sources[s.id] == s) {
                              edit(source: s, trial: trial);
                            }
                          },
                    icon: const Icon(Icons.code),
                    label: const Text('规则调试'),
                  ),
                  TextButton.icon(
                    onPressed: busy || !lib.current(s)
                        ? null
                        : () => showRuleDebug(context, s, online: lib),
                    icon: const Icon(Icons.monitor_heart_outlined),
                    label: const Text('健康检测'),
                  ),
                  IconButton(
                    tooltip: '编辑与分享规则',
                    onPressed: busy ? null : () => edit(source: s),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  if (s.rule != null)
                    TextButton.icon(
                      onPressed: busy || !lib.current(s)
                          ? null
                          : () => showSourceSite(context, lib, s),
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('原站登录与验证'),
                    ),
                  if (s.rule != null)
                    IconButton(
                      tooltip: '清除本站网页数据',
                      onPressed: busy
                          ? null
                          : () => clearSiteData(context, lib, s),
                      icon: const Icon(Icons.cleaning_services_outlined),
                    ),
                  if (lib.subscriptions[s.id] case final url?)
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => fetch(url.toString(), expected: s.id),
                      icon: const Icon(Icons.refresh),
                      label: const Text('检查更新'),
                    ),
                  if (lib.backups.containsKey(s.id))
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  title: const Text('恢复上个版本？'),
                                  content: Text('${s.name} 将恢复到上一次替换前的配置。'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(c),
                                      child: const Text('取消'),
                                    ),
                                    FilledButton(
                                      onPressed: () => Navigator.pop(c, true),
                                      child: const Text('恢复'),
                                    ),
                                  ],
                                ),
                              );
                              if (ok != true || !mounted) return;
                              try {
                                lib.rollback(s.id);
                              } on FormatException {
                                setState(() => error = '上一版本不兼容，已保留当前规则');
                              }
                            },
                      icon: const Icon(Icons.restore),
                      label: const Text('回退版本'),
                    ),
                ],
              ),
              if (lib.health[s.id] case final health?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    health.summary,
                    style: TextStyle(color: context.muted),
                  ),
                ),
            ],
            for (final entry in lib.subscriptions.entries)
              if (!lib.sources.containsKey(entry.key))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('待安装订阅 · ${entry.key}'),
                  subtitle: Text(entry.value.host),
                  trailing: TextButton(
                    onPressed: busy
                        ? null
                        : () => fetch(
                            entry.value.toString(),
                            expected: entry.key,
                          ),
                    child: const Text('读取规则'),
                  ),
                ),
            if (lib.repositories.isNotEmpty) const Section('规则仓库'),
            for (final url in lib.repositories)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(url.host),
                subtitle: Text(
                  url.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy ? null : () => fetch(url.toString()),
              ),
          ],
        ),
      ),
    ],
  );
}

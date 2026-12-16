import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'library.dart';
import 'rule_debug_ui.dart';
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

Future<void> previewSource(
  BuildContext context,
  Library lib,
  Source source, {
  Uri? url,
}) async {
  final original = lib.sources[source.id];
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
              style: const TextStyle(fontWeight: FontWeight.bold, color: mint),
            ),
            Text(
              '${source.type} · ${source.rule == null ? '${source.items.length} 条资源' : '按需加载选集'}',
            ),
            if (original != null)
              Text(
                '版本 ${original.data['version']} → ${source.data['version']}',
              ),
            if (url != null) Text('订阅自 ${url.host}'),
            if (original != null &&
                url == null &&
                lib.subscriptions.containsKey(source.id))
              const Text('本地替换会解除这条来源的订阅。'),
            const SizedBox(height: 14),
            const Text('请求域名'),
            Text(source.domains.join('\n')),
            if (original != null &&
                source.domains.difference(original.domains).isNotEmpty)
              const Text('本次更新包含新域名，请核对。', style: TextStyle(color: mint)),
            const SizedBox(height: 12),
            if (source.rule != null)
              const Text('支持 HTTPS 直链和静态视频标签。需要脚本或交互验证的播放页可能无法使用。'),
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
            child: Text(original == null ? '确认添加' : '确认替换'),
          ),
      ],
    ),
  );
  if (ok == true && context.mounted && lib.sources[source.id] == original) {
    lib.install(source, subscription: url);
  }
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
    });
    try {
      var url = https(address);
      var raw = await readRuleUrl(url);
      if (!mounted) return;
      final doc = jsonDecode(raw);
      if (doc is List && expected == null) {
        final entries = RepositoryRule.parse(url, doc);
        final selection = await showDialog<RepositoryRule>(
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
            ],
          ),
        );
        if (selection == null || !mounted) return;
        lib.rememberRepository(url);
        url = selection.uri;
        raw = await readRuleUrl(url);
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
      for (final s in lib.sources.values) ...[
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
              onPressed: busy ? null : () => showRuleDebug(context, s),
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
                        if (ok == true && mounted) lib.rollback(s.id);
                      },
                icon: const Icon(Icons.restore),
                label: const Text('回退版本'),
              ),
          ],
        ),
        if (lib.health[s.id] case final health?)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(health.summary, style: const TextStyle(color: muted)),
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
                  : () => fetch(entry.value.toString(), expected: entry.key),
              child: const Text('读取规则'),
            ),
          ),
      if (lib.sources.isEmpty)
        const Text(
          '导入本地规则或添加 HTTPS 订阅。也可直接打开本机视频。',
          style: TextStyle(color: muted),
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
      const SizedBox(height: 12),
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: busy ? null : prompt,
        icon: const Icon(Icons.link),
        label: const Text('添加订阅或仓库'),
      ),
    ],
  );
}

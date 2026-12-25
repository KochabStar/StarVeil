import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'backup_store.dart';
import 'library.dart';
import 'theme.dart';
import 'window_frame.dart';
import 'webdav.dart';

class BackupPage extends StatefulWidget {
  const BackupPage(this.lib, {super.key});
  final Library lib;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final directory = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  final selected = <Uri>{};
  bool busy = false;
  String? feedback;

  BackupStore get store => widget.lib.backupStore;

  @override
  void dispose() {
    directory.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  WebDavFile file() => WebDavFile(
    directory.text,
    username: username.text,
    password: password.text,
  );

  Future<void> run(Future<String?> Function() action) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      feedback = null;
    });
    try {
      feedback = await action();
    } on FormatException catch (e) {
      feedback = e.message;
    } catch (_) {
      feedback = '操作失败，请检查本机存储和备份文件后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(
    String title,
    List<Widget> content,
    String? action,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: content,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(action == null ? '关闭' : '取消'),
            ),
            if (action != null)
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(action),
              ),
          ],
        ),
      ) ??
      false;

  Future<String?> upload() async {
    final target = file();
    final snapshot = store.capture(publicUrls: selected);
    if (snapshot.rows.isEmpty) return '没有可备份的记录，云端文件未改动';
    final counts = <String, int>{};
    for (final key in snapshot.rows.keys) {
      counts.update(key.category, (n) => n + 1, ifAbsent: () => 1);
    }
    final ok = await confirm('确认上传备份？', [
      Text(target.uri.toString()),
      const SizedBox(height: 12),
      Text('将上传 ${snapshot.rows.length} 条记录，覆盖该目录下同名文件。'),
      ...summary(counts),
      if (snapshot.skipped > 0)
        Text('已跳过 ${snapshot.skipped} 条本机专用、未选中或不支持的记录。'),
      const SizedBox(height: 12),
      const Text('备份文件含观看记录等个人信息，以明文 JSON 保存在服务器。请确认目录可信且仅本人可访问。'),
    ], '确认上传');
    if (!ok || !mounted) return null;
    await target.upload(snapshot);
    password.clear();
    return '上传成功 · ${snapshot.rows.length} 条记录';
  }

  Iterable<Widget> summary(Map<String, int> counts) sync* {
    for (final e in counts.entries) {
      yield Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          '${backupCategories[e.key]} · ${e.value} 条',
          style: TextStyle(color: context.mint),
        ),
      );
    }
  }

  Future<String?> restore({bool undo = false}) async {
    final plan = undo
        ? store.previewUndo()
        : store.preview(await file().download());
    if (!mounted) return null;
    final ok = await confirm(undo ? '撤销上次恢复？' : '恢复预览', [
      Text(
        '${undo ? '恢复点' : '备份时间'} · ${plan.created.toLocal().toString().split('.').first}',
      ),
      const SizedBox(height: 12),
      Text(
        undo
            ? '还原 ${plan.replaced} 条，移除上次新增的 ${plan.removed} 条。'
            : '新增 ${plan.added} 条，更新 ${plan.replaced} 条。',
      ),
      ...summary(plan.counts),
      if (plan.skipped > 0)
        Text('跳过 ${plan.skipped} 条${undo ? '恢复后已变动的记录' : '本机专用记录或已有订阅'}。'),
      for (final address in plan.addresses) Text(address),
      const SizedBox(height: 12),
      if (!plan.hasChanges)
        const Text('没有可应用的变更。')
      else if (undo)
        const Text('仅撤销上次恢复带来的变更，完成后将清除该恢复点。')
      else
        const Text('同一条记录以备份为准，保留本机独有记录。继续前会保存恢复点，替换上一次恢复点。订阅需手动读取，不会自动安装。'),
    ], plan.hasChanges ? (undo ? '确认撤销' : '确认恢复') : null);
    if (!ok || !mounted) return null;
    store.apply(plan);
    selected.clear();
    if (!undo) password.clear();
    return undo ? '已撤销上次恢复' : '恢复完成 · 已保留恢复前的本机记录';
  }

  @override
  Widget build(BuildContext context) {
    final links = {
      ...widget.lib.subscriptions.values,
      ...widget.lib.repositories,
    }.where(publicLink).toList();
    return Scaffold(
      appBar: windowBar(title: const Text('WebDAV 备份与恢复')),
      body: SafeArea(
        top: false,
        child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text('手动备份收藏、追更、观看进度、播放与弹幕偏好及人工关联。跳过本地文件、下载、播放地址和来源规则原文。'),
              const Section('WebDAV 目录'),
              TextField(
                controller: directory,
                enabled: !busy,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '已有目录的 HTTPS 地址',
                  hintText: 'https://example.org/dav/StarVeil/',
                ),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: username,
                enabled: !busy,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '用户名'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                enabled: !busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(labelText: '密码或应用专用密码'),
              ),
              const SizedBox(height: 10),
              Text(
                '文件名为 starveil-v1.json。账号和密码只在当前页面使用，不写入片库。',
                style: TextStyle(color: context.muted),
              ),
              if (links.isNotEmpty) ...[
                const Section('可选的公开地址'),
                const Text('仅勾选可公开分享的订阅或仓库。地址路径中也可能包含个人密钥。'),
                for (final link in links)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(link.toString()),
                    value: selected.contains(link),
                    onChanged: busy
                        ? null
                        : (checked) => setState(() {
                            if (checked == true) {
                              selected.add(link);
                            } else {
                              selected.remove(link);
                            }
                          }),
                  ),
              ],
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(upload),
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('上传备份'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => run(() => restore()),
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('下载并预览'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (busy && ModalRoute.isCurrentOf(context) == true)
                const LinearProgressIndicator(),
              if (feedback case final text?)
                Semantics(liveRegion: true, child: Text(text)),
              if (store.canUndo) ...[
                const Section('本机恢复点'),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.restore, color: context.mint),
                  title: const Text('撤销上次恢复'),
                  subtitle: const Text('无需联网，预览后确认撤销。保留恢复后又修改的记录。'),
                  onTap: busy ? null : () => run(() => restore(undo: true)),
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

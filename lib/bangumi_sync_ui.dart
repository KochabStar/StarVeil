import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'bangumi_sync.dart';
import 'catalog.dart';
import 'library.dart';
import 'theme.dart';
import 'window_frame.dart';

class BangumiSyncPage extends StatefulWidget {
  const BangumiSyncPage(this.lib, {super.key, this.work});
  final Library lib;
  final Binding? work;

  @override
  State<BangumiSyncPage> createState() => _BangumiSyncPageState();
}

class _BangumiSyncPageState extends State<BangumiSyncPage> {
  Library get lib => widget.lib;
  late final sync = BangumiSync(lib);
  final token = TextEditingController();
  final scroll = ScrollController();
  final entries = <CollectionEntry>[];
  int? next;
  bool busy = false, cloud = false;
  String? feedback;

  @override
  void dispose() {
    token.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy || lib.private) return;
    final account = lib.account;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      feedback = null;
    });
    try {
      await task();
    } on BangumiRequestError catch (error) {
      feedback = error.message;
      if (error.status == 401 && mounted && lib.account == account) {
        disconnect();
      }
    } on FormatException catch (error) {
      feedback = error.source == null ? error.message : 'Bangumi 返回的数据无法识别';
    } catch (_) {
      feedback = '操作未能确认完成，请检查网络并重新预览';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (feedback != null && scroll.hasClients) scroll.jumpTo(0);
      }
    }
  }

  void disconnect() {
    lib.disconnectBangumi();
    entries.clear();
    cloud = false;
    next = null;
    token.clear();
  }

  Future<void> login() async {
    final input = token.text;
    token.clear();
    await lib.connectBangumi(input);
  }

  Future<void> loadCloud({int offset = 0}) async {
    final account = lib.account!;
    final page = await account.collections(offset: offset);
    if (!mounted || lib.account != account) return;
    if (offset == 0) entries.clear();
    final known = entries.map((e) => e.ref.work).toSet();
    entries.addAll(page.entries.where((e) => known.add(e.ref.work)));
    next = page.next;
    cloud = true;
  }

  Future<void> review(Binding work) async {
    final plan = await sync.compare(work);
    if (!mounted || lib.account != plan.account) return;
    final upload = await showDialog<bool>(
      context: context,
      builder: (context) => _PreviewDialog(plan, work.title),
    );
    if (!mounted || upload == null || lib.account != plan.account) return;
    await sync.apply(plan, upload: upload);
    if (!mounted) return;
    if (upload) {
      entries.clear();
      next = null;
      cloud = false;
      feedback = switch (plan.change) {
        CloudChange.episodes => '已向 Bangumi 提交 ${plan.uploads.length} 集已看状态',
        CloudChange.watching ||
        CloudChange.startWatching => '已设为在看。再次预览可核对分集进度。',
        _ => '已加入 Bangumi 想看',
      };
    } else {
      feedback = '已导入本机 · 新增 ${plan.downloads.length} 集已看记录';
    }
  }

  Widget workTile(Binding work, [String? label]) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(work.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [
        'Bangumi #${work.work.substring(4)}',
        ?label,
        if (lib.favorites.containsKey(work.work)) '本机已收藏',
        if (lib.follows.containsKey(work.work)) '本机追更中',
      ].join(' · '),
    ),
    trailing: const Icon(Icons.compare_arrows),
    onTap: busy ? null : () => run(() => review(work)),
  );

  List<Widget> connected(BangumiAccount account) {
    final local = sync.localWorks;
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.account_circle_outlined, color: context.mint),
        title: Text(
          account.nickname,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('@${account.username} · #${account.id}'),
        trailing: TextButton(
          onPressed: busy
              ? null
              : () {
                  disconnect();
                  setState(() => feedback = '已断开账号，保留已导入的记录');
                },
          child: const Text('断开账号'),
        ),
      ),
      Text(
        '点选作品对比分集。每次只同步一部，确认后才写入。保留本机续播位置，不上传播放地址或观看秒数。',
        style: TextStyle(color: context.muted),
      ),
      const SizedBox(height: 14),
      if (widget.work case final ref?)
        workTile(ref, '点此预览')
      else ...[
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('本机作品'),
              selected: !cloud,
              onSelected: busy ? null : (_) => setState(() => cloud = false),
            ),
            ChoiceChip(
              label: const Text('云端收藏'),
              selected: cloud,
              onSelected: busy ? null : (_) => run(() => loadCloud()),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (cloud) ...[
          if (entries.isEmpty) const Text('暂无可用的动画收藏'),
          for (final entry in entries) workTile(entry.ref, '云端${entry.label}'),
          if (next case final offset?)
            TextButton(
              onPressed: busy
                  ? null
                  : () => run(() => loadCloud(offset: offset)),
              child: const Text('加载更多'),
            ),
        ] else ...[
          if (local.isEmpty)
            const Text('本机没有已关联 Bangumi 的收藏、追更或观看记录。也可以从云端收藏导入。'),
          for (final ref in local) workTile(ref),
        ],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: windowBar(title: const Text('Bangumi 账号与同步')),
    body: SafeArea(
      top: false,
      child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListenableBuilder(
          listenable: lib,
          builder: (context, _) => ListView(
            controller: scroll,
            padding: const EdgeInsets.all(20),
            children: [
              if (busy && ModalRoute.isCurrentOf(context) == true)
                const LinearProgressIndicator(),
              if (feedback case final message?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(liveRegion: true, child: Text(message)),
                ),
              if (lib.private)
                const Text('无痕观看期间已断开账号。关闭无痕观看后可以重新连接。')
              else if (lib.account case final account?)
                ...connected(account)
              else ...[
                const Section('连接 Bangumi'),
                const Text('使用自己的 Bangumi 个人访问令牌。可在下方官方页面生成，请勿输入账号密码或向他人分享令牌。'),
                const SizedBox(height: 10),
                SelectableText(
                  'https://next.bgm.tv/demo/access-token',
                  style: TextStyle(color: context.mint),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: token,
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '个人访问令牌'),
                  onSubmitted: (_) => run(login),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: const Icon(Icons.login),
                  label: const Text('验证并连接'),
                  onPressed: busy ? null : () => run(login),
                ),
                const SizedBox(height: 16),
                Text(
                  '令牌仅用于访问 api.bgm.tv，本次运行有效。断开账号或开启无痕观看后清除。导入的收藏和已看记录保存在本机。',
                  style: TextStyle(color: context.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    ),
  );
}

class _PreviewDialog extends StatelessWidget {
  const _PreviewDialog(this.plan, this.localTitle);
  final SyncPreview plan;
  final String localTitle;

  String episodes(List<MatchedEpisode> entries) =>
      entries.map((e) => '${e.line.label}（#${e.chapter}）').join('、');

  @override
  Widget build(BuildContext context) {
    final entry = plan.collection;
    final cloud = switch (plan.change) {
      CloudChange.wish => '私密收藏为「想看」',
      CloudChange.watching => '私密收藏为「在看」，再次预览后可同步分集',
      CloudChange.startWatching => '将「想看」改为「在看」，保留原可见范围',
      CloudChange.episodes => '标记已看 · ${episodes(plan.uploads)}',
      CloudChange.none => null,
    };
    return AlertDialog(
      title: const Text('同步预览'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.ref.title,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (entry.ref.title != localTitle) Text('本机名称 · $localTitle'),
            Text('Bangumi #${plan.id} · @${plan.account.username}'),
            Text(
              entry.type == 0
                  ? '未查到云端收藏'
                  : '云端${entry.label} · ${entry.private ? '仅自己可见' : '公开'}',
            ),
            if (plan.canImport) ...[
              const Section('导入本机'),
              if (plan.addFavorite) const Text('加入收藏'),
              if (plan.addFollow) const Text('加入追更'),
              if (plan.downloads.isNotEmpty)
                Text('标记已看 · ${episodes(plan.downloads)}'),
            ],
            if (cloud != null) ...[const Section('写入 Bangumi'), Text(cloud)],
            if (!plan.canImport && cloud == null) const Section('暂无可同步的变更'),
            const SizedBox(height: 12),
            for (final reason in plan.skipped.entries)
              Text(
                '跳过 ${reason.value} 集 · ${reason.key}',
                style: TextStyle(color: context.muted),
              ),
            Text(
              '只匹配已加载的正片。一次确认只执行一个方向。',
              style: TextStyle(color: context.muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (plan.canImport)
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('确认导入本机'),
          ),
        if (cloud != null)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认写入 Bangumi'),
          ),
      ],
    );
  }
}

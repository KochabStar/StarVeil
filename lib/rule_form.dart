import 'package:material_ui/material_ui.dart';

import 'rule_draft.dart';
import 'theme.dart';

class RuleForm extends StatefulWidget {
  const RuleForm(this.draft, {super.key, required this.onChanged});
  final RuleDraft draft;
  final VoidCallback onChanged;

  @override
  State<RuleForm> createState() => _RuleFormState();
}

class _RuleFormState extends State<RuleForm> {
  RuleDraft get draft => widget.draft;
  String section = '基础信息';

  void change(String path, Object value) {
    draft.set(path, value);
    widget.onChanged();
  }

  Widget field(String path, String label, {String? hint, bool json = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextFormField(
          key: ValueKey(path),
          initialValue: draft.text(path),
          autocorrect: false,
          enableSuggestions: false,
          minLines: json ? 2 : 1,
          maxLines: json ? 7 : 1,
          style: json
              ? const TextStyle(fontFamily: 'monospace', fontSize: 13)
              : null,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            floatingLabelBehavior: FloatingLabelBehavior.always,
          ),
          onChanged: (text) => change(path, text),
        ),
      );

  Widget choice(String path, String label, Map<String, String> options) {
    final selected = path == '@playback'
        ? draft.playback
        : draft.value(path) ?? options.keys.first;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: context.muted)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final e in options.entries)
                ChoiceChip(
                  selected: e.key == selected,
                  label: Text(e.value),
                  onSelected: (yes) {
                    if (yes) setState(() => change(path, e.key));
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget toggle(String path, String label, {bool fallback = false}) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: (draft.value(path) ?? fallback) == true,
        onChanged: (v) => setState(() => change(path, v)),
      );

  static const modes = {'xpath': 'XPath', 'css': 'CSS', 'api': 'API'};
  String get search =>
      draft.value('searchMode') == 'api' ? 'searchApiConfig.' : '';
  bool get apiChapters => draft.value('chapterMode') == 'api';

  List<Widget> request(String config, String hint) {
    final r = '$config.request';
    final post = draft.text('$r.method').toUpperCase() == 'POST';
    return [
      choice('$r.method', '请求方式', const {'GET': 'GET', 'POST': 'POST'}),
      field('$r.url', '接口地址', hint: hint),
      field('$r.query', '查询参数 · JSON 对象', json: true),
      field('$r.headers', '请求头 · JSON 对象', json: true),
      if (post) ...[
        choice('$r.bodyType', '请求体格式', const {
          'none': '无',
          'json': 'JSON 请求体',
          'form': '表单请求体',
        }),
        if (['json', 'form'].contains(draft.value('$r.bodyType')))
          field('$r.body', '请求体 · JSON', json: true),
      ],
    ];
  }

  List<Widget> get fields => switch (section) {
    '基础信息' => [
      field('name', '来源名称', hint: draft.native ? '自定义名称' : '同名规则将作为替换预览'),
      if (draft.native) ...[
        field('id', '来源 ID', hint: '例如 home.anime'),
        field(
          'search',
          '搜索地址（可选）',
          hint: 'https://example.org/search?q={query}',
        ),
      ] else ...[
        field('baseURL', '站点地址', hint: 'https://example.org/'),
        field('version', '规则版本', hint: '1.0'),
        field('season', '季号（可选）', hint: '1'),
        field('cut', '剪辑版本（可选）', hint: '相同剪辑可自动换线'),
      ],
    ],
    '分集目录' => [field('items', '分集列表 · JSON 数组', json: true)],
    '搜索' => [
      choice('searchMode', '搜索解析方式', modes),
      if (search.isEmpty) ...[
        field('searchURL', '搜索地址', hint: '/search?q=@keyword'),
        toggle('usePost', '将查询参数作为表单提交（POST）'),
        field('searchList', '结果列表 · searchList'),
        field('searchName', '作品标题 · searchName'),
      ] else ...[
        ...request('searchApiConfig', '/api/search?q=@keyword'),
        field(
          'searchApiConfig.listPath',
          '结果列表 · listPath',
          hint: r'$.data.items[*]',
        ),
        field('searchApiConfig.namePath', '作品标题 · namePath', hint: r'$.title'),
      ],
    ],
    '详情' => [
      if (search.isEmpty)
        field('searchResult', '详情链接 · searchResult', hint: '读取匹配元素的 href')
      else
        field('searchApiConfig.sourcePath', '详情标识 · sourcePath', hint: r'$.id'),
      field('${search}sourceTemplate', '详情地址模板（可选）', hint: '/show/@source'),
      field('${search}bangumiPath', 'Bangumi ID 路径（可选）'),
    ],
    '选集' => [
      choice('chapterMode', '选集解析方式', modes),
      if (!apiChapters) ...[
        field('chapterRoads', '线路分组 · chapterRoads（可选）'),
        field('chapterResult', '分集链接 · chapterResult'),
      ] else ...[
        ...request('chapterApiConfig', '/api/shows/@source'),
        choice('chapterApiConfig.format', '分集格式', const {
          'nested': '嵌套数组',
          'delimited': '分隔字符串',
        }),
        if (draft.value('chapterApiConfig.format') == 'delimited') ...[
          field('chapterApiConfig.roadNamesPath', '线路名称 · roadNamesPath'),
          field(
            'chapterApiConfig.roadEpisodesPath',
            '分集字符串 · roadEpisodesPath',
          ),
          field('chapterApiConfig.roadSeparator', '线路分隔符', hint: r'$$$'),
          field('chapterApiConfig.episodeSeparator', '分集分隔符', hint: '#'),
          field('chapterApiConfig.fieldSeparator', '字段分隔符', hint: r'$'),
        ] else ...[
          field('chapterApiConfig.roadsPath', '线路列表 · roadsPath'),
          field('chapterApiConfig.roadNamePath', '线路名称 · roadNamePath'),
          field('chapterApiConfig.episodesPath', '分集列表 · episodesPath'),
          field('chapterApiConfig.episodeNamePath', '分集标题 · episodeNamePath'),
          field('chapterApiConfig.episodeUrlPath', '分集地址 · episodeUrlPath'),
        ],
        field('chapterApiConfig.variables', '模板变量 · JSON 对象', json: true),
        field(
          'chapterApiConfig.episodePage.url',
          '分集地址模板（可选）',
          hint: '/watch/@source/@episodeNumber',
        ),
      ],
    ],
    _ => [
      choice('@playback', '播放解析方式', const {
        'page': '静态播放页',
        'direct': '仅直链',
        'api': '固定接口',
        'pageApi': '页面提取接口',
      }),
      if (['page', 'pageApi'].contains(draft.playback)) ...[
        if (draft.playback == 'page') ...[
          toggle('preferSitePlayer', '启用动态视频解析（Windows 可临时加载站点脚本）'),
          field(
            'siteMediaOrigin',
            '动态解析允许的额外媒体来源（可选）',
            hint: '留空仅同源，或 https://cdn.example.org',
          ),
          field(
            'playFrameSelector',
            'iframe · CSS 选择器（可选）',
            hint: '#player iframe',
          ),
          field(
            'playFrameOrigin',
            'iframe 固定来源（可选）',
            hint: '留空仅同源，或 https://player.example.org',
          ),
        ],
        field(
          'playSelector',
          '播放元素 · CSS 选择器',
          hint: draft.playback == 'page'
              ? '默认匹配 video 或 source'
              : '#player[data-api]',
        ),
        field('playAttribute', '读取属性（可选）', hint: 'src、href、content 或 data-*'),
        field('playJsonPath', '内嵌 JSON 路径（可选）', hint: r'$.streams[0].src'),
        if (draft.playback == 'page')
          toggle('useWebview', '使用默认选择器时允许手动网页解析', fallback: true),
      ],
      if (draft.playback == 'api')
        ...request('playApiConfig', '/api/play?page=@episodeUrl'),
      if (draft.playback == 'api' || draft.playback == 'pageApi')
        field(
          'playApiConfig.urlPath',
          '媒体地址 · urlPath',
          hint: r'$.data.stream',
        ),
    ],
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final title
              in draft.native
                  ? const ['基础信息', '分集目录']
                  : const ['基础信息', '搜索', '详情', '选集', '播放解析'])
            ChoiceChip(
              label: Text(title),
              selected: section == title,
              showCheckmark: false,
              onSelected: (_) => setState(() => section = title),
            ),
        ],
      ),
      const SizedBox(height: 6),
      ...fields,
    ],
  );
}

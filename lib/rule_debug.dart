import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'catalog.dart';

enum RuleStep {
  search('搜索'),
  chapters('分集'),
  resolve('播放方案'),
  media('媒体响应');

  const RuleStep(this.label);
  final String label;
}

enum CheckState { passed, empty, failed, unknown }

class StepResult {
  const StepResult(this.step, this.state, this.message, this.ms, this.matches);
  final RuleStep step;
  final CheckState state;
  final String message;
  final int ms;
  final Map<String, int> matches;
}

/// 仅保留本次运行的计数和脱敏结论，媒体响应单独记录。
class SourceHealth {
  int passed = 0, failed = 0, empty = 0, elapsedMs = 0;
  DateTime? lastPassed;
  StepResult? last, media;

  void record(StepResult result, int elapsed) {
    if (result.step == RuleStep.media) {
      media = result;
      return;
    }
    last = result;
    media = null;
    elapsedMs = elapsed;
    switch (result.state) {
      case CheckState.passed:
        passed++;
        lastPassed = DateTime.now();
      case CheckState.empty:
        empty++;
      case CheckState.failed:
        failed++;
      case CheckState.unknown:
        break;
    }
  }

  String get summary {
    final result = last;
    if (result == null) return '尚未检测';
    final time = lastPassed;
    final status = switch (result.state) {
      CheckState.passed => '规则通过',
      CheckState.empty => '搜索无匹配',
      _ => '${result.step.label}失败 · ${result.message}',
    };
    return [
      status,
      '$elapsedMs ms',
      '通过 $passed / 失败 $failed / 无匹配 $empty',
      if (time != null) '上次通过 ${time.toString().substring(5, 16)}',
      if (media != null) '媒体 · ${media!.message}',
    ].join(' · ');
  }
}

typedef MediaHead = Future<int> Function(Uri uri);

Future<int> _readHead(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<int> send() async {
    final request = await client.headUrl(uri);
    request.followRedirects = false;
    return (await request.close()).statusCode;
  }

  try {
    return await send().timeout(const Duration(seconds: 12));
  } finally {
    client.close(force: true);
  }
}

String ruleFailureMessage(RuleStep step, Object error) {
  if (error is RuleAccessException) return error.message;
  if (error is TimeoutException) return '请求超时，请稍后重试';
  if (error is HandshakeException) return 'HTTPS 连接失败，请检查证书';
  if (error is HttpException) {
    final code = RegExp(r'^HTTP (\d{3})$').firstMatch(error.message)?[1];
    return code == null ? 'HTTP 请求失败' : 'HTTP $code';
  }
  if (error is IOException) return '网络连接失败，请检查网络或来源状态';
  if (error is UnresolvedVideoPage) {
    return error.needsFrame
        ? '发现内嵌播放器，请在播放器尝试「网页解析」或原站播放'
        : '页面可能需要运行脚本。调试不会运行脚本，可在播放器尝试「网页解析」';
  }
  if (error is FormatException) {
    switch (error.message) {
      case '响应超过 2 MB':
        return '响应超过 2 MB';
      case '规则未声明该页面域名':
        return '页面域名不在规则声明范围内';
      case '规则仅支持不含账号信息的 HTTPS 地址':
        return '需要不含账号信息的 HTTPS 地址';
      case '选集规则未找到有效的 HTTPS 分集':
        return '未提取到分集，请检查分组、集名和链接字段';
      case '播放页未匹配到视频或播放器配置':
        return '请检查 playSelector、播放属性或页面是否依赖脚本';
      case '播放器配置不是有效的 JSON':
      case '播放器配置未匹配到媒体地址':
      case '播放地址无效或指向原页面':
      case '播放页提供的接口必须与页面同源':
      case '内嵌播放器与允许的来源不符':
      case '未匹配内嵌播放器，请检查 playFrameSelector':
      case '内嵌播放器地址无效':
        return error.message;
      case '缺少样本':
        return '请填写本步骤的响应样本';
      case '缺少关键词':
        return '请输入检测关键词';
    }
  }
  return switch (step) {
    RuleStep.search => '请检查搜索响应格式与标题、详情字段',
    RuleStep.chapters => '请检查选集响应格式、选择器和地址模板',
    RuleStep.resolve => '请检查播放页格式和视频地址',
    RuleStep.media => '无法验证媒体响应',
  };
}

class _Cancelled implements Exception {}

/// 一次调试仅持有当前来源的一条解析路径，不进入片库搜索结果和追更逻辑。
class RuleDebugger extends ChangeNotifier {
  RuleDebugger.offline(this.source)
    : _read = null,
      _head = null,
      _allowed = null,
      _record = null;

  RuleDebugger.online(
    this.source, {
    required bool Function() this._allowed,
    required void Function(StepResult, int) this._record,
    ReadRule this._read = readRule,
    MediaHead? head,
  }) : _head = head ?? _readHead;

  final Source source;
  Source? _trial;
  Source get _active => _trial ?? source;
  Source? get trial => _trial;
  bool get modified => _trial != null;
  final ReadRule? _read;
  final MediaHead? _head;
  final bool Function()? _allowed;
  final void Function(StepResult, int)? _record;
  final results = <RuleStep, StepResult>{};
  List<Binding> _hits = [], _works = [], _lines = [];
  Uri? _media;
  int _work = 0, _line = 0, _generation = 0;
  bool _closed = false;
  RuleStep? running;

  bool get online => _read != null;
  bool get available => !_closed && (_allowed?.call() ?? true);
  int get workCount => _works.length;
  int get lineCount => _lines.length;
  int get work => _work;
  int get line => _line;
  String? get mediaHost => online ? _media?.host : null;

  bool ready(RuleStep step) =>
      available &&
      running == null &&
      switch (step) {
        RuleStep.search => true,
        RuleStep.chapters => _works.isNotEmpty,
        RuleStep.resolve => _lines.isNotEmpty,
        RuleStep.media => online && _media != null,
      };

  void _invalidate(RuleStep step) {
    results.removeWhere((s, _) => s.index >= step.index);
    if (step == RuleStep.search) {
      _hits = [];
      _works = [];
      _work = 0;
    }
    if (step.index <= RuleStep.chapters.index) {
      _lines = [];
      _line = 0;
    }
    if (step.index <= RuleStep.resolve.index) _media = null;
  }

  void reset([RuleStep step = RuleStep.search]) {
    _generation++;
    running = null;
    _invalidate(step);
    notifyListeners();
  }

  void selectWork(int index) {
    RangeError.checkValidIndex(index, _works);
    _work = index;
    reset(RuleStep.chapters);
  }

  void selectLine(int index) {
    RangeError.checkValidIndex(index, _lines);
    _line = index;
    reset(RuleStep.resolve);
  }

  Map<String, String> selectors(RuleStep step) {
    final rule = _active.rule;
    if (online || rule == null || step == RuleStep.media) return {};
    if (step == RuleStep.resolve) {
      if (rule.data['directMedia'] == true) return {};
      return {
        'playFrameSelector': ?rule.frameSelector,
        if (rule.playApi == null || rule.pageBeforeApi)
          'playSelector': rule.playSelector,
        'playJsonPath': ?rule.playJsonPath,
        if (rule.playApi case final config?) 'urlPath': config['urlPath'],
      };
    }
    final search = step == RuleStep.search;
    final config = search ? rule.searchConfig : rule.chapterConfig;
    final keys = search
        ? [...rule.searchPaths, 'bangumiPath']
        : [...rule.chapterPaths, ...rule.optionalChapterPaths];
    return {for (final key in keys) key: config[key] ?? ''};
  }

  // 仅在离线副本上试调当前阶段的选择器，不接受请求地址或其他配置变更。
  void trySelectors(RuleStep step, Map<String, String> changes) {
    final allowed = selectors(step);
    if (allowed.isEmpty || !changes.keys.every(allowed.containsKey)) {
      throw const FormatException('无法试调此字段');
    }
    final data = jsonDecode(jsonEncode(_active.data)) as Json;
    final Json config = switch (step) {
      RuleStep.search when data['searchMode'] == 'api' =>
        data['searchApiConfig'],
      RuleStep.chapters when data['chapterMode'] == 'api' =>
        data['chapterApiConfig'],
      _ => data,
    };
    for (final change in changes.entries) {
      final value = change.value.trim();
      final Json target = change.key == 'urlPath'
          ? data['playApiConfig']
          : config;
      if (value.isEmpty) {
        target.remove(change.key);
      } else {
        target[change.key] = value;
      }
    }
    _trial = Source.parse(jsonEncode(data));
    reset(step);
  }

  void restoreSelectors() {
    _trial = null;
    reset();
  }

  Future<void> run(
    RuleStep step, {
    String keyword = '',
    Map<RuleStep, String> samples = const {},
    String? playPageSample,
    bool throughResolve = false,
  }) async {
    if (!ready(step)) return;
    final ticket = ++_generation;
    void check() {
      if (ticket != _generation || !available) throw _Cancelled();
    }

    try {
      do {
        check();
        running = step;
        _invalidate(step);
        notifyListeners();
        check();
        final result = await _measure(
          step,
          keyword.trim(),
          samples[step],
          playPageSample,
          check,
        );
        check();
        results[step] = result;
        if (result.state != CheckState.passed ||
            step.index >= RuleStep.resolve.index) {
          final elapsed = results.values.fold<int>(0, (ms, r) => ms + r.ms);
          _record?.call(result, elapsed);
          break;
        }
        step = RuleStep.values[step.index + 1];
      } while (throughResolve);
    } on _Cancelled {
      // 来源或输入发生变化时丢弃迟到结果。
    } finally {
      if (!_closed && ticket == _generation) {
        running = null;
        notifyListeners();
      }
    }
  }

  Future<StepResult> _measure(
    RuleStep step,
    String keyword,
    String? sample,
    String? playPageSample,
    VoidCallback check,
  ) async {
    final time = Stopwatch()..start();
    final matches = <String, int>{};
    void trace(String key, int n) => matches[key] = (matches[key] ?? 0) + n;
    StepResult result(CheckState state, String message) => StepResult(
      step,
      state,
      message,
      time.elapsedMilliseconds,
      Map.unmodifiable(matches),
    );
    var requested = false;

    Future<String> read(RuleRequest request) async {
      check();
      final firstPage =
          step == RuleStep.resolve &&
          !requested &&
          (_active.rule?.pageBeforeApi == true ||
              _active.rule?.frameSelector != null);
      requested = true;
      if (_read == null) return _sample(firstPage ? playPageSample : sample);
      final body = await _read(request);
      check();
      return body;
    }

    try {
      switch (step) {
        case RuleStep.search:
          final fixed = source.search == null;
          if (!fixed && online && keyword.isEmpty) {
            throw const FormatException('缺少关键词');
          }
          final hits = fixed
              ? source.items
              : await _active.lookup(
                  online ? keyword : 'sample',
                  read: read,
                  trace: trace,
                );
          check();
          _hits = hits;
          _works = {for (final b in hits) b.work: b}.values.toList();
          if (hits.isNotEmpty) {
            return result(
              CheckState.passed,
              '${fixed ? '本地目录' : '匹配结果'} · $workCount 部作品',
            );
          }
          if ((matches['listPath'] ?? matches['searchList'] ?? 0) > 0) {
            return result(CheckState.failed, '找到条目但缺少标题或详情标识');
          }
          return result(CheckState.empty, '没有匹配，请更换关键词或检查列表选择器');
        case RuleStep.chapters:
          final chosen = _works[_work];
          final lines = chosen.entry
              ? await _active.expand(chosen, read: read, trace: trace)
              : _hits.where((b) => b.work == chosen.work).toList();
          check();
          _lines = lines;
          int count(String kind) => {
            for (final b in lines)
              if (b.kind == kind) b.item,
          }.length;
          return result(
            CheckState.passed,
            '正片 ${count('regular')} 集 · 特别篇 ${count('special')} 集 · 待核对 ${count('unknown')} 条 · 共 $lineCount 条资源',
          );
        case RuleStep.resolve:
          final selected = _lines[_line];
          final url = _active.rule == null
              ? selected.url
              : await _active.rule!.resolve(selected, read, trace: trace);
          check();
          _media = https(url);
          return result(
            CheckState.passed,
            !requested
                ? 'HTTPS 直链格式通过'
                : _active.rule?.frameSelector != null
                ? '内嵌播放器已解析 · HTTPS'
                : _active.rule?.pageBeforeApi == true
                ? '播放页与同源接口已解析 · HTTPS'
                : matches.containsKey('urlPath')
                ? '播放接口已解析 · HTTPS'
                : matches.containsKey('playJsonPath')
                ? '页面内嵌 JSON 已解析 · HTTPS'
                : '静态播放页已解析 · HTTPS',
          );
        case RuleStep.media:
          final status = await _head!(_media!);
          return switch (status) {
            >= 200 && < 300 => result(
              CheckState.passed,
              'HTTP $status · 媒体服务器有响应',
            ),
            405 ||
            501 => result(CheckState.unknown, 'HTTP $status · 不支持 HEAD，无法判断'),
            >= 300 && < 400 => result(
              CheckState.unknown,
              'HTTP $status · 未跟随跳转',
            ),
            _ => result(CheckState.failed, 'HTTP $status · 媒体请求失败'),
          };
      }
    } on _Cancelled {
      rethrow;
    } catch (error) {
      return result(CheckState.failed, ruleFailureMessage(step, error));
    }
  }

  String _sample(String? body) {
    if (body == null || body.trim().isEmpty) {
      throw const FormatException('缺少样本');
    }
    if (body.length > ruleResponseLimit ||
        utf8.encode(body).length > ruleResponseLimit) {
      throw const FormatException('响应超过 2 MB');
    }
    return body;
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    _invalidate(RuleStep.search);
    super.dispose();
  }
}

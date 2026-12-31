import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart'
    show NativePlayer, Player, PlayerState;
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/backup.dart';
import 'package:starveil/danmaku.dart';
import 'package:starveil/danmaku_heatmap.dart';
import 'package:starveil/danmaku_overlay.dart';
import 'package:starveil/library.dart';
import 'package:starveil/playback_options.dart';
import 'package:starveil/player_mpv.dart';
import 'package:starveil/player_sheets.dart';
import 'package:starveil/subtitle_online.dart';

class _Player extends Fake implements Player {
  _Player(this.platform);
  @override
  final NativePlayer? platform;
  @override
  PlayerState get state => const PlayerState();
}

class _Native extends Fake implements NativePlayer {
  @override
  bool disposed = false;
  final properties = <String, String>{};
  bool rejectFilter = false, failRead = false, failWrite = false;

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async {
    if (failRead) throw StateError('不可读');
    return properties[name] ?? '';
  }

  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (failWrite) throw StateError('不可写');
    if (rejectFilter && name == 'af' && value.isNotEmpty) return;
    properties[name] = value;
  }

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    if (args.first == 'sub-add') {
      properties.addAll({
        'track-list/3/type': 'sub',
        'track-list/3/id': '9',
        'sid': '9',
      });
    }
  }
}

Future<Directory> _fixture() async {
  final dir = await Directory('build').createTemp('player-enhancements-');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

List<int> _json(Object body) => utf8.encode(jsonEncode(body));

void main() {
  const groupId = '["bgm:123",1,"regular"]';
  const playbackKey = (category: 'playbackOptions', id: groupId);
  const styleKey = (category: 'danmakuStyle', id: 'default');
  const options = PlaybackOptions(
    intro: 60,
    outro: 30,
    autoplay: true,
    preload: true,
    autoSkipIntro: false,
    rate: 1.5,
    audioLang: 'jpn',
    subtitleLang: 'zh-Hans',
  );
  final style = CommentStyle(
    area: .5,
    protectSubtitle: true,
    showHeatmap: false,
  );

  test('默认值、空语言不改变旧 JSON，非默认字段独立追加并保持原顺序', () {
    const old = '{"intro":0,"outro":0,"autoplay":false,"preload":false}';
    const oldStyle =
        '{"enabled":true,"opacity":0.9,"speed":1.0,"rows":6,"blocked":"",'
        '"modes":["scroll","top","bottom"],"mergeDuplicates":false,"simplifyChinese":false}';
    expect(jsonEncode(const PlaybackOptions().data), old);
    expect(
      jsonEncode(const PlaybackOptions(audioLang: '', subtitleLang: '').data),
      old,
    );
    expect(jsonEncode(PlaybackOptions.fromJson(jsonDecode(old)).data), old);
    expect(jsonEncode(CommentStyle().data), oldStyle);
    expect(
      jsonEncode(CommentStyle.fromJson(jsonDecode(oldStyle)).data),
      oldStyle,
    );
    expect(options.data.keys.skip(4), [
      'autoSkipIntro',
      'rate',
      'audioLang',
      'subtitleLang',
    ]);
    expect(style.data.keys.skip(8), ['area', 'protectSubtitle', 'showHeatmap']);
    expect(options.withBehavior(autoSkipIntro: true, subtitleLang: '').data, {
      'intro': 60,
      'outro': 30,
      'autoplay': true,
      'preload': true,
      'rate': 1.5,
      'audioLang': 'jpn',
    });
    expect(const PlaybackOptions(rate: 1).data['rate'], 1.0);
    expect(CommentStyle(protectSubtitle: true).data.keys.skip(8), [
      'protectSubtitle',
    ]);
  });

  test('旧版与增强偏好通过 BackupSnapshot 严格往返，记录无丢失或改写', () {
    for (final pair in [
      (const PlaybackOptions(), CommentStyle()),
      (options, style),
    ]) {
      final rows = {
        playbackKey: jsonEncode(pair.$1.data),
        styleKey: jsonEncode(pair.$2.data),
      };
      final captured = BackupSnapshot.capture(rows);
      expect(captured.skipped, 0);
      expect(captured.rows, rows);
      final restored = BackupSnapshot.decode(captured.encode());
      expect(restored.rows, rows);
      expect(restored.encode(), captured.encode());
    }
  });

  test('无痕修改不会写入 SQLite，也不会污染本季、全局默认值和弹幕备份', () {
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    addTearDown(lib.dispose);
    lib.setPlaybackOptions(groupId, options);
    lib.setDefaults(options);
    lib.saveCommentStyle(style);
    lib.privacy(true);
    final writes = db.select('SELECT total_changes() AS n').single['n'];
    lib.setPlaybackOptions(groupId, const PlaybackOptions());
    lib.setDefaults(const PlaybackOptions());
    lib.saveCommentStyle(CommentStyle(blocked: '不应保存'));
    expect(db.select('SELECT total_changes() AS n').single['n'], writes);
    expect(lib.optionsFor(groupId).data, options.data);
    expect(lib.defaults.data, options.data);
    expect(lib.commentStyle.data, style.data);
    final restored = BackupSnapshot.decode(lib.backupStore.capture().encode());
    expect(restored.rows[playbackKey], jsonEncode(options.data));
    expect(restored.rows[styleKey], jsonEncode(style.data));
  });

  test('语言精确优先、常见别名回退，拒绝路径、未定义语言和无效倍速', () {
    String? pick(String? tag) =>
        preferredTrack(['zh-TW', 'ja', 'zh_CN', 'eng'], tag, (v) => v);
    expect(pick('ZH-cn'), 'zh_CN');
    expect(pick('chi'), 'zh-TW');
    expect(pick('jpn'), 'ja');
    expect(pick('en'), 'eng');
    expect(pick('fr'), isNull);
    expect(pick(null), isNull);
    final parsed = PlaybackOptions.fromJson({
      ...options.data,
      'rate': 20,
      'audioLang': 'und',
      'subtitleLang': 'C:/private/movie.srt',
    });
    expect(parsed.rate, isNull);
    expect(parsed.audioLang, isNull);
    expect(parsed.subtitleLang, isNull);
  });

  test('自动跳过仅从头开始，手动片头片尾按有效时段提供', () {
    const total = Duration(minutes: 10);
    expect(options.opening(Duration.zero, total), Duration.zero);
    expect(options.offerIntro(const Duration(seconds: 59), total), isTrue);
    expect(options.offerIntro(const Duration(seconds: 60), total), isFalse);
    expect(
      options.offerIntro(Duration.zero, const Duration(seconds: 80)),
      isFalse,
    );
    expect(options.atCredits(const Duration(seconds: 569), total), isFalse);
    expect(options.atCredits(const Duration(seconds: 570), total), isTrue);
    expect(
      options.shouldSkipCredits(const Duration(seconds: 574), total),
      isFalse,
    );
    expect(
      options.shouldSkipCredits(const Duration(seconds: 575), total),
      isTrue,
    );
    final auto = options.withBehavior(autoSkipIntro: true);
    expect(auto.opening(Duration.zero, total), const Duration(minutes: 1));
    expect(
      auto.opening(const Duration(seconds: 10), total),
      const Duration(seconds: 10),
    );
  });

  test('三点平滑按峰值归一，首尾、偏移、越界与空输入安全', () {
    const total = Duration(seconds: 6);
    final comments = [
      for (final ms in [-1, 0, 999, 3000, 6000, 6001])
        TimedComment(ms, '测试', CommentMode.scroll, 0xffffff),
    ];
    List<double> map(List<TimedComment> list, {int offset = 0}) =>
        computeDanmakuHeatmap(list, total, buckets: 6, offset: offset);
    expect(map(comments), [1, 1, .5, .5, 1, .5]);
    expect(map([comments[1]], offset: 2000), [0, 1, 1, 1, 0, 0]);
    expect(map([comments.first, comments.last]), everyElement(0));
    expect(map([]), isEmpty);
    expect(computeDanmakuHeatmap(comments, Duration.zero), isEmpty);
    expect(computeDanmakuHeatmap(comments, total, buckets: 0), isEmpty);
    expect(computeDanmakuHeatmap(comments, total, buckets: 1), [1]);
  });

  const bottom = TimedComment(0, '底部', CommentMode.bottom, 0xffffff);
  testWidgets('高能曲线和统计不拦截手势，统计刷新后随浮层销毁停止计时', (tester) async {
    final native = _Native()..properties['video-codec'] = 'HEVC';
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
              ),
              const DanmakuHeatmap(
                comments: [bottom],
                total: Duration(seconds: 10),
                color: Colors.blue,
              ),
              StatsOverlay(player: _Player(native), shader: '关闭'),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('HEVC'), findsOneWidget);
    await tester.tapAt(const Offset(24, 20));
    expect(taps, 1);
    native.properties['video-codec'] = 'AV1';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.textContaining('AV1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('单条弹幕菜单区分复制、屏蔽及取消', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    for (final action in [CommentAction.copy, CommentAction.block, null]) {
      final result = commentMenu(
        tester.element(find.byType(Scaffold)),
        bottom.text,
      );
      await tester.pumpAndSettle();
      expect(find.text(bottom.text), findsOneWidget);
      if (action == null) {
        await tester.tapAt(const Offset(1, 1));
      } else {
        await tester.tap(
          find.text(action == CommentAction.copy ? '复制文本' : '屏蔽此弹幕'),
        );
      }
      await tester.pumpAndSettle();
      expect(await result, action);
    }
  });

  test('区域限制、字幕保护和同屏上限共同约束轨道', () {
    final batch = [
      bottom,
      for (var i = 0; i < 10; i++)
        TimedComment(0, '$i', CommentMode.top, 0xffffff),
    ];
    expect(commentCapacity(312, CommentStyle()), 10);
    expect(
      CommentSchedule(batch, commentCapacity(72, style), style).entries,
      isEmpty,
    );
    final rows = commentCapacity(312, style);
    expect(rows, 8);
    expect(CommentSchedule(batch, rows, style).at(100).map((e) => e.row), [
      3,
      0,
      1,
      2,
    ]);
    expect(
      CommentSchedule(
        batch,
        10,
        CommentStyle(rows: 2, area: .75),
      ).entries.map((e) => e.row),
      [6, 0],
    );
  });

  testWidgets('实际绘制后按区域命中弹幕，调整样式、过期或移除后清除旧命中', (tester) async {
    final controller = DanmakuOverlayController();
    Future<void> draw(CommentStyle style, int ms) => tester.pumpWidget(
      Center(
        child: SizedBox(
          width: 400,
          height: 312,
          child: DanmakuOverlay(
            controller: controller,
            comments: const [bottom],
            style: style,
            time: ms,
            playing: false,
            rate: 1,
          ),
        ),
      ),
    );
    TimedComment? at(double y) => controller.hitTestComment(Offset(200, y));
    await draw(CommentStyle(), 100);
    expect(at(287), same(bottom));
    await draw(style, 100);
    expect(at(287), isNull);
    expect(at(107), same(bottom));
    expect(controller.hitTestComment(const Offset(1, 107)), isNull);
    await draw(style, 4000);
    expect(at(107), isNull);
    await draw(style, 500);
    expect(at(107), same(bottom));
    await tester.pumpWidget(const SizedBox());
    expect(at(107), isNull);
  });

  test('屏蔽合并弹幕时去掉计数，文本中的分隔符与正则符号不会扩大屏蔽范围', () {
    final filter = CommentStyle(mergeDuplicates: true);
    const one = TimedComment(0, '/a.*,b，c/', CommentMode.top, 0xffffff);
    final combined = filter.filter([one, one]).single;
    expect(combined.text, endsWith(' ×2'));
    expect(filter.block(combined), isTrue);
    expect(
      filter
          .filter([
            one,
            const TimedComment(0, 'abc', CommentMode.top, 0xffffff),
          ])
          .single
          .text,
      'abc',
    );
    filter.blocked = 'a' * 512;
    expect(filter.block(bottom), isFalse);
    expect(filter.blocked.length, 512);
  });

  test('同目录只发现同名字幕，中文优先、无语言次之，文件缺失和无效路径返回空', () async {
    final dir = await _fixture();
    String path(String name) => '${dir.path}/$name';
    for (final name in [
      '列车.01.mkv',
      '列车.01.zh-Hans.ASS',
      '列车.01.cht.ssa',
      '列车.01.srt',
      '列车.01.en.vtt',
      '列车.01.txt',
      '列车.02.zh.srt',
      '列车.010.ass',
      '列车.01.preview.srt',
    ]) {
      await File(path(name)).create();
    }
    final files = await findLocalSubtitles(path('列车.01.mkv'));
    expect(files.map((f) => File(f).uri.pathSegments.last), [
      '列车.01.cht.ssa',
      '列车.01.zh-Hans.ASS',
      '列车.01.srt',
      '列车.01.en.vtt',
    ]);
    expect(files.map(subtitleLanguage), ['cht', 'zh-Hans', null, 'en']);
    expect(await findLocalSubtitles(path('列车.02.mkv')), isEmpty);
    expect(await findLocalSubtitles('invalid\u0000path'), isEmpty);
  });

  test('OpenSubtitles 按需请求 v1，密钥只随 API 发送，下载文件名由本机生成', () async {
    final dir = await _fixture();
    final calls = <String>[];
    final client = OpenSubtitlesClient(
      ' mock-key ',
      request: (uri, headers, body) async {
        calls.add(uri.path);
        expect(uri.scheme, 'https');
        expect(uri.toString(), isNot(contains('mock-key')));
        expect(headers['User-Agent'], startsWith('StarVeil'));
        if (uri.host == 'cdn.example.org') {
          expect(headers.containsKey('Api-Key'), isFalse);
          expect(body, isNull);
          return utf8.encode('字幕内容');
        }
        expect(uri.host, 'api.opensubtitles.com');
        expect(headers['Api-Key'], 'mock-key');
        expect(headers['Accept'], 'application/json');
        if (uri.path == '/api/v1/subtitles') {
          expect(uri.queryParameters, {'query': '列车 & 夜'});
          expect(body, isNull);
          return _json({
            'data': [
              null,
              {
                'attributes': {
                  'language': 'zh',
                  'files': [
                    {'file_id': 7, 'file_name': '列车.srt'},
                    {'file_id': -3, 'file_name': '无效'},
                  ],
                },
              },
            ],
          });
        }
        expect(uri.path, '/api/v1/download');
        expect(headers['Content-Type'], 'application/json');
        expect(jsonDecode(body!), {'file_id': 7, 'sub_format': 'srt'});
        return _json({
          'link': 'https://cdn.example.org/file',
          'file_name': '远端.srt',
        });
      },
    );
    expect(await client.search('  '), isEmpty);
    expect(calls, isEmpty);
    final result = (await client.search(' 列车 & 夜 ')).single;
    expect(calls, ['/api/v1/subtitles']);
    expect((result.fileId, result.name, result.language), (7, '列车.srt', 'zh'));
    final saved = File(await client.download(result, directory: dir));
    expect(calls, ['/api/v1/subtitles', '/api/v1/download', '/file']);
    expect(saved.uri.pathSegments.last, 'subtitle.srt');
    expect(saved.parent.parent.absolute.uri, dir.absolute.uri);
    expect(await saved.readAsString(), '字幕内容');
  });

  test('拒绝空密钥、超限响应、恶意文件名和不安全链接，校验失败不落盘', () async {
    final dir = await _fixture();
    const sub = OnlineSubtitle(1, 'safe.srt', 'zh');
    var link = 'https://cdn.example.org/file', name = 'safe.srt';
    final oversized = Uint8List(OpenSubtitlesClient.maxBytes + 1);
    var calls = 0;
    Future<List<int>> request(
      Uri uri,
      Map<String, String> headers,
      String? body,
    ) async {
      calls++;
      return body == null
          ? oversized
          : _json({'link': link, 'file_name': name});
    }

    for (final key in ['', 'k\r\ninvalid']) {
      await expectLater(
        OpenSubtitlesClient(key, request: request).search('abc'),
        throwsFormatException,
      );
    }
    final client = OpenSubtitlesClient('mock', request: request);
    final invalid = [
      '../file.srt',
      r'..\file.srt',
      '/file.srt',
      'C:/file.srt',
      '%2e%2e%2Ffile.srt',
      'a\u0000.srt',
    ];
    for (final file in invalid) {
      await expectLater(
        client.download(OnlineSubtitle(1, file, 'zh'), directory: dir),
        throwsFormatException,
      );
    }
    expect(calls, 0);
    await expectLater(client.search('abc'), throwsFormatException);
    await expectLater(
      client.download(sub, directory: dir),
      throwsFormatException,
    );
    expect(calls, 3);
    for (final file in [...invalid, 'file.exe']) {
      name = file;
      await expectLater(
        client.download(sub, directory: dir),
        throwsFormatException,
      );
    }
    name = 'safe.srt';
    for (final bad in [
      'file:///tmp/abc.srt',
      'http://cdn.example.org/file',
      'https://key@cdn.example.org/file',
    ]) {
      link = bad;
      await expectLater(
        client.download(sub, directory: dir),
        throwsFormatException,
      );
    }
    expect(calls, 3 + invalid.length + 1 + 3);
    expect(await dir.list().isEmpty, isTrue);
  });

  test('字幕延迟、比例、位置、描边及颜色映射并限制范围，副字幕使用真实轨道 ID', () async {
    final native = _Native();
    final player = _Player(native);
    const subtitle = SubtitleStyle(
      delaySec: -.5,
      scale: 1.4,
      pos: 76,
      color: '#9FD5FF',
      borderSize: 2.5,
      secondarySid: '3',
    );
    expect(await applySubtitleStyle(player, subtitle), isTrue);
    expect(native.properties, {
      'sub-delay': '-0.5',
      'sub-scale': '1.4',
      'sub-pos': '76',
      'sub-color': '#9FD5FF',
      'sub-border-size': '2.5',
      'secondary-sid': '3',
    });
    expect(
      await applySubtitleStyle(
        player,
        subtitle.copyWith(
          delaySec: 44,
          scale: 0,
          pos: -1,
          color: 'invalid',
          borderSize: 10,
          secondarySid: '/path',
        ),
      ),
      isTrue,
    );
    expect(native.properties, {
      'sub-delay': '10.0',
      'sub-scale': '0.6',
      'sub-pos': '0',
      'sub-color': '#FFFFFF',
      'sub-border-size': '6.0',
      'secondary-sid': 'no',
    });
    native.properties.addAll({'track-list/count': '3', 'sid': '2'});
    expect(await addSecondarySubtitle(player, 'file:///mock.srt', 'zh'), '9');
    expect(native.properties['sid'], '2');
    expect(native.properties['secondary-sid'], '9');
    final settings = ViewingSettings()..subtitle = subtitle;
    expect(await settings.restore(player), isTrue);
    expect(native.properties['secondary-sid'], 'no');
  });

  test('音量上限 200、音频延迟及三档滤镜，静默拒绝或无法读回时撤销增强', () async {
    final native = _Native();
    final player = _Player(native);
    expect(await enableVolumeBoost(player), isTrue);
    expect(native.properties['volume-max'], '200');
    expect(await setAudioDelay(player, -.25), isTrue);
    expect(native.properties['audio-delay'], '-0.25');
    await setAudioDelay(player, 3);
    expect(native.properties['audio-delay'], '2.00');
    for (final mode in AudioEnhanceMode.values) {
      expect(await setAudioEnhance(player, mode), isTrue);
      expect(native.properties['af'], mode.filter);
    }
    native.rejectFilter = true;
    expect(await setAudioEnhance(player, AudioEnhanceMode.night), isFalse);
    expect(native.properties['af'], isEmpty);
    native.rejectFilter = false;
    native.failRead = true;
    final settings = ViewingSettings()..mode = AudioEnhanceMode.vocal;
    expect(await settings.restore(player), isFalse);
    expect(settings.mode, AudioEnhanceMode.off);
    expect(native.properties['af'], isEmpty);
    expect(await enableVolumeBoost(player), isFalse);
  });

  test('色彩预设、微调和重置独立于字幕和音频', () async {
    final native = _Native();
    final player = _Player(native);
    for (final preset in VideoColorPreset.values) {
      final color = preset.color;
      expect(await applyVideoColor(player, color), isTrue);
      expect(native.properties, {
        'brightness': '${color.brightness}',
        'contrast': '${color.contrast}',
        'saturation': '${color.saturation}',
        'gamma': '${color.gamma}',
      });
    }
    await applyVideoColor(
      player,
      const VideoColor().copyWith(
        brightness: 90,
        contrast: -80,
        saturation: 1,
        gamma: 2,
      ),
    );
    expect(native.properties, {
      'brightness': '50',
      'contrast': '-50',
      'saturation': '1',
      'gamma': '2',
    });
  });

  test('统计按字段解析，缺失、负数或非有限值不影响其他指标', () async {
    final native = _Native();
    final player = _Player(native);
    native.properties.addAll({
      'video-codec': ' HEVC ',
      'video-bitrate': '2000123',
      'estimated-vf-fps': '23.976',
      'frame-drop-count': '4',
      'hwdec-current': 'd3d11va',
      'cache-speed': '2800',
      'audio-codec-name': 'aac',
      'audio-params/channel-count': '6',
    });
    final PlayerStats stats = await readPlayerStats(player);
    expect(
      [
        stats.videoCodec,
        stats.videoBitrate,
        stats.fps,
        stats.droppedFrames,
        stats.hwdec,
        stats.cacheSpeed,
        stats.audioCodec,
        stats.channels,
      ],
      ['HEVC', 2000123, 23.976, 4, 'd3d11va', 2800, 'aac', 6],
    );
    native.properties.addAll({
      'video-codec': ' ',
      'video-bitrate': 'NaN',
      'estimated-vf-fps': 'Infinity',
      'cache-speed': '-1',
    });
    final missing = await readPlayerStats(player);
    expect([
      missing.videoCodec,
      missing.videoBitrate,
      missing.fps,
      missing.cacheSpeed,
    ], everyElement(isNull));
    expect(missing.channels, 6);
  });

  test('无原生后端、已释放、属性异常时各功能安全降级', () async {
    for (final p in [
      _Player(null),
      _Player(_Native()..disposed = true),
      _Player(
        _Native()
          ..failRead = true
          ..failWrite = true,
      ),
    ]) {
      expect(await applySubtitleStyle(p, const SubtitleStyle()), isFalse);
      expect(await addSecondarySubtitle(p, 'file:///mock.srt', 'ja'), isNull);
      expect(await enableVolumeBoost(p), isFalse);
      expect(await setAudioDelay(p, 1), isFalse);
      expect(await setAudioEnhance(p, AudioEnhanceMode.vocal), isFalse);
      expect(await applyVideoColor(p, const VideoColor()), isFalse);
      expect((await readPlayerStats(p)).videoCodec, isNull);
    }
  });

  testWidgets('手动打卡使用当前位置和剩余时长，保留原有轨道与倍速', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = editPlayback(
      tester.element(find.byType(Scaffold)),
      options,
      currentPosition: const Duration(seconds: 45),
      totalDuration: const Duration(seconds: 150),
    );
    await tester.pumpAndSettle();
    for (final label in ['设为片头结束', '自动跳过片头', '设为片尾开始', '应用']) {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(
      (await result)?.data,
      options.withBehavior(intro: 45, outro: 105, autoSkipIntro: true).data,
    );
  });

  testWidgets('视听增强可切换三个选项卡，打开搜索框不会自动查询或保存密钥', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = ViewingSettings();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViewingPanel(
            player: _Player(_Native()),
            settings: settings,
            volume: 100,
            volumeMax: 200,
            onVolume: (_) {},
            onSubtitle: (_) async => true,
            query: '测试作品',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('音频');
    await tap('夜间均衡');
    expect(settings.mode, AudioEnhanceMode.night);
    await tap('色彩');
    await tap('暗部提亮');
    expect(settings.color, VideoColorPreset.brightShadow.color);
    await tap('字幕');
    await tap('在线字幕 · OpenSubtitles');
    expect(find.text('测试作品'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'test-only');
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    expect(settings.apiKey, isEmpty);
  });

  testWidgets('睡眠弹窗列出五档，校验自定义范围，支持本集结束和关闭', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    final result = chooseSleepTimer(context, const SleepTimer.off());
    await tester.pumpAndSettle();
    for (final value in [15, 30, 45, 60, 90]) {
      expect(find.text('$value 分钟'), findsOneWidget);
    }
    for (final invalid in ['0', '1441']) {
      await tester.enterText(find.byType(TextField), invalid);
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    }
    await tester.enterText(find.byType(TextField), '7');
    await tester.pumpAndSettle();
    final earliest = DateTime.now().add(const Duration(minutes: 7));
    await tester.tap(find.text('开始定时'));
    await tester.pumpAndSettle();
    final custom = (await result)!;
    expect(custom.mode, SleepTimerMode.minutes);
    expect(custom.deadline!.isBefore(earliest), isFalse);
    expect(
      custom.deadline!.isAfter(DateTime.now().add(const Duration(minutes: 7))),
      isFalse,
    );
    for (final entry in {
      '播完本集停止': SleepTimerMode.afterEpisode,
      '关闭定时': SleepTimerMode.off,
    }.entries) {
      final selected = chooseSleepTimer(
        tester.element(find.byType(Scaffold)),
        custom,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect((await selected)?.mode, entry.value);
    }
  });

  test('睡眠定时关闭、本集结束和倒计时互斥，到点或恢复后过期均停止', () {
    final start = DateTime.utc(2026, 1, 1);
    const off = SleepTimer.off(), episode = SleepTimer.afterEpisode();
    expect(off.mode, SleepTimerMode.off);
    expect(off.shouldStop(start, finished: true), isFalse);
    expect(episode.mode, SleepTimerMode.afterEpisode);
    expect(episode.shouldStop(start), isFalse);
    expect(episode.shouldStop(start, finished: true), isTrue);
    for (final minutes in [15, 30, 45, 60, 90, 7]) {
      final timer = SleepTimer.minutes(minutes, now: start);
      final deadline = start.add(Duration(minutes: minutes));
      expect(timer.mode, SleepTimerMode.minutes);
      expect(timer.remaining(start), Duration(minutes: minutes));
      expect(
        timer.shouldStop(
          deadline.subtract(const Duration(milliseconds: 1)),
          finished: true,
        ),
        isFalse,
      );
      expect(timer.shouldStop(deadline), isTrue);
      expect(
        timer.shouldStop(deadline.add(const Duration(minutes: 1))),
        isTrue,
      );
      expect(
        timer.remaining(deadline.add(const Duration(days: 1))),
        Duration.zero,
      );
    }
  });
}

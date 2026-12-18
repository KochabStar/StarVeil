import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/site_browser.dart';
import 'package:starveil/site_player.dart';
import 'package:starveil/theme.dart';

const _channel = MethodChannel('app.starveil/site_player');
const _folder = String.fromEnvironment('SITE_RULES');
const _sample = String.fromEnvironment('SITE_SAMPLE');

// 临时浏览器只记录播放器阶段和画面状态，不保存账号、网址、脚本或视频帧。
const _status = r'''(() => {
  if (document.readyState === 'loading') return 'loading';
  if (/^(登录|登入|请先登录|安全验证|人机验证|Just a moment|Sign in|Login)/i.test(document.title))
    return 'interactive';
  const pages=[document];
  let external=false;
  for(const frame of document.querySelectorAll('iframe')){
    if(frame.contentDocument)pages.push(frame.contentDocument);
    else external=true;
  }
  const videos=pages.flatMap(d=>[...d.querySelectorAll('video')]).filter(
    v=>v.getBoundingClientRect().width>=240 && v.getBoundingClientRect().height>=120);
  for(const v of videos) {
    if(v.paused && (v.currentSrc||v.src||v.querySelector('source')) && !v.ended && !v._svTried) {
      v._svTried=true; v.muted=true; v.play().catch(()=>{});
    }
    if (v.videoWidth && v.currentTime > 0 && !v.paused && v.readyState >= 2) {
      const q=v.getVideoPlaybackQuality();
      const n=q.totalVideoFrames-q.droppedVideoFrames;
      if(n<=1) continue;
      if(!v._svFirst) v._svFirst=[performance.now(),v.currentTime,n];
      const [start,time,frames]=v._svFirst;
      if(Number.isFinite(v.duration) && v.duration>=600 &&
         performance.now()-start>=5000 && v.currentTime-time>=5 && n-frames>=50) return 'sustained';
      return 'frames';
    }
  }
  if(videos.some(v=>v.error))return 'media-error';
  if(videos.some(v=>v.readyState>=2 && v.videoWidth))return 'ready';
  return videos.length?'video':external?'frame':'page';
})()''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    '显式指定外部规则目录和样本时才联网验证站内播放器',
    (tester) async {
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      final names = const String.fromEnvironment('SITE_NAMES').split(',');
      final files =
          Directory(_folder)
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      var checked = 0;
      int sustained = 0;
      for (final file in files) {
        final s = Source.parse(file.readAsStringSync());
        if (!names.contains(s.name)) continue;
        checked++;
        lib.install(s);
        var stage = 'search';
        try {
          final hits = await s.lookup(_sample);
          final matched = hits.where((e) => e.title.contains(_sample));
          final work =
              matched.where((e) => e.title == _sample).firstOrNull ??
              matched.first;
          stage = 'episodes';
          final lines = await s.expand(work);
          final first = lines.where(
            (e) => e.kind == 'regular' && e.number == 1,
          );
          final lineNumber = const int.fromEnvironment(
            'SITE_LINE',
            defaultValue: 1,
          );
          if (lineNumber < 1 || first.length < lineNumber) {
            debugPrint('site: ${s.name} missing-line');
            continue;
          }
          final line = first.elementAt(lineNumber - 1);
          final page = siteDestination(s, line: line);
          if (page == null) throw const FormatException();
          stage = 'open';
          int? opened;
          await tester.pumpWidget(
            MaterialApp(
              theme: appTheme(),
              debugShowCheckedModeBanner: false,
              home: SitePlayer(
                lib,
                s,
                page,
                playback: true,
                onTestReady: (n) => opened = n,
              ),
            ),
          );
          for (var i = 0; i < 100 && opened == null; i++) {
            await tester.pump(const Duration(milliseconds: 200));
            if (find.text('重新打开').evaluate().isNotEmpty) break;
          }
          final request = opened;
          if (request == null) throw StateError('未能打开网页环境');
          stage = 'reading';
          var result = 'navigated';
          bool started = false;
          for (
            var attempt = 0;
            attempt < const int.fromEnvironment('SITE_WAIT', defaultValue: 12);
            attempt++
          ) {
            await tester.pump(const Duration(seconds: 1));
            final raw = await _channel
                .invokeMethod<String>('video', {
                  'id': request,
                  'script': _status,
                })
                .timeout(const Duration(seconds: 4));
            final status = raw == null ? null : jsonDecode(raw);
            if (const {
              'interactive',
              'sustained',
              'frames',
              'media-error',
              'ready',
              'video',
              'frame',
              'page',
              'loading',
            }.contains(status)) {
              result = status as String;
            }
            if (result == 'frames') started = true;
            if (result == 'sustained' || result == 'interactive') break;
            if (raw != null) {
              final frame = await _channel.invokeMethod<int>('frameStatus', {
                'id': request,
              });
              if (frame == 4) {
                result = 'frame-sustained';
                break;
              }
              if (frame == 3) started = true;
              if (frame == 2) result = 'frame-ready';
              if (frame == 1 && result != 'ready') result = 'frame-video';
            }
          }
          if (result.endsWith('sustained')) {
            sustained++;
            try {
              final candidate = await currentSiteMedia(request, page);
              result += candidate == null ? ' web-only' : ' native-candidate';
            } on Exception {
              result += ' native-unknown';
            }
          } else if (started && result != 'interactive') {
            result = 'started-only';
          }
          debugPrint('site: ${s.name} $result');
        } on RuleAccessException {
          debugPrint('site: ${s.name} $stage restricted');
        } catch (e) {
          debugPrint('site: ${s.name} $stage ${e.runtimeType}');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 350));
        }
      }
      expect(checked, names.toSet().length);
      debugPrint('site: sustained $sustained / $checked');
      expect(
        sustained,
        greaterThanOrEqualTo(const int.fromEnvironment('SITE_MIN_PLAYING')),
      );
    },
    skip:
        !Platform.isWindows ||
        !kDebugMode ||
        _folder.isEmpty ||
        _sample.isEmpty,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}

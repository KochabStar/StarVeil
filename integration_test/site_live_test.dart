import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/site_browser.dart';
import 'package:starveil/site_player.dart';
import 'package:starveil/theme.dart';

import 'site_native.dart';

const _channel = MethodChannel('app.starveil/site_player');
const _folder = String.fromEnvironment('SITE_RULES');
const _sample = String.fromEnvironment('SITE_SAMPLE');
const _minPlaying = int.fromEnvironment('SITE_MIN_PLAYING');
const _minNative = int.fromEnvironment('SITE_MIN_NATIVE');
const _mode = String.fromEnvironment('SITE_MODE');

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
      final names = const String.fromEnvironment('SITE_NAMES')
          .split(',')
          .map((s) => s.trim())
          .toSet();
      expect(names, isNot(contains('')));
      expect(
        _minPlaying,
        inInclusiveRange(1, names.length),
        reason: '联网前需显式指定 SITE_MIN_PLAYING，至少为 1',
      );
      expect(_minNative, inInclusiveRange(0, names.length));
      if (_minNative > 0) MediaKit.ensureInitialized();
      final files =
          Directory(_folder)
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      var checked = 0;
      int sustained = 0, native = 0;
      for (final file in files) {
        final s = Source.parse(file.readAsStringSync());
        if (!names.contains(s.name)) continue;
        checked++;
        final lib = Library(sqlite3.openInMemory())..install(s);
        var stage = 'search';
        try {
          final hits = await s.lookup(_sample);
          final matched = hits.where((e) => e.title.contains(_sample));
          if (matched.isEmpty) {
            debugPrint('site: ${s.name} search no-match');
            continue;
          }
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
            debugPrint(
              'site: ${s.name} episodes missing-line count=${first.length}',
            );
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
          final stages = <String>{'search', 'episodes', 'open'};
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
            stages.add(result);
            if (result == 'sustained' || result == 'interactive') break;
            if (raw != null) {
              final frame = await _channel
                  .invokeMethod<int>('frameStatus', {'id': request})
                  .timeout(const Duration(seconds: 4));
              if (frame == 3) stages.add('frame-started');
              if (frame == 4) {
                result = 'frame-sustained';
                break;
              }
              if (frame == 3) started = true;
              if (frame == 2) result = 'frame-ready';
              if (frame == 1 && result != 'ready') result = 'frame-video';
              stages.add(result);
            }
          }
          if (result.endsWith('sustained')) {
            sustained++;
            try {
              final candidate = await currentSiteMedia(
                request,
                page,
                mediaOrigin: s.rule?.siteMediaOrigin,
              );
              if (candidate == null) {
                result += ' web-only';
              } else if (_minNative == 0) {
                result += ' native-candidate';
              } else {
                stage = 'native';
                final status = await checkNativePlayback(
                  tester,
                  lib,
                  line,
                  candidate,
                );
                if (status == 'native-sustained') native++;
                result += ' $status';
              }
            } on Exception {
              result += ' native-unknown';
            }
          } else if (started && result != 'interactive') {
            result = 'started-only';
          }
          debugPrint(
            'site: ${s.name} line=$lineNumber ${stages.join(" > ")} | $result',
          );
        } on RuleAccessException catch (e) {
          debugPrint('site: ${s.name} $stage ${e.message}');
        } on HttpException catch (e) {
          final status = RegExp(r'^HTTP \d{3}$').hasMatch(e.message)
              ? e.message
              : 'http-error';
          debugPrint('site: ${s.name} $stage $status');
        } catch (e) {
          debugPrint('site: ${s.name} $stage ${e.runtimeType}');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 350));
          lib.dispose();
        }
      }
      expect(checked, names.length);
      debugPrint('site: sustained $sustained / $checked, native $native');
      expect(sustained, greaterThanOrEqualTo(_minPlaying));
      expect(native, greaterThanOrEqualTo(_minNative));
    },
    skip:
        !Platform.isWindows ||
        !kDebugMode ||
        _folder.isEmpty ||
        _sample.isEmpty ||
        _mode == 'native',
    timeout: const Timeout(Duration(minutes: 12)),
  );

  testWidgets(
    '显式指定 SITE_MODE=native 时联网验证默认内置播放解析与解码',
    (tester) async {
      final names = const String.fromEnvironment('SITE_NAMES')
          .split(',')
          .map((s) => s.trim())
          .toSet();
      expect(names, isNot(contains('')));
      expect(_minNative, inInclusiveRange(0, names.length));
      MediaKit.ensureInitialized();
      final files =
          Directory(_folder)
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      var checked = 0;
      var native = 0;
      for (final file in files) {
        final raw = Source.parse(file.readAsStringSync());
        if (!names.contains(raw.name)) continue;
        checked++;
        final s = raw.rule?.dynamicMedia == true
            ? raw
            : Source.parse(jsonEncode({...raw.data, 'preferSitePlayer': true}));
        final lib = Library(sqlite3.openInMemory())..install(s);
        var stage = 'search';
        try {
          final hits = await s.lookup(_sample);
          final matched = hits.where((e) => e.title.contains(_sample));
          if (matched.isEmpty) {
            debugPrint('native-check: ${s.name} search no-match');
            continue;
          }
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
            debugPrint(
              'native-check: ${s.name} episodes missing-line count=${first.length}',
            );
            continue;
          }
          final line = first.elementAt(lineNumber - 1);
          ResolvedMedia? media;
          var via = 'none';
          stage = 'static';
          try {
            media = ResolvedMedia(
              Uri.parse(await s.rule!.resolve(line, readRule)),
            );
            via = 'static';
          } on RuleAccessException {
            rethrow;
          } on FormatException {
            stage = 'dynamic';
            final page = siteDestination(s, line: line);
            if (page != null) {
              final resolver = NativeMediaResolver();
              final resolved = await resolver.resolve(s, page);
              if (resolved != null) {
                media = resolved;
                via =
                    'dynamic(${resolved.format}, origin=${resolved.uri.origin}, query=${resolved.uri.hasQuery}, ref=${resolved.headers.containsKey('Referer')})';
              }
            }
          }
          var result = via;
          if (media != null) {
            stage = 'native';
            final status = await checkNativePlayback(
              tester,
              lib,
              line,
              media.uri,
              resolved: media,
            );
            if (status == 'native-sustained') native++;
            result = '$via -> $status';
          }
          debugPrint('native-check: ${s.name} line=$lineNumber $result');
        } on RuleAccessException catch (e) {
          debugPrint('native-check: ${s.name} $stage ${e.message}');
        } on HttpException catch (e) {
          final status = RegExp(r'^HTTP \d{3}$').hasMatch(e.message)
              ? e.message
              : 'http-error';
          debugPrint('native-check: ${s.name} $stage $status');
        } catch (e) {
          debugPrint('native-check: ${s.name} $stage ${e.runtimeType}');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 350));
          lib.dispose();
        }
      }
      expect(checked, names.length);
      debugPrint('native-check: native $native / $checked');
      expect(native, greaterThanOrEqualTo(_minNative));
    },
    skip:
        !Platform.isWindows ||
        !kDebugMode ||
        _folder.isEmpty ||
        _sample.isEmpty ||
        _mode != 'native',
    timeout: const Timeout(Duration(minutes: 12)),
  );
}

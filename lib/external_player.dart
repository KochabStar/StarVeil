import 'dart:io';

import 'package:flutter/services.dart';

const _systemChannel = MethodChannel('app.starveil/system');

bool isSafeExternalTarget(String target) {
  final trimmed = target.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.contains('\r') || trimmed.contains('\n')) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    return uri.host.isNotEmpty && uri.userInfo.isEmpty;
  }
  if (uri != null && uri.scheme == 'file') {
    return File.fromUri(uri).existsSync();
  }
  return File(trimmed).existsSync();
}

Future<bool> openInExternalPlayer(
  String mediaTarget, {
  String customExe = '',
  Map<String, String> headers = const {},
}) async {
  final target = mediaTarget.trim();
  if (!isSafeExternalTarget(target)) return false;
  final uri = Uri.tryParse(target);
  final localPath = uri != null && uri.scheme == 'file'
      ? File.fromUri(uri).path
      : target;
  final isHttp = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');

  if (Platform.isAndroid) {
    try {
      final ok = await _systemChannel.invokeMethod<bool>('openExternalPlayer', {
        'url': isHttp ? target : localPath,
        'referer': ?headers['Referer'],
        'userAgent': ?headers['User-Agent'],
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  if (Platform.isWindows) {
    final exe = customExe.trim();
    if (exe.isNotEmpty && File(exe).existsSync()) {
      final lower = exe.toLowerCase();
      final args = <String>[];
      if (lower.endsWith('mpv.exe') || lower.endsWith('mpvnet.exe')) {
        if (headers['Referer'] case final r? when r.isNotEmpty) {
          args.add('--referrer=$r');
        }
        if (headers['User-Agent'] case final ua? when ua.isNotEmpty) {
          args.add('--user-agent=$ua');
        }
      }
      args.add(isHttp ? target : localPath);
      try {
        await Process.start(exe, args, mode: ProcessStartMode.detached);
        return true;
      } catch (_) {
        return false;
      }
    }
    final launchTarget = isHttp ? target : localPath;
    if (RegExp(r'["&|^<>%]').hasMatch(launchTarget)) return false;
    try {
      await Process.start(
        'cmd',
        ['/c', 'start', '', launchTarget],
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  return false;
}

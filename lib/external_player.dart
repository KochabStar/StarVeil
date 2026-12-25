import 'dart:io';

import 'package:flutter/services.dart';

const _systemChannel = MethodChannel('app.starveil/system');
const _windowChannel = MethodChannel('app.starveil/window');

const _blockedLocalExtensions = <String>{
  '.exe',
  '.bat',
  '.cmd',
  '.com',
  '.ps1',
  '.vbs',
  '.js',
  '.jse',
  '.msi',
  '.scr',
  '.lnk',
  '.pif',
  '.hta',
};

String _sanitizeHeaderValue(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  return raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
}

bool _isBlockedLocalFile(String path) {
  final lower = path.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot < 0) return false;
  return _blockedLocalExtensions.contains(lower.substring(dot));
}

bool isSafeExternalTarget(String target) {
  final trimmed = target.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.contains('\r') || trimmed.contains('\n') || trimmed.contains('\x00')) {
    return false;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    return uri.host.isNotEmpty && uri.userInfo.isEmpty;
  }
  if (uri != null && uri.scheme == 'file') {
    final path = File.fromUri(uri).path;
    return !_isBlockedLocalFile(path) && File(path).existsSync();
  }
  return !_isBlockedLocalFile(trimmed) && File(trimmed).existsSync();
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
  final referer = _sanitizeHeaderValue(headers['Referer']);
  final userAgent = _sanitizeHeaderValue(headers['User-Agent']);

  if (Platform.isAndroid) {
    try {
      final ok = await _systemChannel.invokeMethod<bool>('openExternalPlayer', {
        'url': isHttp ? target : localPath,
        if (referer.isNotEmpty) 'referer': referer,
        if (userAgent.isNotEmpty) 'userAgent': userAgent,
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
        if (referer.isNotEmpty) args.add('--referrer=$referer');
        if (userAgent.isNotEmpty) args.add('--user-agent=$userAgent');
        args.add('--');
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
    try {
      final ok = await _windowChannel.invokeMethod<bool>(
        'openExternalTarget',
        launchTarget,
      );
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  return false;
}

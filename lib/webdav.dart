import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'backup.dart';

/// 用户指定已有目录。仅向确认过的文件地址发送凭据和快照。
class WebDavFile {
  WebDavFile(
    String directory, {
    String username = '',
    String password = '',
    bool allowLoopback = false,
  }) : uri = _file(directory, allowLoopback) {
    if (username.contains(':') || (username.isEmpty && password.isNotEmpty)) {
      throw const FormatException('请检查 WebDAV 用户名');
    }
    if (username.isNotEmpty) {
      _authorization =
          'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    }
  }

  static Uri _file(String directory, bool allowLoopback) {
    final uri = Uri.tryParse(directory.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' &&
            !(allowLoopback &&
                uri.scheme == 'http' &&
                uri.host == '127.0.0.1'))) {
      throw const FormatException('请输入已有的 HTTPS 目录地址，不含账号、查询参数或片段');
    }
    return uri.replace(
      pathSegments: [
        ...uri.pathSegments.where((part) => part.isNotEmpty),
        'starveil-v1.json',
      ],
    );
  }

  final Uri uri;
  String? _authorization;

  Future<void> upload(BackupSnapshot snapshot) async {
    if (snapshot.rows.isEmpty) throw const FormatException('没有可备份的记录');
    await _transfer(snapshot.encode());
  }

  Future<BackupSnapshot> download() async =>
      BackupSnapshot.decode(await _transfer(null));

  Future<List<int>> _transfer(List<int>? body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Future<List<int>> send() async {
      final request = await client.openUrl(body == null ? 'GET' : 'PUT', uri);
      request.followRedirects = false;
      if (_authorization case final header?) {
        request.headers.set(HttpHeaders.authorizationHeader, header);
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      final status = response.statusCode;
      if (body != null && const [200, 201, 204].contains(status)) return [];
      if (status != 200) {
        throw FormatException(switch (status) {
          401 || 403 => '认证失败或没有访问权限',
          404 when body == null => '找不到备份，请检查目录或先上传备份',
          404 || 409 => '请检查 WebDAV 目录是否已创建',
          >= 300 && < 400 => '服务器要求跳转，请直接填写最终目录地址',
          507 => 'WebDAV 存储空间不足',
          _ => 'WebDAV 请求失败（HTTP $status）',
        });
      }
      final bytes = BytesBuilder(copy: false);
      if (response.contentLength > backupLimit) {
        throw const FormatException('备份超过 8 MB');
      }
      await for (final block in response) {
        if (bytes.length + block.length > backupLimit) {
          throw const FormatException('备份超过 8 MB');
        }
        bytes.add(block);
      }
      return bytes.takeBytes();
    }

    try {
      return await send().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const FormatException('WebDAV 请求超时，请检查网络后重试');
    } on IOException {
      throw const FormatException('无法连接 WebDAV，请检查网络、目录和证书');
    } finally {
      client.close(force: true);
    }
  }
}

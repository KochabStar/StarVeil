import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

typedef SyncMember = ({bool? ready, String? file, Duration? duration});
typedef SyncChat = ({String username, String message});
typedef SyncState = ({Duration position, bool paused});
typedef SyncCommand = ({Duration? seekTo, bool paused, String? setBy});
typedef _Json = Map<String, dynamic>;

Duration? _seconds(dynamic value) =>
    value is num && value.isFinite && value >= 0 && value <= 1e9
    ? Duration(milliseconds: (value * 1000).round())
    : null;

/// 连接与房间数据仅在播放页内存中保留，不自动重连。
class SyncPlayClient {
  SyncPlayClient({
    this.readLocal,
    this.onRemote,
    this.onChat,
    this.onError,
    this.socketFactory,
  });

  static const defaultServer = 'syncplay.pl:8999';
  final SyncState Function()? readLocal;
  final FutureOr<void> Function(SyncCommand)? onRemote;
  final void Function(SyncChat)? onChat;
  final void Function(String)? onError;
  final Future<Socket> Function(String, int)? socketFactory;
  ConnectionTask<Socket>? _pending;
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  final members = <String, SyncMember>{};
  final messages = <SyncChat>[];
  bool showChat = true;
  String server = defaultServer, room = '', username = '';
  String? error;
  bool connected = false, connecting = false;
  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  Timer? _deadline;
  int _generation = 0;
  double _rtt = 0;
  int _sequence = 0;
  static const _tolerance = Duration(milliseconds: 1500);
  _Json _file = {};
  SyncState _local = (position: Duration.zero, paused: true);
  Future<void> _applying = Future.value();
  final _remoteKey = Object();

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _watchdog() {
    _deadline?.cancel();
    _deadline = Timer(
      Duration(seconds: connected ? 25 : 10),
      () => _fail(connected ? '服务器心跳超时' : 'SyncPlay 握手超时'),
    );
  }

  Future<void> connect({
    String server = defaultServer,
    required String room,
    required String username,
    String password = '',
  }) async {
    if (connected || connecting || _changes.isClosed) return;
    final endpoint = Uri.tryParse('tcp://${server.trim()}');
    if (endpoint == null ||
        endpoint.host.isEmpty ||
        endpoint.host.contains('%') ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.path.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        server.trim().endsWith(':') ||
        endpoint.hasPort && (endpoint.port < 1 || endpoint.port > 65535) ||
        room.trim().isEmpty ||
        username.trim().isEmpty) {
      error = '请填写有效的服务器地址、房间名和昵称';
      _notify();
      return;
    }
    this.server = server.trim();
    this.room = room.trim();
    this.username = username.trim();
    error = null;
    connecting = true;
    final generation = ++_generation;
    _notify();
    _watchdog();
    try {
      final port = endpoint.hasPort ? endpoint.port : 8999;
      final Socket socket;
      if (socketFactory case final factory?) {
        socket = await factory(endpoint.host, port);
      } else {
        final task = await Socket.startConnect(endpoint.host, port);
        if (generation == _generation) {
          _pending = task;
        } else {
          task.cancel();
        }
        socket = await task.socket;
      }
      if (generation != _generation) {
        socket.destroy();
        return;
      }
      _pending = null;
      _socket = socket;
      void lost([Object? _]) {
        if (generation == _generation) _fail('与 SyncPlay 服务器的连接已断开');
      }

      unawaited(socket.done.then<void>((_) => lost(), onError: lost));
      final buffer = BytesBuilder(copy: false);
      _subscription = socket.listen(
        (bytes) {
          if (generation != _generation) return;
          try {
            var start = 0;
            for (var i = 0; i < bytes.length; i++) {
              if (bytes[i] != 10) continue;
              buffer.add(Uint8List.sublistView(bytes, start, i));
              if (buffer.length > 1024 * 1024) throw const FormatException();
              final line = utf8.decode(buffer.takeBytes()).trim();
              if (line.isNotEmpty) _receive(jsonDecode(line) as _Json);
              if (generation != _generation) return;
              start = i + 1;
            }
            buffer.add(Uint8List.sublistView(bytes, start));
            if (buffer.length > 1024 * 1024) throw const FormatException();
          } catch (_) {
            _fail('SyncPlay 服务器消息格式无效');
          }
        },
        onDone: lost,
        onError: lost,
        cancelOnError: true,
      );
      _send({
        'Hello': {
          'username': this.username,
          if (password.isNotEmpty)
            'password': md5.convert(utf8.encode(password)).toString(),
          'room': {'name': this.room},
          'version': '1.2.255',
          'realversion': '1.7.4',
          'features': {
            'readiness': true,
            'chat': true,
            'sharedPlaylists': false,
            'uiMode': 'GUI',
          },
        },
      });
    } catch (_) {
      if (generation == _generation) _fail('无法连接 SyncPlay，请检查服务器地址和端口');
    }
  }

  void _send(_Json message) {
    try {
      _socket?.add(utf8.encode('${jsonEncode(message)}\r\n'));
    } catch (_) {
      _fail('SyncPlay 发送失败，连接已断开');
    }
  }

  void _receive(_Json frame) {
    if (frame['Error'] case final _Json failure) {
      _fail('SyncPlay · ${failure['message'] ?? '服务器拒绝请求'}');
      return;
    }
    if (!connected) {
      // 官方服务端可能先下发准备状态和播放列表，握手完成后再请求完整成员列表。
      if (!frame.containsKey('Hello') &&
          (frame.containsKey('Set') || frame.containsKey('List'))) {
        return;
      }
      final hello = frame['Hello'] as _Json;
      username = hello['username'] as String;
      room = hello['room']['name'] as String;
      if (username.isEmpty || room.isEmpty) throw const FormatException();
      connecting = false;
      connected = true;
      _send({
        'Set': {
          'ready': {'isReady': true, 'manuallyInitiated': false},
          'file': _file,
        },
      });
      _send({'List': null});
      _notify();
    }
    if (!connected) return;
    _watchdog();
    if (frame['List'] case final _Json rooms) {
      members.clear();
      if (rooms[room] case final _Json users) _users(users);
      _notify();
    }
    if (frame['Set'] case final _Json settings) {
      if (settings['room'] case {'name': final String name} when room != name) {
        room = name;
        members.clear();
        messages.clear();
        _send({'List': null});
      }
      if (settings['user'] case final _Json users) _users(users);
      if (settings['ready'] case {
        'username': final String name,
        'isReady': final bool ready,
      }) {
        final member = members[name];
        if (member != null || name == username) {
          members[name] = (
            ready: ready,
            file: member?.file,
            duration: member?.duration,
          );
        }
      }
      _notify();
    }
    if (frame['Chat'] case {
      'username': final String user,
      'message': final String message,
    }) {
      final chat = (username: user, message: message);
      if (messages.length == 100) messages.removeAt(0);
      messages.add(chat);
      _notify();
      onChat?.call(chat);
    }
    if (frame['State'] case final _Json state) _state(state);
  }

  void _users(_Json users) {
    users.forEach((name, data) {
      if (data is! _Json || name.trim().isEmpty) return;
      final group = data['room']?['name'];
      if (group != null && group != room || data['event']?['left'] != null) {
        members.remove(name);
        return;
      }
      final previous = members[name];
      final file = data['file'];
      members[name] = (
        ready: data['isReady'] as bool? ?? previous?.ready,
        file: file == null ? previous?.file : file['name'] as String?,
        duration: file == null
            ? previous?.duration
            : _seconds(file['duration']),
      );
    });
  }

  double get _now => DateTime.now().microsecondsSinceEpoch / 1e6;
  _Json _ping([num? timestamp]) => {
    'latencyCalculation': ?timestamp,
    'clientLatencyCalculation': _now,
    'clientRtt': _rtt,
  };

  void _state(_Json state) {
    final ping = state['ping'] as _Json?;
    final ack = state['ignoringOnTheFly']?['server'];
    final play = state['playstate'] as _Json?;
    final target = _seconds(play?['position']);
    final paused = play?['paused'] as bool?;
    final doSeek = play?['doSeek'] == true;
    final setBy = play?['setBy'] as String?;
    if (ping != null || ack != null) {
      if (ping?['clientLatencyCalculation'] case final num stamp) {
        _rtt = (_now - stamp).clamp(0, 60).toDouble();
      }
      // 服务端按成员最近的进度推进房间时钟。仅在双方正常播放且进度一致时，
      // 随轮询报告当前时间，不回送暂停、跳转或强制同步命令。
      final snapshot = readLocal?.call();
      final ticking =
          ack == null &&
          !doSeek &&
          paused == false &&
          target != null &&
          snapshot != null &&
          !snapshot.paused &&
          (snapshot.position - target).abs() <= _tolerance;
      _send({
        'State': {
          'ping': _ping(ping?['latencyCalculation'] as num?),
          if (ticking)
            'playstate': {'position': snapshot.position.inMilliseconds / 1000},
          if (ack != null) 'ignoringOnTheFly': {'server': ack},
        },
      });
    }
    if (play == null) return;
    // 服务端对本机操作的确认可能在下一次手动操作之后到达。
    if (setBy == username && state['ignoringOnTheFly']?['client'] != null) {
      return;
    }
    final generation = _generation;
    final sequence = _sequence;
    // 顺序应用异步 seek 和播放操作，忽略断线前排队的旧命令。
    _applying = _applying
        .then((_) async {
          if (generation != _generation ||
              sequence != _sequence ||
              !connected) {
            return;
          }
          final local = readLocal?.call() ?? _local;
          final seekTo =
              target != null && (target - local.position).abs() > _tolerance
              ? target
              : null;
          final pause = paused ?? local.paused;
          if (seekTo == null && pause == local.paused) return;
          _local = (position: seekTo ?? local.position, paused: pause);
          // 仅抑制这次远端回调及其异步延续，紧随其后的用户操作仍可发送。
          await runZoned(() async {
            await onRemote?.call((seekTo: seekTo, paused: pause, setBy: setBy));
          }, zoneValues: {_remoteKey: true});
        })
        .catchError((Object _) {
          if (generation == _generation) _fail('无法应用一起看的播放状态');
        });
  }

  void updateLocalState({
    required Duration position,
    required bool paused,
    bool doSeek = false,
  }) {
    if (Zone.current[_remoteKey] == true) return;
    _local = (position: position, paused: paused);
    if (!connected) return;
    _send({
      'State': {
        'playstate': {
          'position': position.inMilliseconds / 1000,
          'paused': paused,
          'doSeek': doSeek,
        },
        'ping': _ping(),
        'ignoringOnTheFly': {'client': ++_sequence},
      },
    });
  }

  void updateFile({required String name, required Duration duration}) {
    // 绝不发送文件路径、查询参数或请求头。
    final safeName = name
        .split(RegExp(r'[?#]'))
        .first
        .split(RegExp(r'[/\\]'))
        .last;
    _file = {
      'name': safeName,
      'duration': duration.inMilliseconds / 1000,
      'size': 0,
    };
    if (connected) {
      _send({
        'Set': {'file': _file},
      });
      _send({'List': null});
    }
  }

  void sendChat(String text) {
    if (connected && text.trim().isNotEmpty) _send({'Chat': text.trim()});
  }

  void _fail(String reason) {
    if (!connecting && !connected) return;
    error = reason;
    unawaited(disconnect());
    onError?.call(reason);
  }

  Future<void> disconnect() async {
    _generation++;
    _deadline?.cancel();
    _pending?.cancel();
    _pending = null;
    _sequence = 0;
    _rtt = 0;
    _applying = Future.value();
    connecting = connected = false;
    members.clear();
    messages.clear();
    final subscription = _subscription;
    _subscription = null;
    _socket?.destroy();
    _socket = null;
    _notify();
    await subscription?.cancel();
  }

  void dispose() {
    unawaited(disconnect());
    unawaited(_changes.close());
  }
}

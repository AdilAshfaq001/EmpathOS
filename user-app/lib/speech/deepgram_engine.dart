import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/io.dart';

import 'speech_engine.dart';
import 'transcript.dart';

/// Live speech to text with Deepgram (Nova-3, English), through the EmpathOS
/// backend.
///
/// - The microphone's audio (16 kHz mono 16-bit PCM) is streamed while the user
///   speaks to the backend's `/journals/listen` WebSocket, which relays it to
///   Deepgram. The Deepgram key stays on the backend; the app only sends its
///   Firebase ID token.
/// - Words come back as they are heard: a "partial" stretch that may still
///   change, then each finished stretch, punctuated and capitalised.
/// - The microphone starts at once; audio heard while the connection opens is
///   held in memory and sent as soon as it's open, so the first words count.
/// - The audio is never written to a file, and the backend keeps none of it.
class DeepgramSpeechEngine implements SpeechEngine {
  DeepgramSpeechEngine({
    required this.url,
    required this.token,
    this.audioInput,
    VoiceConnector? connect,
    this.connectTimeout = const Duration(seconds: 8),
    this.finishTimeout = const Duration(seconds: 8),
  }) : _connect = connect ?? WebSocketVoiceLink.connect;

  /// The backend's voice socket (`wss://…/journals/listen`).
  final Uri url;

  /// The signed-in user's Firebase ID token.
  final Future<String?> Function() token;

  /// Where the audio comes from: 16 kHz mono 16-bit PCM. The microphone when
  /// null; the device test plays a recording through the same path.
  final Future<Stream<Uint8List>> Function()? audioInput;

  final Duration connectTimeout;

  /// How long [stop] waits for the last words.
  final Duration finishTimeout;

  final VoiceConnector _connect;

  /// Frames sent to the backend stay well under its limit.
  static const maxFrameBytes = 32 * 1024;

  /// The socket URL for an API base URL (`https://x` → `wss://x/journals/listen`).
  static Uri socketUrl(String apiBase) {
    final base = Uri.parse(apiBase);
    final path = base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path;
    return base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '$path/journals/listen');
  }

  final _out = StreamController<Transcript>.broadcast();
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _mic;
  VoiceLink? _link;
  StreamSubscription<Object?>? _incoming;
  Future<void>? _connecting;
  Completer<void>? _done;
  Transcript _heard = Transcript.empty;
  bool _listening = false;
  bool _paused = false;

  /// Audio heard before the connection opened, in order.
  final _pending = <Uint8List>[];

  /// Each listening session gets a number, so a late answer from an earlier
  /// session can't change this one.
  int _session = 0;

  @override
  bool get isPrepared => _link != null;

  @override
  Stream<Transcript> get transcripts => _out.stream;

  /// Waits for this recording's connection to open. Throws [SpeechUnavailable]
  /// if it can't (offline, signed out, or voice is off on the backend).
  @override
  Future<void> prepare() => _connecting ?? Future.value();

  Future<void> _open(int session) async {
    final String? tok;
    try {
      tok = await token();
    } on Object catch (e) {
      throw SpeechUnavailable('no sign-in token: $e');
    }
    if (tok == null) throw const SpeechUnavailable('not signed in');
    final VoiceLink link;
    try {
      link = await _connect(url, {
        'Authorization': 'Bearer $tok',
        'ngrok-skip-browser-warning': '1',
      }).timeout(connectTimeout);
    } on Object catch (e) {
      throw SpeechUnavailable('voice service unreachable: $e');
    }
    if (session != _session) {
      // Cancelled (or a new recording began) while it connected.
      unawaited(link.close());
      return;
    }
    _link = link;
    _incoming = link.messages.listen(
      (m) => _onMessage(session, m),
      onDone: () => _onClosed(session),
      onError: (Object _) => _onClosed(session),
    );
    for (final chunk in _pending) {
      link.send(chunk);
    }
    _pending.clear();
  }

  void _onMessage(int session, Object? raw) {
    if (session != _session || raw is! String) return;
    final Object? m;
    try {
      m = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (m is! Map) return;
    if (m['done'] == true) {
      if (_done != null && !_done!.isCompleted) _done!.complete();
      return;
    }
    final partial = m['partial'];
    final finished = m['final'];
    if (finished is String) {
      _heard = _heard.withSentence(finished);
    } else if (partial is String) {
      _heard = _heard.withPartial(partial);
    } else {
      return;
    }
    if (!_out.isClosed) _out.add(_heard);
  }

  void _onClosed(int session) {
    if (session != _session) return;
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }

  void _send(Uint8List bytes) {
    if (!_listening || _paused || bytes.isEmpty) return;
    for (var i = 0; i < bytes.length; i += maxFrameBytes) {
      final chunk = Uint8List.sublistView(bytes, i, i + maxFrameBytes < bytes.length ? i + maxFrameBytes : bytes.length);
      final link = _link;
      if (link != null) {
        link.send(chunk);
      } else {
        _pending.add(Uint8List.fromList(chunk));
      }
    }
  }

  @override
  Future<void> start() async {
    await _close();
    final session = ++_session;
    _heard = Transcript.empty;
    _listening = true;
    _paused = false;
    _connecting = _open(session);
    unawaited(_connecting!.catchError((Object _) {}));
    final input = audioInput;
    final audio = input != null
        ? await input()
        : await (_recorder ??= AudioRecorder()).startStream(
            const RecordConfig(
              encoder: AudioEncoder.pcm16bits,
              sampleRate: 16000,
              numChannels: 1,
              androidConfig: AndroidRecordConfig(audioSource: AndroidAudioSource.voiceRecognition),
            ),
          );
    _mic = audio.listen(_send);
    _out.add(_heard);
  }

  @override
  Future<void> pause() async {
    _paused = true;
    if (audioInput == null) {
      await _recorder?.pause();
    } else {
      _mic?.pause();
    }
  }

  @override
  Future<void> resume() async {
    _paused = false;
    if (audioInput == null) {
      await _recorder?.resume();
    } else {
      _mic?.resume();
    }
  }

  @override
  Future<Transcript> stop() async {
    final wasListening = _listening;
    await _stopMic();
    _listening = false;
    if (!wasListening) return _heard;
    try {
      await prepare(); // what was said while it connected still counts
    } on SpeechUnavailable {
      await _close();
      return _heard;
    }
    final link = _link;
    if (link != null) {
      final done = _done = Completer<void>();
      link.send(jsonEncode({'type': 'Finalize'}));
      link.send(jsonEncode({'type': 'CloseStream'}));
      await done.future.timeout(finishTimeout, onTimeout: () {});
    }
    // Words still being spoken when it stopped are kept.
    if (_heard.partial.trim().isNotEmpty) _heard = _heard.withSentence(_heard.partial);
    await _close();
    return _heard;
  }

  @override
  Future<void> cancel() async {
    await _stopMic();
    _listening = false;
    _heard = Transcript.empty;
    await _close();
  }

  Future<void> _stopMic() async {
    _paused = false;
    if (audioInput == null) await _recorder?.stop();
    await _mic?.cancel();
    _mic = null;
  }

  /// Ends this session's connection; later answers from it are ignored.
  Future<void> _close() async {
    _session++;
    _pending.clear();
    _connecting = null;
    _done = null;
    final link = _link;
    _link = null;
    await _incoming?.cancel();
    _incoming = null;
    if (link != null) await link.close();
  }

  @override
  Future<void> dispose() async {
    _listening = false;
    await _mic?.cancel();
    _mic = null;
    await _recorder?.dispose();
    _recorder = null;
    await _close();
    await _out.close();
  }
}

/// Opens the backend's voice socket with these handshake headers.
typedef VoiceConnector = Future<VoiceLink> Function(Uri url, Map<String, String> headers);

/// One open voice connection: audio and control messages out, JSON text in.
abstract class VoiceLink {
  Stream<Object?> get messages;

  /// Bytes (audio) or a string (a JSON control message).
  void send(Object data);

  Future<void> close();
}

class WebSocketVoiceLink implements VoiceLink {
  WebSocketVoiceLink._(this._channel);

  final IOWebSocketChannel _channel;

  static Future<VoiceLink> connect(Uri url, Map<String, String> headers) async {
    final channel = IOWebSocketChannel.connect(url, headers: headers, pingInterval: const Duration(seconds: 10));
    try {
      await channel.ready;
    } on Object {
      unawaited(channel.sink.close().catchError((Object _) {}));
      rethrow;
    }
    return WebSocketVoiceLink._(channel);
  }

  @override
  Stream<Object?> get messages => _channel.stream;

  @override
  void send(Object data) {
    try {
      _channel.sink.add(data);
    } on StateError catch (e) {
      debugPrint('voice: $e');
    }
  }

  @override
  Future<void> close() => _channel.sink.close(WebSocketStatus.normalClosure).catchError((Object _) {});
}

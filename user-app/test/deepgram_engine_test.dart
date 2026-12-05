import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:empathos_app/speech/deepgram_engine.dart';
import 'package:empathos_app/speech/speech_engine.dart';
import 'package:empathos_app/speech/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

/// The backend's voice socket, scripted.
class FakeLink implements VoiceLink {
  final incoming = StreamController<Object?>();
  final sent = <Object>[];
  bool closed = false;

  /// Answers CloseStream with "done" (as the backend does) unless turned off.
  bool answersDone = true;

  /// Sent once Finalize arrives.
  String? onFinalize;

  void reply(Map<String, Object?> m) => incoming.add(jsonEncode(m));

  @override
  Stream<Object?> get messages => incoming.stream;

  @override
  void send(Object data) {
    sent.add(data);
    if (data is String) {
      final kind = (jsonDecode(data) as Map)['type'];
      if (kind == 'Finalize' && onFinalize != null) reply({'final': onFinalize});
      if (kind == 'CloseStream' && answersDone) reply({'done': true});
    }
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  List<Uint8List> get audio => sent.whereType<Uint8List>().toList();
  List<String> get control => sent.whereType<String>().map((s) => (jsonDecode(s) as Map)['type'] as String).toList();
}

Uint8List pcm(int value, [int bytes = 3200]) => Uint8List(bytes)..fillRange(0, bytes, value);

void main() {
  late StreamController<Uint8List> mic;
  late FakeLink link;
  late Completer<VoiceLink> opening;
  late List<(Uri, Map<String, String>)> connects;
  String? token;

  DeepgramSpeechEngine engine({Future<VoiceLink> Function()? connect}) => DeepgramSpeechEngine(
    url: Uri.parse('wss://api.example.com/journals/listen'),
    token: () async => token,
    audioInput: () async => mic.stream,
    finishTimeout: const Duration(milliseconds: 300),
    connect: (url, headers) {
      connects.add((url, headers));
      return connect != null ? connect() : opening.future;
    },
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    mic = StreamController<Uint8List>();
    link = FakeLink();
    opening = Completer<VoiceLink>();
    connects = [];
    token = 'id-token';
  });

  test('socket URL comes from the API URL', () {
    expect(DeepgramSpeechEngine.socketUrl('https://x.ngrok-free.dev').toString(), 'wss://x.ngrok-free.dev/journals/listen');
    expect(DeepgramSpeechEngine.socketUrl('http://localhost:8000/').toString(), 'ws://localhost:8000/journals/listen');
  });

  test('audio heard while connecting is sent once connected, then streamed; only the ID token is sent', () async {
    final e = engine();
    await e.start();
    expect(e.isPrepared, isFalse);
    mic.add(pcm(1));
    mic.add(pcm(2));
    await settle();
    opening.complete(link);
    await e.prepare();
    expect(e.isPrepared, isTrue);
    mic.add(pcm(3));
    await settle();
    expect(link.audio.map((a) => a.first), [1, 2, 3]);
    expect(connects.single.$2['Authorization'], 'Bearer id-token');
    expect(connects.single.$1.toString(), 'wss://api.example.com/journals/listen');
  });

  test('large chunks are split for the backend', () async {
    final e = engine(connect: () async => link);
    await e.start();
    await e.prepare();
    mic.add(pcm(7, DeepgramSpeechEngine.maxFrameBytes * 2 + 10));
    await settle();
    expect(link.audio.map((a) => a.length), [DeepgramSpeechEngine.maxFrameBytes, DeepgramSpeechEngine.maxFrameBytes, 10]);
  });

  test('partial and final words update what was heard', () async {
    final e = engine(connect: () async => link);
    final seen = <Transcript>[];
    e.transcripts.listen(seen.add);
    await e.start();
    await e.prepare();
    link.reply({'partial': 'I thought'});
    await settle();
    expect(seen.last.partial, 'I thought');
    link.reply({'final': 'I thought it went okay.'});
    link.reply({'partial': 'Then'});
    await settle();
    expect(seen.last.sentences, ['I thought it went okay.']);
    expect(seen.last.partial, 'Then');
  });

  test('paused, no audio is sent', () async {
    final e = engine(connect: () async => link);
    await e.start();
    await e.prepare();
    await e.pause();
    mic.add(pcm(1));
    await settle();
    expect(link.audio, isEmpty);
    await e.resume();
    mic.add(pcm(2));
    await settle();
    expect(link.audio.last.first, 2);
  });

  test('stop finishes the last words, waits for done, and closes', () async {
    link.onFinalize = 'Then I slept.';
    final e = engine(connect: () async => link);
    await e.start();
    await e.prepare();
    link.reply({'final': 'I thought it went okay.'});
    await settle();
    final heard = await e.stop();
    expect(link.control, ['Finalize', 'CloseStream']);
    expect(heard.text, 'I thought it went okay. Then I slept.');
    expect(link.closed, isTrue);
    expect(e.isPrepared, isFalse);
  });

  test('stop keeps words still being spoken, even if done never comes', () async {
    link.answersDone = false;
    final e = engine(connect: () async => link);
    await e.start();
    await e.prepare();
    link.reply({'partial': 'Then Ammi called'});
    await settle();
    final heard = await e.stop();
    expect(heard.text, 'Then Ammi called');
    expect(link.closed, isTrue);
  });

  test('stop while still connecting sends what was heard, then finishes', () async {
    link.onFinalize = 'Hello.';
    final e = engine();
    await e.start();
    mic.add(pcm(5));
    await settle();
    final stopping = e.stop();
    opening.complete(link);
    final heard = await stopping;
    expect(link.audio.single.first, 5);
    expect(heard.text, 'Hello.');
  });

  test("a connection that can't open means voice is unavailable", () async {
    final e = engine(connect: () async => throw Exception('offline'));
    await e.start();
    await expectLater(e.prepare(), throwsA(isA<SpeechUnavailable>()));
    expect((await e.stop()).isEmpty, isTrue);
  });

  test('signed out means voice is unavailable, without connecting', () async {
    token = null;
    final e = engine(connect: () async => link);
    await e.start();
    await expectLater(e.prepare(), throwsA(isA<SpeechUnavailable>()));
    expect(connects, isEmpty);
  });

  test('cancel drops everything; a late answer is ignored', () async {
    final e = engine(connect: () async => link);
    final seen = <Transcript>[];
    e.transcripts.listen(seen.add);
    await e.start();
    await e.prepare();
    await e.cancel();
    expect(link.closed, isTrue);
    final count = seen.length;
    link.reply({'final': 'Too late.'});
    await settle();
    expect(seen.length, count);
  });

  test('a new recording starts from nothing on a new connection', () async {
    final links = [FakeLink(), FakeLink()];
    var n = 0;
    final e = engine(connect: () async => links[n++]);
    await e.start();
    await e.prepare();
    links[0].reply({'final': 'First.'});
    await settle();
    await e.stop();
    mic = StreamController<Uint8List>();
    await e.start();
    await e.prepare();
    links[1].reply({'final': 'Second.'});
    await settle();
    expect((await e.stop()).text, 'Second.');
  });
}

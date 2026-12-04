import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'speech_engine.dart';
import 'transcript.dart';

/// On-device speech to text with sherpa-onnx (Apache-2.0).
///
/// - Streaming zipformer transducer, English (icefall LibriSpeech 2023-06-26,
///   int8, about 70 MB): text appears while the user speaks; a pause of about a
///   second ends a stretch of speech (an "endpoint"). Chosen over the smaller
///   20M model, which often lost the first words of a recording.
/// - Each finished stretch gets punctuation and capitals from a small English
///   punctuation model (Edge-Punct-Casing, int8).
/// - The recognizer runs in its own isolate, so the screen stays smooth on a
///   slow phone. Loading it takes a while on a slow phone (about 20 s on the
///   test tablet), so it is loaded once and kept, can be warmed up early, and
///   the microphone starts at once: audio heard before it is ready is held in
///   memory and decoded as soon as it is (decoding runs at about half real time).
/// - Audio goes from the microphone to the recognizer in memory and is dropped
///   once decoded: it is never written to a file or uploaded.
class SherpaSpeechEngine implements SpeechEngine {
  SherpaSpeechEngine({this.threads = 2, this.audioInput});

  /// CPU threads for the recognizer.
  final int threads;

  /// Where the audio comes from: 16 kHz mono 16-bit PCM. The microphone when
  /// null; the device test plays a recording through the same path.
  final Future<Stream<Uint8List>> Function()? audioInput;

  /// Bump when the bundled models change, so they are unpacked again.
  static const modelVersion = 'zipformer-en-2023-06-26+punct-en-2024-08-06';

  static const _assets = {
    'encoder': 'assets/speech/asr/encoder.int8.onnx',
    'decoder': 'assets/speech/asr/decoder.int8.onnx',
    'joiner': 'assets/speech/asr/joiner.int8.onnx',
    'tokens': 'assets/speech/asr/tokens.txt',
    'punct': 'assets/speech/punct/model.int8.onnx',
    'vocab': 'assets/speech/punct/bpe.vocab',
  };

  final _out = StreamController<Transcript>.broadcast();
  final _pcm = Pcm16Decoder();
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _mic;
  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  Completer<String>? _finishing;
  Future<void>? _preparing;
  Transcript _heard = Transcript.empty;
  bool _ready = false;
  bool _listening = false;

  /// Audio heard before the recognizer was ready, in order.
  final _pending = <Float32List>[];

  /// Whether this recording's audio goes straight to the recognizer.
  bool _streamOpen = false;

  @override
  bool get isPrepared => _ready;

  @override
  Stream<Transcript> get transcripts => _out.stream;

  @override
  Future<void> prepare() => _preparing ??= _prepare().catchError((Object e) {
        _preparing = null;
        throw e is SpeechUnavailable ? e : SpeechUnavailable('$e');
      });

  Future<void> _prepare() async {
    final sw = Stopwatch()..start();
    final paths = await _unpack();
    final fromWorker = ReceivePort();
    final errors = ReceivePort();
    final started = Completer<SendPort>();
    errors.listen((e) {
      if (!started.isCompleted) started.completeError(SpeechUnavailable('$e'));
    });
    fromWorker.listen((m) {
      if (m is SendPort) {
        started.complete(m);
      } else if (m is List && m.isNotEmpty) {
        _onWorker(m);
      }
    });
    _fromWorker = fromWorker;
    _isolate = await Isolate.spawn(
      _workerMain,
      _WorkerInit(fromWorker.sendPort, paths, threads),
      onError: errors.sendPort,
      debugName: 'speech',
    );
    _toWorker = await started.future.timeout(const Duration(minutes: 2));
    _ready = true;
    debugPrint('speech: ready in ${sw.elapsedMilliseconds} ms');
  }

  /// Copies the bundled models to the app's private folder once (the native
  /// library reads files, not Flutter assets).
  Future<Map<String, String>> _unpack() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/speech/$modelVersion');
    final done = File('${dir.path}/.unpacked');
    final paths = {for (final MapEntry(:key, :value) in _assets.entries) key: '${dir.path}/${value.split('/').last}'};
    if (done.existsSync()) return paths;
    if (dir.existsSync()) dir.deleteSync(recursive: true); // an earlier copy was cut short
    dir.createSync(recursive: true);
    for (final MapEntry(:key, :value) in _assets.entries) {
      final data = await rootBundle.load(value);
      await File(paths[key]!).writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    done.writeAsStringSync(modelVersion);
    // Older model versions are no longer needed.
    for (final old in Directory('${base.path}/speech').listSync().whereType<Directory>()) {
      if (old.path != dir.path) old.deleteSync(recursive: true);
    }
    return paths;
  }

  void _onWorker(List<dynamic> m) {
    switch (m[0]) {
      case 'partial':
        _heard = _heard.withPartial(m[1] as String);
      case 'sentence':
        _heard = _heard.withSentence(m[1] as String);
      case 'final':
        _heard = _heard.withSentence(m[1] as String);
        _finishing?.complete(m[1] as String);
        _finishing = null;
      default:
        return;
    }
    if (!_out.isClosed) _out.add(_heard);
  }

  /// A fresh recognizer stream, then the audio held so far; later audio goes
  /// straight to it.
  void _openStream() {
    _toWorker!.send('reset');
    for (final chunk in _pending) {
      _toWorker!.send(TransferableTypedData.fromList([chunk]));
    }
    _pending.clear();
    _streamOpen = true;
  }

  void _feed(Float32List samples) {
    if (samples.isEmpty) return;
    if (_streamOpen) {
      _toWorker!.send(TransferableTypedData.fromList([samples]));
    } else {
      _pending.add(samples);
    }
  }

  @override
  Future<void> start() async {
    _heard = Transcript.empty;
    _pcm.reset();
    _pending.clear();
    _streamOpen = false;
    _listening = true;
    if (_ready) {
      _openStream();
    } else {
      unawaited(prepare().then((_) {
        if (_listening && !_streamOpen) _openStream();
      }, onError: (Object _) {}));
    }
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
    _mic = audio.listen((bytes) => _feed(_pcm.convert(bytes)));
    _out.add(_heard);
  }

  @override
  Future<void> pause() async => audioInput == null ? _recorder?.pause() : _mic?.pause();

  @override
  Future<void> resume() async => audioInput == null ? _recorder?.resume() : _mic?.resume();

  @override
  Future<Transcript> stop() async {
    final wasListening = _listening;
    _listening = false;
    await _recorder?.stop();
    await _mic?.cancel();
    _mic = null;
    if (!wasListening) return _heard;
    await prepare(); // what was said while it loaded still gets decoded
    if (!_streamOpen) _openStream();
    _streamOpen = false;
    final finishing = _finishing = Completer<String>();
    _toWorker!.send('finish');
    await finishing.future.timeout(const Duration(seconds: 30), onTimeout: () => '');
    return _heard;
  }

  @override
  Future<void> cancel() async {
    _listening = false;
    await _recorder?.stop();
    await _mic?.cancel();
    _mic = null;
    _pending.clear();
    _streamOpen = false;
    _heard = Transcript.empty;
    if (_ready) _toWorker!.send('reset');
  }

  @override
  Future<void> dispose() async {
    _listening = false;
    await _mic?.cancel();
    await _recorder?.dispose();
    _recorder = null;
    _toWorker?.send('close');
    _fromWorker?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _toWorker = null;
    _ready = false;
    _preparing = null;
    await _out.close();
  }
}

class _WorkerInit {
  const _WorkerInit(this.reply, this.paths, this.threads);

  final SendPort reply;
  final Map<String, String> paths;
  final int threads;
}

/// The speech isolate: owns the recognizer and the punctuation model.
void _workerMain(_WorkerInit init) {
  so.initBindings();
  final p = init.paths;
  final recognizer = so.OnlineRecognizer(
    so.OnlineRecognizerConfig(
      model: so.OnlineModelConfig(
        transducer: so.OnlineTransducerModelConfig(encoder: p['encoder']!, decoder: p['decoder']!, joiner: p['joiner']!),
        tokens: p['tokens']!,
        numThreads: init.threads,
        debug: false,
      ),
      // A pause of about a second ends a stretch of speech (it gets its punctuation then).
      rule2MinTrailingSilence: 1.0,
    ),
  );
  final punct = so.OnlinePunctuation(
    config: so.OnlinePunctuationConfig(
      model: so.OnlinePunctuationModelConfig(cnnBiLstm: p['punct']!, bpeVocab: p['vocab']!, debug: false),
    ),
  );
  var stream = recognizer.createStream();
  var lastPartial = '';
  String finished(String raw) => tidySentence(raw, punctuate: punct.addPunct);

  void decode() {
    while (recognizer.isReady(stream)) {
      recognizer.decode(stream);
    }
  }

  final inbox = ReceivePort();
  init.reply.send(inbox.sendPort);
  inbox.listen((m) {
    if (m is TransferableTypedData) {
      stream.acceptWaveform(samples: m.materialize().asFloat32List(), sampleRate: 16000);
      decode();
      final text = recognizer.getResult(stream).text;
      if (recognizer.isEndpoint(stream)) {
        recognizer.reset(stream);
        lastPartial = '';
        init.reply.send(['sentence', finished(text)]);
      } else {
        final partial = plainWords(text);
        if (partial != lastPartial) {
          lastPartial = partial;
          init.reply.send(['partial', partial]);
        }
      }
    } else if (m == 'finish') {
      // A little silence lets the model finish the last words.
      stream.acceptWaveform(samples: Float32List(8000), sampleRate: 16000);
      stream.inputFinished();
      decode();
      final text = recognizer.getResult(stream).text;
      stream.free();
      stream = recognizer.createStream();
      lastPartial = '';
      init.reply.send(['final', finished(text)]);
    } else if (m == 'reset') {
      stream.free();
      stream = recognizer.createStream();
      lastPartial = '';
    } else if (m == 'close') {
      stream.free();
      recognizer.free();
      punct.free();
      inbox.close();
    }
  });
}

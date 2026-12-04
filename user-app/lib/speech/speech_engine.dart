import 'dart:typed_data';

import 'transcript.dart';

/// Speech to text for spoken journal entries (section 3.9, FR7.2–7.4).
///
/// The real engine ([SherpaSpeechEngine]) runs entirely on the phone: the
/// audio is turned into text as it's spoken, never saved and never uploaded.
/// Tests use a scripted fake.
abstract class SpeechEngine {
  /// Loads the speech models (once; later calls return the same load). It
  /// can take a while on a slow phone, so it can be started early to warm up.
  /// Throws [SpeechUnavailable] if this device can't run them.
  Future<void> prepare();

  /// Whether the models are loaded, so words appear as soon as they're spoken.
  bool get isPrepared;

  /// What has been heard, updated while the user speaks.
  Stream<Transcript> get transcripts;

  /// Starts listening to the microphone at once (permission must already be
  /// granted). If the models are still loading, the audio is held in memory
  /// and its words appear once they're ready.
  Future<void> start();
  Future<void> pause();
  Future<void> resume();

  /// Stops listening and returns everything heard, the last stretch finished
  /// (waiting for the models first if they're still loading).
  Future<Transcript> stop();

  /// Stops listening and drops what was heard (leaving without saving).
  Future<void> cancel();

  Future<void> dispose();
}

class SpeechUnavailable implements Exception {
  const SpeechUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'SpeechUnavailable: $reason';
}

/// Converts 16-bit little-endian PCM to samples in [-1, 1]. A chunk can end in
/// the middle of a sample; that byte is kept in [carry] for the next chunk.
class Pcm16Decoder {
  int? _carry;

  Float32List convert(Uint8List bytes) {
    final all = _carry == null ? bytes : (Uint8List(bytes.length + 1)..[0] = _carry!..setRange(1, bytes.length + 1, bytes));
    final n = all.length ~/ 2;
    _carry = all.length.isOdd ? all.last : null;
    final data = ByteData.sublistView(all);
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  void reset() => _carry = null;
}

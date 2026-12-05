import 'transcript.dart';

/// Speech to text for spoken journal entries (section 3.9, FR7.2–7.4).
///
/// The real engine (DeepgramSpeechEngine) streams the audio while it's spoken
/// to the EmpathOS backend, which relays it to Deepgram and sends the words
/// back. The audio is never saved. Tests use a scripted fake.
abstract class SpeechEngine {
  /// Waits until words can come back (the current recording's connection is
  /// open). Throws [SpeechUnavailable] if they can't (offline, for example).
  Future<void> prepare();

  /// Whether words appear as soon as they're spoken.
  bool get isPrepared;

  /// What has been heard, updated while the user speaks.
  Stream<Transcript> get transcripts;

  /// Starts listening to the microphone at once (permission must already be
  /// granted). Audio heard while the connection opens is held in memory and
  /// its words appear once it's open.
  Future<void> start();
  Future<void> pause();
  Future<void> resume();

  /// Stops listening and returns everything heard, the last stretch finished.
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

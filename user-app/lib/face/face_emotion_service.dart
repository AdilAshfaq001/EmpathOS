import 'dart:async';

import 'package:flutter/services.dart';

/// The 7 emotions of the face check, in the order the app shows them.
enum Emotion {
  neutral('Neutral'),
  happiness('Happy'),
  sadness('Sad'),
  anger('Angry'),
  fear('Afraid'),
  disgust('Disgusted'),
  surprise('Surprised');

  const Emotion(this.label);

  /// How the app names it.
  final String label;

  /// The model's output order (ml/face labels.json; android FaceEmotionEngine).
  static const modelOrder = [anger, disgust, fear, happiness, neutral, sadness, surprise];
}

/// What one camera frame showed.
enum FaceStatus {
  /// A face was read.
  ok,
  noFace,
  tooFar,
  turned,
  dark,
  bright,
  blurry;

  static FaceStatus parse(Object? s) =>
      FaceStatus.values.firstWhere((v) => v.name == s, orElse: () => FaceStatus.noFace);

  /// What to tell the person when no emotion can be read.
  String get advice => switch (this) {
    ok => '',
    noFace => 'No face found. Hold the phone in front of you.',
    tooFar => 'Move a little closer.',
    turned => 'Face the camera.',
    dark => 'It’s too dark. Find more light.',
    bright => 'Too much light behind or on your face.',
    blurry => 'Hold still for a moment.',
  };
}

/// One frame's result. [probs] only when [status] is ok.
class FaceReading {
  const FaceReading({required this.status, this.probs, this.at, this.ms});

  final FaceStatus status;

  /// The calibrated probabilities, one per emotion.
  final Map<Emotion, double>? probs;
  final DateTime? at;

  /// How long the phone took for this frame.
  final int? ms;

  factory FaceReading.fromMap(Map<Object?, Object?> m, {DateTime? at}) {
    final raw = m['probs'];
    Map<Emotion, double>? probs;
    if (raw is List && raw.length == Emotion.modelOrder.length) {
      probs = {for (final (i, e) in Emotion.modelOrder.indexed) e: (raw[i] as num).toDouble()};
    }
    return FaceReading(
      status: FaceStatus.parse(m['status']),
      probs: probs,
      at: at ?? DateTime.now(),
      ms: (m['ms'] as num?)?.toInt(),
    );
  }
}

/// Live readings from the front camera. Everything runs on the phone (Android:
/// FaceEmotionEngine); frames are never stored or sent.
abstract class FaceEmotionService {
  Stream<FaceReading> get readings;
  Future<void> start();
  Future<void> stop();
}

class PlatformFaceEmotionService implements FaceEmotionService {
  static const _methods = MethodChannel('empathos/face');
  static const _events = EventChannel('empathos/face/readings');

  Stream<FaceReading>? _readings;

  @override
  Stream<FaceReading> get readings => _readings ??= _events
      .receiveBroadcastStream()
      .map((e) => FaceReading.fromMap(e as Map<Object?, Object?>))
      .asBroadcastStream();

  @override
  Future<void> start() => _methods.invokeMethod<void>('start');

  @override
  Future<void> stop() => _methods.invokeMethod<void>('stop');

  /// The on-phone check of the model against the laptop's answers (integration_test).
  static Future<Map<Object?, Object?>?> parityCheck() =>
      _methods.invokeMethod<Map<Object?, Object?>>('parityCheck', {'file': 'face_parity.bin'});
}

import 'dart:math' as math;

import 'face_emotion_service.dart';

/// What the screen shows: a steady main emotion (or "not sure"), the
/// breakdown, or advice when the face can't be read.
class FaceView {
  const FaceView({required this.status, this.main, this.breakdown = const {}, this.settling = false});

  /// ok when there is a breakdown to show.
  final FaceStatus status;

  /// Null when the top emotion is below the "not sure" cut-off.
  final Emotion? main;
  final Map<Emotion, double> breakdown;

  /// Still collecting the first readings.
  final bool settling;

  bool get notSure => status == FaceStatus.ok && !settling && main == null;
}

/// Smooths frame readings over about two seconds, so the result doesn't
/// flicker from frame to frame.
class EmotionSmoother {
  EmotionSmoother({
    this.tau = const Duration(milliseconds: 1200),
    this.cutoff = unsureCutoff,
    this.minReadings = 4,
    this.forget = const Duration(seconds: 2),
  });

  /// From validation (ml/face/REPORT.md section 5): below this, "not sure".
  static const unsureCutoff = 0.57;

  /// How quickly older frames fade (time constant).
  final Duration tau;
  final double cutoff;

  /// Readings needed before a result shows.
  final int minReadings;

  /// After this long without a readable face, start again.
  final Duration forget;

  Map<Emotion, double>? _avg;
  DateTime? _lastOk;
  int _count = 0;

  void reset() {
    _avg = null;
    _lastOk = null;
    _count = 0;
  }

  FaceView add(FaceReading r) {
    final at = r.at ?? DateTime.now();
    if (_lastOk != null && at.difference(_lastOk!) > forget) reset();
    if (r.status != FaceStatus.ok || r.probs == null) {
      // Keep the last result on screen through a frame or two of trouble.
      if (_avg != null && _count >= minReadings) return _view(FaceStatus.ok);
      return FaceView(status: r.status);
    }
    if (_avg == null) {
      _avg = Map.of(r.probs!);
    } else {
      final dt = at.difference(_lastOk!).inMicroseconds / tau.inMicroseconds;
      final a = 1 - math.exp(-dt.clamp(0, 10));
      _avg = {for (final e in Emotion.values) e: _avg![e]! + a * (r.probs![e]! - _avg![e]!)};
    }
    _lastOk = at;
    _count++;
    return _view(FaceStatus.ok);
  }

  FaceView _view(FaceStatus status) {
    final b = _avg!;
    if (_count < minReadings) return FaceView(status: status, breakdown: b, settling: true);
    final top = Emotion.values.reduce((x, y) => b[x]! >= b[y]! ? x : y);
    return FaceView(status: status, main: b[top]! >= cutoff ? top : null, breakdown: b);
  }
}

/// Averages the readable frames between [begin] and [end]: one person's turn
/// in a conversation (for the AI companion and emotion fusion later).
class TurnAverager {
  Map<Emotion, double> _sum = {};
  int _ok = 0;
  int _all = 0;

  void begin() {
    _sum = {};
    _ok = 0;
    _all = 0;
  }

  void add(FaceReading r) {
    _all++;
    if (r.status != FaceStatus.ok || r.probs == null) return;
    _ok++;
    for (final e in Emotion.values) {
      _sum[e] = (_sum[e] ?? 0) + r.probs![e]!;
    }
  }

  /// Null when no frame could be read.
  TurnSummary? end() {
    if (_ok == 0) return null;
    final avg = {for (final e in Emotion.values) e: _sum[e]! / _ok};
    final top = Emotion.values.reduce((x, y) => avg[x]! >= avg[y]! ? x : y);
    return TurnSummary(
      average: avg,
      main: avg[top]! >= EmotionSmoother.unsureCutoff ? top : null,
      readFrames: _ok,
      allFrames: _all,
    );
  }
}

class TurnSummary {
  const TurnSummary({required this.average, required this.main, required this.readFrames, required this.allFrames});

  final Map<Emotion, double> average;
  final Emotion? main;
  final int readFrames;
  final int allFrames;

  /// The share of frames where the face could be read.
  double get coverage => allFrames == 0 ? 0 : readFrames / allFrames;
}

import 'package:empathos_app/face/emotion_smoother.dart';
import 'package:empathos_app/face/face_emotion_service.dart';
import 'package:flutter_test/flutter_test.dart';

final t0 = DateTime(2026, 12, 15, 10);

FaceReading ok(Map<Emotion, double> p, int ms) => FaceReading(
      status: FaceStatus.ok,
      probs: {for (final e in Emotion.values) e: p[e] ?? 0},
      at: t0.add(Duration(milliseconds: ms)),
    );

FaceReading bad(FaceStatus s, int ms) => FaceReading(status: s, at: t0.add(Duration(milliseconds: ms)));

void main() {
  group('FaceReading.fromMap', () {
    test('maps the model order to emotions', () {
      final r = FaceReading.fromMap({
        'status': 'ok',
        // anger, disgust, fear, happiness, neutral, sadness, surprise
        'probs': [0.01, 0.02, 0.03, 0.80, 0.10, 0.03, 0.01],
        'ms': 41,
      });
      expect(r.status, FaceStatus.ok);
      expect(r.probs![Emotion.happiness], 0.80);
      expect(r.probs![Emotion.neutral], 0.10);
      expect(r.probs![Emotion.anger], 0.01);
      expect(r.ms, 41);
    });

    test('unknown status counts as no face, and probs need all 7', () {
      final r = FaceReading.fromMap({'status': 'weird', 'probs': [0.5, 0.5]});
      expect(r.status, FaceStatus.noFace);
      expect(r.probs, isNull);
    });

    test('every status but ok has advice', () {
      for (final s in FaceStatus.values) {
        expect(s.advice.isEmpty, s == FaceStatus.ok);
      }
    });
  });

  group('EmotionSmoother', () {
    test('settles before showing a result', () {
      final s = EmotionSmoother();
      for (var i = 0; i < 3; i++) {
        expect(s.add(ok({Emotion.happiness: .9, Emotion.neutral: .1}, i * 160)).settling, isTrue);
      }
      final v = s.add(ok({Emotion.happiness: .9, Emotion.neutral: .1}, 480));
      expect(v.settling, isFalse);
      expect(v.main, Emotion.happiness);
    });

    test('below the cut-off it says not sure', () {
      final s = EmotionSmoother();
      late FaceView v;
      for (var i = 0; i < 6; i++) {
        v = s.add(ok({Emotion.neutral: .45, Emotion.sadness: .40, Emotion.happiness: .15}, i * 160));
      }
      expect(v.main, isNull);
      expect(v.notSure, isTrue);
      expect(v.breakdown[Emotion.neutral], closeTo(.45, 1e-9));
    });

    test('one odd frame does not flip the result', () {
      final s = EmotionSmoother();
      for (var i = 0; i < 8; i++) {
        s.add(ok({Emotion.happiness: .95, Emotion.neutral: .05}, i * 160));
      }
      final v = s.add(ok({Emotion.sadness: .95, Emotion.neutral: .05}, 8 * 160));
      expect(v.main, Emotion.happiness);
    });

    test('a lasting change comes through within about two seconds', () {
      final s = EmotionSmoother();
      for (var i = 0; i < 8; i++) {
        s.add(ok({Emotion.happiness: .95, Emotion.neutral: .05}, i * 160));
      }
      late FaceView v;
      for (var i = 8; i < 8 + 13; i++) {
        v = s.add(ok({Emotion.surprise: .95, Emotion.neutral: .05}, i * 160));
      }
      expect(v.main, Emotion.surprise);
    });

    test('keeps the result through a short dropout, then starts again', () {
      final s = EmotionSmoother();
      for (var i = 0; i < 6; i++) {
        s.add(ok({Emotion.happiness: .9, Emotion.neutral: .1}, i * 160));
      }
      final brief = s.add(bad(FaceStatus.blurry, 1000));
      expect(brief.status, FaceStatus.ok);
      expect(brief.main, Emotion.happiness);
      // More than two seconds after the last readable frame.
      final later = s.add(bad(FaceStatus.noFace, 3500));
      expect(later.status, FaceStatus.noFace);
      expect(later.breakdown, isEmpty);
    });

    test('with no face yet, it passes the status on', () {
      final v = EmotionSmoother().add(bad(FaceStatus.dark, 0));
      expect(v.status, FaceStatus.dark);
      expect(v.main, isNull);
      expect(v.notSure, isFalse);
    });
  });

  group('TurnAverager', () {
    test('averages the readable frames of a turn', () {
      final a = TurnAverager()..begin();
      a.add(ok({Emotion.happiness: .8, Emotion.neutral: .2}, 0));
      a.add(bad(FaceStatus.turned, 160));
      a.add(ok({Emotion.happiness: .6, Emotion.neutral: .4}, 320));
      final t = a.end()!;
      expect(t.average[Emotion.happiness], closeTo(.7, 1e-9));
      expect(t.main, Emotion.happiness);
      expect(t.readFrames, 2);
      expect(t.allFrames, 3);
      expect(t.coverage, closeTo(2 / 3, 1e-9));
    });

    test('nothing readable gives no summary, and begin clears the last turn', () {
      final a = TurnAverager()..begin();
      a.add(ok({Emotion.anger: 1}, 0));
      a.begin();
      a.add(bad(FaceStatus.noFace, 160));
      expect(a.end(), isNull);
    });

    test('a mixed turn has no main emotion', () {
      final a = TurnAverager()..begin();
      a.add(ok({Emotion.sadness: .5, Emotion.neutral: .5}, 0));
      expect(a.end()!.main, isNull);
    });
  });
}

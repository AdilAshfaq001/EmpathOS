// On a real Android device: the face check's emotion model gives the same answers as on the
// laptop (ml/face/export.py), and is fast enough.
//
// First copy the 24 saved faces with the laptop's answers into the app's private folder:
//   adb push ml/face/runs/ferplus-a/export/face_parity.bin /data/local/tmp/
//   adb shell run-as com.empathos.app cp /data/local/tmp/face_parity.bin files/
// then: flutter test integration_test/face_parity_test.dart -d <device>
import 'package:empathos_app/face/face_emotion_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the phone model matches the laptop on the saved faces', (tester) async {
    final r = (await PlatformFaceEmotionService.parityCheck())!;
    final n = r['n'] as int;
    final agree = r['agree'] as int;
    final maxDiff = (r['maxDiff'] as num).toDouble();
    final ms = (r['msPerFace'] as num).toDouble();
    // ignore: avoid_print
    print('FACE PARITY: $agree of $n agree, largest difference ${maxDiff.toStringAsFixed(4)}, '
        '${ms.toStringAsFixed(1)} ms per face on ${r['backend']}; processor: 4 threads '
        '${(r['cpu4MsPerFace'] as num).toStringAsFixed(1)} ms, 2 threads ${(r['cpu2MsPerFace'] as num).toStringAsFixed(1)} ms');
    expect(n, 24);
    expect(agree, n);
    expect(maxDiff, lessThan(0.05));
    expect(ms, lessThan(250));
  });
}

import 'package:empathos_app/speech/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Transcript', () {
    test('sentences add up; the partial is not part of the text until it is finished', () {
      var t = Transcript.empty.withSentence('I slept badly.').withPartial('then ammi');
      expect(t.text, 'I slept badly.');
      expect(t.partial, 'then ammi');
      t = t.withSentence('Then Ammi called.');
      expect(t.text, 'I slept badly. Then Ammi called.');
      expect(t.partial, '');
      expect(t.withSentence('  ').sentences, hasLength(2));
      expect(Transcript.empty.isEmpty, isTrue);
      expect(Transcript.empty.withPartial('hi').isEmpty, isFalse);
    });
  });
}

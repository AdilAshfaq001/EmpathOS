import 'dart:typed_data';

import 'package:empathos_app/speech/speech_engine.dart';
import 'package:empathos_app/speech/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tidySentence', () {
    test('the model writes capitals and no punctuation; a finished stretch reads as a sentence', () {
      expect(tidySentence('I THOUGHT THE MOCK EXAM WOULD GO WORSE'), 'I thought the mock exam would go worse.');
    });

    test('the punctuation model adds marks and capitals; the tidy-up fixes what it leaves', () {
      String punct(String s) {
        expect(s, 'how are you i am fine thank you'); // it gets plain lower-case words
        return 'how are you? i am fine . thank you';
      }

      expect(tidySentence('HOW ARE YOU I AM FINE THANK YOU', punctuate: punct), 'How are you? I am fine. Thank you.');
    });

    test('a standalone "i" is always "I", inside words it is left alone', () {
      expect(tidySentence("i think i'm ok and it is fine i guess"), "I think I'm ok and it is fine I guess.");
      expect(tidySentence('it is in the bin'), 'It is in the bin.');
    });

    test('ends with a full stop unless it already ends a sentence; a trailing comma goes', () {
      expect(tidySentence('really', punctuate: (s) => 'really?'), 'Really?');
      expect(tidySentence('and then', punctuate: (s) => 'and then,'), 'And then.');
    });

    test('empty speech is nothing; a failing punctuation model leaves the plain words', () {
      expect(tidySentence('   '), '');
      expect(tidySentence('WENT FOR A WALK', punctuate: (_) => throw StateError('broken')), 'Went for a walk.');
    });
  });

  test('plainWords shows a partial stretch in lower case, with "I" fixed', () {
    expect(plainWords('  I ONLY   SLEPT FOUR HOURS '), 'I only slept four hours');
  });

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

  group('Pcm16Decoder', () {
    test('16-bit little-endian samples become floats in [-1, 1]', () {
      final d = Pcm16Decoder();
      final bytes = Uint8List.fromList([0x00, 0x00, 0xff, 0x7f, 0x00, 0x80]); // 0, 32767, -32768
      final out = d.convert(bytes);
      expect(out, hasLength(3));
      expect(out[0], 0);
      expect(out[1], closeTo(1, 0.0001));
      expect(out[2], -1);
    });

    test('a sample split across two chunks is joined', () {
      final d = Pcm16Decoder();
      expect(d.convert(Uint8List.fromList([0x00, 0x40, 0x00])), hasLength(1)); // 16384, then half a sample
      final out = d.convert(Uint8List.fromList([0xc0])); // the other half: 0xc000 = -16384
      expect(out, [-0.5]);
      d.reset();
      expect(d.convert(Uint8List.fromList([0x01])), isEmpty);
    });
  });
}

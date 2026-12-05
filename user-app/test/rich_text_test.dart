import 'package:empathos_app/features/journal/rich/rich_controller.dart';
import 'package:empathos_app/features/journal/rich/rich_doc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Types [s] at the cursor, the way a keyboard does (one value per change).
void type(RichTextController c, String s) {
  for (final ch in s.split('')) {
    final sel = c.selection;
    final t = c.text.replaceRange(sel.start, sel.end, ch);
    c.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: sel.start + 1));
  }
}

void backspace(RichTextController c) {
  final o = c.selection.start;
  c.value = TextEditingValue(
    text: c.text.replaceRange(o - 1, o, ''),
    selection: TextSelection.collapsed(offset: o - 1),
  );
}

void main() {
  group('RichDoc (stored format)', () {
    test('round-trips blocks, styles, colours and list kinds', () {
      const doc = RichDoc([
        Block(BlockKind.paragraph, [Run('I thought it would go '), Run('worse', CharStyle(bold: true)), Run('.')]),
        Block(BlockKind.bullet, [Run('Sleep before midnight')]),
        Block(BlockKind.bullet, [Run('Skip dinner', CharStyle(strike: true)), Run(' Call Ammi')]),
        Block(BlockKind.numbered, [Run('one', CharStyle(colour: 6, italic: true, underline: true))]),
        Block(BlockKind.numbered, [Run('two')]),
        Block(BlockKind.dash, [Run('a dash')]),
        Block(BlockKind.paragraph, [Run('What helped?', CharStyle(prompt: true))]),
      ]);
      final back = RichDoc.decode(doc.encode())!;
      expect(back.text, doc.text);
      expect(back.styles, doc.styles);
      expect(back.blocks.last.isPrompt, isTrue);
      expect(
        doc.text,
        'I thought it would go worse.\n• Sleep before midnight\n• Skip dinner Call Ammi\n1. one\n2. two\n– a dash\nWhat helped?',
      );
    });

    test('plain text becomes blocks, markers included', () {
      final d = RichDoc.plain('Hello\n• one\n3. two');
      expect(d.blocks.map((b) => b.kind), [BlockKind.paragraph, BlockKind.bullet, BlockKind.numbered]);
      expect(d.text, 'Hello\n• one\n1. two'); // numbered lists count from 1
      expect(d.hasFormatting, isTrue);
      expect(RichDoc.plain('just words').hasFormatting, isFalse);
    });

    test('rejects what it cannot read', () {
      expect(RichDoc.decode(null), isNull);
      expect(RichDoc.decode('not json'), isNull);
      expect(RichDoc.decode('{"x":1}'), isNull);
    });

    test('counts words, not list markers', () {
      expect(countWords('• Sleep before midnight\n1. Revise only\n– ok'), 6);
      expect(countWords("I didn't expect it"), 4);
      expect(countWords(''), 0);
    });
  });

  group('RichTextController', () {
    test('typing takes the style picked in the Aa panel', () {
      final c = RichTextController();
      type(c, 'I was ');
      c.toggle(bold: true);
      type(c, 'tired');
      c.toggle(bold: true);
      type(c, '.');
      final doc = c.doc;
      expect(doc.blocks.single.runs, [
        const Run('I was '),
        const Run('tired', CharStyle(bold: true)),
        const Run('.'),
      ]);
    });

    test('formats a selection, and toggles it back', () {
      final c = RichTextController(doc: RichDoc.plain('didn\'t expect'));
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 13);
      c.setColour(6);
      c.toggle(italic: true);
      expect(c.doc.blocks.single.runs.single.style, const CharStyle(colour: 6, italic: true));
      expect(c.currentStyle.italic, isTrue);
      c.toggle(italic: true);
      expect(c.doc.blocks.single.runs.single.style, const CharStyle(colour: 6));
    });

    test('Enter continues a list, and ends it on an empty item', () {
      final c = RichTextController();
      c.toggleList(BlockKind.bullet);
      expect(c.text, '• ');
      type(c, 'one\ntwo\n');
      expect(c.text, '• one\n• two\n• ');
      type(c, '\n');
      expect(c.text, '• one\n• two\n');
      type(c, 'after');
      expect(c.doc.blocks.map((b) => b.kind), [BlockKind.bullet, BlockKind.bullet, BlockKind.paragraph]);
    });

    test('numbered lists renumber themselves', () {
      final c = RichTextController();
      c.toggleList(BlockKind.numbered);
      type(c, 'a\nb\nc');
      expect(c.text, '1. a\n2. b\n3. c');
      // Remove the middle item's line: the rest renumber.
      c.value = TextEditingValue(text: '1. a\n3. c', selection: const TextSelection.collapsed(offset: 4));
      expect(c.text, '1. a\n2. c');
    });

    test('toggling a list on selected lines, and off again', () {
      final c = RichTextController(doc: RichDoc.plain('one\ntwo\nthree'));
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 7);
      c.toggleList(BlockKind.dash);
      expect(c.text, '– one\n– two\nthree');
      expect(c.currentList, BlockKind.dash);
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 11);
      c.toggleList(BlockKind.dash);
      expect(c.text, 'one\ntwo\nthree');
    });

    test('switching a line from bullets to numbers keeps its words and styles', () {
      final c = RichTextController(
        doc: const RichDoc([
          Block(BlockKind.bullet, [Run('bold', CharStyle(bold: true))]),
        ]),
      );
      c.selection = const TextSelection.collapsed(offset: 3);
      c.toggleList(BlockKind.numbered);
      expect(c.text, '1. bold');
      expect(c.doc.blocks.single.runs.single.style.bold, isTrue);
      expect(c.selection.baseOffset, 4);
    });

    test('deleting a character keeps the other styles in place', () {
      final c = RichTextController(
        doc: const RichDoc([
          Block(BlockKind.paragraph, [Run('ab'), Run('cd', CharStyle(underline: true))]),
        ]),
      );
      c.selection = const TextSelection.collapsed(offset: 2);
      backspace(c);
      expect(c.doc.blocks.single.runs, [const Run('a'), const Run('cd', CharStyle(underline: true))]);
    });

    test('a prompt goes on its own styled line, with the cursor under it', () {
      final c = RichTextController(doc: RichDoc.plain('I finished every question.'));
      c.addPrompt('What did that tell you?');
      expect(c.text, 'I finished every question.\nWhat did that tell you?\n');
      expect(c.selection.baseOffset, c.text.length);
      type(c, 'That I was ready');
      final blocks = c.doc.blocks;
      expect(blocks[1].isPrompt, isTrue);
      expect(blocks[2].runs.single.style.prompt, isFalse); // the answer is normal text
    });

    test('spoken words go in at the cursor', () {
      final c = RichTextController(doc: RichDoc.plain('Today'));
      c.insertText('I went for a walk.');
      expect(c.text, 'Today I went for a walk.');
    });

    test('draws styled spans', () {
      final c = RichTextController(
        doc: const RichDoc([
          Block(BlockKind.paragraph, [Run('a'), Run('b', CharStyle(bold: true, colour: 1))]),
        ]),
      );
      final span = docSpan(c.doc, const TextStyle(fontSize: 17));
      final kids = span.children!.cast<TextSpan>();
      expect(kids.map((k) => k.text), ['a', 'b']);
      expect(kids[1].style!.fontWeight, FontWeight.w700);
      expect(kids[1].style!.color, Color(fontColours[1]));
    });
  });
}

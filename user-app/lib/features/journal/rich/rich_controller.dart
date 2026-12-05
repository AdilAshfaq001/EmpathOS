import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'rich_doc.dart';

/// The colour of prompt lines from Generate prompt.
const promptColour = Color(0xFF8A4F16);

/// A [TextEditingController] for a formatted journal entry.
///
/// It keeps one [CharStyle] per character. Typed text takes the style the
/// client picked in the Aa panel (or the style of the character before it).
/// Lists are plain text markers ("• ", "– ", "1. "): Enter on a list line starts
/// the next item, Enter on an empty item ends the list, and numbered lists
/// renumber themselves.
class RichTextController extends TextEditingController {
  RichTextController({RichDoc doc = RichDoc.empty}) {
    final text = doc.text;
    _styles = doc.styles;
    super.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  List<CharStyle> _styles = [];

  /// The style for the next typed characters when nothing is selected (set by
  /// the Aa panel; cleared when the cursor moves).
  CharStyle? _pending;

  List<CharStyle> get styles => List.unmodifiable(_styles);

  RichDoc get doc => RichDoc.fromStyled(text, _styles);

  /// The style the Aa panel shows: the selection's common style, or what the
  /// next typed character will get.
  CharStyle get currentStyle {
    final sel = selection;
    if (!sel.isValid) return _pending ?? CharStyle.plain;
    if (sel.isCollapsed) return _pending ?? _styleBefore(sel.start);
    final range = _styles.sublist(sel.start, sel.end);
    if (range.isEmpty) return CharStyle.plain;
    return CharStyle(
      bold: range.every((s) => s.bold),
      italic: range.every((s) => s.italic),
      underline: range.every((s) => s.underline),
      strike: range.every((s) => s.strike),
      colour: range.every((s) => s.colour == range.first.colour) ? range.first.colour : 0,
    );
  }

  /// The list kind of the line the cursor is on.
  BlockKind get currentList {
    final (start, end) = _lineAt(selection.isValid ? selection.start : text.length);
    return lineKind(text.substring(start, end)).$1;
  }

  CharStyle _styleBefore(int offset) {
    var i = offset - 1;
    // Don't carry a style across a line break or into a list marker.
    if (i < 0 || text[i] == '\n') return CharStyle.plain;
    final (lineStart, _) = _lineAt(offset);
    final markerLen = lineKind(text.substring(lineStart, math.min(text.length, lineStart + 6))).$2;
    if (i < lineStart + markerLen) return CharStyle.plain;
    return _styles[i].copyWith(prompt: false);
  }

  // ---------------------------------------------------------------- editing
  @override
  set value(TextEditingValue newValue) {
    final old = super.value;
    if (newValue.text == old.text) {
      if (newValue.selection != old.selection) _pending = null; // the cursor moved
      super.value = newValue;
      return;
    }
    var next = newValue;
    var styles = _diffStyles(old.text, newValue.text, old.selection);
    // Enter on a list line: continue the list, or end it on an empty item.
    final inserted = _inserted(old.text, newValue.text);
    if (inserted != null && inserted.$2 == '\n') {
      final r = _afterEnter(next, styles, inserted.$1);
      next = r.$1;
      styles = r.$2;
    }
    final r = _renumber(next, styles);
    _styles = r.$2;
    super.value = r.$1;
  }

  /// (offset, text) when [b] is [a] with one stretch of text typed in.
  (int, String)? _inserted(String a, String b) {
    if (b.length <= a.length) return null;
    var p = 0;
    while (p < a.length && a[p] == b[p]) {
      p++;
    }
    final added = b.length - a.length;
    if (a.substring(p) != b.substring(p + added)) return null;
    return (p, b.substring(p, p + added));
  }

  List<CharStyle> _diffStyles(String a, String b, TextSelection oldSel) {
    var p = 0;
    final maxP = math.min(a.length, b.length);
    while (p < maxP && a[p] == b[p]) {
      p++;
    }
    var s = 0;
    while (s < a.length - p && s < b.length - p && a[a.length - 1 - s] == b[b.length - 1 - s]) {
      s++;
    }
    final insertedLen = b.length - p - s;
    final style = _pending ?? _styleBefore(p);
    return [
      ..._styles.sublist(0, p),
      for (var i = 0; i < insertedLen; i++) b[p + i] == '\n' ? CharStyle.plain : style,
      ..._styles.sublist(a.length - s),
    ];
  }

  (TextEditingValue, List<CharStyle>) _afterEnter(TextEditingValue v, List<CharStyle> styles, int at) {
    final text = v.text;
    final (lineStart, _) = _lineIn(text, at);
    final line = text.substring(lineStart, at);
    final (kind, markerLen) = lineKind(line);
    if (kind == BlockKind.paragraph) return (v, styles);
    if (line.substring(markerLen).trim().isEmpty) {
      // An empty item: Enter ends the list (drop the marker and the new line).
      final t = text.substring(0, lineStart) + text.substring(at + 1);
      final st = [...styles.sublist(0, lineStart), ...styles.sublist(at + 1)];
      return (
        TextEditingValue(
          text: t,
          selection: TextSelection.collapsed(offset: lineStart),
        ),
        st,
      );
    }
    final marker = switch (kind) {
      BlockKind.bullet => bulletMarker,
      BlockKind.dash => dashMarker,
      _ => '1. ', // renumbered below
    };
    final pos = at + 1;
    final t = text.substring(0, pos) + marker + text.substring(pos);
    final st = [...styles.sublist(0, pos), ...List.filled(marker.length, CharStyle.plain), ...styles.sublist(pos)];
    return (
      TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: pos + marker.length),
      ),
      st,
    );
  }

  /// Numbers each run of numbered lines 1, 2, 3…
  (TextEditingValue, List<CharStyle>) _renumber(TextEditingValue v, List<CharStyle> styles) {
    final lines = v.text.split('\n');
    var n = 0;
    var start = 0;
    var text = v.text;
    var st = styles;
    var sel = v.selection;
    var shift = 0;
    for (final line in lines) {
      final m = numberedMarker.firstMatch(line);
      if (m != null) {
        n++;
        final want = '$n. ';
        if (m.group(0) != want) {
          final at = start + shift;
          text = text.substring(0, at) + want + text.substring(at + m.end);
          st = [...st.sublist(0, at), ...List.filled(want.length, CharStyle.plain), ...st.sublist(at + m.end)];
          final d = want.length - m.end;
          int move(int o) => o >= at + m.end ? o + d : (o > at + want.length ? at + want.length : o);
          if (sel.isValid) sel = sel.copyWith(baseOffset: move(sel.baseOffset), extentOffset: move(sel.extentOffset));
          shift += d;
        }
      } else {
        n = 0;
      }
      start += line.length + 1;
    }
    if (shift == 0 && text == v.text) return (v, st);
    return (TextEditingValue(text: text, selection: sel), st);
  }

  // ---------------------------------------------------------------- the Aa panel
  /// Bold, italic, underline or strikethrough: on the selection, or for what's
  /// typed next.
  void toggle({bool bold = false, bool italic = false, bool underline = false, bool strike = false}) {
    final cur = currentStyle;
    CharStyle apply(CharStyle s, bool on) => s.copyWith(
      bold: bold ? on : null,
      italic: italic ? on : null,
      underline: underline ? on : null,
      strike: strike ? on : null,
    );
    final on =
        !((bold && cur.bold) || (italic && cur.italic) || (underline && cur.underline) || (strike && cur.strike));
    _restyle((s) => apply(s, on));
  }

  void setColour(int colour) => _restyle((s) => s.copyWith(colour: colour));

  void _restyle(CharStyle Function(CharStyle) f) {
    final sel = selection;
    if (!sel.isValid) return;
    if (sel.isCollapsed) {
      _pending = f(_pending ?? _styleBefore(sel.start));
    } else {
      final (a, b) = (sel.start, sel.end);
      _styles = [
        ..._styles.sublist(0, a),
        for (var i = a; i < b; i++) text[i] == '\n' ? _styles[i] : f(_styles[i]),
        ..._styles.sublist(b),
      ];
    }
    notifyListeners();
  }

  /// Turns the selected lines into a list of [kind], or back into text when
  /// they already are one.
  void toggleList(BlockKind kind) {
    final sel = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    final (first, _) = _lineAt(sel.start);
    final (_, last) = _lineAt(sel.end);
    final lines = text.substring(first, last).split('\n');
    final allOn = lines.every((l) => lineKind(l).$1 == kind);
    final marker = allOn
        ? ''
        : switch (kind) {
            BlockKind.bullet => bulletMarker,
            BlockKind.dash => dashMarker,
            BlockKind.numbered => '1. ',
            BlockKind.paragraph => '',
          };
    final out = StringBuffer(text.substring(0, first));
    final st = <CharStyle>[..._styles.sublist(0, first)];
    // Per line: (old start, old marker length, new start).
    final map = <(int, int, int)>[];
    var oldStart = first;
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) {
        out.write('\n');
        st.add(CharStyle.plain);
      }
      final line = lines[i];
      final oldLen = lineKind(line).$2;
      map.add((oldStart, oldLen, out.length));
      out.write(marker + line.substring(oldLen));
      st
        ..addAll(List.filled(marker.length, CharStyle.plain))
        ..addAll(_styles.sublist(oldStart + oldLen, oldStart + line.length));
      oldStart += line.length + 1;
    }
    final shift = out.length - last;
    out.write(text.substring(last));
    st.addAll(_styles.sublist(last));
    int move(int o) {
      if (o < first) return o;
      if (o > last) return o + shift;
      for (final (os, ol, ns) in map.reversed) {
        if (o >= os) return o < os + ol ? ns + marker.length : ns + marker.length + (o - os - ol);
      }
      return o;
    }

    _pending = null;
    final r = _renumber(
      TextEditingValue(
        text: out.toString(),
        selection: TextSelection(baseOffset: move(sel.baseOffset), extentOffset: move(sel.extentOffset)),
      ),
      st,
    );
    _styles = r.$2;
    super.value = r.$1;
  }

  /// Adds a Generate prompt question as its own styled line at the end, with an
  /// empty line under it for the answer, and puts the cursor there.
  void addPrompt(String question) {
    final q = question.trim();
    if (q.isEmpty) return;
    final body = text.trimRight();
    final lead = body.isEmpty ? '' : '\n';
    final t = '$body$lead$q\n';
    final st = [
      ..._styles.sublist(0, body.length),
      if (lead.isNotEmpty) CharStyle.plain,
      ...List.filled(q.length, const CharStyle(prompt: true)),
      CharStyle.plain,
    ];
    _styles = st;
    _pending = null;
    super.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }

  /// Inserts [words] (from speaking) at the cursor, with a space if needed.
  void insertText(String words) {
    final w = words.trim();
    if (w.isEmpty) return;
    final sel = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    final before = text.substring(0, sel.start);
    final needsSpace = before.isNotEmpty && !before.endsWith(' ') && !before.endsWith('\n');
    final ins = '${needsSpace ? ' ' : ''}$w';
    final style = _styleBefore(sel.start);
    final t = before + ins + text.substring(sel.end);
    _styles = [..._styles.sublist(0, sel.start), ...List.filled(ins.length, style), ..._styles.sublist(sel.end)];
    _pending = null;
    super.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: sel.start + ins.length),
    );
  }

  (int, int) _lineAt(int offset) => _lineIn(text, offset);

  static (int, int) _lineIn(String text, int offset) {
    final o = offset.clamp(0, text.length);
    final start = o == 0 ? 0 : text.lastIndexOf('\n', o - 1) + 1;
    var end = text.indexOf('\n', o);
    if (end < 0) end = text.length;
    return (start, end);
  }

  // ---------------------------------------------------------------- drawing
  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    if (text.isEmpty) return TextSpan(style: base, text: '');
    return TextSpan(style: base, children: styledSpans(text, _styles, base));
  }
}

/// [text] as spans, one per stretch of equal style.
List<TextSpan> styledSpans(String text, List<CharStyle> styles, TextStyle base) {
  final spans = <TextSpan>[];
  var start = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || styles[i] != styles[start]) {
      spans.add(TextSpan(text: text.substring(start, i), style: charTextStyle(styles[start], base)));
      start = i;
    }
  }
  return spans;
}

TextStyle charTextStyle(CharStyle s, TextStyle base) {
  if (s.isPlain) return base;
  final decorations = [if (s.underline) TextDecoration.underline, if (s.strike) TextDecoration.lineThrough];
  return base.copyWith(
    fontWeight: s.bold || s.prompt ? FontWeight.w700 : null,
    fontStyle: s.italic ? FontStyle.italic : null,
    color: s.prompt ? promptColour : (s.colour != 0 ? Color(fontColours[s.colour]) : null),
    decoration: decorations.isEmpty ? null : TextDecoration.combine(decorations),
    decorationColor: s.colour != 0 ? Color(fontColours[s.colour]) : null,
  );
}

/// A stored entry drawn read-only (the reading view).
TextSpan docSpan(RichDoc doc, TextStyle base) {
  final text = doc.text;
  if (text.isEmpty) return TextSpan(style: base, text: '');
  return TextSpan(style: base, children: styledSpans(text, doc.styles, base));
}

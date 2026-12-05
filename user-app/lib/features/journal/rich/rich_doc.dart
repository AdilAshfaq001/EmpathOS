import 'dart:convert';

/// A journal entry's formatted text (Journal spec, "Create Entry screen"):
/// bold, italic, underline, strikethrough, a font colour, bulleted, dashed and
/// numbered lists, and the prompt lines added by Generate prompt.
///
/// In the editor the text is one string with the list markers in it ("• ",
/// "– ", "1. ") and a style per character. It's stored as blocks (one per line)
/// of styled runs, without the markers: `body` on the entry. The entry's `text`
/// stays plain (with the markers) for search, word counts, topics and older
/// readers.

/// The font colours of the Aa panel: dark ink, then red to brown. Index 0 is
/// the normal text colour; stored entries keep the index, not the value.
const fontColours = <int>[
  0xFF1F2A33, // ink
  0xFFE5484D, // red
  0xFFF2873A, // orange
  0xFFE8B520, // yellow
  0xFF3AA65B, // green
  0xFF2AA3A3, // teal
  0xFF3A7BD5, // blue
  0xFF5B5BD6, // indigo
  0xFFA855C7, // purple
  0xFFD94F8A, // pink
  0xFF9A7B5A, // brown
];

const fontColourNames = <String>[
  'Ink', 'Red', 'Orange', 'Yellow', 'Green', 'Teal', 'Blue', 'Indigo', 'Purple', 'Pink', 'Brown', //
];

/// The style of one character.
class CharStyle {
  const CharStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.colour = 0,
    this.prompt = false,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;

  /// Index into [fontColours]; 0 is the normal ink.
  final int colour;

  /// Part of a prompt line from Generate prompt.
  final bool prompt;

  static const plain = CharStyle();

  bool get isPlain => this == plain;

  CharStyle copyWith({bool? bold, bool? italic, bool? underline, bool? strike, int? colour, bool? prompt}) => CharStyle(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    colour: colour ?? this.colour,
    prompt: prompt ?? this.prompt,
  );

  /// Stored as a short flag string plus a colour: "biusp".
  String get flags =>
      '${bold ? 'b' : ''}${italic ? 'i' : ''}${underline ? 'u' : ''}${strike ? 's' : ''}${prompt ? 'p' : ''}';

  static CharStyle fromFlags(String flags, int colour) => CharStyle(
    bold: flags.contains('b'),
    italic: flags.contains('i'),
    underline: flags.contains('u'),
    strike: flags.contains('s'),
    prompt: flags.contains('p'),
    colour: colour >= 0 && colour < fontColours.length ? colour : 0,
  );

  @override
  bool operator ==(Object other) =>
      other is CharStyle &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.colour == colour &&
      other.prompt == prompt;

  @override
  int get hashCode => Object.hash(bold, italic, underline, strike, colour, prompt);

  @override
  String toString() => 'CharStyle($flags/$colour)';
}

enum BlockKind { paragraph, bullet, dash, numbered }

/// The list markers as they appear in the text.
const bulletMarker = '• ';
const dashMarker = '– ';
final numberedMarker = RegExp(r'^\d{1,3}\. ');

/// The kind of a line and the length of its marker.
(BlockKind, int) lineKind(String line) {
  if (line.startsWith(bulletMarker)) return (BlockKind.bullet, bulletMarker.length);
  if (line.startsWith(dashMarker)) return (BlockKind.dash, dashMarker.length);
  final m = numberedMarker.firstMatch(line);
  if (m != null) return (BlockKind.numbered, m.end);
  return (BlockKind.paragraph, 0);
}

/// A run of characters with one style.
class Run {
  const Run(this.text, [this.style = CharStyle.plain]);

  final String text;
  final CharStyle style;

  @override
  bool operator ==(Object other) => other is Run && other.text == text && other.style == style;

  @override
  int get hashCode => Object.hash(text, style);

  @override
  String toString() => 'Run("$text", $style)';
}

/// One line of an entry.
class Block {
  const Block(this.kind, this.runs);

  final BlockKind kind;
  final List<Run> runs;

  String get text => runs.map((r) => r.text).join();

  /// A whole line from Generate prompt.
  bool get isPrompt => runs.isNotEmpty && runs.every((r) => r.style.prompt || r.text.trim().isEmpty);
}

class RichDoc {
  const RichDoc(this.blocks);

  final List<Block> blocks;

  static const empty = RichDoc([]);

  static const formatVersion = 1;

  /// A plain entry (written before formatting, or with none).
  factory RichDoc.plain(String text) {
    final lines = text.split('\n');
    return RichDoc([
      for (final l in lines)
        () {
          final (kind, len) = lineKind(l);
          final rest = l.substring(len);
          return Block(kind, rest.isEmpty ? const [] : [Run(rest)]);
        }(),
    ]);
  }

  /// From the editor's string and its per-character styles.
  factory RichDoc.fromStyled(String text, List<CharStyle> styles) {
    assert(styles.length == text.length);
    final blocks = <Block>[];
    var start = 0;
    for (final line in text.split('\n')) {
      final (kind, len) = lineKind(line);
      final runs = <Run>[];
      final buf = StringBuffer();
      CharStyle? cur;
      for (var i = len; i < line.length; i++) {
        final s = styles[start + i];
        if (cur != null && s != cur) {
          runs.add(Run(buf.toString(), cur));
          buf.clear();
        }
        cur = s;
        buf.write(line[i]);
      }
      if (cur != null && buf.isNotEmpty) runs.add(Run(buf.toString(), cur));
      blocks.add(Block(kind, runs));
      start += line.length + 1;
    }
    return RichDoc(blocks);
  }

  /// The editor's string: lines with their list markers, numbered lists counted
  /// from 1 in each run of numbered lines.
  String get text => _layout().$1;

  /// A style per character of [text] (markers and line breaks are plain).
  List<CharStyle> get styles => _layout().$2;

  (String, List<CharStyle>) _layout() {
    final out = StringBuffer();
    final styles = <CharStyle>[];
    var n = 0;
    for (var b = 0; b < blocks.length; b++) {
      if (b > 0) {
        out.write('\n');
        styles.add(CharStyle.plain);
      }
      final block = blocks[b];
      n = block.kind == BlockKind.numbered ? n + 1 : 0;
      final marker = switch (block.kind) {
        BlockKind.bullet => bulletMarker,
        BlockKind.dash => dashMarker,
        BlockKind.numbered => '$n. ',
        BlockKind.paragraph => '',
      };
      out.write(marker);
      styles.addAll(List.filled(marker.length, CharStyle.plain));
      for (final r in block.runs) {
        out.write(r.text);
        styles.addAll(List.filled(r.text.length, r.style));
      }
    }
    return (out.toString(), styles);
  }

  bool get isEmpty => text.trim().isEmpty;

  /// Without empty lines at the start and end, and without trailing spaces
  /// on the last line.
  RichDoc trimmed() {
    bool blank(Block b) => b.kind == BlockKind.paragraph && b.text.trim().isEmpty;
    var a = 0;
    var z = blocks.length;
    while (a < z && blank(blocks[a])) {
      a++;
    }
    while (z > a && blank(blocks[z - 1])) {
      z--;
    }
    final kept = blocks.sublist(a, z);
    if (kept.isEmpty) return RichDoc.empty;
    final last = kept.last;
    final runs = [...last.runs];
    while (runs.isNotEmpty && runs.last.text.trimRight().isEmpty) {
      runs.removeLast();
    }
    if (runs.isNotEmpty) runs[runs.length - 1] = Run(runs.last.text.trimRight(), runs.last.style);
    final out = [...kept.sublist(0, kept.length - 1), Block(last.kind, runs)];
    // Spaces before the first word.
    final first = [...out.first.runs];
    while (first.isNotEmpty && first.first.text.trimLeft().isEmpty) {
      first.removeAt(0);
    }
    if (first.isNotEmpty) first[0] = Run(first.first.text.trimLeft(), first.first.style);
    out[0] = Block(out.first.kind, first);
    return RichDoc(out);
  }

  /// Whether anything is styled (otherwise the plain text says it all).
  bool get hasFormatting => blocks.any((b) => b.kind != BlockKind.paragraph || b.runs.any((r) => !r.style.isPlain));

  /// Stored form: {"v":1,"b":[{"k":"p|b|d|n","r":[["text","flags",colour],...]}]}.
  String encode() => jsonEncode({
    'v': formatVersion,
    'b': [
      for (final b in blocks)
        {
          'k': switch (b.kind) {
            BlockKind.paragraph => 'p',
            BlockKind.bullet => 'b',
            BlockKind.dash => 'd',
            BlockKind.numbered => 'n',
          },
          'r': [
            for (final r in b.runs)
              if (r.style.isPlain) [r.text] else [r.text, r.style.flags, r.style.colour],
          ],
        },
    ],
  });

  /// null when [raw] isn't a stored body this version can read.
  static RichDoc? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final d = jsonDecode(raw);
      if (d is! Map || d['b'] is! List) return null;
      return RichDoc([
        for (final b in d['b'] as List)
          if (b is Map)
            Block(
              switch (b['k']) {
                'b' => BlockKind.bullet,
                'd' => BlockKind.dash,
                'n' => BlockKind.numbered,
                _ => BlockKind.paragraph,
              },
              [
                for (final r in (b['r'] is List ? b['r'] as List : const []))
                  if (r is List && r.isNotEmpty && r[0] is String)
                    Run(
                      r[0] as String,
                      r.length > 1
                          ? CharStyle.fromFlags(
                              r[1] is String ? r[1] as String : '',
                              r.length > 2 && r[2] is int ? r[2] as int : 0,
                            )
                          : CharStyle.plain,
                    ),
              ],
            ),
      ]);
    } on FormatException {
      return null;
    }
  }
}

/// Words in [text] (list markers and numbers on their own don't count).
int countWords(String text) => RegExp(
  r"[A-Za-z0-9À-￿][\w'’À-￿-]*",
).allMatches(text.replaceAll(RegExp(r'^\s*(\d{1,3}\.|•|–)\s', multiLine: true), '')).length;

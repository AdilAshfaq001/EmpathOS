/// Turning what the speech model hears into readable text (pure functions,
/// unit-tested). The model writes upper case with no punctuation ("I THOUGHT
/// IT WENT OK"); each finished stretch of speech goes through the punctuation
/// model and then [tidySentence].
library;

/// What has been heard so far: finished, punctuated [sentences], and the
/// [partial] stretch still being spoken (it may still change).
class Transcript {
  const Transcript({this.sentences = const [], this.partial = ''});

  final List<String> sentences;
  final String partial;

  static const empty = Transcript();

  bool get isEmpty => sentences.isEmpty && partial.trim().isEmpty;

  /// The finished text (the partial is left out: it isn't final yet).
  String get text => sentences.join(' ');

  Transcript withSentence(String s) =>
      s.trim().isEmpty ? withPartial('') : Transcript(sentences: [...sentences, s.trim()], partial: '');

  Transcript withPartial(String p) => Transcript(sentences: sentences, partial: p);
}

final _spaces = RegExp(r'\s+');
final _spaceBeforeMark = RegExp(r'\s+([.,!?;:])');
final _loneI = RegExp(r"\bi\b(?=$|[\s.,!?;:'’])");
final _afterStop = RegExp(r'([.!?]\s+)([a-z])');

/// Lower case, single spaces: how a partial stretch is shown while it's spoken.
String plainWords(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(_spaces, ' ');
  return s.replaceAllMapped(_loneI, (_) => 'I');
}

/// A finished stretch of speech as a sentence: [punctuate] (the punctuation
/// and casing model, when it's available) adds marks and capitals; then a
/// standalone "i" becomes "I", every sentence starts with a capital, spaces are
/// fixed, and it ends with a full stop if nothing else.
String tidySentence(String raw, {String Function(String)? punctuate}) {
  var s = raw.trim().toLowerCase().replaceAll(_spaces, ' '); // the punctuation model expects lower case
  if (s.isEmpty) return '';
  if (punctuate != null) {
    try {
      final p = punctuate(s).trim();
      if (p.isNotEmpty) s = p;
    } on Object {
      // keep the plain words
    }
  }
  s = s.replaceAll(_spaces, ' ').replaceAllMapped(_spaceBeforeMark, (m) => m[1]!);
  s = s.replaceAllMapped(_loneI, (_) => 'I');
  s = s.replaceAllMapped(_afterStop, (m) => '${m[1]}${m[2]!.toUpperCase()}');
  s = s[0].toUpperCase() + s.substring(1);
  if (!RegExp(r'[.!?]$').hasMatch(s)) s = '${s.replaceFirst(RegExp(r'[,;:]$'), '')}.';
  return s;
}

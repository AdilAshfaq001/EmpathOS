/// What has been heard of a spoken journal entry. Deepgram sends each finished
/// stretch of speech already punctuated and capitalised.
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

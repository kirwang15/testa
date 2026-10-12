import 'course.dart';

/// Rendered in place of the target word while it is still unsolved.
const String wordCardCloze = '____';

/// Rendered in place of another unsolved answer that collides with a sentence.
const String answerScrubMask = '\u2022\u2022\u2022';

/// Placeholder used while scrubbing so the blank can never be mistaken for a
/// real word by the answer pass.
const String _clozeSentinel = '\u0000';

/// A sentence of context split around the target word.
///
/// This mirrors `lib/word-card-presentation.ts` on the web client: cloze and
/// masking rules must stay byte-for-byte equivalent across both clients.
class WordCardExample {
  const WordCardExample({
    required this.before,
    required this.blank,
    required this.after,
    required this.cloze,
  });

  final String before;
  final String blank;
  final String after;

  /// True while the word is unsolved and [blank] is still [wordCardCloze].
  final bool cloze;
}

/// Replaces every unsolved answer with [answerScrubMask], longest first so a
/// shorter answer can never partially mask a longer one.
String scrubAnswers(String text, Iterable<String> answers) {
  final ordered = answers.toList()
    ..sort((left, right) {
      final byLength = right.length.compareTo(left.length);
      return byLength != 0 ? byLength : left.compareTo(right);
    });

  return ordered.fold(
    text,
    (safeText, answer) => safeText.replaceAll(
      RegExp('\\b${RegExp.escape(answer)}\\b', caseSensitive: false),
      answerScrubMask,
    ),
  );
}

List<String> unsolvedAnswers({
  required CourseLevel level,
  required Set<String> solvedWordIds,
  required bool levelCompleted,
}) {
  if (levelCompleted) {
    return const [];
  }

  return level.words
      .where((word) => !solvedWordIds.contains(word.id))
      .map((word) => word.word)
      .toList()
    ..sort((left, right) {
      final byLength = right.length.compareTo(left.length);
      return byLength != 0 ? byLength : left.compareTo(right);
    });
}

/// Splits [vocabulary]'s first usable sentence around [word].
///
/// Clozing is fail-closed: while unsolved the caller cannot opt into showing
/// the answer, and every other unsolved answer still hidden in this level is
/// masked regardless of whether [word] itself is solved. Returns null when the
/// sentence has no standalone occurrence of the word to blank out.
WordCardExample? buildWordCardExample({
  required CourseLevel level,
  required TargetWord word,
  required Set<String> solvedWordIds,
  required bool levelCompleted,
  VocabularyWord? vocabulary,
}) {
  final example = vocabulary?.example.trim() ?? '';
  if (example.isEmpty) {
    return null;
  }

  final pattern =
      RegExp('\\b${RegExp.escape(word.word)}\\b', caseSensitive: false);
  final surface = pattern.firstMatch(example)?.group(0);
  if (surface == null) {
    return null;
  }

  final solved = levelCompleted || solvedWordIds.contains(word.id);
  final marked = example.replaceFirst(pattern, _clozeSentinel);
  final scrubbed = scrubAnswers(
    marked,
    unsolvedAnswers(
      level: level,
      solvedWordIds: solvedWordIds,
      levelCompleted: levelCompleted,
    ),
  );
  final parts = scrubbed.split(_clozeSentinel);

  return WordCardExample(
    before: parts.first,
    after: parts.length > 1 ? parts[1] : '',
    // Reuse the sentence's own spelling so a solved word is not re-inserted in
    // the grid's uppercase answer form ("The CAT sat" reads wrong).
    blank: solved ? surface : wordCardCloze,
    cloze: !solved,
  );
}

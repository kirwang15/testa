import 'package:flutter_test/flutter_test.dart';
import 'package:word_trail_app/models/course.dart';
import 'package:word_trail_app/models/word_card_example.dart';

TargetWord _word(String id, String answer) => TargetWord(
  id: id,
  word: answer,
  englishClue: 'clue for $answer',
  chineseClue: '$answer 的中文释义',
  start: const GridPoint(0, 0),
  direction: WordDirection.across,
  source: const VocabularySource.nce(book: 1, lesson: 1),
);

VocabularyWord _vocabulary(String id, String example) =>
    VocabularyWord.fromJson(<String, dynamic>{
      'id': id,
      'phonetic': '/tɛst/',
      'partOfSpeech': 'noun',
      'examples': <String>[example],
      'cefrLevel': 'A1',
      'rating': 'all-ages',
    });

CourseLevel _level(List<TargetWord> words) => CourseLevel(
  id: 'test-level',
  curriculumId: 'nce-1997',
  trackId: 'nce-1997-b1',
  levelNumber: 1,
  bookId: 'nce-1997-b1',
  unitId: 'nce-1997-b1',
  title: 'Test level',
  letters: const <String>['C', 'A', 'T'],
  words: words,
  rows: 5,
  cols: 5,
  rewardCoins: 10,
  perfectBonusCoins: 5,
  layoutRevision: 'r1',
);

void main() {
  test('blanks the target word while it is unsolved', () {
    final word = _word('cat', 'CAT');
    final level = _level([word]);

    final example = buildWordCardExample(
      level: level,
      word: word,
      solvedWordIds: const <String>{},
      levelCompleted: false,
      vocabulary: _vocabulary('cat', 'The cat sat on the mat.'),
    );

    expect(example, isNotNull);
    expect(example!.cloze, isTrue);
    expect(example.blank, wordCardCloze);
    expect('${example.before}${example.blank}${example.after}',
        'The ____ sat on the mat.');
  });

  test('restores the sentence spelling once the word is solved', () {
    final word = _word('cat', 'CAT');
    final level = _level([word]);

    final example = buildWordCardExample(
      level: level,
      word: word,
      solvedWordIds: const <String>{'cat'},
      levelCompleted: false,
      vocabulary: _vocabulary('cat', 'The cat sat on the mat.'),
    );

    expect(example!.cloze, isFalse);
    // The grid answer is uppercase; the sentence still reads lowercase.
    expect(example.blank, 'cat');
    expect('${example.before}${example.blank}${example.after}',
        'The cat sat on the mat.');
  });

  test('masks another unsolved answer that appears in the sentence', () {
    final cat = _word('cat', 'CAT');
    final finish = _word('finish', 'FINISH');
    final level = _level([cat, finish]);

    final unsolved = buildWordCardExample(
      level: level,
      word: cat,
      solvedWordIds: const <String>{'cat'},
      levelCompleted: false,
      vocabulary: _vocabulary(
        'cat',
        'The cat will finish the milk tonight.',
      ),
    );

    expect(unsolved!.after, isNot(contains('finish')));
    expect(unsolved.after, contains(answerScrubMask));

    final completed = buildWordCardExample(
      level: level,
      word: cat,
      solvedWordIds: const <String>{'cat', 'finish'},
      levelCompleted: true,
      vocabulary: _vocabulary(
        'cat',
        'The cat will finish the milk tonight.',
      ),
    );

    expect(completed!.after, contains('finish'));
    expect(completed.after, isNot(contains(answerScrubMask)));
  });

  test('never lets the blank reveal the answer when unsolved', () {
    final cat = _word('cat', 'CAT');
    final level = _level([cat]);
    final example = buildWordCardExample(
      level: level,
      word: cat,
      solvedWordIds: const <String>{},
      levelCompleted: false,
      vocabulary: _vocabulary('cat', 'Every cat sleeps after dinner.'),
    );

    final rendered =
        '${example!.before}${example.blank}${example.after}';
    expect(rendered.toLowerCase(), isNot(contains('cat')));
  });

  test('returns null when the sentence lacks the target word', () {
    final word = _word('cat', 'CAT');
    final level = _level([word]);

    expect(
      buildWordCardExample(
        level: level,
        word: word,
        solvedWordIds: const <String>{},
        levelCompleted: false,
        vocabulary: _vocabulary('cat', 'Thedog ran outside.'),
      ),
      isNull,
    );
  });

  test('returns null when there is no sentence', () {
    final word = _word('cat', 'CAT');
    final level = _level([word]);

    expect(
      buildWordCardExample(
        level: level,
        word: word,
        solvedWordIds: const <String>{},
        levelCompleted: false,
        vocabulary: _vocabulary('cat', ''),
      ),
      isNull,
    );
  });
}

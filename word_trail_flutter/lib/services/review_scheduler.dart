/// Spaced-repetition ladder, deliberately mirrored from the web client.
///
/// Source of truth on the web is `src/lib/review-engine.ts` (interval ladder)
/// plus `src/lib/learning-engine.ts` (mastery transitions). Keeping the two
/// clients on one schedule is the point of this file: before it existed the
/// Flutter app answered "correct" by recording nothing at all, so a word the
/// learner spelled right was never scheduled again.
library;

/// How a word was answered. Mirrors the web `ReviewOutcome`.
enum ReviewOutcome { correct, hint, wrong }

/// Mastery is a clamped integer 0-5 on both clients.
const int maxMasteryLevel = 5;

/// Web `MASTERED_WORD_LEVEL`: at or above this a word counts as mastered.
const int masteredWordLevel = 4;

const Map<int, int> _intervalDaysByMastery = <int, int>{
  0: 1,
  1: 1,
  2: 3,
  3: 7,
  4: 14,
  5: 30,
};

int clampMasteryLevel(int value) => value.clamp(0, maxMasteryLevel);

/// Days until the next review for a given mastery level: 1/1/3/7/14/30.
int reviewIntervalDays(int masteryLevel) =>
    _intervalDaysByMastery[clampMasteryLevel(masteryLevel)]!;

/// Result of applying one outcome: the new mastery and the next due date.
class ReviewSchedule {
  const ReviewSchedule({required this.masteryLevel, required this.dueAt});

  final int masteryLevel;
  final DateTime dueAt;
}

/// Applies one review outcome to [masteryLevel] and returns the new schedule.
///
/// Matches the web client outcome for outcome:
///
/// * `correct` - mastery rises by one (capped at 5) and the word comes back on
///   the rung the *new* mastery sits on, so a first clean answer returns in a
///   day and a mastered word rests for 30.
/// * `hint` - mastery is held, and the word returns one rung early (never less
///   than a day). The web client routes a hint-assisted correct answer through
///   this same branch, which is why it is not a separate "soft correct" path.
/// * `wrong` - mastery drops by one and the word returns tomorrow.
ReviewSchedule scheduleReview({
  required DateTime now,
  required int masteryLevel,
  required ReviewOutcome outcome,
}) {
  final current = clampMasteryLevel(masteryLevel);
  switch (outcome) {
    case ReviewOutcome.correct:
      final nextMastery = clampMasteryLevel(current + 1);
      return ReviewSchedule(
        masteryLevel: nextMastery,
        dueAt: now.add(Duration(days: reviewIntervalDays(nextMastery))),
      );
    case ReviewOutcome.hint:
      final interval = reviewIntervalDays(current) - 1;
      return ReviewSchedule(
        masteryLevel: current,
        dueAt: now.add(Duration(days: interval < 1 ? 1 : interval)),
      );
    case ReviewOutcome.wrong:
      return ReviewSchedule(
        masteryLevel: clampMasteryLevel(current - 1),
        dueAt: now.add(const Duration(days: 1)),
      );
  }
}

/// A hint-assisted answer is scored exactly like a hint, per the web client:
/// mastery does not advance and the word comes back early.
ReviewOutcome outcomeForCorrectAnswer({required bool softened}) =>
    softened ? ReviewOutcome.hint : ReviewOutcome.correct;

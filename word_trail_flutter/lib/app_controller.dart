import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'data/assessment_repository.dart';
import 'data/course_repository.dart';
import 'models/assessment.dart';
import 'models/course.dart';
import 'models/player_state.dart';
import 'services/local_store.dart';
import 'services/review_scheduler.dart';
import 'services/vocabulary_assessment_engine.dart';

enum StorageStatus {
  loading,
  ready,
  recovered,
  writeFailed,
  unsupportedVersion,
  contentUnavailable,
}

class AppController extends ChangeNotifier {
  AppController({
    CourseRepository? repository,
    AssessmentRepository? assessmentRepository,
    LocalStore? store,
  }) : repository = repository ?? CourseRepository(),
       assessmentRepository = assessmentRepository ?? AssessmentRepository(),
       _store = store ?? LocalStore();

  /*
   * 7 added masteryLevel/correctCount to review entries. A version 6 save is
   * read with both defaulted to 0, which is exactly the pre-ladder behaviour,
   * so old saves migrate without losing a due date.
   */
  static const storageVersion = 7;
  static const defaultCurriculumId = 'nce-1997';

  final CourseRepository repository;
  final AssessmentRepository assessmentRepository;
  final LocalStore _store;
  AssessmentBank? _assessmentBank;
  final Map<String, AssessmentBank> _assessmentBanks = {};
  VocabularyAssessmentEngine? _assessmentEngine;
  bool _assessmentPaused = false;

  StorageStatus storageStatus = StorageStatus.loading;
  Map<String, PlayerProfile> _profiles = {};
  String? _activeProfileId;

  bool get isReady => storageStatus != StorageStatus.loading;
  bool get hasProfile => activeProfile != null;
  bool get needsGettingStarted =>
      activeProfile?.tutorialProgress.phase == TutorialPhase.intro;
  bool get hasActiveTutorial =>
      activeProfile != null && !activeProfile!.tutorialProgress.isCompleted;
  TutorialProgress? get tutorialProgress => activeProfile?.tutorialProgress;
  List<PlayerProfile> get profiles => _profiles.values.toList(growable: false);
  PlayerProfile? get activeProfile => _profiles[_activeProfileId];
  AssessmentSession? get activeAssessmentSession =>
      activeProfile?.activeAssessmentSession;
  List<AssessmentSession> get assessmentHistory =>
      activeProfile?.assessmentHistory ?? const <AssessmentSession>[];
  AssessmentSession? get latestAssessmentResult =>
      assessmentHistory.isEmpty ? null : assessmentHistory.first;
  bool get isAssessmentPaused => _assessmentPaused;
  bool get isAssessmentAvailable => _assessmentBank != null;
  AssessmentQuestion? get currentAssessmentQuestion {
    final session = activeAssessmentSession;
    final engine = _assessmentEngine;
    if (session == null || session.isComplete || engine == null) return null;
    return engine.nextQuestion(session);
  }

  CurriculumCatalog get catalog => repository.catalog!;
  String get contentVersion => catalog.contentVersion;

  Curriculum get activeCurriculum {
    final requested = activeProfile?.activeCurriculumId ?? defaultCurriculumId;
    return catalog.curricula.firstWhere(
      (item) => item.id == requested,
      orElse: () => catalog.curricula.first,
    );
  }

  List<CourseTrack> get activeTracks => catalog.tracksFor(activeCurriculum.id);

  Future<void> initialize() async {
    try {
      await Future.wait([
        repository.loadCatalog(),
        assessmentRepository.loadBank().then((bank) {
          _assessmentBanks[bank.bankVersion] = bank;
        }),
        assessmentRepository.loadExpandedBank().then((bank) {
          _assessmentBanks[bank.bankVersion] = bank;
          _assessmentBank = bank;
        }),
      ]);
    } catch (_) {
      storageStatus = StorageStatus.contentUnavailable;
      notifyListeners();
      return;
    }

    final raw = await _store.read();
    if (raw == null || raw.trim().isEmpty) {
      storageStatus = StorageStatus.ready;
      notifyListeners();
      return;
    }
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final version = (json['storageVersion'] as num? ?? 0).toInt();
      if (version > storageVersion) {
        await _store.preserveFutureSave(raw);
        storageStatus = StorageStatus.unsupportedVersion;
        notifyListeners();
        return;
      }
      if (version != 3 &&
          version != 4 &&
          version != 5 &&
          version != 6 &&
          version != storageVersion) {
        throw const FormatException('Unsupported legacy Flutter save');
      }
      final rawProfiles = json['profiles'] as Map<String, dynamic>? ?? const {};
      var discardedIncompatibleAssessment = false;
      _profiles = rawProfiles.map((key, value) {
        final parsed = PlayerProfile.fromJson(value as Map<String, dynamic>);
        final activeAssessmentMatches =
            parsed.activeAssessmentSession == null ||
            _assessmentBanks.containsKey(
              parsed.activeAssessmentSession!.bankVersion,
            );
        if (!activeAssessmentMatches) {
          discardedIncompatibleAssessment = true;
        }
        final tutorialProgress = _normalizeTutorialProgress(
          parsed.tutorialProgress,
        );
        final curriculumId =
            catalog.curricula.any(
              (item) => item.id == parsed.activeCurriculumId,
            )
            ? parsed.activeCurriculumId
            : defaultCurriculumId;
        return MapEntry(
          key,
          PlayerProfile(
            id: key,
            nickname: parsed.nickname,
            ageBand: parsed.ageBand,
            uiLanguage: parsed.uiLanguage,
            clueLanguage: parsed.clueLanguage,
            createdAt: parsed.createdAt,
            activeCurriculumId: curriculumId,
            hasSeenGettingStarted:
                parsed.hasSeenGettingStarted || tutorialProgress.isCompleted,
            tutorialProgress: tutorialProgress,
            favoriteWordIds: parsed.favoriteWordIds,
            coins: parsed.coins,
            levels: parsed.levels,
            review: parsed.review,
            activeDates: parsed.activeDates,
            activeAssessmentSession: activeAssessmentMatches
                ? parsed.activeAssessmentSession
                : null,
            assessmentHistory: parsed.assessmentHistory,
          ),
        );
      });
      if (discardedIncompatibleAssessment) {
        _profiles = {};
        _activeProfileId = null;
        storageStatus = StorageStatus.contentUnavailable;
        notifyListeners();
        return;
      }
      final requestedActive = json['activeProfileId'] as String?;
      _activeProfileId = _profiles.containsKey(requestedActive)
          ? requestedActive
          : (_profiles.isEmpty ? null : _profiles.keys.first);
      storageStatus = StorageStatus.ready;
      _rebuildAssessmentEngine();
      if (version != storageVersion || discardedIncompatibleAssessment) {
        await _persist();
      }
    } catch (_) {
      _profiles = {};
      _activeProfileId = null;
      storageStatus = StorageStatus.recovered;
    }
    notifyListeners();
  }

  void createProfile({
    required String nickname,
    required AgeBand ageBand,
    required UiLanguage uiLanguage,
  }) {
    final now = DateTime.now();
    final id = 'profile-${now.microsecondsSinceEpoch}';
    final cleanNickname = nickname.trim().isEmpty
        ? 'Explorer'
        : nickname.trim();
    _profiles = {
      ..._profiles,
      id: PlayerProfile(
        id: id,
        nickname: cleanNickname.substring(0, cleanNickname.length.clamp(0, 18)),
        ageBand: ageBand,
        uiLanguage: uiLanguage,
        clueLanguage: UiLanguage.english,
        createdAt: now,
        hasSeenGettingStarted: false,
        tutorialProgress: const TutorialProgress.newPlayer(),
      ),
    };
    _activeProfileId = id;
    storageStatus = StorageStatus.ready;
    _commit();
  }

  void switchProfile(String id) {
    if (!_profiles.containsKey(id) || id == _activeProfileId) return;
    _activeProfileId = id;
    _assessmentPaused = false;
    _rebuildAssessmentEngine();
    _commit();
  }

  void selectCurriculum(String curriculumId) {
    final profile = activeProfile;
    if (profile == null || profile.activeCurriculumId == curriculumId) return;
    catalog.curriculum(curriculumId);
    _replaceActive(profile.copyWith(activeCurriculumId: curriculumId));
  }

  void beginTutorial() {
    final profile = activeProfile;
    if (profile == null ||
        profile.tutorialProgress.phase != TutorialPhase.intro) {
      return;
    }
    _replaceActive(
      profile.copyWith(
        tutorialProgress: profile.tutorialProgress.copyWith(
          phase: TutorialPhase.home,
        ),
      ),
    );
  }

  void setTutorialPhase(TutorialPhase phase, {String? levelId}) {
    final profile = activeProfile;
    if (profile == null || profile.tutorialProgress.isCompleted) return;
    final current = profile.tutorialProgress;
    if (phase.index != current.phase.index + 1) return;
    _replaceActive(
      profile.copyWith(
        hasSeenGettingStarted: phase == TutorialPhase.completed,
        tutorialProgress: current.copyWith(phase: phase, levelId: levelId),
      ),
    );
  }

  bool isFavorite(String wordId) =>
      activeProfile?.favoriteWordIds.contains(wordId) ?? false;

  void toggleFavorite(String wordId) {
    final profile = activeProfile;
    if (profile == null) return;
    final favorites = Set<String>.of(profile.favoriteWordIds);
    favorites.contains(wordId)
        ? favorites.remove(wordId)
        : favorites.add(wordId);
    _replaceActive(profile.copyWith(favoriteWordIds: favorites));
  }

  Future<void> startAssessment(AssessmentAnchor anchor) async {
    final profile = activeProfile;
    if (profile == null) return;
    final bank =
        _assessmentBank ?? await assessmentRepository.loadExpandedBank();
    _assessmentBank = bank;
    _assessmentBanks[bank.bankVersion] = bank;
    final startedAt = DateTime.now();
    _assessmentEngine = VocabularyAssessmentEngine(
      bank: bank,
      seed: startedAt.microsecondsSinceEpoch,
      previouslyExposedLemmaIds: _previouslyExposedLemmaIds(bank),
    );
    _assessmentPaused = false;
    _replaceActive(
      profile.copyWith(
        activeAssessmentSession: _assessmentEngine!.start(
          anchor,
          startedAt: startedAt,
        ),
      ),
    );
  }

  AssessmentStep submitAssessmentAnswer(AssessmentAnswer answer) {
    final profile = activeProfile;
    final session = profile?.activeAssessmentSession;
    final engine = _assessmentEngine;
    final question = currentAssessmentQuestion;
    if (profile == null ||
        session == null ||
        engine == null ||
        question == null) {
      throw StateError('No active assessment question');
    }
    final step = engine.submit(session, question, answer);
    if (step.session.isComplete) {
      _replaceActive(
        profile.copyWith(
          clearActiveAssessmentSession: true,
          assessmentHistory: <AssessmentSession>[
            step.session,
            ...profile.assessmentHistory,
          ].take(10).toList(growable: false),
        ),
      );
    } else {
      _replaceActive(profile.copyWith(activeAssessmentSession: step.session));
    }
    return step;
  }

  void pauseAssessment() {
    if (activeAssessmentSession == null || _assessmentPaused) return;
    _assessmentPaused = true;
    _commit();
  }

  void resumeAssessment() {
    if (activeAssessmentSession == null || !_assessmentPaused) return;
    _assessmentPaused = false;
    notifyListeners();
  }

  void abandonAssessment() {
    final profile = activeProfile;
    if (profile?.activeAssessmentSession == null) return;
    _assessmentPaused = false;
    _replaceActive(profile!.copyWith(clearActiveAssessmentSession: true));
  }

  void updatePreferences({
    UiLanguage? uiLanguage,
    UiLanguage? clueLanguage,
    AgeBand? ageBand,
  }) {
    final profile = activeProfile;
    if (profile == null) return;
    _replaceActive(
      profile.copyWith(
        uiLanguage: uiLanguage,
        clueLanguage: clueLanguage,
        ageBand: ageBand,
      ),
    );
  }

  LevelProgress progressFor(String levelId) =>
      activeProfile?.levels[levelId] ?? const LevelProgress();

  int get completedLevelCount =>
      activeProfile?.levels.values.where((item) => item.completed).length ?? 0;

  int completedInCurriculum(String curriculumId) {
    final ids = catalog
        .levelsForCurriculum(curriculumId)
        .map((entry) => entry.id)
        .toSet();
    return activeProfile?.levels.entries
            .where((entry) => ids.contains(entry.key) && entry.value.completed)
            .length ??
        0;
  }

  int completedInTrack(String trackId) {
    final ids = catalog
        .levelsForTrack(trackId)
        .map((entry) => entry.id)
        .toSet();
    return activeProfile?.levels.entries
            .where((entry) => ids.contains(entry.key) && entry.value.completed)
            .length ??
        0;
  }

  int completedInBook(int book) => completedInTrack('nce-1997-b$book');

  int get dueReviewCount {
    final now = DateTime.now();
    return activeProfile?.review.values
            .where((item) => item.isDue(now) && _canReview(item))
            .length ??
        0;
  }

  int get learnedWordCount {
    final profile = activeProfile;
    if (profile == null) return 0;
    return <String>{
      ...profile.favoriteWordIds,
      for (final progress in profile.levels.values) ...progress.solvedWordIds,
    }.length;
  }

  List<ReviewDebt> get dueReviewItems {
    final now = DateTime.now();
    final items =
        activeProfile?.review.values
            .where((item) => item.isDue(now) && _canReview(item))
            .toList(growable: false) ??
        [];
    items.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return items;
  }

  List<CatalogLevel> accessibleLevelsFor(String curriculumId) => catalog
      .levelsForCurriculum(curriculumId)
      .where((entry) => canAccessLevel(entry.id))
      .toList(growable: false);

  String get continueLevelId {
    final levels = accessibleLevelsFor(activeCurriculum.id);
    if (levels.isEmpty) {
      throw StateError('No accessible levels in ${activeCurriculum.id}');
    }
    final profile = activeProfile;
    return levels
        .firstWhere(
          (entry) => !(profile?.levels[entry.id]?.completed ?? false),
          orElse: () => levels.last,
        )
        .id;
  }

  bool canAccessBook(int book) =>
      book <= (activeProfile?.ageBand.maxBook ?? AgeBand.allAges.maxBook);

  bool canAccessTrack(String trackId) {
    final track = catalog.track(trackId);
    if (track.curriculumId != defaultCurriculumId) return true;
    return track.order <=
        (activeProfile?.ageBand.maxBook ?? AgeBand.allAges.maxBook);
  }

  bool canAccessLevel(String id) {
    final entry = catalog.level(id);
    return canAccessTrack(entry.trackId) &&
        (activeProfile?.ageBand ?? AgeBand.allAges).canAccessRating(
          entry.rating,
        );
  }

  String? nextLevelId(CourseLevel level) {
    final levels = catalog.levelsForCurriculum(level.curriculumId);
    final index = levels.indexWhere((entry) => entry.id == level.id);
    if (index < 0) return null;
    for (final entry in levels.skip(index + 1)) {
      if (canAccessLevel(entry.id)) return entry.id;
    }
    return null;
  }

  bool _canReview(ReviewDebt item) {
    try {
      return canAccessLevel(item.levelId);
    } on ArgumentError {
      return false;
    }
  }

  void beginAttempt(String levelId) {
    final profile = activeProfile;
    if (profile == null) return;
    final levels = Map<String, LevelProgress>.of(profile.levels);
    final current = levels[levelId] ?? const LevelProgress();
    levels[levelId] = current.copyWith(attemptCount: current.attemptCount + 1);
    _replaceActive(
      profile.copyWith(
        levels: levels,
        activeDates: {...profile.activeDates, _dayKey(DateTime.now())},
      ),
    );
  }

  void recordCorrect({
    required String levelId,
    required String wordId,
    required bool firstTry,
  }) {
    final profile = activeProfile;
    if (profile == null) return;
    final levels = Map<String, LevelProgress>.of(profile.levels);
    final current = levels[levelId] ?? const LevelProgress();
    final wasSolved = current.solvedWordIds.contains(wordId);
    levels[levelId] = current.copyWith(
      solvedWordIds: {...current.solvedWordIds, wordId},
      firstTryCorrect:
          current.firstTryCorrect + (!wasSolved && firstTry ? 1 : 0),
    );
    /*
     * A correct answer feeds the spaced-repetition ladder. Skipping this was
     * the gap against the web client: solved words never came back, so the
     * only things ever reviewed were the ones the learner already failed.
     *
     * The softened flag is derived here rather than passed in by the caller,
     * exactly as the web `applyWordSubmission` derives it from
     * `wordReceivedHint(...)`. One source of truth means a screen cannot
     * forget it.
     */
    final review = _scheduleReview(
      profile.review,
      levelId: levelId,
      wordId: wordId,
      outcome: outcomeForCorrectAnswer(
        softened: current.hintedWordIds.contains(wordId),
      ),
      // A hinted solve still counts as a correct answer; only mastery is held.
      countsAsCorrect: true,
    );
    _replaceActive(profile.copyWith(levels: levels, review: review));
  }

  /// Whether [wordId] has had a letter revealed by a hint in [levelId].
  bool wordReceivedHint(String levelId, String wordId) =>
      activeProfile?.levels[levelId]?.hintedWordIds.contains(wordId) ?? false;

  void recordWrong({required String levelId, required String wordId}) {
    final profile = activeProfile;
    if (profile == null) return;
    final levels = Map<String, LevelProgress>.of(profile.levels);
    final current = levels[levelId] ?? const LevelProgress();
    levels[levelId] = current.copyWith(
      wrongAttempts: current.wrongAttempts + 1,
    );
    final review = _scheduleReview(
      profile.review,
      levelId: levelId,
      wordId: wordId,
      outcome: ReviewOutcome.wrong,
    );
    _replaceActive(profile.copyWith(levels: levels, review: review));
  }

  void recordHint({required String levelId, required String wordId}) {
    final profile = activeProfile;
    if (profile == null) return;
    final levels = Map<String, LevelProgress>.of(profile.levels);
    final current = levels[levelId] ?? const LevelProgress();
    levels[levelId] = current.copyWith(
      hintCount: current.hintCount + 1,
      hintedWordIds: {...current.hintedWordIds, wordId},
    );
    /*
     * Web parity: `updateWordProgressAfterHint` only reschedules a word that
     * already has history. A word that was hinted but never actually answered
     * must not manufacture review debt, or abandoning a level would fill the
     * review queue with words the learner never attempted.
     */
    final previous = profile.review[wordId];
    final hasHistory =
        previous != null &&
        (previous.correctCount > 0 || previous.masteryLevel > 0);
    final review = hasHistory
        ? _scheduleReview(
            profile.review,
            levelId: levelId,
            wordId: wordId,
            outcome: ReviewOutcome.hint,
          )
        : profile.review;
    _replaceActive(profile.copyWith(levels: levels, review: review));
  }

  /// Applies one outcome to a word's review entry, creating it if needed.
  ///
  /// [countsAsCorrect] defaults to "the ladder was advanced by a clean correct
  /// answer". A hint-assisted correct answer must override it to `true`: the
  /// web engine routes it through `markWordCorrect(..., {softened: true})`,
  /// which still tallies `correctCount` and only holds `masteryLevel` back.
  /// Without the override a softened solve would look like a word with no
  /// history, and a later hint would decline to reschedule it.
  Map<String, ReviewDebt> _scheduleReview(
    Map<String, ReviewDebt> review, {
    required String levelId,
    required String wordId,
    required ReviewOutcome outcome,
    bool? countsAsCorrect,
  }) {
    final previous = review[wordId];
    final schedule = scheduleReview(
      now: DateTime.now(),
      masteryLevel: previous?.masteryLevel ?? 0,
      outcome: outcome,
    );
    final next = Map<String, ReviewDebt>.of(review);
    next[wordId] = ReviewDebt(
      wordId: wordId,
      levelId: levelId,
      dueAt: schedule.dueAt,
      masteryLevel: schedule.masteryLevel,
      correctCount:
          (previous?.correctCount ?? 0) +
          ((countsAsCorrect ?? outcome == ReviewOutcome.correct) ? 1 : 0),
      wrongCount:
          (previous?.wrongCount ?? 0) +
          (outcome == ReviewOutcome.wrong ? 1 : 0),
      hintCount:
          (previous?.hintCount ?? 0) + (outcome == ReviewOutcome.hint ? 1 : 0),
    );
    return next;
  }

  void completeLevel(CourseLevel level) {
    final profile = activeProfile;
    if (profile == null) return;
    final levels = Map<String, LevelProgress>.of(profile.levels);
    final current = levels[level.id] ?? const LevelProgress();
    final stars =
        1 +
        (current.hintCount == 0 ? 1 : 0) +
        (current.wrongAttempts == 0 ? 1 : 0);
    final earnsReward = !current.rewardClaimed;
    levels[level.id] = current.copyWith(
      completed: true,
      rewardClaimed: true,
      bestStars: current.bestStars > stars ? current.bestStars : stars,
    );
    _replaceActive(
      profile.copyWith(
        levels: levels,
        coins:
            profile.coins +
            (earnsReward
                ? level.rewardCoins + (stars == 3 ? level.perfectBonusCoins : 0)
                : 0),
      ),
    );
  }

  /// Spelled correctly in `/review`. Mastery advances and the word moves out
  /// along the ladder rather than being dropped: deleting it (the old
  /// behaviour) meant a word left review forever after one success.
  void completeReview(String wordId) {
    final profile = activeProfile;
    final debt = profile?.review[wordId];
    if (profile == null || debt == null) return;
    _replaceActive(
      profile.copyWith(
        review: _scheduleReview(
          profile.review,
          levelId: debt.levelId,
          wordId: wordId,
          outcome: ReviewOutcome.correct,
        ),
      ),
    );
  }

  /// Missed inside `/review`. Mastery drops, but the due date is left alone on
  /// purpose so the word stays in today's queue until it is spelled right.
  void recordReviewMistake(String wordId) {
    final profile = activeProfile;
    final debt = profile?.review[wordId];
    if (profile == null || debt == null) return;
    final schedule = scheduleReview(
      now: debt.dueAt,
      masteryLevel: debt.masteryLevel,
      outcome: ReviewOutcome.wrong,
    );
    final review = Map<String, ReviewDebt>.of(profile.review);
    review[wordId] = debt.copyWith(
      masteryLevel: schedule.masteryLevel,
      wrongCount: debt.wrongCount + 1,
    );
    _replaceActive(profile.copyWith(review: review));
  }

  Future<void> resetActiveProfile() async {
    final profile = activeProfile;
    if (profile == null) return;
    _replaceActive(
      PlayerProfile(
        id: profile.id,
        nickname: profile.nickname,
        ageBand: profile.ageBand,
        uiLanguage: profile.uiLanguage,
        clueLanguage: profile.clueLanguage,
        createdAt: profile.createdAt,
        activeCurriculumId: profile.activeCurriculumId,
        hasSeenGettingStarted: profile.hasSeenGettingStarted,
        tutorialProgress: profile.tutorialProgress,
        favoriteWordIds: profile.favoriteWordIds,
      ),
    );
  }

  void _replaceActive(PlayerProfile profile) {
    _profiles = {..._profiles, profile.id: profile};
    _commit();
  }

  void _rebuildAssessmentEngine() {
    final session = activeAssessmentSession;
    final bank = session == null ? null : _assessmentBanks[session.bankVersion];
    if (bank == null || session == null) {
      _assessmentEngine = null;
      return;
    }
    _assessmentEngine = VocabularyAssessmentEngine(
      bank: bank,
      seed: session.startedAt.microsecondsSinceEpoch,
      previouslyExposedLemmaIds: _previouslyExposedLemmaIds(bank),
    );
  }

  TutorialProgress _normalizeTutorialProgress(TutorialProgress progress) {
    if (progress.isCompleted) return const TutorialProgress.completed();
    if (progress.levelId != TutorialProgress.defaultLevelId) {
      return progress.copyWith(levelId: TutorialProgress.defaultLevelId);
    }
    try {
      catalog.level(progress.levelId);
      return progress;
    } on ArgumentError {
      return progress.copyWith(levelId: TutorialProgress.defaultLevelId);
    }
  }

  Set<String> _previouslyExposedLemmaIds(AssessmentBank bank) {
    final wordIds =
        activeProfile?.levels.entries
            .expand((entry) => entry.value.solvedWordIds)
            .toSet() ??
        const <String>{};
    return bank.realItems
        .where(
          (item) => wordIds.any(
            (wordId) =>
                wordId.endsWith('-${item.spelling}') ||
                wordId.contains('-${item.spelling}-'),
          ),
        )
        .map((item) => item.lemmaId)
        .toSet();
  }

  void _commit() {
    notifyListeners();
    if (storageStatus == StorageStatus.unsupportedVersion) return;
    unawaited(_persist());
  }

  Future<void> _persist() async {
    final result = await _store.write(
      jsonEncode({
        'storageVersion': storageVersion,
        'contentVersion': contentVersion,
        'activeProfileId': _activeProfileId,
        'profiles': _profiles.map(
          (key, value) => MapEntry(key, value.toJson()),
        ),
      }),
    );
    if (!result && storageStatus != StorageStatus.writeFailed) {
      storageStatus = StorageStatus.writeFailed;
      notifyListeners();
    } else if (result && storageStatus == StorageStatus.writeFailed) {
      storageStatus = StorageStatus.ready;
      notifyListeners();
    }
  }

  static String _dayKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

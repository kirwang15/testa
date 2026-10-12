# Dual-track development

Word Trail ships **two client codebases** from **one content source**. Every
change to presentation, learning logic, save shape, or copy has to land in both
clients in the same commit. Nothing enforces this automatically, so this page is
the contract.

## The two clients

| | Web | Mobile |
| --- | --- | --- |
| Package | `word-trail-mvp` (repo root) | `word_trail_app` (`word_trail_flutter/`) |
| Stack | Next.js 16, React 19, TypeScript, Tailwind, Zustand | Flutter, Dart 3.11, `ChangeNotifier` |
| Source | `app/`, `components/`, `lib/`, `src/lib/`, `store/` | `word_trail_flutter/lib/` |
| Runs in | Browser (installable, offline-capable) | Android **and** iOS |
| Build | `npm run build` | `npm run build:android-apk` |

Ship targets are therefore **three** (Web / Android / iOS) across **two**
codebases. There is no HTML source tree: `app/` and `components/` contain only
`.tsx`.

## Shared automatically — do not hand-sync

The content layer is generated once into both consumers:

- `npm run generate:content-runtime` writes `public/content/runtime/**` (Web) and
  `word_trail_flutter/assets/content/**` (mobile) from the same source, keyed by
  a single `contentVersion`. **Never hand-edit either output tree; they are
  gitignored build products.**
- `npm run generate:assessment` writes the assessment bank plus parity fixtures,
  and `scripts/check-assessment-bank.cjs` asserts the fixtures equal
  deterministic policy execution.

If you change content, run the generator. The two sides cannot drift because
neither side owns its own copy.

## Not shared — hand-sync required

There is **no automated parity check** for client logic. This table is current
as of 2026-10-02; update it whenever either side moves.

| Concern | Web | Mobile |
| --- | --- | --- |
| App state, profiles | `store/gameStore.ts` (563 lines) | `lib/app_controller.dart` (663 lines) |
| Persistence | `lib/storage.ts`, `lib/profile-state.ts`, `lib/progress.ts` | `lib/services/local_store.dart`, `lib/models/player_state.dart` |
| Copy / i18n | `lib/i18n.ts`, `lib/level-i18n.ts`, `lib/review-i18n.ts`, `lib/assessment-i18n.ts` | `lib/l10n/app_strings.dart` |
| Word card presentation | `lib/word-card-presentation.ts` | `lib/models/word_card_example.dart` |
| Game screen | `components/LevelGame.tsx`, `components/WordSlots.tsx` | `lib/screens/game_screen.dart` |
| Assessment engine | `lib/web-assessment.ts` | `lib/services/vocabulary_assessment_engine.dart` |
| Review queue | `lib/review-queue.ts`, `src/lib/review-engine.ts` | `lib/app_controller.dart` (`dueReviewItems`) + `lib/screens/review_screen.dart` |
| Content loading | `lib/content-runtime.ts`, `lib/runtime-registry.ts` | `lib/data/course_repository.dart` |

### The parity rule

A change belongs on **both** tracks when it touches any of:

- visible copy or a new `game.*` string key (add it to `level-i18n.ts` *and*
  `app_strings.dart`, both languages);
- how a word, clue, or example sentence is rendered — including any answer
  masking or cloze behaviour;
- save shape, migration, or recovery semantics;
- mastery, review scheduling, or hint pacing.

Before touching one side, grep the other for the same concept. `libs do not
guess themselves into place`.

## Offline parity (added 2026-10-02)

The web client became installable and offline-capable via `public/manifest.json`
and `public/sw.js`. Cache layout:

- `wt-shell-v1` — HTML routes, `.rsc` payloads, hashed `/_next/static/*` assets.
- `wt-content-<contentVersion>` — answer-bearing runtime bundles. Bundle URLs
  carry no hash, so **the cache name is the only freshness guarantee**; it
  rotates with `contentVersion` and the old cache is dropped on activate.

`/content/runtime/manifest.json` itself is served **network-first**. If it were
cached-first, the content version could never change and stale curricula would
be served forever. The registrar also posts `refresh-content` once per load so
the worker re-reads the version without waiting to be replaced.

Service worker caches are browser-local. This does not weaken
`scripts/check-bundle-boundaries.cjs`, which governs what the server puts into
HTML/RSC/initial JS.

## Known gaps

1. **`flutter test` does not run on this machine.** The installed SDK ships
   `bin/cache/artifacts/engine/darwin-x64/flutter_tester` while the host is
   arm64, so every test load fails with
   `Unable to connect to flutter_tester process`. `flutter analyze` and
   `flutter build` work. Fix by installing the arm64 Flutter SDK. Until then,
   `npm run verify` reports this instead of silently passing.
2. **iOS has never been built.** `ios/` is fully populated but no script builds
   it. Treat it as unverified.
3. **`next.config.ts` pins `cpus: 1` and `workerThreads: false`.** With the
   default fan-out, prerendering the 800 level routes aborts on this machine
   with `connect ECONNREFUSED .../broker.sock`. Serialising costs about 70
   seconds and removes the dependency on that socket. Delete the block if your
   environment does not need it.
   `PROFILED_PROGRESS_STORAGE_VERSION = 4` with migration and read-only
   recovery; `player_state.dart` has only an inner `TutorialProgress.version`
   and no top-level save version. A future mobile save-shape change has no
   migration path.
4. **`wordbook_screen.dart` is mobile-only** — the web client has no wordbook
   page, so nothing there has a counterpart to keep in step.

## Working loop

```bash
npm run verify     # content, web tests, typecheck, build, boundaries, dart analyze
npm run ship       # verify + Flutter APK + APK gate
```

`ship` is the one to run when a change is done. It produces a gate-checked APK
under 50,000,000 bytes containing only `armeabi-v7a` and `arm64-v8a`. Budget a
few extra minutes for `ship` over `verify`: that is the APK build.

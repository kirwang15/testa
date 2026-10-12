# Public release readiness

This project is currently cleared for **private friend demos only**. Friend demo
QA proves the interface works; it does not prove content rights or suitability.
Everything below is a gate for any public or commercial release.

## Current status

| Gate | Owner | Status |
| --- | --- | --- |
| Automated content and layout gates | CI | Passing |
| Internal review terms kept out of user copy | automated test | Passing (`tests/i18n.test.ts`) |
| Human semantic and age review | human reviewer | **Not started** |
| Content redistribution rights | product owner | **Not obtained** |
| Production Android signing | product owner | **Not configured** (debug keystore in use) |

The repository does not claim that human review happened. Do not describe the
course as official, licensed, or fully human-reviewed until the rows above flip.

## 1. Human semantic and age review

Automated validation proves structure, not intended textbook sense, child
suitability, or permission to redistribute.

1. Use the [human review sheet](content-authoring.md#human-review-sheet) for every
   demo word: sense, part of speech, phonetic form, clue/meaning alignment,
   example grammar and age suitability, Book/Lesson mapping, rating.
2. Record reviewer, date, content version, and decision **outside** the generated
   files. Only a human reviewer may set `reviewStatus: "human-reviewed"`.
3. Only then may a level leave `automated-beta`. Promotion is never a side effect
   of a passing test run.

Scope: 800 formal levels plus the 25 hidden Legacy bundles.

## 2. Content redistribution rights

- NCE words are mapped against a reference-only local snapshot. Checked-in
  provenance records `licenseStatus`, and several entries are
  `unknown-reference-only`. That status does not grant redistribution.
- Clues and examples are locally authored. Confirm no copied textbook sentence
  remains before release.
- Update [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) with the final
  license position for every source actually shipped.

## 3. Production Android signing

`word_trail_flutter/android/app/build.gradle` currently declares no
`signingConfig`, so release builds fall back to the debug keystore. Before
distribution:

1. Create a protected production keystore and keep it out of the repository.
2. Wire `signingConfigs.release` plus `buildTypes.release.signingConfig`.
3. Never commit `keyAlias`, `keyPassword`, or `storePassword`; read them from
   environment variables or `key.properties` excluded by `.gitignore`.
4. Re-run `npm run build:android-apk` and `npm run check:android-apk`.

## 4. Automated gate

Run before every release candidate:

```bash
npm test
npm run typecheck
npm run build
npm run test:e2e
npm audit
git diff --check
npm run build:android-apk
cd word_trail_flutter && flutter test
```

`git diff --check` is part of the gate: whitespace or conflict-marker noise must
not reach a release branch.

The Flutter suite reads `assets/content/assessment/bank-v1.json` straight off
disk, so it needs the tracked assessment bundle to be present. Regenerate it
with `npm run generate:assessment` only when the assessment bank itself changes;
it is deliberately not part of the routine content generation.

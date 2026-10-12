# Local save migration v4

The store key is `word-trail-mvp-progress`. The current version is **4**, defined
by `PROFILED_PROGRESS_STORAGE_VERSION` in `lib/profile-state.ts` and re-exported
as `GAME_STORAGE_VERSION` in `lib/storage.ts`. Version 4 separates profiles,
binds progress to the generated content version, and carries per-profile
tutorial state.

## Supported inputs

- v1 flat progress: migrated into one local profile and Legacy-compatible ids.
- v2 profile envelope: normalized per profile; existing users are not forced back through onboarding.
- v3: validated and normalized without changing the profile key identity. Missing
  tutorial state is treated as already completed, never as a new first run.
- v4: validated and normalized without changing the profile key identity.
- malformed JSON or malformed legacy object: recovered into a safe profile with a visible recovery state.

Migration is idempotent. Profile map keys are authoritative if an embedded profile id conflicts, preventing two learners from being merged.

### v3 → v4

Version 4 adds `PlayerProfile.tutorialProgress` (see `lib/tutorial-progress.ts`):

```ts
type TutorialProgress = {
  version: 1;
  status: "in-progress" | "completed";
  phase: TutorialPhase;
  tutorialLevelId: string;
  firstWordDetailSeen: boolean;
  collapsed: boolean;
};
```

Upgrading rules that matter:

- A profile persisted before v4 has no tutorial state. `normalizeTutorialProgress`
  is called with `missing: "legacy"`, which marks the tutorial **completed** so an
  existing learner is never pushed through the first-run coaching again.
- A brand-new profile uses `missing: "fresh"` and starts at phase `intro`.
- A tutorial record whose `version` is not `1` is discarded and replaced by the
  caller's fallback rather than partially trusted.
- `onboardingCompleted` still governs whether the learner is sent to
  `/onboarding`; tutorial phases only drive in-app coaching after that.

## Fail-closed behavior

If the outer version, inner version, or flat save reports a future version, or if envelope versions conflict:

1. Preserve the original raw save.
2. Enter `unsupported-version` read-only recovery.
3. Block mutations and replacement writes.
4. Let the learner inspect the app without silently downgrading data.

Read/parse/quota/private-mode failures are caught. A failed write sets a visible non-blocking state so the user is not told progress was safely saved when it was not.

## Content revisions

Formal content uses `nce-1997-*` ids and a deterministic `contentVersion`. A layout revision change clears coordinate-based hint state while retaining completion history, coins, stars, mastery, and word outcomes. Recognized old and Legacy references are upgraded; unknown references are quarantined rather than relabeled.

## Manual recovery check

Before a release that changes persistence:

1. Back up a real browser save.
2. Open the new build and confirm the active profile and progress.
3. Confirm profile switching does not share coins, levels, preferences, or word progress.
4. Simulate malformed JSON, a quota write error, and a future version.
5. Refresh after each case and verify the original future-version payload was not overwritten.
6. Upgrade a v3 save and confirm the learner is **not** shown the first-run tutorial, while a fresh install is.

Automated coverage lives in `tests/profile-state.test.ts`, `tests/game-store-safety.test.ts`, and `tests/tutorial-progress.test.ts`.

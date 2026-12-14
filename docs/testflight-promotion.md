# TestFlight Promotion

Every trunk push uploads WordPress and Jetpack to the **internal** TestFlight group (`build_and_upload_app_for_testflight` in `fastlane/lanes/build.rb`). This covers promoting those builds to external TestFlight groups:

```
per-commit  →  internal TestFlight
daily 00:00 →  first build of a new version  →  Nightly Beta Testers   (automatic warm-up)
weekly      →  a developer picks a trunk build  →  public beta          (human-chosen)
```

Each promotion is a metadata-only App Store Connect call that adds an existing build to an external group — no rebuild.

## Daily: new version → nightly (Beta App Review warm-up)

`promote_nightly_build` (via `.buildkite/promote-nightly.yml`) checks each app for the newest marketing version. If an app already has a non-expired build in or past Beta App Review (`WAITING_FOR_REVIEW`, `IN_REVIEW`, or `APPROVED`) for that version, it does nothing. Otherwise, it submits a processed build of that version (preferring the newest build whose trunk CI passed) to **Nightly Beta Testers** so Apple's first-of-version Beta App Review clears ahead of the weekly public beta pick.

## Weekly: a trunk build → public beta

`.buildkite/promote-testflight.yml` runs three steps:

1. **Gather** (`gather_testflight_candidates`) lists the newest `VALID` builds of the highest marketing version, newest first, each with its CI result. A build whose CI failed is still listed; the developer decides. It uploads a **block step** with those builds as a dropdown, with none preselected, and posts the list to `#build-and-ship`.
2. **Choose** — the Slack message links to the block step's unblock dialog, where a developer picks a build.
3. **Promote** (`promote_build`) distributes the chosen build to the public beta group for both apps. If another build of the same marketing version (such as a nightly warm-up build) is still in Beta App Review, `promote_build` expires it first so the hand-picked build takes priority. Testers see the fixed release note text (`fastlane/static_release_notes/`) as "What to Test".

Both apps share a build code, so one selection promotes both. That's guaranteed, not incidental: the per-commit build (`build_and_upload_app_for_testflight`) resolves the marketing version jointly across WordPress and Jetpack — the higher of the two apps' App Store Connect states — so an approval landing on one app before the other can't drift their build codes apart.

## Safety

Every lane refuses to run anywhere but **`trunk`** — including the weekly `gather_testflight_candidates`, which bails before it reads App Store Connect or opens a picker. Run from any other branch, or locally, they fail immediately — an off-trunk promotion is a mistake. The schedules only run on `trunk` regardless, so the guard is a backstop against a stray manual run.

## Buildkite setup

The pipeline files live in the repo; the schedules that run them are managed in Terraform as `buildkite_pipeline_schedule` resources on the existing `wordpress-ios` pipeline. The trampoline uploads `.buildkite/${PIPELINE:-pipeline.yml}`, so a schedule selects its file with `env = { PIPELINE = "promote-nightly.yml" }` or `env = { PIPELINE = "promote-testflight.yml" }`.

- **Nightly warm-up** — cron `0 0 * * *`, branch `trunk`.
- **Public** — weekly on `trunk`; its cron is the cadence knob.

No new secrets or queues — the steps reuse the existing App Store Connect API key, Slack webhook, and Buildkite token, and run on the `mac` queue.

## Configuration

All constants are in `fastlane/lanes/promote.rb`:

| What | Where |
| --- | --- |
| Cadence | the Buildkite schedule (cron) |
| Candidates shown | `PROMOTION_CANDIDATE_LIMIT` |
| Beta group names | `NIGHTLY_BETA_GROUP_NAME`, `WORDPRESS_PUBLIC_BETA_GROUPS`, `JETPACK_PUBLIC_BETA_GROUPS` |
| Who Slack mentions | `RELEASE_MANAGERS` |

## Manual promotion

These lanes only run on `trunk`, so a manual promotion means triggering the relevant Buildkite pipeline on `trunk` (set `PIPELINE=promote-nightly.yml` or `PIPELINE=promote-testflight.yml` — see [Buildkite setup](#buildkite-setup)), not running fastlane locally. A local invocation refuses to run, by design.

## Caveats

- The weekly list takes every processed build of the highest marketing version, so while a release is in flight it can include `release/*` builds. Those show no commit and "CI result unknown".
- **Reader** isn't promoted — excluded from the internal builds while its App Store archive is broken (#25321).
- An un-actioned weekly promotion stays blocked in Buildkite until cancelled; the next week's build doesn't clear it.
- A promotion runs **per app** — WordPress and Jetpack are distributed independently (`distribute_build_to_apps`). If one succeeds and the other fails (a renamed beta group, a transient App Store Connect error), the lane reports the per-app result to Slack and exits non-zero, but the app that already succeeded **stays distributed** — there's no rollback. The two stay apart until the promotion is re-triggered by hand. Re-promotion is idempotent — an already-distributed build isn't re-submitted for review or re-notified — so re-running after a partial failure is safe.
- App Store Connect allows only **one build per train** (marketing version) in beta review at a time. The unattended **nightly** job checks for an existing `WAITING_FOR_REVIEW`, `IN_REVIEW`, or `APPROVED` submission per app before submitting (and treats a concurrent *"already in beta review"* error as a non-fatal skip), so it never cancels an in-flight review. The human-picked **weekly public** lane takes priority: before calling `upload_to_testflight`, it expires any *other* build of the same version currently in `WAITING_FOR_REVIEW` or `IN_REVIEW` (leaving the chosen build itself untouched so retries and same-build picks stay idempotent). If a competing build still slips in concurrently, it is treated as a non-fatal skip and Slack mentions `RELEASE_MANAGERS`.

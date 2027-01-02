# Build & environment-config guide

This covers the four ways this app actually gets built, and specifically how
`lib/config/infra_config.dart` and `lib/firebase_options.dart` (the two
files that point this app at a real GCP/Firebase project) get kept in sync.
For everyday Flutter commands (`flutter test`, `dart format`, architecture)
see `AGENTS.md` and `.claude/technical-lld.md`. This file is about *which environment* a build talks to and
*how that gets there*.

## Decision table

| I want to... | Use |
|---|---|
| Build/run against whatever's already committed, no infra changed | [1. Local, no script](#1-local-build---no-script) |
| Refresh config after a bucket/key rotation, *same* GCP project | [2. Local, routine sync](#2-local-build---routine-sync-same-project) |
| Point this checkout at a *different* GCP project (QA, a new deploy) | [3. Local, environment move](#3-local-build---environment-move) |
| Test every change, or release the app to Google Play | [4. Pipeline](#4-pipeline-github-actions) |

## Prerequisites

- Flutter 3.44+ with Dart 3.12+ (`flutter --version` should work). The
  committed dependencies require these minimums; Flutter 3.41 / Dart 3.11
  cannot resolve them. Verified locally with Flutter 3.47.7 / Dart 3.13.5.
- For cases 2-3: [`gcloud`](https://cloud.google.com/sdk/docs/install), authenticated (`gcloud auth login`) as an account with at least read access on the target GCP project
- For case 3 only: FlutterFire CLI + Firebase CLI:
  ```
  npm install -g firebase-tools
  firebase login
  dart pub global activate flutterfire_cli
  ```
  (`tool/generate_infra_config.sh` checks for `flutterfire` and fails with
  this exact instruction if it's missing, rather than failing confusingly
  later.)

---

## 1. Local build - no script

The common case: you're working on the app, nothing about GCP/Firebase
infra changed, and `lib/config/infra_config.dart` /
`lib/firebase_options.dart` as currently committed are already correct.

```
flutter pub get
flutter run
```

No GCP credentials needed, no network calls to Google Cloud, fully
offline-capable. This is deliberately *not* wired into any build hook (see
`.claude/technical-lld.md`/prior design discussion for why) - it's the fast iteration loop
and should stay that way.

---

## 2. Local build - routine sync (same project)

Something in the *same* GCP project changed - the run-sheets bucket was
recreated, the Google sign-in client got rotated - and you want
`infra_config.dart` to reflect it, without switching environments.

```
GCP_PROJECT_ID=i-destiny-428904-s2 ./tool/generate_infra_config.sh
```

What it does: reads the target project (mandatory - the script refuses to
run without it), confirms it matches what's already committed in
`lib/firebase_options.dart`, then regenerates `lib/config/infra_config.dart`
from two live sources - never from the backend repo's filesystem or from
Terraform state:

- `runSheetsBucket` - read off the `process-run-sheet-upload` Cloud
  Function's own Storage trigger config (the authoritative source; a
  name-based bucket search is not safe - this project has a stale
  `run-sheets-*` bucket left over from a prior deploy).
- `googleSignInServerClientId` - read from Firebase Auth's Google IdP config
  directly (this value isn't Terraform-managed at all).

Then:

```
flutter run
```

Commit the result if `infra_config.dart` actually changed:

```
git add lib/config/infra_config.dart
git commit -m "Refresh infra_config.dart"
```

---

## 3. Local build - environment move

You're pointing this checkout at a **different** GCP project entirely (a
new QA environment, a redeploy elsewhere). Run the same script with the
*new* project id:

```
GCP_PROJECT_ID=new-qa-project-id ./tool/generate_infra_config.sh
```

Because `new-qa-project-id` won't match what's currently committed in
`lib/firebase_options.dart`, the script:

1. Prints that it detected the mismatch.
2. Runs `flutterfire configure --project=new-qa-project-id --platforms=android,ios,web --yes` itself - this registers the app with the new Firebase project if needed, and rewrites `lib/firebase_options.dart`, `android/app/google-services.json`, and `ios/Runner/GoogleService-Info.plist`.
3. Continues into the same live-state discovery as case 2, now against the new project.
4. Prints `git status` for all four files at the end so the final step - review and commit - is impossible to miss.

```
git status --short lib/config/infra_config.dart lib/firebase_options.dart \
  android/app/google-services.json ios/Runner/GoogleService-Info.plist
git add lib/config/infra_config.dart lib/firebase_options.dart \
  android/app/google-services.json ios/Runner/GoogleService-Info.plist
git commit -m "Point app at new-qa-project-id"
```

**This step is local and human-run on purpose.** `flutterfire configure`
only writes files to whatever working directory it runs in - if this ran
inside CI's ephemeral checkout instead, those writes would be deleted with
the workspace at the end of the build and never reach the actual git
repository. The pipeline builds from whatever is committed, so commit the
result before you release (see [4. Pipeline](#4-pipeline-github-actions)).

---

## 4. Pipeline (GitHub Actions)

Two workflows in `.github/workflows/`:

| Workflow | Runs on | What it does |
|---|---|---|
| `checks.yml` | every push to `dev`, every pull request into `prod` | `flutter analyze` and `flutter test`. Releases nothing. |
| `release.yml` | every merge into `prod` | The same checks, then builds the app, signs it and uploads it to Google Play. |

`release.yml` does nothing until the repository variable `RELEASE_ENABLED` is
`true`. Its secrets and variables, and how to release, are in
[RELEASING.md](RELEASING.md).

**The pipeline doesn't change which environment the app uses.** It never runs
`tool/generate_infra_config.sh`; it builds with the `infra_config.dart` and
`firebase_options.dart` that are committed. After a bucket or sign-in client
changes, do case 2 locally and commit. For a different GCP project, do case 3
locally and commit.

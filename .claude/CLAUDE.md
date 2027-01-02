# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Flutter app "Blue Dot" (package `dmm_delivery`) — a Dunedin milk-delivery app backed by a real
Firebase/GCP project. Two roles, decided server-side, not by a UI toggle:

- **Owner** — uploads run-sheet PDFs, reviews/reorders the parsed route, watches a driver board. This is
  where essentially all real work has happened.
- **Driver** (`lib/driver/`): sees their runs (Upcoming / Today / Past, each past run with its full history)
  and their routes, and drives a run: map following the van, voice, Arrived, photo,
  Delivered (`lib/driver/driving/`).

The backend lives in a **separate repo, `dmm-delivery-app`** (Cloud Functions + Terraform + Firestore
rules), checked out alongside this one at `../dmm-delivery-app`. Dart doc comments reference its files by
name (`process_run_sheet_upload.py`, `before_sign_in_fn.py`, `handle_sign_in.py`, `firestore_paths.py`,
`build_rider_board.py`) — those names are the contract. Its tests run with
`cd ../dmm-delivery-app && ./.venv/bin/python -m pytest` (434 tests). Several features span both repos —
route naming and the stop-order merge below are the current examples — and a client change that writes a
new Firestore field is inert until that repo's `firestore.rules` is deployed.

`plan.md` is the working design record: completed screens, the **"What is real vs mock"** table, the Board
API shape, and decisions marked "worth not re-litigating". Read it before changing Owner behaviour —
several things that look like bugs (two presence states, no map panel on the board) are deliberate and explained there.

## Commands

- Install deps: `flutter pub get`
- Run app: `flutter run --dart-define-from-file=dart_defines.json` — copy `dart_defines.example.json` to
  the gitignored `dart_defines.json` and put the CARTO key in it first; the VS Code launch configs pass
  the same flag, so they fail to start until that file exists. Without a key the maps still work, but
  every basemap tile is watermarked — see the CARTO note under Conventions
- Analyze/lint: `flutter analyze`
- Run all tests: `flutter test` (403 tests, all passing)
- Run a single test file: `flutter test test/run_sheet_review_test.dart`
- Run one test by name: `flutter test --plain-name 'is independent of stop order'`
- Format: **don't run `dart format .`** — the repo is written at ~110 columns in the pre-3.7
  formatter's style, and Dart 3.13's tall-style formatter rewrites 58 files that nobody touched.
  Match the surrounding style by hand instead. (Re-enable it the day someone reformats the whole
  repo in one deliberate commit and pins `formatter: page_width` in `analysis_options.yaml`.)
- **Release to Google Play: `tool/release.sh patch|minor|major|build [--track internal|closed|open|production]
  [--notes "..."] [--no-upload] [--no-git]`.** It bumps `version:` in pubspec.yaml (semantic version + a
  build number that only goes up, Play's versionCode; never edit either by hand), runs analyze and tests,
  builds the bundle, uploads it with `tool/play_upload.sh` (Play Developer API, impersonating the backend's
  `play-publisher` service account from `play_publisher.tf`, so no key file), then commits pubspec.yaml and
  tags `v<version>`. A failure puts the old version back. The app shows the version as "1.4.2 (27)"
  (`lib/util/app_version.dart`) in both menus and both Settings screens.
- Release signing: `android/key.properties` (gitignored) names the upload keystore; without it a release
  build falls back to the debug key, which Play refuses. Play re-signs with its own app signing key, whose
  SHA-1 must be in the backend's `firebase_apps.tf` and `maps.tf` and in `GOOGLE_MAP_TILES_ANDROID_CERT`, or
  Google sign-in and the Google basemaps fail on Play installs
- Regenerate environment config: `GCP_PROJECT_ID=i-destiny-428904-s2 ./tool/generate_infra_config.sh`
- **Local testing against the Firebase emulators** (guide: `../dmm-delivery-app/docs/local-testing.md`):
  `flutter run --dart-define-from-file=dart_defines.json --dart-define=USE_EMULATORS=true` (launch setting
  "Blue Dot - Local emulators"). `lib/config/local_backend.dart` points Auth, Firestore and Storage at
  `10.0.2.2` (`EMULATOR_HOST` overrides), replaces Google's picker with a test-account sheet
  (`local_account_sheet.dart`), and signs out a saved session from the other kind of build. Bucket and
  driver-access reads go through **`Backend.*`**, not `InfraConfig.*`, so they follow the switch. Debug builds
  allow cleartext http (`android/app/src/debug/AndroidManifest.xml`) for the emulators.
- **Maestro scenarios** (guide: `.maestro/README.md`): `tool/scenario [<name>|all|new <feature>/<name>]`, fake data only.
  It starts and stops everything itself, builds the test app when the code changed, and checks the database against the
  file's `# EXPECT:` lines. One YAML per scenario in `.maestro/<feature>/`, shared steps in `.maestro/common/`; the fake
  street is the backend's `tool/local_test_street.py`. `tool/e2e.sh [--local]` runs the older flows in `.maestro/`.

Lints come from `package:flutter_lints/flutter.yaml`; the analyzer excludes `build/**` and every
platform directory (`android/**`, `ios/**`, `web/**`, …).

**`BUILD.md` is the authority on builds that touch infra** — its decision table covers the four cases
(plain local build, routine config sync, environment move, GitHub Actions pipeline). The short version: a
normal build needs no GCP credentials at all; only a bucket/client rotation or an environment change
needs the script.

## Tests

`test/` is six files of pure model + widget tests with **no Firebase, network or Firestore fakes** —
models are constructed directly (`RunStop(...)`, `StopItem(...)`), and widget tests pump `StopCard` /
`RoutePreviewMap` / the reorderable list and drive real gestures. Nothing exercises `RunStop.fromDoc`,
any `StreamBuilder`, so **logic worth testing has to live in a model or widget the test
can construct by hand** — put aggregation and parsing there rather than inside a screen's `build`. Test
fixtures use numbers from a real "South Runsheet" export; keep it that way over inventing quantities.

## Environment config

`lib/config/infra_config.dart` is **generated — never hand-edit it.** `tool/generate_infra_config.sh`
rewrites it from *live* GCP state, not from Terraform or the backend repo's filesystem:

| Constant | Read from |
| --- | --- |
| `runSheetsBucket` | the `process-run-sheet-upload` function's own Storage trigger (name-matching buckets is unsafe — a stale `run-sheets-*` bucket exists) |
| `googleSignInServerClientId` | Firebase Auth's Google IdP config (not Terraform-managed) |
| `podPhotosBucket` | the one `*-pod-photos-*` bucket in the project (empty if there isn't exactly one: the driving screen then delivers without a photo) |
| `riderBoardUrl` | the `rider-board` function's URL. **Nothing in the app reads it any more** (the Runs tab replaced the board); still generated while the function is deployed |

If `GCP_PROJECT_ID` disagrees with the committed `lib/firebase_options.dart`, the script runs
`flutterfire configure` itself. That branch must stay local and human-committed — in CI those writes die
with the ephemeral workspace.

## Architecture

**Auth decides everything.** `main.dart` initializes Firebase and hands one long-lived `AuthState` to
`AuthGate`. `AuthState` (`lib/state/auth_state.dart`) wraps Firebase Auth + Google Sign-In and listens to
`idTokenChanges`, reading the `role` **custom claim** the backend's `beforeSignIn` blocking function sets.
`AuthGate` maps `AuthStatus` → screen; `RootShell` maps role → shell. Notes that bite:

- `AuthRole.driver` is this app's word for what the backend, Firestore rules and the API all call
  **`rider`**. Both spellings are load-bearing; don't unify them.
- Sign-in forces `getIdTokenResult(true)` — the role claim is set server-side *during* this sign-in, so a
  cached token reads back as "no role".
- `AuthStatus.needsRole` is a defensive dead-end, not an expected state.

**Two shells, two different worlds.** `RootShell` (`lib/screens/root_shell.dart`) sends drivers to
`DriverShell` (`lib/driver/`, tabs Home/Runs/Load/Routes; online whenever the app is open) and *everyone else,
including a null role*, to `_OwnerShell` (4 tabs: Home/Routes/Runs/Drivers; Home's tiles switch tabs through `OwnerTab`). Owner screens are **bodies, not
`Scaffold`s** — the app bar, end drawer and bottom bar are hosted once in `_OwnerShell` and shared across
tabs via `IndexedStack`.

**Owner data flow is real Firestore + Cloud Functions, no state package.** Screens read live data
directly with `StreamBuilder`/`FutureBuilder`; there is no repository layer and no `AppState` involvement.

```
UploadRunSheetScreen   → PDF to InfraConfig.runSheetsBucket at {roundKey}/{uploadId}.pdf
RunSheetProgressScreen → streams run_sheet_upload/{uploadId}.status
RunSheetReviewScreen   → reads delivery_run/{runId}/delivery_stop (seq_order), map + drag-reorder
                         + tap-a-pin + remove-a-stop + per-product load-out totals
                         + editable route name + "Add stop" (see RouteMapScreen);
                         writes status (+ manual_order, route_name/route_name_source) back
                         + whether the whole PDF was read (`SheetCheck` in run_sheet_diff.dart, tested): the
                         sheet's own order and unit totals against what the backend's parser got
                         + the stops with no pin, by name (they are on the run, driven last)
RouteMapScreen         → circuits/{roundKey} → delivery_run/{latest} (streamed: road path, times) + its
                         stops (excluded ones filtered out). Long-press/handle to drag, ✕ to remove, Undo;
                         saved at once by RouteEditor (seq_order/excluded + order_revision +1), after which
                         the backend's refresh-run redraws the road and re-times the route
                         "Add stop" (the "+", showAddStopSheet): address, name, phone, instructions, and
                         Automatic (between its nearest stops) or "I'll choose" (after a stop / first).
                         The address suggests as it is typed (PlacesClient, lib/services/places_client.dart,
                         tested): Places autocomplete after 3 characters and a 300 ms pause, NZ only, biased
                         to the route; a pick fills the full address (Place Details) and a business's
                         name. Needs the app key's places.googleapis.com target (backend maps.tf); any
                         failure just means no suggestions.
                         StopAdder writes stop_additions/{id}; the backend's add-stop finds the pin
                         (drivers' drop point, else geocoder), places it and answers. Saved at once, also
                         on the review screen (inserted at the answered position). It stays on the route
                         on later uploads until removed. NewStop's limits mirror firestore.rules (tested)
                         Every edit also writes `last_change` on the run (RouteEditor.runFields, tested):
                         the backend then tells every driver on the route "Stop removed: Harbour Glass" /
                         "Stop back on" / "Stop added" (nobody assigned, nobody told)
OwnerRoutesScreen      → circuits/{roundKey}, most recently updated first → RouteMapScreen;
                         long-press a card to rename (round/round_source) or delete
                         each card: today's driver and full window (or, with nobody today, the next run
                         that has a driver - a route needn't run every day), plus which days and the next
                         change ("Weekdays · Ana from Mon 7 Dec", "Fri 4 Dec only");
                         RouteCardSchedule, tested; the card redraws at midnight
RunsScreen             → delivery_run (owner_uid, status == sequenced) + circuits + route_assignments +
                         driver_invitations → RunListing cards in Upcoming / Today / Past tabs
RunDetailScreen        → one delivery_run + its stops, streamed: map with delivered stops ticked, progress
                         + the driver's started / finished / total time, "Load sheet" (RunLoadScreen)
                         and "Delivery photos (n)"
                           → RunPhotosScreen (pod_photo_url per stop, from the pod-photos bucket)
OwnerDriversScreen     → driver_invitations (invite / rename / resend, all four states)
                         + driver_presence (a green dot on each signed-in driver with the app open,
                           "Online now" / "Last seen 2:15 pm" via DriverPresenceStatus, online first,
                           and "1 online · 1 offline" above the list) +
                         DriverAccessApi → driver-access function (remove / restore);
                         tap a row → DriverDetailScreen
DriverDetailScreen     → "Tell me when <name> opens the app" (user_settings/{uid}.presence_alert_drivers,
                           this driver's uid; off unless turned on)
                         + "Live track <name>" (user_settings/{uid}.live_track_drivers; off unless
                           turned on): only owners who chose a driver get that driver's live run
                           notification from notify-run. Started/left/finished alerts go to all.
                         + driver_stats/{owner}_{uid} (read-only, backend-written record + recent runs)
                         + route_assignments/circuits: the Schedule section (regular routes, upcoming
                           runs, days a colleague covers) and "Schedule a run"; each row's ⋮ menu
                           changes times, removes the route from the driver, or cancels a booking
                           (RouteAssigner.removeDriver / cancelBooking - new rows, never edits)
                         + vehicles (VehicleService: assign / change / remove / add, one per driver)
SettingsScreen         → (menu; lib/settings/) user_profiles/{uid}, the account card → OwnerProfileScreen
                         + user_settings/{uid}.driver_presence_alerts ("Drivers opening the app",
                           every driver; off unless turned on)
                         + user_settings/{uid}.late_start_alerts ("Late and stopped runs", from run-alerts:
                           late starts, running late, and an app that stopped reporting)
                         + app_settings/{owner}.default_stop_seconds ("Time at each stop": what
                         an unlearned address costs in every estimate)
                         + app_settings/{owner}.invitation_ttl_days (the invitation deadline: how long
                         a driver has to accept; says on screen that it stops mattering once they sign in)
                         + "Each driver" (EachDriverAlertsCard, tested): every signed-in driver's
                           "Live track" and "Opens the app" switches in one place - the same
                           user_settings fields as the switches on each driver's page
OwnerProfileScreen     → user_profiles/{uid} — name/age/gender/phone, placeholder data
```

**An owner's instruction edit** (`StopInstructionsSheet`) writes `stop_instructions` (it wins on every later
run sheet) *and* the stop on that run (`instructions` + `instructions_source: owner`), so the driver sees it at
once and is told (the backend's notify-stop-change). Route renames, stop edits and newly confirmed sheets also
notify the run's driver from the backend; nothing in the app sends them.

**The owner's drop-off photo** (where to leave it) works the same way, per address:
- **Adding one:** `DropOffPhotoEditor` (`lib/widgets/drop_off_photo.dart`, tested) on `StopInstructionsSheet` (route
  and run screens) and on the review screen's stop sheet (tap a pin, or "Add drop-off photo" on a card). Camera or
  the phone's photos. Saved as soon as it is picked, never by Confirm or Save.
- **Saving:** `PlacePhotos` (`lib/services/place_photos.dart`) shrinks it (`PhotoStamp.shrink`: 1280 px, JPEG 70, no
  stamp, no EXIF), uploads `{ownerUid}/places/{addressKey}-{millis}.jpg` to the pod-photos bucket, and links it in one
  batch: `stop_instructions.owner_photo_url` (later sheets) and the stop's `place_photo_url` (now). A change is
  always a new file. Remove sets both links to null; the file stays.
- **The driver** sees "Where to leave it" in `showStopDetails` and, once arrived or with the panel open, on the
  driving screen. The backend tells every driver on the route ("New drop-off photo: …"); photos added on a draft
  are counted in "Run sheet ready" on Confirm.
- `PodPhoto` reloads when its `url` changes: the driving panel is one widget for every stop in turn.

Collections touched from the client: `stop_additions` (create a request, read its answer), `circuits` (read, delete, and a rename limited to
`round`/`round_source`), `delivery_run/{id}/delivery_stop`, `run_sheet_upload`, `driver_invitations`,
`addresses` (read-only geocode cache), `stop_instructions` (the owner's instructions and drop-off photo only — Firestore rules
allow those fields directly, no function needed), `app_settings/invitations` (invitation TTL), `user_profiles/{uid}` (own profile; owners may read any).

**The Runs tab is real data only.** It replaced the "Maps" board, which was built on the rider-board
function's mock route shape and randomised driver position; that board, `RiderBoardApi` and its models
are deleted.
- **A run** is one route's deliveries for one day: the confirmed run sheet, dated by
  `delivery_run.delivery_date` (the sheet's own "DD/MM/YYYY", parsed by `parseSheetDate`).
- **`RunListing.phase` sorts runs into tabs:** finished runs are past; otherwise the date decides.
  `status` gives not started / on the road / done / not finished / not run.
- **Progress** (`delivered_count`, `started_at`, `last_delivered_at`, `completed_at`, `next_stop`) is written
  onto the run by the backend on every stop marked delivered, so a list costs one read per run.
- **Driver and start time:** `run.rider_id`, else the route's schedule for that day
  (`RouteAssignment.activeAt` at midday).
- **Excluded from the list:** runs of deleted routes, and `superseded` runs (replaced by a same-day
  re-upload).
- **On time or late** (`RunTiming`, `lib/models/run_timing.dart`, tested in `test/run_timing_test.dart`).
  One rule for every screen, owner and driver, so both always read the same words:
  - **States:** "Not started", "Not started - 15 min late" (10 min past the start), "On time",
    "12 min late", "No signal since 6:40 am", "Finished 20 min late", "Not finished".
  - **Expected finish:** the schedule's `end_time`, else start + `estimated_total_s`.
  - **Projected finish:** now + the estimate's share for the stops left; late from 5 minutes over.
  - **No signal:** 20 minutes since the latest of the start, the last delivery and the heartbeat
    (`run_live.last_seen_at`).
  - The thresholds mirror the backend's `domain/run_alerts.py`, which sends the matching alerts. Change
    both together.
  - Shown as `RunTimingPill` on Home's Live now, the Runs tab cards, the run screen header, the driver's
    Home card and the driving screen.
- **Owner Home** (`owner_home_screen.dart`), tiles throughout, every number from real data:
  - a header card (date, greeting, one line on how the day is going);
  - **Today** tiles: runs done, stops delivered, drivers online (`driver_presence`, online, intersected
    with accepted driver invitations), and how many things need attention. Each opens its tab
    (`OwnerTab`, passed up to `_OwnerShell`);
  - **Needs attention:** no signal, left, late, late to start, and today's or tomorrow's runs with no
    driver (tap to assign, via `scheduleRoute` on that day, "this day only");
  - **Live now** (`LiveRunCard` in `live_run_card.dart`): driver, vehicle, progress, next stop, back-by;
  - **Coming up:** today's runs still to start, then tomorrow's;
  - **Quick actions** as tiles: Delivery roster, Schedule a run (`pickRouteAndSchedule`: route, then
    the shared sheet), Upload run sheet, Invite drivers, Runs & history, Settings.
  - The counting is pure and tested: `OwnerToday` (`lib/models/owner_today.dart`,
    `test/owner_today_test.dart`).
  - `OwnerRunDataBuilder` (`owner_run_data.dart`) loads the runs, routes, schedule, names and vehicles for
    Home, the Runs tab and the roster. Home passes `onlyDays` (today, tomorrow), so it reads those runs
    only, by exact `delivery_date` (zero-padded "DD/MM/YYYY"; the backend's parser guarantees the padding).
    The Runs tab still reads every run (its Past tab is the history): paging it is the next step for a
    big fleet. `RunLiveBuilder` reads `run_live` for the runs under way, in queries of 30 ids
    (`whereIn`'s limit), merged, so any number of live runs get their heartbeat.
- **Delivery roster** (`owner_roster_screen.dart`): the next 7 days as day chips (a dot marks a day with a
  route nobody drives), and every route that day with its driver and times. Built by `WeekRoster`
  (`lib/models/week_roster.dart`, tested) from `route_assignments` through `RouteAssignment.activeAt` at
  midday, the same rule as everywhere else. Tapping a route opens `showScheduleRunSheet` on that day,
  preset to "this day only" (the sheet now takes `date` and `oneDay`). This replaces the disabled
  "Delivery roster - Scheduling not built yet" card.
- **The heartbeat** (`lib/driver/driving/run_heartbeat.dart`): while a started run's driving screen is
  open, it writes `run_live/{runId}` every 15 s (server time, the van's position, and `next_name` /
  `next_meters` / `leg_progress`: the stop it is really heading to and how much of the way is done, `LegProgress`).
  Closing the app, a flat battery and no signal all show as silence. If the rules refuse the last three (a
  backend older than the app), it beats without them.

**Map data is data, never an image.** The client owns the viewport and renders tiles, overlays and
markers itself via `flutter_map`; every map draws `BasemapLayer` (see Basemaps below).

## Conventions and traps

- **Days and times are on the business's clock, not the phone's** (`lib/util/business_clock.dart`). The owner's
  Settings time zone (`business_profile/{owner}.timezone`) is followed by `BusinessClockSync`, started from
  `AuthState` (which redraws when it changes). Use `BusinessClock.now()` instead of `DateTime.now()`,
  `moment.onBusinessClock` instead of `.toLocal()`, and `BusinessClock.at(y, m, d, h, min)` whenever a date
  built from parts is a real moment (midday on a run's day, a start time, the midnight a schedule row takes
  effect: `RouteAssigner` saves picked days through `BusinessClock.startOf`). Plain `DateTime(y, m, d)` stays
  for calendar keys. Models read Firestore timestamps with `.toDate().onBusinessClock`. With no zone set (tests,
  before the profile loads) all of these are the phone's clock, as before. The backend decides on the same zone
  (`domain/business_time.py`); `test/business_clock_test.dart` covers it.
- **Never upload to the default Firebase Storage bucket.** Only `InfraConfig.runSheetsBucket` has the
  Storage trigger and the owner-only write rule bound to it; the default bucket silently never processes.
- **CARTO basemaps need an API key, and say so in ink rather than in an error.** Since August 2026 an
  unkeyed tile request still returns HTTP 200 and a valid PNG — with "API KEY REQUIRED" printed across
  the middle. No exception, no failed request, nothing for a tile layer to report: the only symptom is a
  screenshot. The key is free from `carto.com/basemaps/apikey`, arrives by email with no account, and
  rides as `?key=` (**not** `?api_key=`, which is silently ignored). It lives in `MapConfig` behind
  `--dart-define=CARTO_API_KEY`, never hardcoded; `release.yml` passes it in from the `DART_DEFINES_JSON` secret.
  `MapConfig.basemapUrlFor` exists so both branches are testable — `cartoApiKey` is a compile-time
  constant, so a test of the getter only ever sees the branch the test run was built with. CARTO's terms
  require the CARTO + OpenStreetMap credit `BasemapAttribution` renders on every map; they are also
  retiring raster PNG basemaps in favour of vector, so this is a stopgap with a shelf life.
- **`DepotLocator.addressKey` mirrors the backend's `firestore_paths.address_key`** (sha256 of the
  trimmed, lowercased address). The two are a contract — change one and you must change the other.
- **A re-upload is an amendment, not a redo**, and the client's copy promises that. Re-uploading a sheet
  for an existing route keeps its name, the stop order the owner dragged, and their per-stop
  instructions; the backend only pays for what changed. `process_run_sheet_upload.py` picks one of three
  `order_strategy` values:
  - `optimized`: first upload, sequenced by Google Route Optimization on the road network.
  - `reused`: same addresses, confirmed order stands.
  - `merged`: stops added or removed; confirmed order kept and new ones slotted in by `domain/run_order.py`.
  - `learned`: a new route, often one deleted and re-uploaded, that inherits a driver's previously driven
    order.

  Only `optimized` costs a routing call. `RunSheetDiff.orderNote` is what says
  so on screen; treat an unknown strategy as `optimized`, i.e. **never** claim the order survived.
- **A route's name has the same precedence rule as a stop's instructions**: what the owner typed beats the
  name they gave it before, which beats the PDF's `Round:` heading. `circuits.round_source == 'owner'` is
  what stops next week's parsed "Run 2" reclaiming a renamed route, so a write that sets `round` without
  it silently reverts on the next upload. `circuits.pdf_round` is kept separately and is the *only* thing
  `round_mismatch` may compare against — comparing the display name flags every upload of a renamed route.
- **`RunSheetProgressScreen` must never render a bare spinner.** Every way the pipeline can fail looks
  the same from the client - the document just never reaches `ready_for_review` - so the screen checks
  `snapshot.hasError` **before** `snapshot.data` (reading the data first turns a permission-denied into a
  permanent spinner), treats a missing document as its own state, and runs a 90s stall timer restarted on
  every status change. The timer is a hint, not a deadline: a function killed mid-stage writes no `error`
  status because a timeout is not a catchable exception, and the Cloud Function's own limit is 300s, so
  the stall message only ever *adds* a way out while the stream stays live. Nothing here is unit-tested -
  the screen needs Firebase to construct - which is the usual reason to keep it this simple.
- **Leaving a screen with unapplied edits is guarded, and only then.** `UploadRunSheetScreen` and
  `RunSheetReviewScreen` wrap their `Scaffold` in `PopScope` inside a `ValueListenableBuilder` on the name
  controller — `canPop` is a constructor argument, so it is only as fresh as the last build, and typing
  does not otherwise call `setState`. The dirty test is `RouteName.isRenameOf` (plus `_reordered` on the
  review screen), **never** raw `text != original`: a dialog that fires when nothing changed is what
  teaches people to dismiss it unread. Re-issue the pop with `Navigator.pop`, not `maybePop`, or PopScope
  re-asks the question it just answered. `popUntil` in `_respond` is unaffected — `PopScope` gates
  `maybePop` only.
- **`RouteRenamer` owns the `circuits` rename write**, because two screens make it (the route list's
  dialog, and the update screen's "Save name" on back). The rules accept *exactly* `round` +
  `round_source` — adding `updated_at` or dropping the source earns a bare `permission-denied`.
- **`RouteName.maxLength` mirrors `firestore.rules`** (`size() <= 80`) the way `DepotLocator.addressKey`
  mirrors `firestore_paths.address_key`. Over-length names come back as a bare `permission-denied`, which
  reads as a sign-in failure, so they are caught client-side before the write.
- **`manual_order` is "the stops this run keeps, in order" — a subset, not a permutation.** Removing a
  stop on the review screen means leaving its id out of that list; `_apply_manual_order` in
  `confirm_run_sheet_upload.py` marks the rest `excluded` (soft, like `removed_at` on a driver) and
  `get_stops_by_run` filters them. It used to require an exact permutation and discard anything else
  wholesale, which made removal unexpressible — the owner could see a duplicate row or a mangled
  address and could only confirm it or discard the whole sheet. It is still sent **only** when the owner
  actually edited something (`_stopsEdited`): an untouched review must not re-assert the pipeline's own
  sequence as though a person had chosen it. Nothing is written until Confirm, so `_removed` is the only
  record a removal happened — which is why the header panel shows it rather than a bare count, and why
  `_resetOrder` deliberately leaves removals alone (its label says *order*).

- **Reordering uses `onReorderItem`, not the deprecated `onReorder`.** It already compensates for the
  lifted item, so the classic `if (newIndex > oldIndex) newIndex -= 1` fixup must **not** be repeated.
- A `RunStop` without coordinates is dropped at parse time (`RunStop.fromDoc` returns null) so no
  downstream consumer needs null checks; the review screen calls the omission out explicitly. The backend
  now *keeps* stops it could not locate (`precision: "none"`, placed last). So the review screen appends
  their ids (`_unlocatedIds`) to `manual_order`: leaving them out would tell `confirm_run_sheet_upload`
  to remove them.
- **`DeliveryEstimate` mirrors the backend's `domain/travel_time.py`**, the way `DepotLocator.addressKey`
  mirrors `address_key`. A leg costs: a driver-measured `learned_legs` time (used as it stands - it is
  already that driver), else Google's `road_legs` time × `speed_factor`, else straight line × 1.35 at
  30 km/h × `speed_factor`. Each stop costs what `dwell_by_key` says, else the business's
  `default_dwell_s`. `EstimateInputs.fromRun` reads all of that off the run document in one place, so a
  dragged order re-estimates to the figures the backend wrote. `test/delivery_estimate_test.dart` pins the numbers the Python produces;
  change both sides together. The review screen re-estimates on every build, so dragging updates the
  total, and each `StopCard` shows its arrival offset. It is an offset, not a clock time: nothing records
  when the van leaves.
- `RunStop.precision` (`PinPrecision`) comes from the backend geocoder. Only `street` and `area` show a
  warning on the card. An unknown value parses as `exact`.
- `milkTotals()` must stay independent of stop order — reordering a route cannot change what's loaded on
  the van, and a test pins that.
- Product lines render through `StopItem.label` everywhere; a quantity formatted two ways is a support call.
- **A driver invitation has no link and no token.** The `driver_invitations/{email}` document *is* the
  credential — `before_sign_in_fn.py` authorises the invited address on its next Google sign-in whether
  or not the email arrived, so an owner can invite someone and tell them out of band. Expiry is therefore
  `expires_at` on that document and nothing else, and "resend" means "renew", i.e. rewrite the document
  with a later deadline. Don't add a link; there is nothing for it to carry.
- **Owners and drivers are invited through the same flow**, distinguished by `driver_invitations.role`
  (`owner`/`rider`). Absent means `rider` — every invitation written before this lacks the field. Read it
  through `InvitationRole.parse`, which resolves anything unrecognised **down** to `rider`, mirroring
  `Invitation.granted_role()` in the backend; a typo must cost access, never grant it. `role.wire` is the
  backend's spelling (`rider`) and `role.label` is the app's (`Driver`), the same split as `AuthRole.driver`.
  An owner invite gets a confirm step and a badge on every roster row, because it is a much larger grant
  than a driver invite and a dropdown does not say so.
- **`DriverInviter` owns every `driver_invitations` write the client still makes**, for the same reason `RouteRenamer` owns the
  `circuits` rename: the rules accept exact shapes. An invite is the whole document with `accepted_at`
  null; a rename is **exactly** `driver_name` + `driver_name_source` and is a separate write precisely so
  it can apply to a driver who has already accepted. Routing a rename through the invite shape blanks
  their `accepted_at` and drops them off the roster.
- **Invitations are written merged (`SetOptions(merge: true)`), never whole-document.** The rate-limit
  counters on the document are server-owned (`backfill-invite-counters`), and the rules refuse any write
  that sets, changes or drops one. A whole-document resend would drop them. `DriverInvitation.canResend` /
  `resendAvailableAt` mirror the rules' `spacingOk` (1 day) and `windowOk` (14 in a live 14-day window).
- **A resend aimed at an accepted driver would un-accept them.** `isInvite()` only constrains the
  *incoming* document, so the rules also check `resource.data.accepted_at == null` on the update path, and
  `DriverInvitation.canResend` disables the menu item. Both halves matter — the driver would keep their
  minted `role: rider` claim and keep driving while the owner's list said they had never signed in.
- **The roster has four states, not two.** `pending` / `expired` / `accepted` / `removed`. The old
  two-query split on `accepted_at` reported an expired invitation as still waiting, hiding the one row
  that needs action. Firestore can't express "expired" as a query that stays true as time passes, so
  `AuthState.invitations()` streams the collection whole and `DriverInvitation` derives state from an
  injected `now`. `removed` is the exception — it is a stored field, not derived — and it is checked
  **first**, ahead of expiry, mirroring `handle_sign_in.resolve_sign_in`: a driver who was removed and
  whose invitation then lapsed reads as removed, because "expired" offers a resend and a resend would
  quietly re-hire them. Removed rows render in their own section, not sorted to the bottom of the
  live one.
- **`DriverInvitation.status` uses strictly-after**, mirroring `Invitation.is_expired` in
  `ports/invitation_repository.py` (`now > expires_at`). A row exactly on its deadline is still live
  server-side, and a test pins that on both sides.
- **`InviteForm.maxNameLength` and `InvitationTtl.min`/`max` mirror `firestore.rules`**, the way
  `RouteName.maxLength` does. Over-range values come back as a bare `permission-denied`, which reads as a
  sign-in failure.
- **A driver's name follows the same precedence rule as a route's name**: what the owner typed beats what
  Google supplied at sign-in, beats a guess from the email local-part. `driver_name_source == 'owner'` is
  what stops `handle_sign_in.resolve_driver_name` overwriting it on the next sign-in. Use
  `DriverInvitation.nameFromEmail` for the fallback rather than re-deriving it — a driver spelled two ways
  across two screens reads as two drivers.
- **Removing a driver is `DriverAccessApi`, not a Firestore write, and nothing is deleted.** It used to
  be `_collection.doc(email).delete()`, which was half a removal in both directions: an accepted driver
  kept the `role: rider` claim minted at sign-in and carried on delivering, and the uid that document
  carries is what `delivery_run.rider_id` and `route_assignments.driver_uid` point at, so deleting it
  turned every round they ever drove into a dangling id. Removal now sets `removed_at` *and* disables
  the Firebase account, which are two systems and therefore a Cloud Function
  (`driver-access` → `manage_driver_access.py`) — a mobile client cannot hold the Admin SDK, and only
  the account half stops a driver who is already signed in, because they are renewing a refresh token
  rather than signing in again. `firestore.rules` refuses a `driver_invitations` delete outright and
  refuses a client write that sets `removed_at`, so neither half can regress quietly. Restore is the
  same call with `action: restore`, and it is the *only* way back — a removed driver cannot sign in to
  ask. Worst case they keep working for up to an hour, the remaining life of the ID token in their
  hand; the confirm dialog says so rather than promising instant.
- **A driver who is still scheduled can't be removed.** Remove first runs `DriverRemoval.routesInTheWay`
  (`lib/models/driver_removal.dart`, tested; the same rule as their page's Schedule, via
  `RouteAssignment.routesFor`) and, if any route is left, says which and offers their page instead.
  Otherwise their routes would keep naming someone who can't sign in. The check is in the app only; the
  `driver-access` function doesn't repeat it.
- **`user_profiles/{uid}` is placeholder data and client-owned.** Nothing in the delivery pipeline reads
  name/age/gender/phone; the collection exists so an account is more than what Google supplies. Written by
  the client directly for the same reason `stop_instructions.owner_instructions` is — there is nothing for
  a Cloud Function to recompute about a person's own description of themselves.
- **`OwnerProfile.toMap()` omits unset fields; it must never write null.** The rules validate
  `'age' in request.resource.data`, so a null age is a *present* key failing `is int` and the whole write
  is refused. `AuthState.saveProfile` therefore `set()`s a whole-document replace, not a merge — omitting
  a key is what lets clearing a field remove it. Bounds (`maxNameLength`, `minAge`/`maxAge`,
  `maxPhoneLength`) mirror `firestore.rules`, same as `RouteName.maxLength`.
- **`ProfileGender` stores a snake_case `wire` value, never the enum index**, and `parse` returns null for
  anything it doesn't recognise so a newer build's document can't break an older one's screen.
- `OwnerProfileScreen` takes its starting values as a constructor argument rather than streaming them —
  a live stream would rewrite fields under the cursor while the owner types. Its dirty test is
  `OwnerProfile.differsFrom` on parsed fields, **never** raw controller text, and `canPop` is refreshed by
  a `ListenableBuilder` over `Listenable.merge([...controllers])` because one controller isn't enough here.
- **A `SnackBar` with an action must set `persist: false`** (and a `duration`). In current Flutter (3.47 here),
  `persist` defaults to true whenever an action is present, so an "Undo" snackbar otherwise stays on
  screen until tapped.
- Debug tracing goes through `AppLog.auth` / `AppLog.owner` (`lib/util/app_log.dart`), which compiles away
  in release builds. Leave the calls in rather than adding and stripping them. Filter with
  `adb logcat | grep "BlueDot/"`.
- Fields are logged as `key=value` maps, and secrets are logged by *presence* (`hasIdToken: true`), never
  by value.
- **Feature folders.** Most of `lib/` is split by layer (`screens/`, `services/`, `models/`, `widgets/`).
  Notifications and settings are each one folder instead, because both keep growing and their pieces
  belong together:
  - **`lib/notifications/`:**
    - `push_notifications.dart`: registration, foreground display, and the background handler.
    - `notification_channels.dart`: every channel, and the Blue Dot icon and color.
    - `live_run_notification.dart`: the owner's live run.
    - `presence_notification.dart`: the driver's own "You're online".
    - A new kind of notification gets its own file there, plus a channel in `NotificationChannels`.
  - **`lib/settings/`:**
    - `settings_screen.dart`: the screen.
    - `cards/`: one widget per setting; `save_setting.dart` is the shared write-and-report helper.
    - `settings_store.dart`: every settings read and write. Business settings live in
      `app_settings/{ownerUid}` and personal ones in `user_settings/{uid}`. Settings don't go on
      `AuthState`, which is sign-in only.
- **The driver side** (`lib/driver/`, shell `DriverShell`):
  - **Data.** `DriverDataBuilder` streams three queries once for both tabs: the driver's runs
    (`delivery_run`, `rider_id == uid`, status `sequenced`), the business's `circuits` (route names) and
    its whole `route_assignments`. The whole schedule matters because a colleague's one-day cover takes a
    day off you. The rules let a driver read exactly these.
  - **Tabs.** `DriverSchedule` (pure, tested in `test/driver_schedule_test.dart`) builds Upcoming / Today /
    Past.
    - Runs are placed by `RunListing.phase`.
    - **Bookings** (a day they cover, or a route they take over later) show until that day's run sheet
      exists.
    - Start times come from the schedule for the run's own day, as on the owner's Runs tab.
  - **Home greeting:** the same blue card as the owner's Home (`GreetingHeader`, `lib/widgets/greeting_header.dart`):
    the date, "Kia ora, <first name>", and one line from `DriverSchedule.greeting` (tested): the live run's
    progress, "12 min late", "was due at 5:00 am", "today at 5:00 am", "Next: … · Tomorrow", or a quiet day.
  - **Home** (`DriverHomeScreen`): the run **live now** (started, not finished), else **next up**, with a
    countdown on the day; then the next few. Chosen by `DriverSchedule.home`, which is tested.
  - **Every card opens** (`openDriverCard`). A run opens `DriverRunScreen`. A booking, or a route on the
    Routes tab, opens `DriverRouteScreen`: the route as planned, built from `circuits.stops_summary` with
    pins from the `addresses` geocode cache. Both are readable by a driver, so a route can be opened
    before its run sheet exists. A route assigned after its only run sheet was already past has no run
    the driver can open; that is correct, because past runs keep their driver.
  - **Driving** (`lib/driver/driving/`). Opened by Home's "Drive"/"Start run" and the run screen's button,
    for today's unfinished run.
    - **The map** is `flutter_map` with `BasemapLayer` (the app's chosen style), the road still to drive
      (`road_legs` from the last delivered stop on), the stop pins, and the van at the phone's position
      (`geolocator`, a fix a second). It follows the van until dragged; "Follow me" resumes, and while
      navigating it resumes by itself after 8 s untouched (`_recentreAfter`). The screen stays awake
      (`wakelock_plus`).
    - **The van moves smoothly** (`VanMotion`, `van_motion.dart`, tested): within 25 m of the route's line it
      is drawn on the line, pointing along the road (`NavProgress.snapped`/`bearing`), else at the fix. It
      glides from fix to fix over the gap between them (an `AnimationController`), and the camera follows
      every frame. Only the van, the line ahead and the camera redraw per frame (`_pose`, a
      `ValueNotifier`). The line ahead starts at the van (`TurnByTurn.lineAhead`): the road behind isn't drawn.
    - **North up by default** (`MapOrientation`, the compass button; kept on the phone in
      `shared_preferences`). The map pictures have street names drawn in, so a heading-up map shows them
      upside down when driving south; heading up is the driver's choice. The van is an arrow pointing its way.
    - **The flow:** Start run (`driver_started_at`), then the current stop. **Arrived** shows only within
      60 m plus GPS accuracy (`DrivingLogic.isNear`), never from far away. The exception is a phone with
      no location (off, or permission refused), so the driver is never stuck. That writes
      `arrived_at`. Then **Take photo & deliver** (camera via `image_picker`, uploaded to
      `InfraConfig.podPhotosBucket` at `{ownerUid}/{runId}/{stopId}-{millis}.jpg`) or deliver without one. This
      writes `status`, `delivered_at`, `pod_photo_url` and `delivered_lat`/`lng`/`accuracy_m`, all through
      `DeliveryWriter`. End run asks first if stops are left.
    - **Photos are evidence** (`PhotoStamp`, the `image` package, in a background isolate):
      - **Smaller:** at most 1280 px on the long side, JPEG quality 70, about 150-300 KB.
      - **Stamped:** a dark bar with the date and time taken, and run / stop / customer, burned into the
        pixels in plain ASCII (the bitmap font can't draw accents or "·").
      - **One folder per run** (`{ownerUid}/{runId}/{stopId}-{millis}.jpg`, with `run_id`/`stop_id` metadata).
        A new name per upload, so a re-delivered stop never replaces a photo already cached.
      - **Kept on the phone after the first view** (`PhotoCache`, `lib/services/photo_cache.dart`,
        tested): the app's cache folder, up to 600 photos, least recently opened go first. `PodPhoto` reads
        through it. Uninstalling or Android clearing the cache just means downloading again.
      - **The owner** sees them on the run: "Delivery photos (n)" opens `RunPhotosScreen` (a grid in route
        order; tap to zoom). The header also shows started / finished / total time.
    - **Driving away without a tap** (`StopWatcher`, tested in `test/stop_watcher_test.dart`): the phone may stay in the
      van, so the van's position alone decides. When it leaves a parking spot (150 m + accuracy, `hasLeft`, or it is
      already standing at the next one), the undelivered stop it stood at **and any near that stop's door**
      (`nearbyMeters`) are taken as delivered.
      - **How near is a setting** (`AutoDeliver`, `AutoDeliverCard`, both tested): only that stop, 25, 50, 100 or 200 m, or a
        custom 0-500. The owner's is the default for the business (`business_profile.auto_deliver_meters`, 100 until
        set); a driver's own (`user_settings.auto_deliver_meters`) wins for the runs they drive, and "Same as the
        business" deletes it. The bounds mirror firestore.rules.
      - **Any stop counts, however brief** (`briefStop`, 5 s, only to rule out driving past; the owner's decision): at the
        stop being driven to, or within 35 m of any other. The price is that a red light outside a customer counts too.
      - **Time never adds customers.** Staying longer changes nothing. A parking spot is for one door (`_door`),
        fixed once the van has stood long enough or the driver tapped it, so the time spent there after marking it
        doesn't count for the next customer. Timed between two fixes, since a parked phone sends none.
      - **One question per parking spot** (`_Question`), never blocking the driving: the voice asks (queued, so it
        can't cut off a turn), and `LeftStopCard` sits above the panel: Yes / No, or for several "Yes, all" / "Not
        all", which lists them to untick. The directions move on to the next stop at once.
      - **No answer in 15 s** (30 s with the list open) marks them delivered with `rider_note` =
        `DrivingLogic.autoConfirmNote` (the owner's run screen shows "· auto"). The timer is the screen's, not the
        card's, so it runs behind another app too. Ending or leaving the run settles open questions the same way.
        "No" keeps the stop on the run.
      - **Written together** (`DeliveryWriter.deliveredTogether`, one batch, one timestamp) and not waited for, so it
        works without signal. Only the door the van stood at gets a position: positions teach drop points.
      - **"Photo at every stop"** (the owner's setting) turns the countdown off: each stop waits for its photo or a No.
    - **Voice** (`VoiceGuide`, `flutter_tts`, the phone's own engine): the start line, "Next: … 600 metres
      north-east" once per stop, "Approaching …" within 150 m, then on arrival (the arrive radius) "You have
      arrived at … Deliver 2 Trim 2L … <the owner's note>" (`arriveLine`, urgent). The text
      and thresholds are in `DrivingLogic` (tested in `test/driving_logic_test.dart`). Mute on the map or in
      Settings → Voice prompts (`user_settings.voice_prompts`). The voice button on the map (next to
      "Follow me") switches it on or off; turning it on says the next stop at once.
    - **Preview maps vs the driving map.** The run and route screens show the plan. Their "Drive" /
      "Start" button over the map opens the driving screen, the only map with the van, the voice and
      Arrived.
    - **Turn-by-turn is in the app** (`turn_by_turn.dart`, `routes_client.dart`). Nothing hands off to Google
      Maps; the Android chooser that offered Uber Eats is gone, and so is `url_launcher`.
      - **The route:** for the current stop, the app asks the Routes API (`computeRoutes`, TRAFFIC_UNAWARE,
        with navigation instructions) for the road from the van, using the app key (`GOOGLE_MAP_TILES_KEY`,
        which `maps.tf` also allows for `routes.googleapis.com`) with the same `X-Android-*` headers as the
        tiles.
      - **On the map:** the line is drawn bold, and a banner shows the next turn's arrow, distance and
        instruction.
      - **The voice:** "Continue for …" on a long stretch, "In 300 metres, turn left…", then the turn
        itself. That last one is urgent and jumps the queue.
      - **Re-routing** happens after 2 fixes more than 35 m (+ accuracy, at most 20) off the line, at most
        every 4 s (`TurnByTurn.rerouteGap`). It is silent, like a navigation app: no "Recalculating", the old
        line stays until the new one arrives, and the new route's next turn is said at once.
      - **Navigation mode is on from the start** (there is no Directions button; the failure banner's Retry
        asks again):
        - heading up only if chosen (`rotate(-heading)`, the heading from the road, else the phone's while
          moving > 1.5 m/s);
        - it zooms to 17.5; heading up puts the van low on the screen (`move(..., offset:)`);
        - markers counter-rotate (`rotate: true`) to stay upright;
        - **the bottom bar** (`_DrivePanel`) is always compact, like a navigation app's: the minutes left big,
          then "4.0 km · arrive 3:58 pm" (`TurnByTurn.remainingMeters`/`remainingTime`; without a route, the
          straight-line distance and direction), the business and address, "Stop 1 of 73 · 0 delivered" with
          the timing pill, the items on one line, the note on one line. Tap it for every product and the whole
          note. Arrived and the deliver buttons appear under it when they apply.
      - **Leaving navigation mode.** It ends by itself near the stop and resumes for the next stop after a
        delivery.
      - **Exit navigation** is the red ✕ on the bottom bar (`_exitNavigation`): no turn-by-turn, no line, the map
        north-up; the stop, its items and Arrived stay. "Navigate" in the same place brings it back. The turn
        banner itself still can't be closed.
      - **No top bar while driving.** A tap on the map shows it (back, run name, End run) and another hides it; the
        map sits below the status bar (`SafeArea`) so its credits stay visible.
      - **A copied run isn't labelled** on the driving screen. The run still carries `copied_from_date`
        for the owner.
      - **Voice on/off lives on the map only,** not in the top bar.
      - The logic is pure and tested (`test/turn_by_turn_test.dart`).
    - **Any order.** The stop being driven to is `_targetId` when set, else the first one left.
      - The driver picks one: tap a pin → "Go here next" (`showStopDetails`' action), or "You're at … · Deliver
        here" on the bar when the van is standing at another undelivered stop.
      - After each delivery the next is `DrivingLogic.nextAfterDelivery` (tested): in order, simply the next;
        out of order, the nearer of the earliest stop skipped and the one after the stop just done. Decided
        once per delivery (and once on reopening a run part-way), never per GPS fix.
      - The line ahead follows `DrivingLogic.remainingOrder`: the current stop first, then the planned order;
        road shapes where the run has that leg, straight lines where it doesn't. Directions re-fetch for the
        new stop, and a failed route no longer blocks directions to the stops after it.
      - Nothing is written for the order itself: the stops' `delivered_at` times are the record.
    - **The voice queues** (`VoiceGuide`): lines are said in order, and `urgent` lines clear the queue.
    - **Back asks first** on a run under way (`PopScope`, decided at the press from the latest run):
      "Leave the run?" with Stay / Leave / End run. Leave writes `driver_left_at` and the owners are told
      (notify-run); reopening the run writes `driver_resumed_at` ("Ana is back on ..."). A run not
      started or finished just closes. Owners see "Left at 6:40 am" (`TimingKind.left`) meanwhile.
    - **Heartbeat and timing.** While a started run is open it beats `run_live` every minute
      (`RunHeartbeat`), and the panel shows the same `RunTimingPill` as the owner sees, with "n of N
      delivered". It is given the schedule's `startTime`/`endTime` by whoever opens it.
    - **Navigation keeps going in the background** (`BackgroundNavigation`, `flutter_foreground_task`): for
      the whole of a run under way, an Android foreground service of type `location` keeps the app alive, so
      the position stream, voice and heartbeat carry on behind the home screen, another app or the screen
      off. No "all the time" location permission is needed, because it's started while the screen is in front
      (Android refuses it from the background). Its ongoing, silent notification (channel `directions`, default
      importance so Samsung doesn't fold it into "Silent"; `_init` deletes the old low-importance `navigation`
      channel) shows
      the next turn ("300 m · Turn left onto Gordon Rd" / "Corner Cafe · 4.0 km · arrive 3:58 pm"), else the
      stop and distance, else "At …" (`NavNotice`, tested); a tap opens the app. The screen still does all
      the work; the service has no Dart task. It stops when the run ends, the screen closes, or the app is
      swiped away (the manifest's `android:stopWithTask`). **Never** set the plugin's
      `ForegroundTaskOptions.stopWithTask`: it stops the service when the activity pauses, i.e. on Home. Android only. Play requires a foreground-service declaration (type location) for it.
  - **Load tab** (`driver_load_screen.dart`): what to put on the truck, in place of reading the paper sheet.
    Today's unfinished runs (chips if several), else the next run, so it can be loaded the night before.
    - **The sheet** (`LoadSheetView`, `lib/widgets/load_sheet_view.dart`, shared with the owner): every
      product on the run's stops totalled by code (unlocated stops included: they still need milk), plus the
      changes, heaviest first. Pure and tested: `LoadSheet` (`lib/models/load_sheet.dart`,
      `test/load_sheet_test.dart`).
    - **Changes** are records in `delivery_run/{runId}/load_changes/{id}`, never edited, so the list is the
      history: the owner's `adjust` (+ extra / − take off, any product, including one not on the sheet,
      coded `LoadChange.codeFor(name)`) and the driver's `short` (how many missing). A note is optional.
      The backend's notify-load-change tells the other side (channel `load`). Writes go through `LoadWriter`.
    - **Ticks:** the driver ticks each product as it goes on. Stored in
      `delivery_run/{runId}/load_state/checklist` as code -> the quantity ticked, so if the owner changes a
      product after it was ticked, it reads unticked again. The owner sees "Driver has loaded 3 of 7".
    - **The owner** opens the same sheet from the run screen's "Load sheet" button (`RunLoadScreen`), with
      "Add or take off". A finished run's sheet is read-only.
  - **Start this route today** (`route_starter.dart`): on the route view, a today booking and Home's next-up
    card, when `DriverSchedule.scheduledToday`. It writes `run_starts/{id}` and waits for the backend's
    `start-route-run` to answer with a run (today's sheet, or a copy of the last one), then opens the
    driving screen.
  - **The original run sheet (PDF)** (`lib/services/run_sheet_pdf.dart`): the PDF icon on each Routes-tab row, on
    the route and run screens' app bars, and on the owner's run screen. It downloads the sheet from
    `InfraConfig.runSheetsBucket` to the temp folder and opens it in the phone's PDF viewer (`open_filex`).
    The path comes from the run (`delivery_run.source_object`; a copied run carries its source's), else the
    route card (`circuits.sheet_object`, written by the backend's confirm). The backend's `storage.rules` let
    a driver `get` a sheet whose `ownerUid` metadata is their own business; routes confirmed before this need
    `tool/backfill_sheet_pdfs.py --apply` there.
  - **Tap a stop** on any driver map or list for `showStopDetails` (`lib/widgets/stop_details_sheet.dart`):
    name, address, items, instructions, phone, and the delivery time and photo once delivered. The route
    view reads items and instructions from the route card.
  - **Swipe down for the whole map.** The driver's run and route screens and the owner's run screen use
    `MapWithSheet` (`lib/widgets/map_with_sheet.dart`): the map fills the screen, the list sits in a sheet
    that snaps to map only, half and most of the screen. The owner's `RouteMapScreen` sheet snaps the same
    way.
  - **A run** (`DriverRunScreen`) is read-only: the map, a summary, and the stops with their delivery
    times. A driven run shows its history:
    - Started: `RunListing.started`, the earlier of the driver's Start (`driver_started_at`) and the
      first delivery.
    - Finished: `finished`, all delivered, or the driver's End.
    - Total time, the estimate, and the first and last delivery.
  - **Who can open which run.** A driver can only open runs carrying their uid. The backend re-stamps
    `rider_id` on a route's open runs whenever an assignment is written (`assign_route_runs.py`), so a
    route assigned after its sheet was confirmed still reaches its driver.
  - **Times and vehicle.** Each run and route shows its window (`formatWindow`: "5:00 am - 7:44 am") and
    the vehicle the owner assigned them (`vehicles`, `assigned_driver_uid == uid`, streamed by
    `DriverDataBuilder`). A past run shows its history instead of the vehicle.
  - **Settings** (`lib/settings/driver_settings_screen.dart`, from the driver's menu): "Remind me
    before a run", on or off and how long before (`ReminderCard`, `user_settings`). The backend's
    `run-alerts` sends the reminders on channel `reminders`.
  - **Notifications off.** `NotificationPermissionBanner` (in `lib/notifications/`) shows across the top
    while they're off. It doesn't block the app.
  - **No background permission.** Android shows a push with the app closed by itself; only the
    notification permission matters.
- **Crash reporting** (`lib/observability/crash_reporting.dart`, Firebase Crashlytics):
  - **Release builds only.** It is off in debug, which keeps its own red screens and console. Started in
    `main()` after `Firebase.initializeApp`.
  - **What gets reported:**
    - uncaught errors, as crashes;
    - every `AppLog.<area>.error(...)`, as a non-fatal report, with the message as the reason and the
      fields attached. That call prints nothing in release, so Crashlytics is where those errors go.
  - **Who it happened to:** reports carry the account uid and role (`CrashReporting.identify` in
    `AuthGate`, cleared on sign-out), **never the email**. Keep personal details out of `AppLog` error
    fields too.
  - **Gradle.** The Crashlytics Gradle plugin is in `android/settings.gradle.kts` and
    `android/app/build.gradle.kts`.
  - **Proving it works.** Build with `--dart-define=CRASH_TEST=true` in profile or release. The owner's
    menu then offers "Send a test crash".
  - **Firebase project.** The backend's `firebase_apps.tf` owns the app's Firebase registration and
    outputs its `google-services.json`.
- **App updates** (`lib/services/app_updater.dart`, the `in_app_update` plugin): Play's *flexible* in-app update.
  `AppUpdater` wraps every screen (`MaterialApp.builder`) and checks Play on start and on return to the front
  (at most hourly). A newer version gets Play's own "Update available" dialog and downloads in the background;
  then a bar says "A new version is ready" with **Restart**. Nothing restarts by itself (a driver mid-run
  decides). The decision is `AppUpdateStep.decide` (tested). Only Play installs can update this way; debug
  and sideloaded builds skip it, logged under `AppLog.update`.
- **Push notifications** (`lib/notifications/`):
  - **Registration.** `AuthGate` registers the phone on sign-in (permission prompt on Android 13+, token
    saved to `user_devices/{uid}/tokens/{token}`). `AuthState.signOut` unregisters it *before* signing
    out, while the rules still know who is asking. The backend's `notify-assignment` sends to these tokens.
  - **Brand look.** The resource names `ic_stat_bluedot` (monochrome status-bar icon, `res/drawable`),
    `bluedot_large`, `@color/bluedot_brand` and channel id `assignments` are a contract with
    `dmm-delivery-app/src/dmm_delivery/adapters/fcm_user_push.py` and the manifest's FCM defaults. Don't
    rename them on one side only.
  - **Channels:** `assignments` (drivers' routes), `runs` (owners: a run started or finished),
    `live_runs` (low importance, silent), `drivers` (owners: a driver opened the app), `load` (the load
    sheet changed: owner -> driver, or a driver's shortage -> owners) and `status`
    (no longer sent; was the driver's own "You're online"). The backend's ids are in `ports/user_push.py`; keep them in step.
  - **Online means the app is open; there is no switch** (`lib/driver/driver_presence.dart`).
    `DriverPresenceTracker` wraps the driver shell and writes `driver_presence/{uid}` (`owner_uid`, `online`,
    `changed_at` = server time; the rules allow only the driver themselves): online as the app opens or
    comes back to the front, offline when it is left (hidden / paused / detached) and on sign-out.
    - **Owners see it** on Home ("1 of 2 drivers online").
    - **Owners are told only if they asked, and only on opening the app after 30+ minutes away**
      (notify-presence); leaving is never sent. Both switches are off by default: Settings → "Drivers
      opening the app" (`driver_presence_alerts`, every driver) and the driver's page → "Tell me when …
      opens the app" (`presence_alert_drivers`, uids). Both live in `SettingsStore`.
    - The old Online switch and the driver's own ongoing "You're online" are gone;
      `PresenceNotification.clear()` removes one left in the shade by an earlier build.
    - A phone that dies without leaving the app stays "online" until it is next opened and left.
  - **Live tracking a driver** (owner's choice per driver, `user_settings.live_track_drivers`, the switch on the
    driver's page; "X started ..." goes to every owner regardless):
    - the live notification below, with a truck (`truck_large` beside it; pulled open, `LiveRunArt` draws the
      truck part-way along a track with the `image` package, since the background isolate has no widgets).
      The truck and the bar go by the push's `track` (0-1000): the stops *marked* delivered, in any order, plus
      the way driven to the next. The backend's notify-live sends it about once a minute from the heartbeat;
    - "Ana delivered: Harbour Glass" per stop (channel `deliveries`, one per run - the push's tag), saying photo
      / no photo / marked automatically;
    - **a tap opens the run's live map** (`NotificationRouter`: local payloads, `onMessageOpenedApp`, and
      cold starts, held until someone is signed in; `MaterialApp.navigatorKey`). Owners only.
    - **The live map is `RunDetailScreen`:** `RunProgressStrip` (delivered, time taken, expected finish); the
      schedule's times looked up when the opener has none (a tapped notification), or a late run would read
      "On time"; the van from `run_live` (`RoutePreviewMap.van`; the heartbeat is
      now every 15 s), delivered stops ticked, and a delivered stop opens when/how/photo (`showStopDetails`
      with `deliveryNote`), with "Edit instructions" a tap further.
    - **Runs → Live tab** lists every run on the road (`_LiveList`, the same `LiveRunCard`s as Home).
  - **The live run notification** is sent as data, and the app draws it (`LiveRunNotification`). It is ongoing,
    shows a progress bar and a chronometer from the run's start, uses the run id as its tag (so each run
    updates in place), and times out 30 minutes after its last update so it can't get stuck. When the app
    is closed, `pushBackgroundHandler` draws it (registered in `main()`; it runs in its own isolate, so it
    initializes the plugin itself). Sign-out clears every notification.
  - **While the app is open**, Android does not draw a push. `PushNotifications._showInForeground` draws it through
    `flutter_local_notifications`, which needs core library desugaring (`android/app/build.gradle.kts`).
  - **The FlutterFire packages move together.** Adding `firebase_messaging` pulled `firebase_core` ahead of
    `firebase_auth`, and the APK stopped compiling (`customAuthDomain` not found). Upgrade them as a
    set, and run `flutter clean` if the build then can't find a plugin class.

## UI

Design tokens live in `lib/theme/app_colors.dart` / `app_theme.dart`; shared primitives in `lib/widgets/`
(`PrimaryButton`, `PillBadge`, `SectionLabel`, `StatTile`, `SurfaceCard`, `StageProgressBar`, `StopCard`,
`RoutePreviewMap`, `StopInstructionsSheet`, `WeeklyBarChart`). Pull styling from the theme rather than
hardcoding colors.

`prototypeAssets/` holds the original static HTML mockups and is still the reference for the
customer/rider screens. **The Owner prototypes are not in this repo** — comments cite `owner-home.html`,
`owner-maps.html`, `owner-rider.html` and `owner-menu.html`, but those files were never committed here
(plan.md points at an external prototype directory). Treat plan.md plus the existing Dart as the spec for
Owner screens.

`RoutePreviewMap` is deliberately shared between the pre-confirm review screen and `RouteMapScreen`: the
sequence an owner approves and the one they look up later must be the same picture, depot legs included.

Tapping a stop in either screen's list calls its pin out on that shared map — `StopHighlight` carries the
`RunStop.id` (never an index, which a drag would invalidate) plus a tick, because tapping the same card
twice has to blink twice or the second tap reads as not registering. The pin pulses three times, is drawn
above every other marker including the depot, and stays filled afterwards; the map only pans when the pin
is off screen, for the same reason `initialCameraFit` never re-fits.

`RoutePreviewMap` draws each leg along its road shape from the run's `road_legs` (`RoadLegs.fromRun`, decoded
with `decodePolyline` at precision 5, as the Routes API returns). Legs are keyed by address pair, not
position, so dragging a stop keeps the road shape of every leg that still exists, and only the new legs are
drawn straight until confirm redraws them. Don't reuse the decoder for the rider map: its shape is
precision 6. Time estimates merge `{...roadLegs.seconds, ...learnedLegs}`, the same precedence as the
backend. The route screen reads just the times with `roadSecondsFromRun`, which skips decoding the shapes.

**Basemaps come in three styles** (`MapStyle`, one app-wide `ValueNotifier`, picked with `MapStyleButton` in
the map controls):
- **Simple:** CARTO Positron.
- **Detailed:** Google road map, with businesses, buildings and house numbers.
- **Satellite:** Google imagery with road labels.

Every map draws `BasemapLayer` + `BasemapAttribution` (`lib/widgets/basemap*.dart`); never a hand-rolled
`TileLayer`. The Google styles use the Map Tiles API (`GoogleMapTiles`), which requires a session per style
(cached until an hour before expiry) and a key in `GOOGLE_MAP_TILES_KEY`. Without that key only Simple is
offered.

The key is Android-restricted: every request sends `X-Android-Package`/`X-Android-Cert`
(`MapConfig.googleMapTilesHeaders`, the committed debug keystore's SHA-1). A release keystore needs its SHA-1
added in the backend's `maps.tf` *and* passed as `GOOGLE_MAP_TILES_ANDROID_CERT`.

Google's terms shape the code:
- **No caching:** these tile layers use `DisabledMapCachingProvider`, because flutter_map caches to disk
  by default.
- **Attribution:** the Google Maps logo (official assets in `assets/google_maps/`) plus the per-viewport
  copyright line, never covered. That's why `RouteMapScreen` puts the credits at the top
  (`attributionAtTop`), where its stop sheet can't cover them.
- **Fallback:** a Google style that fails to start falls back to Simple rather than a blank map.

`RoutePreviewMap` draws its own controls (zoom in/out, show whole route, and enlarge when the host passes
`onToggleExpanded` — only the review screen does). Pins come in three tiers by zoom (`_PinTier`): dots
below 13, compact numbered badges below 14.5, full pins above. A whole round fits at about zoom 12, where
full pins pile into unreadable stacks. The tier is the only zoom-driven state, so a pinch doesn't rebuild
every marker on every frame. The called-out pin is always full size. Rotation is disabled, and tiles
request `@2x` on high-density screens (`retinaMode`).

**Scheduling is one sheet, `showScheduleRunSheet`** (`lib/widgets/schedule_run_sheet.dart`). The Routes tab
opens it with the route fixed (long-press, then the person icon); the driver page opens it with the driver
fixed ("Schedule a run"). It sets the date, a **start** and a **finish** time, and **every day from then** vs **this day only**.
**Days of the week.** "Repeats" takes a weekday picker (M T W T F S S, with Every day / Weekdays / Weekends quick
picks). A subset saves `weekdays` (1 Mon - 7 Sun) on the row, and, with "No run on <other days>" on (the default), a
second row in the same batch (`RouteAssigner.saveChoice`): no driver, the other weekdays, `off: true` - the route
doesn't run then, which the roster shows as "Not running" rather than "No driver". `RouteAssignment.activeAt` filters
regular rows by `appliesOn`, so each weekday follows its own latest row ("Sonia every day" then "Pawan Sat, Sun" leaves
Sonia the weekdays), mirroring the backend's `domain/route_assignment.py`. Every sheet save goes through `saveChoice`.

**Scheduled days show before their run sheet** (`SchedulePlan`, `lib/models/schedule_plan.dart`, tested): every route
on every day it has a driver for the next 14 days (a day nobody drives isn't a run), minus days that already have a
sheet. The owner's Runs tab lists them in
Today/Upcoming beside real runs, in date order ("Scheduled", tap to change that day). The driver's tabs and Home use
them as bookings (`DriverSchedule.build`), so "every day" reads as days; handovers and covers further out than 14 days
still come from `routesFor`.

**A start time already gone by today can't be scheduled** (`startHasPassed` in `run_time.dart`, tested): the
sheet shows "5:00 am today has already passed" with "Start tomorrow instead" / "Pick a later time", and
Schedule stays disabled, since the backend would count such a run late the moment it was saved. Opened
without a day, the sheet starts on tomorrow when the route's usual start has already passed today.
The finish starts as start + the route's estimate (`addToStartTime`). The owner sets it to whatever
they expect, and the sheet warns when the window is shorter than the estimate. The expected time comes from
`RouteEstimates.forRoute`, which reads the latest run's `estimated_total_s`. It writes one
`route_assignments` row through `RouteAssigner` (`start_time`, `end_time`, `one_day`). The one-day and start-time rules
live in `RouteAssignment.activeAt`, which mirrors the backend's `domain/route_assignment.py`; keep them in
step. Times are stored "HH:MM" and shown through `lib/models/run_time.dart`.

**Search** (`lib/widgets/stop_search_delegate.dart`, matching logic in `lib/models/stop_search.dart`, tested in
`test/stop_search_test.dart`). Every word typed must appear somewhere on the stop: name, address, product, order
number, docket, phone or instructions. Results whose name starts with the query rank first, then route order; a
result found by something not on its face says what ("Order 5440").
- **One route:** `StopSearchBar` ("Search 73 stops") under the top bar of the review and route screens, opening
  `searchForStop`. On the review screen it sits in the body, not the app bar: the app bar is built before the stops
  load, which left its old search icon greyed out. Stops without a pin are searched too (`notOnMap`, numbered last).
- **Every route:** the magnifier in the owner's top bar and the bar on the Routes tab (`findOnAnyRoute`), as Spoke's
  account search works. `RouteStopsLoader` reads each route's latest run's stops once per opening; `searchRoutes`
  ranks across routes, and a route's name can be part of the query ("run 3 toyota"). A pick opens `RouteMapScreen`
  with `openStopId`. Past runs aren't searched. A route that can't be read is named, never shown as "no match".
- **The driver has both too** (`lib/driver/driver_search.dart`, tested in `test/driver_search_test.dart`): the
  magnifier in their top bar and the bar on their Routes tab cover every route of the business, theirs first. Their
  own next run is read stop by stop (phone and order number included) and opens as the run; every other route comes
  from its route card (`RouteCardStops`: no phone, the rules refuse a colleague's run) and opens as the plan, marked
  "not your route", with no Start and no PDF. `StopSearchBar` is on their run and route screens, and the driving
  screen has a search button on the map whose result offers "Go here next".

Picking a result highlights the pin on both screens. The review screen then scrolls its list to the
card (the list is built lazily, so it jumps to a rough position first and then fine-tunes); the route
screen opens the stop's sheet.

The `Inter` variable font is registered once in `pubspec.yaml` at several weights pointing at the same
file; select weights via `TextStyle(fontWeight: ...)`, not separate family names.

## Dead code worth knowing about

- `lib/screens/customer/*` (Home/Tracking/Receipt) and the customer half of `AppState` are **unreachable**
  — the Customer/Rider toggle was removed when the Owner shell landed.
- `lib/screens/owner/run_sheet_diff_screen.dart` is unreferenced; `RunSheetReviewScreen` replaced it.
- `AppState` (`lib/state/app_state.dart`) is used only by the unreachable customer screens. The driver mock
  tabs it fed (Orders / Active / Earnings) were deleted when `DriverShell` replaced them.

Don't extend these; if a task touches one, check whether the real Owner/driver path is what's actually wanted.

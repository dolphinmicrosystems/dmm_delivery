# Testing the app with a robot (Maestro)

Maestro is a robot that uses the app like a person: it taps buttons, reads the screen and moves the phone's
GPS. We use it to check whole situations, such as "the driver drives off without marking the stop".

Everything here runs on your laptop with **fake customers**. Nothing live is touched.

## Quick start

From the `dmm_delivery` folder:

```bash
tool/scenario                       # list the scenarios and the fake customers
tool/scenario said_no_keeps_stop    # run one
tool/scenario all                   # run them all
```

You don't need to open anything first. The command starts what isn't running, and stops what it started at the
end. **Don't click on the emulator while a test runs:** your click counts as the driver's.

The end looks like this:

```
What the database says:
  PASS  Princes Street Offices    not marked

14 of 14 stops right.

Result
  PASS  said_no_keeps_stop
```

A scenario takes about 90 seconds, or about 3 minutes when everything was closed. After changing the app's code, the
first run also rebuilds the app, which takes a few minutes more.

## First time on a new laptop

1. Put both projects side by side: `dmm_delivery` (the app) and `dmm-delivery-app` (the backend).
2. Install Flutter, the Android SDK, Java, the `firebase` command and
   [Maestro](https://docs.maestro.dev/getting-started/installing-maestro).
3. In Android Studio's Device Manager, make an emulator called `Pixel_8_API_35`. For another name, run
   `AVD=<name> tool/scenario ...`.
4. In `dmm-delivery-app`, set up Python's `.venv` (see its README).
5. In `dmm_delivery`, copy `dart_defines.example.json` to `dart_defines.json` and fill it in. Never commit it.
6. Run `gcloud auth login` once, or set `MAPS_API_KEY`: the local backend looks up addresses with Google Maps.

## What happens when you run a scenario

1. The fake database, the local backend and the Android emulator start, if they aren't running.
2. The **test** app is built if the code changed, and installed.
3. The fake customers are added if they are missing, and set back to "not delivered".
4. Maestro follows the scenario's steps.
5. The database is compared with what the scenario expected.

A scenario passes only if both the screen (4) and the database (5) were right.

## Where things are

| Where | What |
|---|---|
| `tool/scenario` | The start button. You don't change it to add a test |
| `.maestro/<feature>/<name>.yaml` | One test each, e.g. `auto_deliver/said_no_keeps_stop.yaml` |
| `.maestro/common/` | Steps that tests share, such as signing in |
| `dmm-delivery-app/tool/local_test_street.py` | The fake customers, where they are, and the database check |

`driver_background_navigation.yaml` and `driver_auto_deliver.yaml`, directly in `.maestro/`, are older tests that
`tool/scenario` doesn't run.

## Add a scenario

**1. Make the file.** Name it after what happens and what should come of it:

```bash
tool/scenario new auto_deliver/no_answer_marks_stop
```

**2. Edit it.** It starts as a working example:

```yaml
# The driver drives off and doesn't answer: the stop is marked by itself.   <- shown in the list
#
# EXPECT: Princes Street Offices = marked by itself                         <- checked in the database
appId: com.delivery.dmm_delivery
name: No answer marks the stop
---
- runFlow: ../common/start_fresh.yaml        # open the app, sign in, start the run

- runFlow:
    file: ../common/stop_and_leave.yaml      # park at this customer, then drive off
    env:
      CUSTOMER: Princes Street Offices

- extendedWaitUntil:                         # wait until the screen says this
    visible: "(?s).*1 delivered.*"
    timeout: 30000                           # at most 30 seconds
```

**3. Run it:** `tool/scenario no_answer_marks_stop`

### Rules

- **Each scenario works on its own.** Begin with `start_fresh.yaml`, and never rely on another test.
- **Don't copy shared steps.** If several tests need the same steps, put them in `common/`.
- **`# EXPECT:` lines are required.** The result is `marked by itself`, `marked by the driver` or `not marked`.
  Customers you don't mention must end up `not marked`.
- **Spaces matter in YAML.** Indent as in the example.

### Steps you will use most

| Step | What it does |
|---|---|
| `- tapOn: "No"` | Taps the button with exactly that text |
| `- assertVisible: "..."` | Fails if this isn't on the screen |
| `- assertNotVisible: "..."` | Fails if this is on the screen |
| `- extendedWaitUntil:` | Waits for something to appear |
| `- takeScreenshot: name` | Saves a picture |
| `- runFlow: file.yaml` | Does the steps in another file |

`(?s).*` means "any text", so `"(?s).*1 delivered.*"` finds "Stop 2 of 14 · 1 delivered".
All steps: [Maestro's documentation](https://docs.maestro.dev).

## When a test fails

1. **Read which part failed.** A step marked `FAILED` means the screen was wrong. A `FAIL` line under "What the
   database says" means the wrong thing was saved.
2. **Look in `build/scenarios/<name>/`**, in the newest folder: `screenshots/` shows the moment it failed, and
   `logs/` has the app's log.
3. **Run it again** without touching the emulator, to see whether it fails every time.

| Message | What to do |
|---|---|
| `THIS NEVER SHOWS ... WARNED` | Nothing: that is how a scenario waits a few seconds |
| `... did not start` | Open the log file it names |
| `No customer called ...` | Use a name from `tool/scenario`, spelled exactly the same |
| `NOTE: backend code changed since it started` | Restart the local backend, or your change isn't being tested |
| `more than one device/emulator` | Unplug your real phone |

To pause the code on a line, see "Debugging" in `dmm-delivery-app/docs/local-testing.md`. Pause only the backend
while the robot drives: a paused app makes the test fail.

## Which kind of test to write

| To check | Use | Speed |
|---|---|---|
| A rule in the app, e.g. "within 100 m" | `flutter test` | Seconds |
| A rule in the backend | `./.venv/bin/python -m pytest`, in `dmm-delivery-app` | Seconds |
| A whole journey through the app | A scenario here | Minutes |
| Real GPS and real push notifications | A real phone in the van | A morning |

Write most tests in the first two. Keep scenarios for the few journeys that matter most.

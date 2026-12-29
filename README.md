# android-cli

Standalone Emacs interface for Google's official [`android` CLI](https://developer.android.com/tools/agents/android-cli).
No Android project or Gradle installation is required; optional integrations
with [adb](https://github.com/cat-emacs/adb) and
[android-project](https://github.com/cat-emacs/android-project) are used when
loaded.

## Features

Run `M-x android-cli` for the unified Transient hub, or invoke any submodule
directly:

- **AVD / Emulator** (`M-x android-cli-avd`): list, create, delete, start
  (`--cold`, `--headless`), stop, wipe data, and install system images. Supports
  switching between `android-cli` and legacy `avdmanager` / `sdkmanager`
  (`auto`, `android-cli`, `avdmanager`).
- **SDK Manager** (`M-x android-cli-sdk`): `android sdk list`, `install`,
  `update`, and `remove` with channel and platform options.
- **Docs** (`M-x android-cli-docs`): search and read offline Android Knowledge
  Base articles (`android docs search` / `fetch`) with clickable `kb://` links.
- **Project Scaffolding** (`M-x android-cli-create`): list official templates
  and create new Android projects via `android create`.
- **Artifact Analyzer** (`M-x android-cli-analyze`): inspect APK, AAB, AAR, and
  JAR files (`basic`, `permissions`, `optimization`) in human-readable, JSON, or
  textproto format.
- **Device, Screen, Layout & Input** (`M-x android-cli-device`):
  - `android device hub` desktop screen mirroring
  - `android device remote` Google Cloud physical device reservations
    (`M-x android-cli-device-remote`)
  - `android screen capture` (opens PNG directly in Emacs) and `resolve`
  - `android layout` pretty-printed JSON UI tree inspection
  - `android input` UI actions (`tap`, `text`, `key`, `swipe`, `scroll`)
- **Profiler** (`M-x android-cli-profiler`): Perfetto `systemtrace`, JVM
  `heapdump`, `leakcanary` monitoring, and `session` management.
- **Signals (Crashlytics)** (`M-x android-cli-signals`): query Firebase
  `context`, `crashes` (`list`, `describe`, `samples`, `facets`), and OOM
  `heaps` (`list`, `describe`, `download`).
- **Android Studio Bridge** (`M-x android-cli-studio`): `check`, `open-file`,
  `analyze-file`, `find-declaration`, `find-usages`, and `version-lookup`.
- **Auth & Environment** (`M-x android-cli-auth`, `M-x android-cli-info`,
  `M-x android-cli-update`).

## Installation

```elisp
(use-package android-cli
  :vc (:url "https://github.com/cat-emacs/android-cli")
  :commands (android-cli android-cli-avd android-cli-sdk android-cli-docs))
```

## Configuration

```elisp
(setq android-cli-program "android"
      android-cli-sdk-directory nil
      android-cli-avd-backend 'auto
      android-cli-signals-firebase-app nil
      android-cli-remote-project nil)
```

When `android-cli-sdk-directory` (or `local.properties` `sdk.dir`) differs from
`ANDROID_HOME`, `--sdk=<dir>` is passed automatically to `android`.

## Development

```sh
make install-deps
make lint
make build
make test
```

Licensed under GPL-3.0-or-later. AVD support was migrated from
[cat-emacs/android-mode](https://github.com/cat-emacs/android-mode).

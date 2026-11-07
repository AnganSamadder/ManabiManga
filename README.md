# ManabiManga

A reader for Japanese manga PDFs with embedded text and an offline Japanese-English dictionary.

## Repository layout

This repository has one Git root. The native app and its validation tools live in `ios/`; workspace commands live at the root.

```text
ManabiManga/
├── .git/
├── AGENTS.md
├── Makefile
├── ManabiManga.xcworkspace/
├── ios/
│   ├── ManabiManga.xcodeproj/
│   ├── ManabiManga/
│   ├── ManabiMangaTests/
│   ├── ManabiMangaUITests/
│   ├── docs/
│   └── scripts/
└── scripts/
    └── build_jmdict_db.py
```

The [iOS README](ios/README.md) covers reader behavior, dictionary data, and private corpus validation. Its commands run from `ios/`.

## Build and test

Run these commands from the repository root with Xcode selected as the active developer directory:

```sh
make help
make open
make build
make test-python
```

List available simulators, then run the app's unit tests on one:

```sh
xcrun simctl list devices available
make test SIMULATOR_ID=YOUR_SIMULATOR_UDID
```

`make build` builds for a generic iOS simulator with signing disabled. Build products go in `.build/DerivedData`. Override `DERIVED_DATA` to use another directory or `JOBS` to change the default two build jobs. UI and private corpus tests remain opt-in through the commands in the iOS README.

The root workspace references `ios/ManabiManga.xcodeproj`. Opening that project directly still works.

## Dictionary tools

Rebuild the bundled dictionary with `make dictionary`, or pass arguments through the existing root entry point:

```sh
/usr/bin/python3 scripts/build_jmdict_db.py --source /path/to/JMdict_e.gz
```

The builder lives in `ios/scripts/` and resolves its output relative to that file. It writes the database and provenance into `ios/ManabiManga/Resources/` regardless of the caller's directory. Dictionary attribution and licensing are documented in the [iOS README](ios/README.md#dictionary).

## T3 Code and worktrees

Register this repository's root directory in T3 Code. Git branches and worktrees cover the whole repository, including `ios/`, the Xcode workspace, and root commands.

Create a worktree from a commit containing this layout:

```sh
git worktree add -b feature/my-change ../ManabiManga-my-change HEAD
```

Earlier commits have the app at the Git root. An older branch keeps that layout until it incorporates the migration commit. Commit its local work before rebasing onto the migrated base, then check its paths before running commands. Git can follow the app's directory move when replaying changes.

Keep private manga PDFs, rendered pages, and full extracted text outside the repository.

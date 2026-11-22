# ManabiManga

An iOS reader for Japanese manga PDFs with embedded text and an offline Japanese-English dictionary.

The reader fits the entire printed page to the screen. Any extra space follows the system appearance. Tap the artwork or a margin to show the floating controls, and tap again to hide them.

Tap a word to highlight its original characters and see its reading and definitions. The reader groups compatible text columns in a speech bubble before selecting words. It handles horizontal and vertical text, compounds, common conjugations, repeated words, and separate furigana. A rounded light-gray highlight follows the selected word and its printed furigana with equal screen-space padding. Definitions remain scrollable, and tapping another word replaces the selection.

Image-only PDFs can be read, but word lookup requires an embedded text layer. OCR is not part of the tap flow. Incorrect characters or overlapping boxes in an existing text layer can still limit lookup accuracy. Ambiguous dictionary matches appear under “Possible meanings,” with each entry’s headword and reading. An unresolved short kanji term in a personal address can be labeled “Likely a name”; this does not invent a reading or definition.

On iPhone Duo with iOS 27.1 or later, hold the inner display like an open book to read a right-to-left spread. PDFs normally open with page 1 on the right and page 2 on the left. A labeled front cover gets its own opening. For an unmarked scan, tap the artwork, then open the book button at the upper right to switch between **Cover** and **Right-hand page**. The reader remembers the choice for that PDF. Swipe right to turn to the next spread, or use the arrows beside the page number. Open landscape shows facing pages, and upright or closed shows one large page. In tabletop posture, tap a word on the upper page to read its definition below the fold. Changing posture keeps the selected word, page, and zoomed panel in place.

## Build and test

Open `ManabiManga.xcodeproj` in Xcode. The deployment target is iOS 17.6. The current build uses Xcode 27.2 and an iOS 27.2 simulator.

```sh
xcodebuild test -project ManabiManga.xcodeproj -scheme ManabiManga \
  -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' \
  -only-testing:ManabiMangaTests -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
/usr/bin/python3 -m unittest discover -s scripts -p 'test_*.py' -v
```

The standard tests generate their own small PDFs. Private corpus tests run only when PDFs have been staged in the simulator. The optional library UI test requires the local corpus library seed and otherwise skips.

## Dictionary

The bundled SQLite database derives from JMdict. The builder indexes all spellings and readings and keeps every English sense, grammatical label, and spelling/reading restriction. Lookups use exact matches and grammatical deinflection, including conditional, negative, and adjective-adverb forms. Hiragana loanwords can resolve to an exact katakana entry after native matches fail. They do not substitute a longer prefix match for an unknown word.

Rebuild from the current JMdict release:

```sh
/usr/bin/python3 scripts/build_jmdict_db.py
```

For a reproducible rebuild, pass `--source /path/to/JMdict_e.gz`. The builder validates its output before replacing the bundled database and writes source and database hashes to `ManabiManga/Resources/jmdict.provenance.json`. Rebuild the data when preparing releases to keep the bundled dictionary current.

JMdict copyright belongs to James William Breen and the Electronic Dictionary Research and Development Group. The derived dictionary is distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). See the [EDRDG licence statement](https://www.edrdg.org/edrdg/licence.html), [JMdict project](https://www.edrdg.org/wiki/index.php/JMdict-EDICT_Dictionary_Project), and [bundled attribution](ManabiManga/Resources/JMDICT-LICENSE.txt). The data licence applies separately from the application code.

## Private manga validation

The [reviewed plan](docs/embedded-text-plan.md) explains the defects and fixes. The [validation notes](docs/validation.md) describe the test scope and limits; the [page-level report](docs/manga-corpus-validation.json) records the corpus results.

To run the simulator corpus check on a dedicated device:

```sh
scripts/run_local_corpus.sh YOUR_SIMULATOR_UDID /path/to/private/pdfs
```

The script stages PDFs outside the repository and writes the results beside the input files. To seed the local simulator library for the optional UI test, create `.seed-library` in its `Documents/ValidationCorpus` directory and run `LocalMangaCorpusTests` once.

Run both macOS validators from fresh production sources:

```sh
scripts/run_manga_validation.sh /path/to/private/full-volumes \
  /path/to/private/corpus-manifest.json /tmp/manabi-validation
```

The manifest is an array of objects with `file` (local PDF path), `source` (original filename), and optional `originalPages` (one-based page numbers for extracted samples). Full-volume PDFs for semantic checks must keep the filenames and hashes recorded in `docs/manga-semantic-goldens.json`. The wrapper rejects sources changed during the run. The reports cover all 15 available Yotsuba volumes: 3,336 pages and 164 visually reviewed words (515 glyph taps). Every usable embedded Japanese glyph center is checked for source mapping; the reviewed words provide the narrower semantic check. PDF paths in the manifest may be absolute or relative to the manifest directory. The run record binds report hashes to the checked source, dictionary, scripts, goldens, manifest, and exit statuses. Existing report files in the output directory are replaced. The current corpus exits 1 for two zero-width source rectangles on macOS 27.2.1 PDFKit; all curated semantic checks pass. See `docs/manga-source-issues.json`.

For the optional interaction UI scenarios, create `.seed-reader-ui` alongside `.seed-library` and run `LocalMangaCorpusTests` before `ManabiMangaUITests`. This seeds a two-page reader PDF, a bubble fixture with image-only furigana, and disposable library documents for scrolling, opening, and swipe deletion. The reader checks definitions and highlight pixels through replacement, dismissal, page changes, rotation, and zoom. Manga files, page images, and full extracted text stay outside Git.

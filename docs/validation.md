# Embedded-text validation

The baseline had no PDF-tap tests. After repairing the test target's duplicate mock and missing `try` calls, seven baseline tests produced 32 failures: dictionary initialization races, wrong words on the same line, whole-line selections, and text cached across documents.

## Automated checks

Final validation passed 62 Swift Testing tests in eight suites, one XCTest UI scenario, and four Python builder tests. The simulator run used Xcode 26 and iOS 26. The UI scenario also checks rendered page pixels after two double taps to catch the black-page zoom failure.

The Swift tests generate PDFs for horizontal and vertical text, repeated words, punctuation, mixed scripts, emoji, supplementary kanji, decomposed kana, nearby and interleaved ruby, short horizontal rows, compounds, particles, and conjugations. Reader tests control asynchronous completions to prove that old lookups cannot replace a newer selection or reopen dismissed definitions. They also check exact highlight ranges, page/document invalidation, blank margins, and bounded card placement.

Dictionary tests cover immediate and concurrent lookups, alternate spellings, width normalization, all senses, restrictions, POS labels, unknown words, and common/irregular/honorific conjugations. Builder tests verify preservation of the source data and safe refusal/publication failures.

The optional UI test opens an imported manga from the library. Simulator inspection additionally checked visible highlights, successive word taps, and black-margin dismissal. A double-tap zoom check exposed an invalid scale-limit path that could leave the page black; a focused regression failed before the fit-based scale fix. Water `水` showed `みず` and water definitions; `交換する` selected all four visible characters, showed dictionary form `交換`, reading `こうかん`, and exchange definitions.

## Manga corpus

The machine-readable [report](manga-corpus-validation.json) audits 389 unique pages across 40 PDF inputs. It includes all 200 pages of Yotsuba volume 2, chapter samples from 12 other Yotsuba volumes, and image-only pages from 27 Jujutsu Kaisen volumes. Jujutsu Kaisen provides negative lookup cases, not a second positive embedded-text corpus.

The audit checks every Japanese lexical glyph center and a reproducible grid of blank positions. It verifies that source ranges reconstruct the selected word, the highlight belongs to the same page, and the selected range includes a glyph under the tap. It records overlapping centers separately. Private PDFs and full page text are excluded from Git.

The final report records 14,753 resolved Japanese glyph taps, zero mapping invariant failures, and 9,598 blank taps that returned no selection. Twelve visually checked taps across Yotsuba volume 2 pages 17, 18, and 24 correctly selected 水道, 死体, 殺人事件, 公園, 池, and 海 with their readings and English definitions.

A separate inventory inspected 1,889 pages for text availability: Yotsuba volumes 1–5 and 15 contained embedded text on 1,172 of 1,296 pages; Jujutsu Kaisen volumes 1 and 2 and Dragon Ball Super volume 21 had no embedded text on their combined 593 pages. That inventory is not a claim of full tap coverage.

## Limits

The corpus proves source mapping and the manually checked words. It does not establish semantic correctness for every sentence. Existing text layers contain OCR mistakes, duplicate glyphs, and overlapping boxes. Names, dialect, invented terms, and damaged text may have no JMdict match. The card exposes alternate meanings because context can remain ambiguous.

Cold and subsequent-tap timings in the report come from the macOS production-service audit. They do not measure frame rates or physical-device interaction latency. The iOS tests and simulator checks validate the UIKit integration separately. Other embedded-text manga titles and physical-device performance remain useful follow-up coverage.

## Review

Three subagents reviewed the plan. Two independent reviewers then inspected the implementation. Their findings led to normalized dictionary indexing, noun-plus-suru handling, competing interpretations, additional verb classes, interleaved-ruby grouping, short-row orientation tests, minimum card height, and blank-margin dismissal. Review findings were checked against source, real PDFs, or executable tests before implementation.

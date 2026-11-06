# Embedded-text validation

The baseline had no PDF-tap tests. After repairing the test target's duplicate mock and missing `try` calls, seven baseline tests produced 32 failures: dictionary initialization races, wrong words on the same line, whole-line selections, and text cached across documents.

## Automated checks

Final validation passed 75 Swift Testing tests in eight suites, two XCTest interaction scenarios, and five Python builder tests. The simulator run used Xcode 26 and iOS 26. The library UI scenario also checks rendered page pixels after two double taps to catch the black-page zoom failure.

The Swift tests generate PDFs for horizontal and vertical text, repeated words, punctuation, mixed scripts, emoji, supplementary kanji, decomposed kana, nearby and interleaved ruby, short horizontal rows, compounds, particles, and conjugations. Reader tests control asynchronous completions to prove that old lookups cannot replace a newer selection or reopen dismissed definitions. They also check exact highlight ranges, page/document invalidation, blank margins, and bounded card placement.

Dictionary tests cover immediate and concurrent lookups, alternate spellings, width normalization, all senses, restrictions, POS labels, unknown words, and common/irregular/honorific conjugations. Builder tests verify preservation of the source data and safe refusal/publication failures.

The optional UI scenarios open an imported manga from the library and a generated two-page reader fixture. The fixture checks every glyph’s yellow highlight, selection replacement, blank and close dismissal, scrollable alternative headwords, page-change cleanup, actual zoom enlargement, and lookup after zoom. Its pixel registration marks and measurements are independent of production selection geometry. A failing enlargement check exposed simultaneous PDFKit/custom double-tap handling; giving the custom toggle priority fixed it. Simulator inspection additionally checked visible highlights, successive word taps, and black-margin dismissal. A double-tap zoom check exposed an invalid scale-limit path that could leave the page black; a focused regression failed before the fit-based scale fix. Water `水` showed `みず` and water definitions; `交換する` selected all four visible characters, showed dictionary form `交換`, reading `こうかん`, and exchange definitions.

## Manga corpus

The machine-readable [report](manga-corpus-validation.json) audits 1,411 unique pages across 43 PDF inputs: complete Yotsuba volumes 1–3 (623 pages), nine-page chapter samples from volumes 4–15 (108 pages), complete Jujutsu Kaisen volumes 0–2 (605 pages), and three-page samples from volumes 3–27 (75 pages). The Jujutsu Kaisen files are image-only and provide negative lookup cases, not a second positive embedded-text title.

The audit checks every Japanese lexical glyph center, punctuation centers, and a reproducible grid of blank positions. It fails unresolved lexical taps and invalid source mappings. Every selection must reconstruct the selected surface, belong to the same page, and include a glyph under the tap. Overlapping centers are recorded separately. Input PDFs, production services, and the dictionary have SHA-256 fingerprints; private PDFs and full page text stay outside Git.

All 36,196 Japanese glyph taps resolved with zero mapping invariant failures or invalid source geometry. Of these, 33,314 had dictionary-backed selections and 2,882 selected source words without a dictionary match. All 34,958 blank probes and 343 unambiguous punctuation probes returned no selection. Eight overlapping punctuation centers were tracked separately and also returned no selection.

Two independent reviewers checked rendered pages and selected words across chapters in volumes 1 and 3; earlier visual checks supplied volume 2 cases. The resulting [semantic goldens](manga-semantic-goldens.json) check 49 words and all 158 constituent glyph taps across the three complete Yotsuba volumes. The [semantic results](manga-semantic-validation.json) have zero failures for full surface, exact source offsets, highlight text, reading, and contextual English sense. Three ambiguous cases allow the contextual meaning among the card's explicit alternatives; other cases require it as the primary match. These are curated checks, not semantic ground truth for every corpus word.

Those checks reproduced and fixed split compounds such as 翻訳家, homophone ranking for いっぱい and きらい, honorific nouns, and final-particle boundaries in おぼえてよー. Negative regressions prevent a trailing long-vowel fallback from turning ハリー into an unrelated dictionary entry. Source OCR corruption remains visible rather than being silently rewritten.

A separate inventory inspected 1,889 pages for text availability: Yotsuba volumes 1–5 and 15 contained embedded text on 1,172 of 1,296 pages; Jujutsu Kaisen volumes 1 and 2 and Dragon Ball Super volume 21 had no embedded text on their combined 593 pages. That inventory is not a claim of full tap coverage.

## Limits

The corpus proves source mapping and the manually checked words. It does not establish semantic correctness for every sentence. Existing text layers contain OCR mistakes, duplicate glyphs, and overlapping boxes. Names, dialect, invented terms, and damaged text may have no JMdict match. The card exposes alternate meanings because context can remain ambiguous.

Cold and subsequent-tap timings in the report come from the macOS production-service audit. They do not measure frame rates or physical-device interaction latency. The iOS tests and simulator checks validate the UIKit integration separately. Other embedded-text manga titles and physical-device performance remain useful follow-up coverage.

## Review

Three subagents reviewed the initial plan. Independent dictionary, selection, audit, reader, and semantic reviews covered the expanded validation and implementation. Their findings led to normalized dictionary indexing, noun-plus-suru handling, competing interpretations, additional verb classes, interleaved-ruby grouping, short-row orientation tests, minimum card height, and blank-margin dismissal. Review findings were checked against source, real PDFs, or executable tests before implementation.

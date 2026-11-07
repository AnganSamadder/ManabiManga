# Embedded-text validation

## Recognition follow-up, November 7, 2026

The [latest Yotsuba audit](../../Tools/RecognitionAudit/results.md) covers all 15 local volumes: 3,336 pages and 174,905 usable Japanese source-character taps. Reading-order reconstruction, exact highlighted source positions, and tap inclusion have zero failures. The strict audit still exits 1 for the existing zero-width source glyph in volume 4, page 95; that defect remains in the denominator.

The expanded semantic suite passes 120 reviewed words across 371 glyph taps. It covers the page 42 cross-column `ついていっちゃ` and `かもしれない`, the page 52 `あ` / `うち` split, native particles and pronouns, and regressions against false column joins. The iOS unit suite reports 102 passing tests in 11 suites. Simulator inspection confirms the page 42 highlight spans the seven intended characters and shows “follow” with the contraction note; page 52 selects `あ` and `うち` independently.

This verifies usable embedded-text mapping and the reviewed meanings. It does not verify every printed word or guarantee that the first displayed dictionary sense fits its sentence. Source OCR errors, missing definitions, character names, and pages without embedded text remain documented in the audit. Private PDFs, page images, and complete lookup queues stay outside Git.

## Earlier validation

The baseline had no PDF-tap tests. After repairing the test target's duplicate mock and missing `try` calls, seven baseline tests produced 32 failures: dictionary initialization races, wrong words on the same line, whole-line selections, and text cached across documents.

## Automated checks

Final validation passed 92 Swift Testing tests in ten suites, four XCTest interaction scenarios, and five Python builder tests. The simulator run used Xcode 26 and iOS 26. The library UI scenario also checks rendered page pixels after two double taps to catch the black-page zoom failure.

The Swift tests generate PDFs for horizontal and vertical text, repeated words, punctuation, mixed scripts, emoji, supplementary kanji, decomposed kana, nearby and interleaved ruby, short horizontal rows, compounds, particles, and conjugations. Reader tests control asynchronous completions to prove that old lookups cannot replace a newer selection or reopen dismissed definitions. They also check exact highlight ranges, page/document invalidation, blank margins, and bounded card placement.

Dictionary tests cover immediate and concurrent lookups, alternate spellings, width normalization, all senses, restrictions, POS labels, unknown words, and common/irregular/honorific conjugations. Builder tests verify preservation of the source data and safe refusal/publication failures.

The optional UI scenarios open an imported manga from the library and a generated two-page reader fixture. The fixture checks every glyph’s yellow highlight, selection replacement, blank and close dismissal, scrollable alternative headwords, page-change cleanup, actual zoom enlargement, and lookup after zoom. A third scenario retains and reselects the word through portrait–landscape–portrait rotation, checks the close control stays reachable, and verifies lookup after a real pinch. Full-screen screenshots are normalized for UIImage orientation before pixel measurement; XCTest app screenshots omitted pixels in landscape. Its pixel registration marks and measurements are independent of production selection geometry. A failing enlargement check exposed simultaneous PDFKit/custom double-tap handling; giving the custom toggle priority fixed it. Simulator inspection additionally checked visible highlights, successive word taps, and black-margin dismissal. A double-tap zoom check exposed an invalid scale-limit path that could leave the page black; a focused regression failed before the fit-based scale fix. Water `水` showed `みず` and water definitions; `交換する` selected all four visible characters, showed dictionary form `交換`, reading `こうかん`, and exchange definitions.

The library deletion regression opens a disposable PDF, scrolls vertically on its card, swipes to reveal the dedicated Delete button, and verifies that only the target disappears and stays deleted after relaunch. It failed before the fix because the trash affordance had no action. Restoring the action exposed a Core Data invalidation crash; the library now removes the card before its record is deleted and reloads available documents on failure. Two focused model tests cover that ordering and error recovery. Reader opening and deletion use separate controls, and horizontal drags do not activate the card or block vertical scrolling.

## Manga corpus

The machine-readable [report](manga-corpus-validation.json) audits 1,806 unique pages across 43 PDF inputs: complete Yotsuba volumes 1–5 (1,036 pages), nine-page chapter samples from volumes 6–15 (90 pages), complete Jujutsu Kaisen volumes 0–2 (605 pages), and three-page samples from volumes 3–27 (75 pages). The Jujutsu Kaisen files are image-only and provide negative lookup cases, not a second positive embedded-text title.

The audit checks every Japanese lexical glyph center, punctuation centers, and a reproducible grid of blank positions. It fails unresolved lexical taps and invalid source mappings. Every selection must reconstruct the selected surface, belong to the same page, and include a glyph under the tap. Overlapping centers are recorded separately. Input PDFs, production services, and the dictionary have SHA-256 fingerprints; private PDFs and full page text stay outside Git.

Of 60,195 Japanese source glyphs, 60,194 have usable geometry and resolve with zero mapping invariant failures or unresolved taps. One range has zero-width PDFKit selection bounds: Yotsuba volume 4, PDF page 95, UTF-16 offset 4. Its [reviewed source issue](manga-source-issues.json) records the PDF hash and measured bounds. The strict audit exits **1** for this source defect; no exception removes it from the denominator. The app avoids inventing geometry or joining body characters across an unusable range, while preserving joins across known small ruby.

Of the resolved taps, 55,800 have dictionary-backed selections and 4,394 have no dictionary match. All 44,705 blank probes and 535 unambiguous punctuation probes return no selection. Nine overlapping punctuation centers are tracked separately and also return no selection.

Independent reviewers checked rendered pages and selected words across chapters in all five complete Yotsuba volumes. The resulting [semantic goldens](manga-semantic-goldens.json) check 72 words and all 251 constituent glyph taps. The [semantic results](manga-semantic-validation.json) have zero failures for full surface, exact source offsets, highlight text, reading, and contextual English sense: 239 primary matches and 12 alternative matches. Six ambiguous cases allow the contextual meaning among explicit alternatives; the remaining 66 require it as the primary match. These are curated checks, not semantic ground truth for every corpus word.

The new cases reproduced and fixed missing conditional/adverbial/negative forms (見つけたら, すずしく, 濡らさず), hiragana loanwords (らじお, ろぼっと), and the honorific noun おはなみ. Exact native words and validated inflections take precedence over script conversion. A negative regression prevents emphatic よーく from acquiring the unrelated ヨーク “yoke” definition. Earlier cases cover split 翻訳家, homophone ranking, and sentence-final particle boundaries.

Generated fixtures additionally verify all four page/content rotations, nonzero crop origins, ruby, and cached rotation changes with original source bounds retained. Red/green checks reproduced and repaired a dropped-glyph join that turned 日本語 into 日語, and an overbroad missing-glyph boundary that split a body word around unreadable small ruby.

The [run record](manga-validation-run.json) binds both reports to source, script, dictionary, golden, and manifest hashes and records exit statuses **1/0** (corpus/semantics). The wrapper produces both reports, clears previous report files, handles caller-relative arguments and manifest-relative PDF paths, and checks for input changes through provenance publication. An outside-project integration check confirmed that an early semantic failure leaves no stale success report and preserves exit status 2.

A separate inventory inspected 1,889 pages for text availability: Yotsuba volumes 1–5 and 15 contained embedded text on 1,172 of 1,296 pages; Jujutsu Kaisen volumes 1 and 2 and Dragon Ball Super volume 21 had no embedded text on their combined 593 pages. That inventory is not a claim of full tap coverage.

## Limits

The corpus proves source mapping and the manually checked words. It does not establish semantic correctness for every sentence. Existing text layers contain OCR mistakes, duplicate glyphs, and overlapping boxes. Names, dialect, invented terms, and damaged text may have no JMdict match. The card exposes alternate meanings because context can remain ambiguous.

Cold and subsequent-tap timings in the report come from the macOS production-service audit. They do not measure frame rates or physical-device interaction latency. The iOS tests and simulator checks validate the UIKit integration separately. Other embedded-text manga titles and physical-device performance remain useful follow-up coverage.

## Review

Three subagents reviewed the initial plan. Independent dictionary, selection, audit, reader, and semantic reviews covered the expanded validation and implementation. Their findings led to normalized dictionary indexing, noun-plus-suru handling, competing interpretations, additional verb classes, interleaved-ruby grouping, short-row orientation tests, minimum card height, and blank-margin dismissal. Review findings were checked against source, real PDFs, or executable tests before implementation.

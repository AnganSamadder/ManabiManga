# Embedded-text validation

## Merge verification, November 21, 2026

Xcode 27.2 and the iOS 27.2 simulator passed 138 Swift Testing tests, all five UI scenarios, and seven Python dictionary and signing checks. The UI regression checks rendered pixels for grammar labels and sense numbers. It failed before the contrast fix, even though the accessibility tree contained the labels. The repaired card was also inspected in light and dark mode.

A generated two-column PDF exposed a sentence boundary lost when PDFKit extracted the period before its preceding character. Tapping `日` in `日。 本語` previously selected `日本語`. The tokenizer now locates sentence terminators from their printed positions. A page-level comparison in volume 15 confirmed that lookup across hesitation marks was preserved. The full-volume audit and semantic checks below were rerun with that change.

## Release verification, November 17, 2026

Build 1.0.1, build number 2, combines the recovered bubble-context and gray-highlight work with the colloquial recognition fixes already merged in PR #4. Xcode 27.2 / iOS 27.2 validation passed 137 Swift Testing tests in 16 suites, including the five opt-in private-corpus/fixture checks, plus seven Python dictionary/signing checks. A signed Release build for the iPhone 15 Pro Max also passed code-signature verification. The final UI run passed the four reader/library-opening scenarios with zero failures. The deletion scenario passed on the same product source in the preceding run; the repeat skipped it because its disposable document had already been deleted. Pixel thresholds are unchanged, but screenshot sampling now checks each result directly instead of nesting capture inside an XCTest predicate waiter.

The source-matched reports cover 3,336 pages in all 15 Yotsuba volumes and 164 visually reviewed words across 515 glyph taps. Every usable Japanese source-glyph tap resolved, and all curated semantic checks passed. The strict audit exits 1 for two zero-width embedded-text rectangles, in volume 2 page 99 and volume 4 page 95. Neither defect is waived. These source defects cannot provide a trustworthy tap rectangle.

The new in-sentence 温暖化 regression failed before the fix. Dictionary-validated nominalizing 化 now stays within its noun instead of becoming the question particle か. The existing particle, contraction, and unrelated-homophone checks still pass. Two golden source offsets changed under the current PDFKit; rendered pages and exact character positions were checked before updating them. The original offsets remain in the golden metadata, and the PDF hashes are unchanged.

Independent code reviews checked reader cleanup, stale async results, dictionary behavior, exact source positions, and ruby handling. The reader now also checks mixed embedded/image-only ruby and geometry-based ruby ordering. Cold-page raster work remains on the UI actor; macOS audit timings do not establish physical-device frame latency.

## Recognition follow-up, November 7, 2026

The [November 7 Yotsuba audit](../../Tools/RecognitionAudit/results.md) covers all 15 local volumes: 3,336 pages and 174,905 usable Japanese source-character taps. Reading-order reconstruction, exact highlighted source positions, and tap inclusion have zero failures. The strict audit still exits 1 for the existing zero-width source glyph in volume 4, page 95; that defect remains in the denominator.

The expanded semantic suite passes 120 reviewed words across 371 glyph taps. It covers the page 42 cross-column `ついていっちゃ` and `かもしれない`, the page 52 `あ` / `うち` split, native particles and pronouns, and regressions against false column joins. The iOS unit suite reports 102 passing tests in 11 suites. Simulator inspection confirms the page 42 highlight spans the seven intended characters and shows “follow” with the contraction note; page 52 selects `あ` and `うち` independently.

This verifies usable embedded-text mapping and the reviewed meanings. It does not verify every printed word or guarantee that the first displayed dictionary sense fits its sentence. Source OCR errors, missing definitions, character names, and pages without embedded text remain documented in the audit. Private PDFs, page images, and complete lookup queues stay outside Git.

## Earlier validation

The baseline had no PDF-tap tests. After repairing the test target's duplicate mock and missing `try` calls, seven baseline tests produced 32 failures: dictionary initialization races, wrong words on the same line, whole-line selections, and text cached across documents.

## Automated checks

The earlier Xcode 26 / iOS 26 run passed 124 Swift Testing tests in 15 suites, five Python builder tests, two platform-signing checks, and four XCTest interaction scenarios. The release verification above supersedes those counts. The library UI scenario also checks rendered page pixels after two double taps to catch the black-page zoom failure.

The Swift tests generate PDFs for horizontal and vertical text, repeated words, punctuation, mixed scripts, emoji, supplementary kanji, decomposed kana, nearby and interleaved ruby, short horizontal rows, compounds, particles, and conjugations. Reader tests control asynchronous completions to prove that old lookups cannot replace a newer selection or reopen dismissed definitions. They also check exact highlight ranges, page/document invalidation, blank margins, and bounded card placement.

Dictionary tests cover immediate and concurrent lookups, alternate spellings, width normalization, all senses, restrictions, POS labels, unknown words, and common/irregular/honorific conjugations. Builder tests verify preservation of the source data and safe refusal/publication failures.

The optional UI scenarios open an imported manga from the library and a generated two-page reader fixture. The fixture checks every glyph’s light-gray rounded highlight, selection replacement, blank and close dismissal, scrollable alternative headwords, page-change cleanup, actual zoom enlargement, and lookup after zoom. A third scenario retains and reselects the word through portrait–landscape–portrait rotation, checks the close control stays reachable, and verifies lookup after a real pinch. Full-screen screenshots are normalized for UIImage orientation before pixel measurement; XCTest app screenshots omitted pixels in landscape. Its pixel registration marks and measurements are independent of production selection geometry. A failing enlargement check exposed simultaneous PDFKit/custom double-tap handling; giving the custom toggle priority fixed it. Simulator inspection additionally checked visible highlights, successive word taps, and black-margin dismissal. A double-tap zoom check exposed an invalid scale-limit path that could leave the page black; a focused regression failed before the fit-based scale fix. Water `水` showed `みず` and water definitions; `交換する` selected all four visible characters, showed dictionary form `交換`, reading `こうかん`, and exchange definitions.

The library deletion regression opens a disposable PDF, scrolls vertically on its card, swipes to reveal the dedicated Delete button, and verifies that only the target disappears and stays deleted after relaunch. It failed before the fix because the trash affordance had no action. Restoring the action exposed a Core Data invalidation crash; the library now removes the card before its record is deleted and reloads available documents on failure. Two focused model tests cover that ordering and error recovery. Reader opening and deletion use separate controls, and horizontal drags do not activate the card or block vertical scrolling.

## Manga corpus

The machine-readable [report](manga-corpus-validation.json) audits all 15 available Yotsuba volumes: **3,336 pages**, including 2,986 pages with some embedded text. These are complete volumes, rather than chapter extracts. Earlier image-only Jujutsu Kaisen checks remain negative lookup coverage; they are not included in the current all-Yotsuba report.

The audit taps every usable Japanese lexical glyph center, punctuation centers, and a reproducible grid of blank positions. It verifies exact source positions independently of the production helper, rather than comparing anagrams or trusting PDF drawing order. Body ranges must reconstruct the word in reading order, belong to the intended page, and include the tapped source glyph. Ruby ranges are checked separately. Private PDFs, rendered pages, and full extracted text stay outside Git.

The final source-matched full-volume run counted 174,906 Japanese composed source characters: 174,904 resolved taps, zero unresolved taps, and zero source-mapping invariant failures. Two source ranges have zero-width PDFKit bounds on macOS 27.2.1: Yotsuba volume 2 page 99, UTF-16 offset 0, and volume 4 page 95, offset 3. The strict audit exits **1** for these defects; neither is waived or removed from the denominator.

The audit exercised 82,290 blank probes and 1,632 punctuation probes, with 18 overlapping punctuation centers recorded separately. The 164,576 dictionary-backed taps and 10,328 dictionary misses measure coverage. A returned dictionary match can still be inappropriate to the sentence.

Independent reviewers selected words from rendered pages across chapters in all 15 volumes. The [semantic goldens](manga-semantic-goldens.json) check **164 words and 515 constituent body-glyph taps** for full surface, exact source positions, reading, dictionary status, and contextual meaning. The name case checks a cautious name hint without a fabricated reading. These are curated semantic checks; they do not label every word on every page.

The user's volume 1, page 36 example now groups compatible columns into bubble context before segmentation. In `あ恵那 いいとこにきた`, the case particle `に` stays separate from `きた` (dictionary form `来る`), instead of selecting `にき`. `恵那` can be labeled “Likely a name” from its address context. Its visible `えな` is absent from the embedded text, so the app includes the printed ruby geometrically without claiming to have read it.

New independent cases exposed wrong reading order for `写真`, an honorific-prefix interpretation of `おかえり`, literary `入る` outranking `要る` for `いらない`, and `塗る` outranking `濡れる` for `ぬれてる`. Focused regressions now require the contextual result. Written modern verb/adjective bases with short emphasis marks, such as `思うー`, retain their base lookup; unproven kana forms and nouns are not generalized by that rule. Earlier cases retain conditional/adverbial/negative forms, hiragana loanwords, and common honorifics.

## Selection geometry and safety

The overlay uses light gray at 25% alpha, 3-point screen-space padding on each side, and 4-point rounded corners. Wrapped word fragments stay separate. Geometry includes nearby printed furigana; image-only ruby supplies bounds, not invented text. Selection and definition state clear together on dismissal or navigation.

Generated fixtures verify four page rotations crossed with four content rotations, wrapped words with reversed PDF drawing order, interleaved columns, repeated identical characters at different positions, nonzero crop origins, partial ruby, punctuation boundaries, and neighboring balloons. A source-validation check rejects a selection of the wrong occurrence even when the characters are identical.

Red/green tests reproduced a damaged embedded glyph joining `日本語` into `日語` inside a closed bubble. Grouping now retains the missing-body boundary, while preserving the exemption for known small ruby. Another regression reproduces a clipped balloon border resembling a small ruby stroke. Components cut off at the outer annotation-strip edge are rejected in each source direction; inner-edge overlap remains allowed so real ruby close to the kanji is retained.

The bubble UI scenario taps `に`, both glyphs of `きた`, and the name, checks definitions and the name hint, measures gray coverage of the body and image-only ruby, and rejects yellow pixels. The other interaction scenarios cover selection replacement, dismissal, navigation, portrait–landscape rotation, double-tap zoom, and pinch zoom.

The [run record](manga-validation-run.json) binds fresh corpus and semantic reports to source, script, dictionary, golden, manifest, and PDF hashes. The validators compile production services with `-O -whole-module-optimization -num-threads 2`; those flags are recorded. The wrapper clears stale reports, checks inputs through provenance publication, and preserves strict exit statuses. An earlier compiler-equivalence check produced identical optimized and baseline output for its 116 reviewed words. The current 164-word release report uses the optimized compiler settings recorded with it.

## Limits

The corpus proves source mapping and the manually checked words. It does not establish semantic correctness for every sentence. Existing text layers contain OCR mistakes, duplicate glyphs, and overlapping boxes. Names, dialect, invented terms, and damaged text may have no JMdict match. The name hint is a conservative contextual heuristic, not a names dictionary. Volume 13, page 35 contains visible dialogue missing or corrupted in its embedded text; a source-mapping audit cannot recover it. Corrected text or OCR is required for such content. See [source issues](manga-source-issues.json). The card exposes alternate meanings because context can remain ambiguous.

Cold and subsequent-tap timings in the report come from the optimized macOS production-service audit. They do not measure frame rates or physical-device interaction latency. The iOS tests and simulator checks validate the UIKit integration separately. Other embedded-text manga titles and physical-device performance remain useful follow-up coverage.

## Review

Three subagents reviewed the initial plan. Independent dictionary, selection, audit, reader, and semantic reviews covered the expanded validation and implementation. Their findings led to normalized dictionary indexing, noun-plus-suru handling, competing interpretations, additional verb classes, interleaved-ruby grouping, short-row orientation tests, minimum card height, and blank-margin dismissal. Review findings were checked against source, real PDFs, or executable tests before implementation.

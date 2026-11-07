# Embedded Japanese text reliability plan

## Scope and evidence

Support PDF embedded text first. Do not silently OCR taps on blank artwork or image-only pages. Current failures: line-sized character bounds, discarded token offsets, cache keyed only by page number, approximate whole-block selection, untracked asynchronous lookups, no PDFView highlight, and dictionary prefix results that invent a different word. NLTokenizer splits 日本語, お母さん and inflections; Japanese NLTagger does not supply reliable lemmas.

The working tree predates this task and contains the app as uncommitted files. Preserve it as the implementation baseline. The user authorized a new private GitHub repository. The existing app is preserved on main; the reliability fixes are reviewed in a separate PR.

## Proposed implementation

1. Read embedded PDF characters using original UTF-16 offsets and per-character range-selection geometry. Map every visible character back to its source range. Separate spatially disconnected runs, directions, and font scales (ruby). Preserve punctuation and spaces as boundaries. Join layout-inserted newlines only when glyph geometry demonstrates continuation. Bound cache size and key by PDFPage identity.
2. Hit-test actual glyphs with a small font-relative tolerance. Blank taps, punctuation and image-only pages return no word. Resolve the containing Japanese run with dictionary-backed segmentation: use native token ranges as seeds, exact dictionary candidates and POS-constrained deinflection to keep compounds and inflected words together. Never use a dictionary prefix as a definition. Keep source surface/ranges separate from dictionary headword. Build precise PDFSelection from the matched character ranges, including repeated words and supplementary Unicode.
3. Serialize dictionary connection/cache access and ensure initialization finishes before first lookup. Rebuild from authoritative JMdict with all spellings/readings, English senses and per-sense POS/restrictions; retain priority ordering and expose other exact homographs. Support common ichidan/godan/irregular/adjective inflections with POS checks. Preserve source provenance/license. Do not claim complete coverage of names, slang or OCR-corrupt text.
4. Track/cancel lookups and reject stale completions after new taps, dismissal, navigation or disappearance. Publish selection as soon as resolved; bind PDFView's colored selection and clear it with definition state. Refresh coordinator inputs. Convert selection bounds to reader-view coordinates, anchor a bounded scrollable definition card away from the selected word, and allow successive word taps without a full-screen overlay swallowing them.
5. Add deterministic embedded-PDF regression fixtures for horizontal/vertical text, repeated terms, kanji/kana compounds, mixed scripts, punctuation, blank areas, ruby-sized neighbors, layout newlines, supplementary Unicode, separate documents and page transitions. Add dictionary regression cases for false prefix matches, alternate forms, inflections and >5 senses. Fix the duplicate test mock that currently prevents the test target building.
6. Run a local corpus audit across every page of every available title/volume with real tap coordinates, source-range/selection invariants, dictionary hit/miss counts, and measured latency. Review a curated set of actual page words manually in simulator; statistics prove mapping/coverage, not semantic ground truth. Keep copyrighted manga and full text out of Git. Record exact files/pages/taps and inaccessible files without claiming coverage.

## Acceptance criteria

- Every recognized tap's selection text equals its visible surface, includes the tapped glyph, and excludes unrelated bubbles/ruby.
- Blank/punctuation/image-only taps do not invent a nearby word or definition.
- Selected word remains visibly highlighted while definition is shown; dismissal/page changes remove both.
- Latest tap wins even when earlier asynchronous work finishes later.
- マンガ, コンピューター, 奇麗 and 読んだ do not return unrelated prefix entries; all available JMdict English senses remain inspectable.
- App builds; focused and nearby tests pass; real-corpus limitations and unresolved linguistic ambiguity are documented.

## Known validation constraints

Some iCloud files initially returned Resource deadlock avoided. Finder downloads made complete Yotsuba volumes 1–3 and Jujutsu Kaisen volumes 0–2 available for validation. The available Jujutsu Kaisen PDFs have no embedded text, so positive real-manga tap evidence remains limited to Yotsuba. Synthetic fixtures do not establish multi-title semantic coverage. No dictionary can guarantee definitions for all proper names or colloquial forms.

## Review amendments accepted

Three independent reviewers checked this plan. Dictionary candidates carry a resolved result and stable source entry IDs so a later homograph lookup cannot change the selected meaning. Segmentation uses a bounded dynamic program with native unknown-token edges, penalties for crossing native boundaries/particles and long expressions, deterministic ranking, and exact dictionary/POS-validated inflection candidates. It must include negative goldens such as 学校には猫がいる and 日本語を勉強した.

Real Yotsuba PDFs demonstrate that PDFKit characterBounds(at:) can count glyphs differently from page.string's inserted newlines. Use selection(for: sourceNSRange).bounds(for:) and verify its text instead. Preserve layout-newline joins only when adjacent glyph geometry supports them. Corpus reporting separates source-layer OCR errors from selection defects, and text-free pages from dictionary misses. Include cold/warm timing and source-range invariants; manually review curated words against rendered pages.

## Resumed validation after Finder downloads

Preserve complete Yotsuba volumes 1–3 and Jujutsu Kaisen volumes 0–2 outside Git. Replace sampled copies with complete volumes in the corpus manifest so page totals stay unique. Tighten the audit to fail unresolved lexical taps, include supported iteration marks, fingerprint the input PDFs, and probe punctuation centers separately from blank space.

Two independent semantic reviewers selected words across chapters in volumes 1 and 3. Their checks reproduced rare-compound splitting (翻訳家), priority ties (いっぱい and きらい), and elongated conjugation boundaries (わかったー). Use explicit expected surfaces, source ranges, headwords, readings and contextual senses in a separate semantic check. Favor complete known compounds without merging particle-delimited clauses; preserve raw JMdict commonness evidence; relax trailing elongation only for a validated dictionary stem. Display competing meanings explicitly when the text remains ambiguous.

The simulator acceptance test must tap real UI coordinates and inspect localized highlight pixels, definitions, successive selection, blank dismissal, page-change cleanup and lookup after zoom. A generated two-page test PDF provides independent screenshot registration marks; private manga remains separate evidence.

The completed service validation covers 1,411 pages, 36,196 lexical glyph taps, and 49 visually reviewed words with 158 constituent taps. All mapping and curated semantic checks pass. Source OCR errors, 2,882 dictionary-miss taps, contextual ambiguity, and the lack of a second positive embedded-text title remain documented limits.

The interaction test reproduced a second zoom defect: PDFKit and the custom double-tap handler could both recognize the same gesture, leaving the page fitted. The custom double tap now takes precedence over competing tap recognizers while pan and pinch behavior remains available. Both simulator interaction scenarios pass, including measured enlargement and lookup on the enlarged page.

## Continued validation and review fixes

Finder downloads made full volumes 4–5 available. Replace their chapter samples without duplicating pages: 1,806 pages across the same 43 inputs. Independent review adds 23 semantic words, bringing the total to 72 words and 251 constituent taps across five volumes.

Reproduce and repair missing conditional, negative and adjective-adverb forms; hiragana loanword spellings; kana honorific nouns; and rotated-PDF reading order. Preserve source geometry for highlights and invalidate cached layout when rotation or crop bounds change. Unusable body glyphs must block invented joins; known small ruby failures must not split the body word. Exact native entries and grammatical inflections must precede katakana conversion, with an explicit regression for よーく versus ヨーク.

Keep the zero-width source range on volume 4 page 95 as a strict audit failure, with its PDF hash and bounds recorded. Produce semantic evidence even when that corpus check fails. Persist source/manifest/report fingerprints, clear stale reports, and resolve relative paths before running validators. Verify highlights through device rotation and actual pinch zoom using orientation-correct full-screen pixels.

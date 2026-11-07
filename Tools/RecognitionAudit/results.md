# Yotsuba recognition results

The final production services were exercised against all 15 local Yotsuba PDFs: 3,336 pages, including 2,986 with embedded text. All 174,905 usable Japanese glyph-center taps resolved. Exact source ranges, reading order, selected PDF characters, and tap inclusion passed with no invariant failures. One additional Japanese source character has zero-width geometry in volume 4, page 95; the strict audit exits 1 for that defect.

The semantic suite passes 120 reviewed word cases across 371 glyph taps. Page 42 now joins `ついていっちゃ` across the vertical-column boundary and finds `ついていく` (“follow”). It also joins `かもしれない` (“may/might”). Page 52 keeps `あ` and `うち` separate. Regression cases reject false joins such as `ちゃんじゃ` becoming a salted-fish entry and `からきました` becoming `辛い`. Additional review cases keep `は` separate in `他には／ないかな`, keep `は` and `いい` separate in `今日はいい`, and preserve `おんだんか` as `温暖化` (“global warming”).

| Measurement | Committed baseline | Final |
| --- | ---: | ---: |
| Usable Japanese character taps | 174,905 | 174,905 |
| Unresolved usable taps | 0 | 0 |
| Source-selection invariant failures | 0 | 0 |
| Invalid source geometry | 1 | 1 |
| Taps with a dictionary result | 164,185 | 164,391 |
| Taps without a dictionary result | 10,720 | 10,514 |
| Distinct selected occurrences | 76,914 | 77,027 |
| Selected occurrences without a definition | 4,696 | 4,603 |

A dictionary result does not establish the right meaning. The before/after comparison records 1,111 introduced selections, 998 removed selections, and 13,437 changed lookups at unchanged source positions. Volume 1 changed selections were inspected as text differences, with suspicious cases and selected examples from other volumes checked against rendered pages. A nine-page comparison verified that the boundary changes preserve previously correct words, including warming, question words, and a roar sound effect. The full corpus has not been manually transcribed or semantically labeled word by word. Of the 120 reviewed cases, 114 require the expected sense in the primary dictionary entry; six explicitly allow an alternative entry. None requires that sense to be displayed first.

Embedded OCR also contains errors outside tokenization: printed `もっともっと` appears as `もっともつと`, printed `いっしょ` appears as `いっしよ`, and page 42 has embedded dialogue over artwork with no matching visible text. These observations are recorded in `source-layer-observations.json`. Missing definitions still include names, fragments, sound effects, and damaged source text.

On the shared macOS development machine, cold-page median/p95 times were 8.52/62.56 ms before and 9.86/51.84 ms after. Warm-tap median/p95 times were 0.089/8.30 ms before and 0.095/6.66 ms after. Both executables used `-O -whole-module-optimization -num-threads 2 -parse-as-library`. The final binary combines the two validation entry points, and concurrent development work varied during these runs. These numbers do not establish a controlled speed improvement or physical-iPhone latency.

`results.json` records per-volume counts, input PDF hashes, frozen production and validation hashes, report fingerprints, and the remaining strict failure. `semantic-validation.json` records each reviewed result. Full private reports and lookup queues remain under `/tmp/yotsuba-recognition-audit/`. The final run is `final8`; earlier partial runs are not final evidence. The baseline is committed revision `9d2ff8b8621a873188e477a3f7f415486fc2e324`.

For learner-facing follow-up, prioritize correcting selection/text, explaining casual grammar in its sentence, and an editable character-name glossary. The detailed proposals are in `learner-recommendations.md`.

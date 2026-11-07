# Yotsuba recognition audit

This audit exercises every usable Japanese text-layer character in the 15 local Yotsuba PDFs. It checks tap selection, exact source positions, dictionary coverage, and separately reviewed semantic examples. A dictionary hit does not prove that the selected word or meaning fits the sentence.

Private PDFs, page renders, and complete word-review queues stay outside the repository. The results in `results.md` and `results.json` record aggregate counts, source hashes, and defects. `semantic-validation.json` contains the reviewed word checks. `learner-recommendations.md` describes changes suggested by the review. `source-layer-observations.json` records visible text that differs from the embedded layer.

From `ios/`, compile the production services and audit:

```sh
swiftc -O -whole-module-optimization -num-threads 2 -parse-as-library \
  ManabiManga/Services/DictionaryService.swift \
  ManabiManga/Services/JapaneseDeinflector.swift \
  ManabiManga/Services/TokenizerService.swift \
  scripts/audit_manga_corpus.swift -o /tmp/audit-manga
```

Supply local PDFs and keep the optional lookup queue outside Git:

```sh
/tmp/audit-manga --database ManabiManga/Resources/jmdict.db \
  --source-directory ManabiManga/Services \
  --output /tmp/yotsuba-audit.json \
  --lookup-review-output /tmp/yotsuba-lookups.jsonl \
  /path/to/private/yotsuba/*.pdf
```

The optional JSONL queue contains each distinct selected occurrence once, with its page, exact UTF-16 ranges, selected text, reading, primary definitions, and alternative headwords. It is an unreviewed queue, not a correctness label. The audit exits 1 for unresolved taps, invalid source geometry, or source-position failures. Known source defects remain failures.

Run `scripts/check_manga_semantics.swift` against `docs/manga-semantic-goldens.json` to check the reviewed meanings. Those goldens require the intended word, reading, a dictionary entry containing the expected sense, reading-order source ranges, and exact PDFSelection positions. Most cases require the primary entry; six explicitly allow an alternative. They do not require that sense to be displayed first. Wrapped words may have a PDF extraction order different from their reading order; each order is checked against the appropriate source representation.

Compare two complete private queues to review changes in segmentation and meaning:

```sh
python3 Tools/RecognitionAudit/compare_lookup_reviews.py \
  /tmp/baseline-lookups.jsonl /tmp/candidate-lookups.jsonl \
  --output /tmp/yotsuba-lookup-changes.json
```

Run that command from the repository root. The comparison reports introduced and removed source-range selections separately from changed lookups at the same positions. Inspect the changes against rendered pages before calling them improvements.

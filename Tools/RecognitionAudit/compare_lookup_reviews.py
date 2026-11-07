#!/usr/bin/env python3
"""Compare private complete lookup queues without treating matches as correctness.

The detailed output contains manga words and belongs outside Git.
Accepts the audit's JSONL output and the initial audit's private JSON array.
"""
import argparse
import json
from pathlib import Path


def read_queue(path):
    text = Path(path).read_text()
    records = json.loads(text) if text.lstrip().startswith("[") else [
        json.loads(line) for line in text.splitlines() if line.strip()
    ]
    result = {}
    for record in records:
        ranges = record.get("sourceRangesUTF16")
        if ranges is None:
            ranges = [list(map(int, part.split(":"))) for part in record["offsets"].split(",")]
        row = {
            "filename": record.get("filename", record.get("file")),
            "page": record["page"],
            "sourceRangesUTF16": ranges,
            "surface": record["surface"],
            "headword": record.get("headword") or "",
            "reading": record.get("reading") or "",
            "definitions": record.get("definitions", record.get("gloss", [])),
        }
        key = (row["filename"], row["page"], tuple(sorted(tuple(r) for r in ranges)))
        if key in result:
            raise ValueError(f"Duplicate selection in {path}: {key}")
        result[key] = row
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline")
    parser.add_argument("candidate")
    parser.add_argument("--output", required=True, help="Private detailed JSON output, outside Git")
    args = parser.parse_args()
    baseline, candidate = read_queue(args.baseline), read_queue(args.candidate)
    if {key[0] for key in baseline} != {key[0] for key in candidate}:
        raise ValueError("The queues cover different document sets; compare complete runs of the same corpus")
    introduced = [row for key, row in candidate.items() if key not in baseline]
    removed = [row for key, row in baseline.items() if key not in candidate]
    changed = []
    for key in baseline.keys() & candidate.keys():
        before, after = baseline[key], candidate[key]
        if any(before[field] != after[field] for field in ["surface", "headword", "reading", "definitions"]):
            changed.append({"before": before, "after": after})
    changed.sort(key=lambda row: (row["after"]["filename"], row["after"]["page"], row["after"]["sourceRangesUTF16"]))
    summary = {
        "baselineOccurrences": len(baseline),
        "candidateOccurrences": len(candidate),
        "introducedSelections": len(introduced),
        "removedSelections": len(removed),
        "changedLookupsAtSamePositions": len(changed),
        "baselineWithoutDefinition": sum(not row["definitions"] for row in baseline.values()),
        "candidateWithoutDefinition": sum(not row["definitions"] for row in candidate.values()),
    }
    output = {
        "scope": "Changed selections and primary lookups for manual review. Counts do not measure semantic accuracy.",
        "summary": summary,
        "introducedSelections": introduced,
        "removedSelections": removed,
        "changedLookupsAtSamePositions": changed,
    }
    Path(args.output).write_text(json.dumps(output, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(summary, sort_keys=True))


if __name__ == "__main__":
    main()

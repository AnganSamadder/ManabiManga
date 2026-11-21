#!/bin/bash
# Rebuild both validators from current production code before checking private PDFs.
set -euo pipefail
if [[ $# -ne 3 ]]; then
  echo "Usage: $0 PRIVATE_PDF_DIRECTORY CORPUS_MANIFEST_JSON OUTPUT_DIRECTORY" >&2
  exit 2
fi
# Resolve caller-relative arguments before switching to the project directory.
mkdir -p "$3"
output_directory="$(cd "$3" && pwd -P)"
for report in manga-corpus-validation.json manga-semantic-validation.json manga-validation-run.json; do
  if [[ -f "$output_directory/$report" ]]; then unlink "$output_directory/$report"; fi
done
pdf_directory="$(cd "$1" && pwd -P)"
manifest_path="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
project_directory="$(cd "$(dirname "$0")/.." && pwd -P)"
if [[ ! -f "$manifest_path" ]]; then
  echo "Corpus manifest not found: $manifest_path" >&2
  exit 2
fi
validation_directory="$(mktemp -d /tmp/manabi-validation.XXXXXX)"
cleanup() {
  for binary in "$validation_directory/audit" "$validation_directory/semantics"; do
    if [[ -f "$binary" ]]; then unlink "$binary"; fi
  done
  rmdir "$validation_directory"
}
trap cleanup EXIT
cd "$project_directory"
services=(ManabiManga/Services/DictionaryService.swift ManabiManga/Services/JapaneseDeinflector.swift ManabiManga/Services/TokenizerService.swift)
artifacts=("${services[@]}" ManabiManga/Resources/jmdict.db scripts/audit_manga_corpus.swift scripts/check_manga_semantics.swift scripts/run_manga_validation.sh docs/manga-semantic-goldens.json)
checked_inputs=("${artifacts[@]}" "$manifest_path")
fingerprint_before="$(shasum -a 256 "${checked_inputs[@]}")"
compiler_flags=(-O -whole-module-optimization -num-threads 2 -parse-as-library)
swiftc "${compiler_flags[@]}" "${services[@]}" scripts/audit_manga_corpus.swift -o "$validation_directory/audit"
swiftc "${compiler_flags[@]}" "${services[@]}" scripts/check_manga_semantics.swift -o "$validation_directory/semantics"
if [[ "$fingerprint_before" != "$(shasum -a 256 "${checked_inputs[@]}")" ]]; then
  echo "Validation sources changed during compilation; rebuild and rerun." >&2
  exit 1
fi
# Produce both reports even when one check fails; keep the failed exit status.
audit_status=0
"$validation_directory/audit" --database ManabiManga/Resources/jmdict.db --manifest "$manifest_path" --output "$output_directory/manga-corpus-validation.json" || audit_status=$?
semantic_status=0
"$validation_directory/semantics" --database ManabiManga/Resources/jmdict.db --goldens docs/manga-semantic-goldens.json --pdf-directory "$pdf_directory" --output "$output_directory/manga-semantic-validation.json" || semantic_status=$?
if [[ "$fingerprint_before" != "$(shasum -a 256 "${checked_inputs[@]}")" ]]; then
  echo "Validation inputs changed during execution; discard results and rerun." >&2
  exit 1
fi
# Bind the fresh reports to the exact checked artifacts without private paths.
/usr/bin/python3 - "$output_directory" "$audit_status" "$semantic_status" "$manifest_path" "${#compiler_flags[@]}" "${compiler_flags[@]}" "${artifacts[@]}" <<'PYTHON'
import datetime
import hashlib
import json
import sys
from pathlib import Path
output = Path(sys.argv[1])
compiler_flag_count = int(sys.argv[5])
compiler_flags = sys.argv[6:6 + compiler_flag_count]
artifact_paths = sys.argv[6 + compiler_flag_count:]
def fingerprint(path):
    path = Path(path)
    return {"filename": path.name, "byteCount": path.stat().st_size,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
reports = [output / name for name in ("manga-corpus-validation.json", "manga-semantic-validation.json")]
record = {
    "generatedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "auditExitStatus": int(sys.argv[2]), "semanticExitStatus": int(sys.argv[3]),
    "compilerFlags": compiler_flags,
    "timingScope": "Optimized macOS validator measurements; not physical-device Debug app latency.",
    "manifest": fingerprint(sys.argv[4]),
    "artifacts": [fingerprint(path) for path in artifact_paths],
    "reports": [fingerprint(path) for path in reports if path.is_file()],
    "missingReports": [path.name for path in reports if not path.is_file()],
}
(output / "manga-validation-run.json").write_text(json.dumps(record, indent=2) + "\n")
PYTHON
if [[ "$fingerprint_before" != "$(shasum -a 256 "${checked_inputs[@]}")" ]]; then
  unlink "$output_directory/manga-validation-run.json"
  echo "Validation inputs changed while recording provenance; discard results and rerun." >&2
  exit 1
fi
if [[ "$audit_status" -ne 0 ]]; then
  echo "Corpus audit failed (exit $audit_status); semantic check exit $semantic_status. See fresh reports and manga-validation-run.json." >&2
  exit "$audit_status"
fi
exit "$semantic_status"

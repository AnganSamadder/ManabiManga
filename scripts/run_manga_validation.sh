#!/bin/bash
# Rebuild both validators from current production code before checking private PDFs.
set -euo pipefail
if [[ $# -ne 3 ]]; then
  echo "Usage: $0 PRIVATE_PDF_DIRECTORY CORPUS_MANIFEST_JSON OUTPUT_DIRECTORY" >&2
  exit 2
fi
pdf_directory="$1"
manifest_path="$2"
output_directory="$3"
project_directory="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$output_directory"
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
artifacts=("${services[@]}" ManabiManga/Resources/jmdict.db scripts/audit_manga_corpus.swift scripts/check_manga_semantics.swift docs/manga-semantic-goldens.json)
fingerprint_before="$(shasum -a 256 "${artifacts[@]}")"
swiftc -parse-as-library "${services[@]}" scripts/audit_manga_corpus.swift -o "$validation_directory/audit"
swiftc -parse-as-library "${services[@]}" scripts/check_manga_semantics.swift -o "$validation_directory/semantics"
if [[ "$fingerprint_before" != "$(shasum -a 256 "${artifacts[@]}")" ]]; then
  echo "Validation sources changed during compilation; rebuild and rerun." >&2
  exit 1
fi
"$validation_directory/audit" --database ManabiManga/Resources/jmdict.db --manifest "$manifest_path" --output "$output_directory/manga-corpus-validation.json"
"$validation_directory/semantics" --database ManabiManga/Resources/jmdict.db --goldens docs/manga-semantic-goldens.json --pdf-directory "$pdf_directory" --output "$output_directory/manga-semantic-validation.json"
if [[ "$fingerprint_before" != "$(shasum -a 256 "${artifacts[@]}")" ]]; then
  echo "Validation inputs changed during execution; discard results and rerun." >&2
  exit 1
fi

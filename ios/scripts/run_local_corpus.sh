#!/bin/bash
# Opt-in local simulator validation; private manga PDFs never enter the repository.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 SIMULATOR_UDID PRIVATE_PDF_DIRECTORY [DERIVED_DATA_DIRECTORY]" >&2
  exit 2
fi
simulator_id="$1"
corpus_directory="$2"
derived_directory="${3:-/tmp/ManabiMangaCorpusDerivedData}"
project_directory="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -d "$corpus_directory" ]]; then
  echo "Corpus directory does not exist: $corpus_directory" >&2
  exit 2
fi
cd "$project_directory"
xcodebuild build-for-testing -project ManabiManga.xcodeproj -scheme ManabiManga \
  -destination "platform=iOS Simulator,id=$simulator_id" -derivedDataPath "$derived_directory" CODE_SIGNING_ALLOWED=NO
xcrun simctl install "$simulator_id" "$derived_directory/Build/Products/Debug-iphonesimulator/ManabiManga.app"
app_directory="$(xcrun simctl get_app_container "$simulator_id" com.angansamadder.ManabiManga data)"
validation_directory="$app_directory/Documents/ValidationCorpus"
mkdir -p "$validation_directory"
# Use a dedicated simulator. Existing PDFs in this validation directory participate too.
for pdf_path in "$corpus_directory"/*.pdf; do
  [[ -f "$pdf_path" ]] || continue
  cp "$pdf_path" "$validation_directory/"
done
xcodebuild test-without-building -project ManabiManga.xcodeproj -scheme ManabiManga \
  -destination "platform=iOS Simulator,id=$simulator_id" -derivedDataPath "$derived_directory" \
  -parallel-testing-enabled NO -only-testing:ManabiMangaTests/LocalMangaCorpusTests CODE_SIGNING_ALLOWED=NO
cp "$validation_directory/audit-results.json" "$corpus_directory/ios-audit-results.json"
echo "Results: $corpus_directory/ios-audit-results.json"

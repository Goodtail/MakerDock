#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:?Choose an empty output directory}
mkdir -p "$out"
for variant in MakerDock MakerDock-dev; do
  folder="$out/$variant-Chrome"
  mkdir "$folder"
  cp ChromeExtension/{shared.js,manifest.json,bridge.js,README.md} "$folder/"
  if [[ "$variant" == MakerDock-dev ]]; then
    sed -i '' 's|makerdock://chrome|makerdock-dev://chrome|' "$folder/shared.js"
    sed -i '' 's|MakerDock for MakerWorld|MakerDock-dev for MakerWorld|' "$folder/manifest.json"
  fi
  ditto -c -k --keepParent "$folder" "$folder.zip"
done

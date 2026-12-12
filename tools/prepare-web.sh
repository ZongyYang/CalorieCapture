#!/bin/bash
# Stage only public files, never a checkout, credential or data snapshot.
set -euo pipefail
cd "$(dirname "$0")/.."
site=${1:?Provide an empty staging directory}
mkdir -p "$site"
if [[ -n "$(ls -A "$site")" ]]; then
    echo "Staging directory must be empty" >&2
    exit 1
fi
mkdir -p "$site/web" "$site/tools/data-sync"
cp web/{index.html,style.css,app.mjs,views.mjs,data.mjs,icon.png,icons.svg,LUCIDE-LICENSE.txt,sw.js} "$site/web/"
cp tools/data-sync/{merge,github-store,synchronize}.mjs "$site/tools/data-sync/"
cp tools/web-redirect.html "$site/index.html"
touch "$site/.nojekyll"

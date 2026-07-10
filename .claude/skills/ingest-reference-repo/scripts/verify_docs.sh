#!/usr/bin/env bash
# Verify a per-repo docs folder: every page has a `## Source` section, and every
# relative markdown link between pages resolves to a real file.
#
# Usage: verify_docs.sh docs/<repo-name>

set -uo pipefail

DOCS_DIR="${1:?Usage: verify_docs.sh docs/<repo-name>}"

if [ ! -d "$DOCS_DIR" ]; then
  echo "ERROR: $DOCS_DIR does not exist" >&2
  exit 1
fi

fail=0

echo "== Checking every page has a '## Source' section (index README.md files are exempt) =="
while IFS= read -r f; do
  if [ "$(basename "$f")" = "README.md" ]; then
    continue
  fi
  if ! grep -q "^## Source" "$f"; then
    echo "MISSING Source section: $f"
    fail=1
  fi
done < <(find "$DOCS_DIR" -name "*.md")

echo
echo "== Checking relative markdown links resolve =="
while IFS= read -r f; do
  dir=$(dirname "$f")
  grep -oE '\[[^]]*\]\((\.\./|\./)[a-zA-Z0-9_/.-]+\.md[^)]*\)' "$f" 2>/dev/null | \
    sed -E 's/.*\(([^)#]+)([#][^)]*)?\)/\1/' | while read -r link; do
      target=$(python3 -c "import os,sys; print(os.path.normpath(os.path.join(sys.argv[1], sys.argv[2])))" "$dir" "$link" 2>/dev/null)
      if [ -z "$target" ] || [ ! -f "$target" ]; then
        echo "BROKEN link in $f: $link"
      fi
    done
done < <(find "$DOCS_DIR" -name "*.md")

echo
echo "== File inventory =="
find "$DOCS_DIR" -name "*.md" | sort | xargs wc -l | tail -1

echo
if [ "$fail" -eq 0 ]; then
  echo "Source-section check: OK (link-check output above; empty means no broken links found)"
else
  echo "Source-section check: FAILED — see MISSING lines above"
fi

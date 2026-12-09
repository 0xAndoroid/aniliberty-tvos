#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

swiftlint version
stderr=$(mktemp)
trap 'rm -f "$stderr"' EXIT
rc=0
swiftlint lint 2>"$stderr" || rc=$?
cat "$stderr" >&2
if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi
if grep -Eiq 'falling back to default configuration|not a valid rule identifier|requires SourceKit|could not load.*sourcekit' "$stderr"; then
  echo "::error::SwiftLint did not load SourceKit or repository configuration."
  exit 1
fi

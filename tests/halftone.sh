#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
tool=./effects/halftone/Halftone.command
fixture=effects/halftone/examples/sunset.png
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
input="$tmp/Sample photo.png"
output="$tmp/Sample photo-halftone.png"
cp "$fixture" "$input"

"$tool" "$input"
cmp "$fixture" "$input"
test -s "$output"
sips -g format -g pixelWidth -g pixelHeight "$output" > "$tmp/info"
grep -q 'format: png' "$tmp/info"
grep -q 'pixelWidth: 432' "$tmp/info"
grep -q 'pixelHeight: 288' "$tmp/info"
cp "$output" "$tmp/first.png"

# Exercise the Finder-style path prompt and protect the first result.
printf "'%s'\n" "$input" | "$tool"
test -s "$tmp/Sample photo-halftone-2.png"
cmp "$tmp/first.png" "$output"
cmp "$fixture" "$input"

if "$tool" "$tmp/missing.png" 2>/dev/null; then
    echo "Expected an error for a missing input" >&2
    exit 1
fi
echo "Halftone checks passed."

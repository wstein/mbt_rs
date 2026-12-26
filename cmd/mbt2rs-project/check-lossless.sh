#!/usr/bin/env bash
# Exercise the private source representation without adding a public probe API
# or leaving a copy of viewer code in this repository.
set -eu
module=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
viewer=${1:?original MoonBit project}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp "$module/moon.mod" "$tmp/"
cp -R "$module/mbt2rs" "$tmp/"
cp -R "$module/.mooncakes" "$tmp/"
python3 - "$tmp" "$viewer" <<'PY'
import json
from pathlib import Path
import sys
probe, viewer = map(Path, sys.argv[1:])
cases = []
for name in ["model.mbt", "markdown.mbt", "ci.mbt", "cmd/view/main.mbt"]:
    data = (viewer/name).read_bytes()
    text = json.dumps(data.decode("utf-8"),ensure_ascii=False)
    cases.append(r'''///|
test "source proof NAME" {
  let input = SOURCE
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let doc = read_source(input, items).unwrap()
  assert_eq(doc.declarations.length(),items.length())
  let rebuilt = @utf8.encode(doc.rebuild())
  assert_eq(rebuilt.length(),BYTE_COUNT)
  assert_eq(rebuilt,@utf8.encode(input))
  let notes = doc.parts.filter(fn(p) { p.tag is Comment(_) })
  println("proof NAME: \{doc.declarations.length()} declarations, \{notes.length()} notes, \{doc.parts.length()} pieces, \{rebuilt.length()} bytes")
}
'''.replace("NAME",name).replace("BYTE_COUNT",str(len(data))).replace("SOURCE",text))
(probe/"mbt2rs"/"source_proof_wbtest.mbt").write_text("\n".join(cases))
PY
(
    cd "$tmp"
    moon test --target native mbt2rs --filter 'source proof *'
) > "$tmp/log"
grep '^proof ' "$tmp/log"
test "$(grep -c '^proof ' "$tmp/log")" = 4

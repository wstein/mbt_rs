#!/usr/bin/env bash
# The model imports cache record types, JSON and object abbreviations. Generate
# those data declarations from the same source tree and link the Rust host API.
set -eu
tool=${1:?native mbt2rs-project executable}
viewer=${2:?original MoonBit directory}
output=${3:?generated model.rs}
support=$(cd "$(dirname "$0")" && pwd -P)/model-support.rs
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/original" "$tmp/crate/src/generated"
cp "$viewer"/{moon.mod,moon.pkg,*.mbt,*.c} "$tmp/original/"
cmp "$viewer/model.mbt" "$tmp/original/model.mbt"
cat > "$tmp/original/comparison_wbtest.mbt" <<'MBT'
test "model JSON comparison" {
  let aliases = Aliases::new()
  let records = parse_log("abcdef1234\u{0}older:abc123456 def123456\u{0}tree123456\u{0}2025-01-01T10:20:30Z\u{0}Ada\u{0}title\u{0}")
  println("OBS " + commit_json(records[0], aliases, false, "other").stringify())
  let stat : DiffStat = { files: 3, added: 5, deleted: 1, binary: 2 }
  println("OBS " + commit_json(records[0], aliases, true, "head", stat=Some(stat), no_branch=true).stringify())
  println("OBS " + aliases.commit_oid(aliases.commit("xyz")).unwrap())
  println("OBS " + aliases.ref_name(aliases.ref_id("refs/heads/topic")).unwrap())
  println("OBS " + aliases.object_oid(aliases.object_id("xyz")).unwrap())
  println("OBS " + aliases.changes_build_count().to_string())
  println("OBS " + (aliases.commit_oid("unknown") is None).to_string())
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'model JSON comparison' .
) > "$tmp/moon"
sed -n '/^priv struct CardFacts {/,/^}/p' "$viewer/cards.mbt" > "$tmp/deps.mbt"
sed -n '/^priv struct CurrentChangeHistory {/,/^}/p; /^priv struct Changes {/,/^}/p' "$viewer/changes.mbt" >> "$tmp/deps.mbt"
sed -n '/^pub struct Shorts {/,/^}/p' "$viewer/shorts.mbt" >> "$tmp/deps.mbt"
sed -n '/^pub struct DiffStat {/,/^}/p' "$viewer/stats.mbt" >> "$tmp/deps.mbt"
cat > "$tmp/deps.json" <<'JSON'
{"crate_dir":"crate","sources":[{"input":"deps.mbt","output":"deps.rs"}],"adapters":[],"check":[]}
JSON
"$tool" "$tmp/deps.json"
# Dependency declarations use the runtime definitions emitted in model.rs.
sed -n '/^\(pub \)\?struct [A-Za-z]* {$/,/^}/p' "$tmp/crate/src/generated/deps.rs" > "$tmp/records.rs"
test "$(grep -c 'struct ' "$tmp/records.rs")" = 5
cat "$(dirname "$support")/json-support.rs" "$support" "$tmp/records.rs" "$output" > "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    let aliases = Aliases::new();
    let mut records = parse_log("abcdef1234\0older:abc123456 def123456\0tree123456\02025-01-01T10:20:30Z\0Ada\0title\0".to_owned()).unwrap();
    let commit = records.pop().unwrap();
    let mut second = parse_log("abcdef1234\0older:abc123456 def123456\0tree123456\02025-01-01T10:20:30Z\0Ada\0title\0".to_owned()).unwrap();
    println!("OBS {}", commit_json(commit, &aliases, false, "other".to_owned(), None, None, None));
    let stat = DiffStat { files: 3, added: 5, deleted: 1, binary: 2 };
    println!("OBS {}", commit_json(second.pop().unwrap(), &aliases, true, "head".to_owned(), Some(Some(stat)), Some(true), None));
    println!("OBS {}", aliases.commit_oid(aliases.commit("xyz".into())).unwrap());
    println!("OBS {}", aliases.ref_name(aliases.ref_id("refs/heads/topic".into())).unwrap());
    println!("OBS {}", aliases.object_oid(aliases.object_id("xyz".into())).unwrap());
    println!("OBS {}", aliases.changes_build_count());
    println!("OBS {}", aliases.commit_oid("unknown".into()).is_none());
}
RS
rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/compare"
"$tmp/compare" > "$tmp/rust"
python3 - "$tmp/moon" "$tmp/rust" <<'PY'
import json, pathlib, sys
def results(path):
    observations = [line[4:] for line in pathlib.Path(path).read_text().splitlines() if line.startswith("OBS ")]
    assert len(observations) == 7, observations
    return [json.loads(value) if value.startswith("{") else value for value in observations]
left, right = map(results, sys.argv[1:])
assert left == right, (left, right)
PY
# Changing the alias allocator must be visible even when both Rust builds work.
sed 's/i32::wrapping_add(((table.len()) as i32), 1)/i32::wrapping_add(((table.len()) as i32), 2)/' "$tmp/compare.rs" > "$tmp/mutated.rs"
if cmp -s "$tmp/compare.rs" "$tmp/mutated.rs"; then
    echo 'alias allocator mutation did not match generated code' >&2
    exit 1
fi
rustc --edition 2024 "$tmp/mutated.rs" -o "$tmp/mutated"
"$tmp/mutated" > "$tmp/wrong"
if cmp -s "$tmp/wrong" "$tmp/rust"; then
    echo 'comparison missed a shifted alias allocation' >&2
    exit 1
fi

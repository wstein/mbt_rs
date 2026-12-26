#!/usr/bin/env bash
# Drive the scheduling state machine at identical times in both runtimes.
set -eu
viewer=${1:?original MoonBit directory}
generated=${2:?generated directory}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/original"
cp "$viewer"/{moon.mod,moon.pkg,*.mbt,*.c} "$tmp/original/"
cmp "$viewer/ci.mbt" "$tmp/original/ci.mbt"
cat > "$tmp/original/comparison_wbtest.mbt" <<'MBT'
test "CI scheduling comparison" {
  let runs = CiRuns::new()
  for (head, now, loading) in [
    ("a", 0L, false), ("a", 1L, false), ("a", 1800000L, false),
    ("b", 1800001L, true), ("b", 1800002L, false),
    ("b", 2700000L, false), ("b", 2700001L, false),
    ("b", 2700002L, false), ("b", 4500001L, false),
  ] {
    runs.loading = loading
    let take = runs.take(head, now)
    println("OBS " + take.to_string() + " " + runs.due.to_string() + " " + runs.again.unwrap_or(-1L).to_string() + " " + runs.head + " " + runs.limit.to_string())
  }
  let start = 100L
  let row : Json = {"sha":"aa","workflows":[{"name":"checks","url":"https://ci","status":"running","attempt":1}]}
  runs.commits = Some([row])
  for time in [start, start + 3600000L, start + 3600001L] {
    runs.due = time + 1800000L
    runs.settle(time)
    println("OBS " + runs.due.to_string() + " " + runs.seen.length().to_string())
  }
  runs.commits = Some([])
  runs.due = 10L
  runs.settle(500L)
  println("OBS " + runs.due.to_string() + " " + runs.seen.length().to_string())
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'CI scheduling comparison' .
) > "$tmp/log"
grep '^OBS ' "$tmp/log" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 13
cat "$(dirname "$0")/json-support.rs" > "$tmp/compare.rs"
sed -n '1,/^\/\/ MoonBit declaration 3,/p; /^\/\/ MoonBit declaration 4,/,/^\/\/ MoonBit declaration 6,/p' "$generated/ci.rs" >> "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    let mut runs = CiRuns::new(None);
    for (head, now, loading) in [
        ("a", 0, false), ("a", 1, false), ("a", 1800000, false),
        ("b", 1800001, true), ("b", 1800002, false),
        ("b", 2700000, false), ("b", 2700001, false),
        ("b", 2700002, false), ("b", 4500001, false),
    ] {
        runs.loading = loading;
        let take = runs.take(head.into(), now);
        println!("OBS {take} {} {} {} {}", runs.due, runs.again.unwrap_or(-1), runs.head, runs.limit);
    }
    let start = 100i64;
    let flow = Json::Fields(BTreeMap::from([
        ("name".into(), Json::string("checks")), ("url".into(), Json::string("https://ci")),
        ("status".into(), Json::string("running")), ("attempt".into(), Json::Number(1))
    ]));
    let row = Json::Fields(BTreeMap::from([("sha".into(), Json::string("aa")), ("workflows".into(), Json::array([flow]))]));
    runs.commits = Some(vec![row]);
    for time in [start, start + 3600000, start + 3600001] {
        runs.due = time + 1800000;
        runs.settle(time);
        println!("OBS {} {}", runs.due, runs.seen.len());
    }
    runs.commits = Some(vec![]);
    runs.due = 10;
    runs.settle(500);
    println!("OBS {} {}", runs.due, runs.seen.len());
}
RS
rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/compare"
"$tmp/compare" > "$tmp/rust"
diff -u "$tmp/moon" "$tmp/rust"
sed 's/now >= at/now > at/' "$tmp/compare.rs" > "$tmp/mutated.rs"
rustc --edition 2024 "$tmp/mutated.rs" -o "$tmp/mutated"
"$tmp/mutated" > "$tmp/wrong"
if cmp -s "$tmp/moon" "$tmp/wrong"; then
    echo "comparison failed to detect a missed deadline" >&2
    exit 1
fi

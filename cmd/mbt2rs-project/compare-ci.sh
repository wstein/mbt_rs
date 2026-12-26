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
  runs.due = 9223372036854775807L
  runs.why = "rate"
  println("ANSWER " + runs.answer(commit=fn(sha) { "alias:" + sha }).stringify())
  runs.loading = true
  println("ANSWER " + runs.answer(commit=fn(sha) { "alias:" + sha }).stringify())
  runs.loading = false
  let start = 100L
  let row : Json = {"sha":"aa","workflows":[{"name":"checks","url":"https://ci","status":"running","attempt":1}]}
  runs.commits = Some([row, {"sha":""}])
  println("ANSWER " + runs.answer(commit=fn(sha) { "alias:" + sha }).stringify())
  println("ANSWER " + runs.answer(commit=fn(sha) { "next:" + sha }).stringify())
  for time in [start, start + 3600000L, start + 3600001L] {
    runs.due = time + 1800000L
    runs.settle(time)
    println("OBS " + runs.due.to_string() + " " + runs.seen.length().to_string())
  }
  runs.commits = Some([])
  runs.due = 10L
  runs.settle(500L)
  println("OBS " + runs.due.to_string() + " " + runs.seen.length().to_string())
  let docs : Array[Json] = [
    {"command":"ci","read":false,"error":"bad🌊"},
    {"command":"ci","read":true,"branch":"topic","commits":[]},
    {"command":"ci","read":true,"branch":"","commits":[],"error":null},
    {"command":"other","read":true,"branch":"ignored","commits":[]},
  ]
  for document in docs {
    runs.finish(document, 510L)
    println("OBS " + runs.why + "|" + runs.branch + "|" + runs.head + "|" + (runs.read_at > 0.0).to_string() + "|" + runs.due.to_string())
    let count = runs.commits.unwrap_or([]).length()
    println("LEAF " + runs.why + "|" + runs.branch + "|" + runs.head + "|" + (runs.read_at > 0.0).to_string() + "|" + count.to_string())
  }
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'CI scheduling comparison' .
) > "$tmp/log"
grep '^OBS ' "$tmp/log" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 17
cat "$(dirname "$0")/json-support.rs" > "$tmp/compare.rs"
surface=$(python3 "$(dirname "$0")/check-viewer-surface.py" ci "$viewer/ci.mbt" "$generated/ci.rs" "$tmp/leaves.rs")
if [ "$surface" = owned ]; then
    # The unmodified finish method writes these scalar fields. Record the
    # boundary call to the rejected settle method without simulating its
    # scheduling behaviour. No MoonBit method is implemented here.
    cat >> "$tmp/compare.rs" <<'RS'
use Json::{Fields as Object, Null};
#[derive(Default)]
struct CiRuns {
    why: String, branch: String, head: String, read_at: f64,
    again: Option<i64>, commits: Option<Vec<Json>>, calls: Vec<i64>,
}
impl CiRuns {
    fn settle(&mut self, time: i64) { self.calls.push(time); }
}
RS
    cat "$tmp/leaves.rs" >> "$tmp/compare.rs"
    cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    let mut runs = CiRuns { branch: "main".into(), head:"b".into(), ..Default::default() };
    for document in [
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(false)), ("error".into(), Json::string("bad🌊"))])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("topic")), ("commits".into(), Json::array([]))])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("")), ("commits".into(), Json::array([])), ("error".into(), Null)])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("other")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("ignored")), ("commits".into(), Json::array([]))])),
    ] {
        runs.finish(document,510);
        println!("LEAF {}|{}|{}|{}|{}", runs.why, runs.branch, runs.head, runs.read_at > 0.0, runs.commits.as_ref().map_or(0, Vec::len));
    }
    assert_eq!(runs.calls, [510, 510]);
}
RS
    grep '^LEAF ' "$tmp/log" > "$tmp/reference"
    test "$(wc -l < "$tmp/reference")" -eq 4
    rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/finish"
    "$tmp/finish" > "$tmp/result"
    diff -u "$tmp/reference" "$tmp/result"
    sed 's/self.branch = branch;/self.branch = "wrong".into();/' "$tmp/compare.rs" > "$tmp/bad.rs"
    if cmp -s "$tmp/compare.rs" "$tmp/bad.rs"; then
        echo 'branch mutation did not match generated code' >&2
        exit 1
    fi
    rustc --edition 2024 "$tmp/bad.rs" -o "$tmp/bad"
    "$tmp/bad" > "$tmp/aberrant"
    if cmp -s "$tmp/reference" "$tmp/aberrant"; then
        echo 'changed branch escaped the finish comparison' >&2
        exit 1
    fi
    echo 'ci: 1 declaration (finish), 4 observations and branch mutation. Full 17 timings and 4 answers require the shared seen map (6 exact rejections).'
    exit 0
fi
sed -n '1,/^\/\/ MoonBit declaration 7,/p' "$generated/ci.rs" >> "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
use Json::{Fields as Object, Null};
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
    runs.due = i64::MAX;
    runs.why = "rate".into();
    println!("ANSWER {}", runs.answer(|sha| format!("alias:{sha}")));
    runs.loading = true;
    println!("ANSWER {}", runs.answer(|sha| format!("alias:{sha}")));
    runs.loading = false;
    let start = 100i64;
    let flow = Json::Fields(BTreeMap::from([
        ("name".into(), Json::string("checks")), ("url".into(), Json::string("https://ci")),
        ("status".into(), Json::string("running")), ("attempt".into(), Json::Number(1))
    ]));
    let row = Json::Fields(BTreeMap::from([("sha".into(), Json::string("aa")), ("workflows".into(), Json::array([flow]))]));
    runs.commits = Some(vec![row, Json::Fields(BTreeMap::from([("sha".into(), Json::string(""))]))]);
    println!("ANSWER {}", runs.answer(|sha| format!("alias:{sha}")));
    println!("ANSWER {}", runs.answer(|sha| format!("next:{sha}")));
    for time in [start, start + 3600000, start + 3600001] {
        runs.due = time + 1800000;
        runs.settle(time);
        println!("OBS {} {}", runs.due, runs.seen.len());
    }
    runs.commits = Some(vec![]);
    runs.due = 10;
    runs.settle(500);
    println!("OBS {} {}", runs.due, runs.seen.len());
    for document in [
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(false)), ("error".into(), Json::string("bad🌊"))])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("topic")), ("commits".into(), Json::array([]))])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("ci")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("")), ("commits".into(), Json::array([])), ("error".into(), Null)])),
        Json::Fields(BTreeMap::from([("command".into(), Json::string("other")), ("read".into(), Json::boolean(true)), ("branch".into(), Json::string("ignored")), ("commits".into(), Json::array([]))])),
    ] {
        runs.finish(document,510);
        println!("OBS {}|{}|{}|{}|{}", runs.why, runs.branch, runs.head, runs.read_at > 0.0, runs.due);
    }
}
RS
rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/compare"
"$tmp/compare" > "$tmp/rust"
grep '^OBS ' "$tmp/rust" > "$tmp/schedule"
diff -u "$tmp/moon" "$tmp/schedule"
python3 - "$tmp/log" "$tmp/rust" <<'PY'
import json, pathlib, sys
def answers(path):
    results = [json.loads(line[7:]) for line in pathlib.Path(path).read_text().splitlines() if line.startswith("ANSWER ")]
    assert len(results) == 4, results
    return results
original, rust = map(answers, sys.argv[1:])
assert original == rust, (original, rust)
PY
sed 's/now >= at/now > at/' "$tmp/compare.rs" > "$tmp/mutated.rs"
rustc --edition 2024 "$tmp/mutated.rs" -o "$tmp/mutated"
"$tmp/mutated" > "$tmp/wrong"
if cmp -s "$tmp/moon" "$tmp/wrong"; then
    echo "comparison failed to detect a missed deadline" >&2
    exit 1
fi

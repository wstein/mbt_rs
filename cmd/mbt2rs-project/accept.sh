#!/usr/bin/env bash
set -euo pipefail

module=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$module"
python3 cmd/mbt2rs-project/check-schema.py
moon build --target native --target-dir "$tmp/build" cmd/mbt2rs-project
tool="$tmp/build/native/debug/build/cmd/mbt2rs-project/mbt2rs-project.exe"
mkdir -p "$tmp/probe/rust/src/generated"
cd "$tmp/probe"
cat > rust/Cargo.toml <<'EOF'
[package]
name = "mbt2rs-project-fixture"
version = "0.1.0"
edition = "2024"
EOF
cat > rust/src/lib.rs <<'EOF'
#[path = "generated/answer.rs"]
mod answer;
pub fn run() -> i32 {
    answer::or_zero(Some(42))
}
#[test]
fn uses_generated_function() {
    assert_eq!(run(), 42);
}
EOF
cp rust/src/lib.rs adapter.before
cat > answer.mbt <<'EOF'
pub fn or_zero(v : Int?) -> Int { if v is Some(n) { n } else { 0 } }
EOF
cat > project.json <<'EOF'
{
  "crate_dir": "rust",
  "sources": [{"input": "answer.mbt", "output": "answer.rs"}],
  "adapters": ["src/lib.rs"],
  "check": ["cargo", "test", "--offline"]
}
EOF
"$tool" project.json --check
grep -Fq 'if let Some(n) = v' rust/src/generated/answer.rs
cmp adapter.before rust/src/lib.rs
cp rust/src/generated/answer.rs answer.before
"$tool" project.json
cmp answer.before rust/src/generated/answer.rs
cmp adapter.before rust/src/lib.rs
sed 's/"answer.rs"/"..\/lib.rs"/' project.json > bad-project.json
if "$tool" bad-project.json; then
    echo 'project mode accepted an output path outside its generated directory' >&2
    exit 1
fi
printf 'handwritten\n' > rust/src/generated/answer.rs
if "$tool" project.json; then
    echo 'project mode replaced handwritten code' >&2
    exit 1
fi
test "$(cat rust/src/generated/answer.rs)" = handwritten
cp answer.before rust/src/generated/answer.rs
sed 's/"cargo", "test", "--offline"/"false"/' project.json > failing-check.json
"$tool" failing-check.json
if "$tool" failing-check.json --check; then
    echo 'project mode hid a failing check' >&2
    exit 1
fi
cmp adapter.before rust/src/lib.rs
cat > answer.mbt <<'END'
pub fn or_zero(v : Int?) -> Int { if v is Some(n) { n } else { 0 } }
fn greeting() -> String { "🌊 /* TODO(transpile): defer expression */" }
fn finish() -> Int {
  defer cleanup("*/");
  123
}
fn after() -> Int { 42 }
END
"$tool" project.json 2> reasons
out=rust/src/generated/answer.rs
grep -Fqx 'answer.mbt: declaration 3, line 3: fn finish: call cleanup: no declaration or adapter establishes its effects' reasons
test "$(grep -c '^answer.mbt: declaration ' reasons)" = 1
grep -Fq "untranslated MoonBit: $(sed -n 's/^answer.mbt: //p' reasons)" "$out"
test "$(grep -c '^// MoonBit declaration ' "$out")" = 4
test "$(grep -c '^compile_error!' "$out")" = 1
sed -n '3,6p' answer.mbt > original
sed -n '/^compile_error!/,/^}"/p' "$out" | sed '1d;$s/".*//' > recovered
cmp original recovered
grep -Fq 'fn after() -> i32' "$out"
# Drafts are separate and only overwrite drafts. Both modes audit the same input.
cp "$out" strict.before
if "$tool" project.json --draft; then exit 1; fi
cmp strict.before "$out"
mkdir rust/src/draft
draft=rust/src/draft/answer.rs
"$tool" project.json --draft 2> draft-reasons
cmp strict.before "$out"
cmp reasons draft-reasons
test "$(grep -c '^// MoonBit declaration ' "$draft")" = 4
test "$(grep -c '^// UNPROVEN:' "$draft")" = 1
grep -Fqx "// UNPROVEN: $(sed -n 's/^answer.mbt: //p' reasons)" "$draft"
grep -Fq 'fn finish() -> i32' "$draft"
grep -Fq 'fn after() -> i32' "$draft"
grep -Fqx '// |   defer cleanup("*/");' "$draft"
if grep -Fq 'compile_error!' "$draft"; then exit 1; fi
cp "$draft" draft.before
"$tool" project.json --draft
cmp draft.before "$draft"
sed 's@src/lib.rs@src/draft/answer.rs@' project.json > bad-adapter.json
if "$tool" bad-adapter.json --draft; then exit 1; fi
cmp draft.before "$draft"
cp strict.before "$draft"
if "$tool" project.json --draft; then exit 1; fi
cmp strict.before "$draft"
if "$tool" project.json --draft --check; then exit 1; fi
if "$tool" project.json --check --draft; then exit 1; fi
printf 'handwritten\n' > "$draft"
if "$tool" project.json --draft; then exit 1; fi
test "$(cat "$draft")" = handwritten
"$tool" project.json
cmp strict.before "$out"
cmp adapter.before rust/src/lib.rs
if "$tool" project.json --check > failure 2>&1; then
    echo 'an unsupported declaration compiled' >&2
    exit 1
fi
grep -Fq 'error: untranslated MoonBit' failure
printf '%s\n' 'Project mode regenerates Rust, preserves adapters, and rejects incomplete translations at compile time.'
cat > answer.mbt <<'MBT'
struct Note { text : String }
fn units(note : Note) -> Int { note.text.length() }
fn emoji() -> Int { let literal = "🌊"; let renamed = literal; renamed.length() }
fn increment(x : Int) -> Int { let mut n = x; n += 1; n }
fn decrement(x : Int) -> Int { let mut n = x; n -= 1; n }
fn twice(x : Int) -> Int { let mut n = x; n *= 2; n }
fn offset(s : String) -> Int { if s[:].find("a") is Some(n) { n } else { -1 } }
fn checked(x : Int, y : Int) -> Int { x + y }
fn defaulted(arg? : Int = 41) -> Int { arg }
fn answer() -> Int { defaulted() }
MBT
"$tool" project.json
cat > check.rs <<'RS'
include!("rust/src/generated/answer.rs");
fn main() {
    assert_eq!(units(Note { text:"🌊".into() }), 2);
    assert_eq!(emoji(), 2);
    assert_eq!(checked(i32::MAX, 1), i32::MIN);
    assert_eq!(increment(i32::MAX), i32::MIN);
    assert_eq!(decrement(i32::MIN), i32::MAX);
    assert_eq!(twice(i32::MAX), -2);
    assert_eq!(offset("🌱a".to_owned()), 2);
    assert_eq!(answer(), 41);
}
RS
rustc --edition 2024 -C overflow-checks=yes check.rs -o probe
./probe
cat > answer.mbt <<'MBT'
suberror Failure { Failed }
fn attempt() -> Int raise Failure { raise Failed }
fn answer() -> Int { try attempt() catch { _ => 41 } }
MBT
"$tool" project.json
cat > typed.rs <<'RS'
include!("rust/src/generated/answer.rs");
fn main() { assert_eq!(answer(), 41); }
RS
rustc --edition 2024 typed.rs -o typed
./typed
cat > answer.mbt <<'MBT'
fn anchor(s : String) -> String { "{{\{s}}}" }
fn escaped(s : String) -> String { "\u{41}\{s}" }
fn exact() -> String {
  #|a\nb
}
fn trimmed(s : String) -> String { s.trim().to_owned() }
fn interpolated(s : String) -> String {
  $|{{\{s}}}
}
fn fill() -> String {
  let m : Map[String, Int] = Map([])
  m["z"] = 1
  m["y"] = 2
  m["x"] = 3
  m["w"] = 4
  m["v"] = 5
  m["x"] = 9
  let out = StringBuilder()
  for k, v in m {
    out.write_string(k)
    out.write_string(v.to_string())
  }
  out.to_string()
}
fn lookup() -> Int {
  let m : Map[String, Int] = { "z": 7, "a": 3 }
  m["z"] = 9
  match m.get("z") { Some(v) => v; None => 0 }
}
MBT
"$tool" project.json
cat > order.rs <<'RS'
include!("rust/src/generated/answer.rs");
fn main() {
    assert_eq!(anchor("x".into()), "{{x}}");
    assert_eq!(escaped("x".into()), "Ax");
    assert_eq!(exact(), "a\\nb");
    assert_eq!(trimmed(" \t\u{a0}value\u{a0}\r\n".into()), "\u{a0}value\u{a0}");
    assert_eq!(interpolated("x".into()), "{{x}}");
    assert_eq!(fill(), "z1y2x9w4v5");
    assert_eq!(lookup(), 9);
}
RS
rustc --edition 2024 order.rs -o order
./order

# Compare typed method calls in generated Rust and native MoonBit. Run both
# programs on the same Unicode, nonmatching and empty strings.
cat > answer.mbt <<'MBT'
fn examples(n : Int, text : String) -> Unit {
  println(n)
  println(text.length())
  println(n.min(2))
  println(text.trim().to_owned())
  println(if text.has_prefix("test") { 1 } else { 0 })
  println(text.replace(old="a", new="X"))
  println(text.replace_all(old="a", new="X"))
  println(if text.contains("🌊") { 1 } else { 0 })
}
MBT
"$tool" project.json
cat > examples.rs <<'RS'
include!("rust/src/generated/answer.rs");
fn main() {
    examples(51, "test aba🌊".into());
    examples(-7, "  foo \t".into());
    examples(0, String::new());
}
RS
rustc --edition 2024 examples.rs -o examples
./examples > actual
cp answer.mbt reference.mbtx
cat >> reference.mbtx <<'MBT'
fn main {
  examples(51, "test aba🌊")
  examples(-7, "  foo \t")
  examples(0, "")
}
MBT
moon run --target native reference.mbtx > expected
test "$(wc -l < expected)" -eq 24
diff -u expected actual
sed 's/\.min(2)/.max(2)/' rust/src/generated/answer.rs > wrong-receiver.rs
sed 's@rust/src/generated/answer.rs@wrong-receiver.rs@' examples.rs > incorrect.rs
rustc --edition 2024 incorrect.rs -o incorrect
./incorrect > mutated-output
if cmp -s expected mutated-output; then
    echo 'inverted minimum escaped the receiver comparison' >&2
    exit 1
fi

# MoonBit compares the length before the code units. A Rust Vec<String>
# would put "aa" before "z". Keep the incompatible operation visible.
cat > answer.mbt <<'MBT'
fn ordered() -> Array[String] {
  let words = ["ba", "z", "aa", "🌊", "a", "\u{e000}"]
  words.sort()
  words
}
MBT
"$tool" project.json
grep -Fq 'compile_error!(' rust/src/generated/answer.rs
grep -Fq 'words.sort()' rust/src/generated/answer.rs
cp answer.mbt sorting.mbtx
echo 'fn main { println(ordered().join("|")) }' >> sorting.mbtx
moon run --target native sorting.mbtx > sorted
test "$(cat sorted)" = "a|z|$(printf '\356\200\200')|aa|ba|🌊"

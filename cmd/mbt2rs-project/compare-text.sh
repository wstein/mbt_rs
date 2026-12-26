#!/usr/bin/env bash
# Run the original package as a white-box test and compile the corresponding
# declarations verbatim from the project printer's output.
set -eu
viewer=${1:?original MoonBit directory}
output=${2:?generated model.rs}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/original"
cp "$viewer"/{moon.mod,moon.pkg,*.mbt,*.c} "$tmp/original/"
cmp "$viewer/model.mbt" "$tmp/original/model.mbt"
cat > "$tmp/original/comparison_wbtest.mbt" <<'MBT'
test "original model comparison" {
  for input in ["", "hi🌊", "a\u{0}\u{1f}b", "\u{7f}\u{9f}\u{61c}\u{202e}\u{2069}"] {
    println("OBS " + clean_text(input))
  }
  for value in ["short", "2026-02-13T04:05:06Z", "2026-02-13T04:05:06+01:23:45", "🌊2026-01-01T04:05:06Z"] {
    println("OBS " + viewer_date(value))
  }
  for log in ["", "broken", "abc\u{0}p q\u{0}tree\u{0}date\u{0}user\u{0}message\u{0}", "root\u{0}\u{0}t\u{0}d\u{0}a\u{0}title\u{0}"] {
    let parsed = try Ok(parse_log(log)) catch { e => Err(e) }
    match parsed {
      Err(_) => println("OBS rejected")
      Ok(items) => {
        println("OBS count " + items.length().to_string())
        for item in items {
          println("OBS " + [item.oid, item.parents.join(","), item.tree, item.date, item.author, item.title].join("|"))
        }
      }
    }
  }
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'original model comparison' .
) > "$tmp/oracle"
grep '^OBS ' "$tmp/oracle" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 14
sed -n '/^pub fn clean_text(/,/^}/p' "$output" > "$tmp/compare.rs"
sed -n '/^fn mbt_string_slice(/,/^}/p' "$output" >> "$tmp/compare.rs"
sed -n '/^fn viewer_date(/,/^}/p' "$output" >> "$tmp/compare.rs"
sed -n '/^\/\/ MoonBit declaration 1,/,/^\/\/ MoonBit declaration 4,/p' "$output" >> "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    for input in ["", "hi🌊", "a\u{0}\u{1f}b", "\u{7f}\u{9f}\u{61c}\u{202e}\u{2069}"] {
        println!("OBS {}", clean_text(input.to_owned()));
    }
    for value in ["short", "2026-02-13T04:05:06Z", "2026-02-13T04:05:06+01:23:45", "🌊2026-01-01T04:05:06Z"] {
        println!("OBS {}", viewer_date(value.to_owned()));
    }
    for log in ["", "broken", "abc\0p q\0tree\0date\0user\0message\0", "root\0\0t\0d\0a\0title\0"] {
        match parse_log(log.to_owned()) {
            Err(_) => println!("OBS rejected"),
            Ok(items) => {
                println!("OBS count {}", items.len());
                for item in items {
                    println!("OBS {}", [item.oid, item.parents.join(","), item.tree, item.date, item.author, item.title].join("|"));
                }
            }
        }
    }
}
RS
rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/compare"
"$tmp/compare" > "$tmp/rust"
diff -u "$tmp/moon" "$tmp/rust"
# Mutating the control-character boundary must change the observation for U+001F.
sed 's/< 32 /< 31 /' "$tmp/compare.rs" > "$tmp/mutated.rs"
rustc --edition 2024 "$tmp/mutated.rs" -o "$tmp/mutated"
"$tmp/mutated" > "$tmp/wrong"
if cmp -s "$tmp/moon" "$tmp/wrong"; then
    echo "comparison failed to detect a changed control-character boundary" >&2
    exit 1
fi
sed 's/return Ok(vec!\[\])/return Err("unexpected empty log".into())/' "$tmp/compare.rs" > "$tmp/mutated_log.rs"
rustc --edition 2024 "$tmp/mutated_log.rs" -o "$tmp/mutated_log"
"$tmp/mutated_log" > "$tmp/wrong-log"
if cmp -s "$tmp/moon" "$tmp/wrong-log"; then
    echo "comparison failed to detect a changed empty-log result" >&2
    exit 1
fi

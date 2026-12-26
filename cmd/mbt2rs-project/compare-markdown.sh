#!/usr/bin/env bash
# Compare leaf declarations from the generated markdown file. Import the
# sanitiser from the generated model verbatim.
set -eu
viewer=${1:?original MoonBit directory}
generated=${2:?generated directory}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/original"
cp "$viewer"/{moon.mod,moon.pkg,*.mbt,*.c} "$tmp/original/"
cmp "$viewer/markdown.mbt" "$tmp/original/markdown.mbt"
cat > "$tmp/original/comparison_wbtest.mbt" <<'MBT'
test "markdown comparison" {
  for i in 0..<256 {
    println("OBS " + md_word(i.to_uint16()).to_string() + " " + md_hex(i.to_byte()).unwrap_or(-1).to_string())
  }
  for target in ["", "http://", "https://a/b", "http://[::1]/", "https://[a", "mailto:a@b", "mailto:a", "file:///x", "https://x y", "https://a\u{7f}"] {
    println("OBS " + md_target(target))
  }
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'markdown comparison' .
) > "$tmp/log"
grep '^OBS ' "$tmp/log" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 266
sed -n '/^pub fn clean_text(/,/^}/p' "$generated/model.rs" > "$tmp/compare.rs"
sed -n '/^fn md_word(/,/^}/p; /^fn md_hex(/,/^}/p; /^fn md_target(/,/^}/p' "$generated/markdown.rs" >> "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    for i in 0..=255u8 {
        println!("OBS {} {}", md_word(i.into()), md_hex(i).unwrap_or(-1));
    }
    for target in ["", "http://", "https://a/b", "http://[::1]/", "https://[a", "mailto:a@b", "mailto:a", "file:///x", "https://x y", "https://a\u{7f}"] {
        println!("OBS {}", md_target(target.to_owned()));
    }
}
RS
rustc --edition 2024 "$tmp/compare.rs" -o "$tmp/compare"
"$tmp/compare" > "$tmp/rust"
diff -u "$tmp/moon" "$tmp/rust"
sed 's/n >= 0xC0/n > 0xC0/' "$tmp/compare.rs" > "$tmp/mutated.rs"
rustc --edition 2024 "$tmp/mutated.rs" -o "$tmp/mutated"
"$tmp/mutated" > "$tmp/wrong"
if cmp -s "$tmp/moon" "$tmp/wrong"; then
    echo "comparison failed to detect a changed character boundary" >&2
    exit 1
fi

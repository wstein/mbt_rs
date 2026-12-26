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
  for line in ["", "#", "## test", "#word", "###### title", "####### title", "###🌊", "hello", "  # space"] {
    println("OBS " + md_atx(line).to_string())
  }
  for line in ["", "~~~", "```", "~~~md", "```abc", "```c++", "```wrong`", "~~~two words", "~~~~~", "```lang-1234567890123456789012"] {
    for breaks in [false, true] {
      match md_open_fence(line, breaks) {
        Some((token, lang, body)) => println("OBS " + token + "|" + lang + "|" + body + "|" + md_closes(line, token, breaks).to_string())
        None => println("OBS none")
      }
    }
  }
  for line in ["", "---", " * * * ", "__", "___", "----*", "- abc", "* ", "1. abc", "123456789) abc", "1234567890. xyz", "4) text🌊"] {
    println("OBS " + md_rule(line).to_string())
    match md_item(line) {
      Some((kind, number, text)) => println("OBS " + kind + "|" + number.to_string() + "|" + text)
      None => println("OBS none")
    }
  }
  for (row, divider) in [("a", "-"), ("x|y", "-|-"), ("| x | y |", "|:--|--:|"), ("a|b", "-"), ("a||b", "|-||-|"), ("| 😀 | a |", "|:-:|--|"), (" | a | b |", " : | - ")] {
    println("OBS " + md_cells(row).join("!"))
    println("OBS " + md_table_start(row, divider).to_string())
  }
  for text in ["before<!-- hidden -->after", "a<!--one-->b<!--two-->c", "a<!--open", "`<!-- inside -->`", "```\n<!-- inside -->\n```\n<!-- out -->", "🌊<!--🌱-->✅"] {
    println("OBS " + md_strip_comments(text).replace_all(old="\n", new="~"))
  }
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'markdown comparison' .
) > "$tmp/log"
grep '^OBS ' "$tmp/log" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 339
sed -n '/^pub fn clean_text(/,/^}$/p' "$generated/model.rs" > "$tmp/compare.rs"
sed -n '/^fn md_word(/,/^}$/p; /^fn md_hex(/,/^}$/p; /^fn md_target(/,/^}$/p' "$generated/markdown.rs" >> "$tmp/compare.rs"
sed -n '/^fn mbt_string_slice(/,/^}$/p; /^fn md_atx(/,/^}$/p; /^fn md_word_char(/,/^}$/p; /^fn md_marker(/,/^}$/p; /^fn md_open_fence(/,/^}$/p; /^fn md_closes(/,/^}$/p; /^fn md_rule(/,/^}$/p; /^fn md_item(/,/^}$/p; /^fn md_cells(/,/^}$/p; /^fn md_table_start(/,/^}$/p; /^fn md_strip_comments(/,/^\/\/ MoonBit declaration /p; /^fn mbt_string_find(/,/^}$/p' "$generated/markdown.rs" >> "$tmp/compare.rs"
cat >> "$tmp/compare.rs" <<'RS'
fn main() {
    for i in 0..=255u8 {
        println!("OBS {} {}", md_word(i.into()), md_hex(i).unwrap_or(-1));
    }
    for target in ["", "http://", "https://a/b", "http://[::1]/", "https://[a", "mailto:a@b", "mailto:a", "file:///x", "https://x y", "https://a\u{7f}"] {
        println!("OBS {}", md_target(target.to_owned()));
    }
    for line in ["", "#", "## test", "#word", "###### title", "####### title", "###🌊", "hello", "  # space"] {
        println!("OBS {}", md_atx(line.to_owned()));
    }
    for line in ["", "~~~", "```", "~~~md", "```abc", "```c++", "```wrong`", "~~~two words", "~~~~~", "```lang-1234567890123456789012"] {
        for breaks in [false,true] {
            match md_open_fence(line.to_owned(),breaks) {
                Some((token,lang,body)) => println!("OBS {token}|{lang}|{body}|{}", md_closes(line.to_owned(),token.clone(),breaks)),
                None => println!("OBS none"),
            }
        }
    }
    for line in ["", "---", " * * * ", "__", "___", "----*", "- abc", "* ", "1. abc", "123456789) abc", "1234567890. xyz", "4) text🌊"] {
        println!("OBS {}", md_rule(line.to_owned()));
        match md_item(line.to_owned()) {
            Some((kind, number, text)) => println!("OBS {kind}|{number}|{text}"),
            None => println!("OBS none"),
        }
    }
    for (row, divider) in [("a", "-"), ("x|y", "-|-"), ("| x | y |", "|:--|--:|"), ("a|b", "-"), ("a||b", "|-||-|"), ("| 😀 | a |", "|:-:|--|"), (" | a | b |", " : | - ")] {
        println!("OBS {}", md_cells(row.to_owned()).join("!"));
        println!("OBS {}", md_table_start(row.to_owned(), divider.to_owned()));
    }
    for text in ["before<!-- hidden -->after", "a<!--one-->b<!--two-->c", "a<!--open", "`<!-- inside -->`", "```\n<!-- inside -->\n```\n<!-- out -->", "🌊<!--🌱-->✅"] {
        println!("OBS {}", md_strip_comments(text.to_owned()).replace("\n","~"));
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

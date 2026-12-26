///|
test "partition is ordered, disjoint and byte-preserving across targets" {
  for
    input in [
      "", " \t\r\n\r\n", "///|\r\n/// 🐳 title\r\npub fn foo(x : Int, y : Int) -> Int { x + y } // tail",
      "fn f() { let s = \"🌱//not a note\"; println(s) } // 🌱", "fn g() { println(\"\\u{1f30a}\") }\n\n// end\n",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
    assert_eq(diagnostics.length(), 0)
    let doc = read_source(input, items).unwrap()
    assert_eq(@utf8.encode(doc.rebuild()), @utf8.encode(input))
    let mut at = 0
    for part in doc.parts {
      assert_eq(part.start, at)
      assert_true(part.stop > part.start)
      assert_eq(part.raw, input[part.start:part.stop].to_owned())
      at = part.stop
    }
    assert_eq(at, input.length())
  }
}

///|
test "a string containing comment syntax is one token, the real comment starts after two UTF-16 units for the seedling" {
  let input = "fn f() { println(\"🌱//literal\") } // real"
  let (items, _) = @moonbitlang/parser.parse_string(input)
  let doc = read_source(input, items).unwrap()
  let notes = doc.parts.filter(fn(part) { part.tag is Comment(_) })
  assert_eq(notes.length(), 1)
  assert_eq(notes[0].start, "fn f() { println(\"🌱//literal\") } ".length())
  assert_eq(notes[0].raw, "// real")
}

///|
test "an AST from another file is not paired by ordinal" {
  let (items, _) = @moonbitlang/parser.parse_string("fn f() -> Int { 4 }")
  assert_true(read_source("fn f() -> Int { 5 }", items) is None)
}

///|
test "probe CST has concrete separators and assigns UTF-16 locations" {
  let text = "/// 🧭 first\r\nfn one() -> Int { choose(\"🌱\", 2) } // tail\r\nfn next() -> Int { 42 }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(text)
  assert_eq(diagnostics.length(), 0)
  let doc = read_source(text, items).unwrap()
  assert_true(
    doc.parts.iter().any(fn(part) { part.tag is Token && part.raw == "," }),
  )
  let notes = doc.parts.filter(fn(part) { part.tag is Comment(_) })
  assert_eq(notes.length(), 2)
  assert_true(notes[0].tag is Comment(false))
  assert_true(notes[1].tag is Comment(true))
  assert_eq(
    doc.span(doc.declarations[0].start, doc.declarations[0].stop),
    "fn one() -> Int { choose(\"🌱\", 2) }",
  )
  assert_eq(
    doc.span(doc.declarations[1].start, doc.declarations[1].stop),
    "fn next() -> Int { 42 }",
  )
}

///|
test "mutation dropping a gap must break reassembly independently of the input" {
  let input = "fn index( x : Int ) -> Int { x }\r\n"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let doc = read_source(input, items).unwrap()
  let missing = doc.parts.filter(fn(part) { !(part.tag is Gap) })
  assert_false(
    @utf8.encode(SourceFile::{ ..doc, parts: missing, }.rebuild()) ==
    @utf8.encode(input),
  )
}

///|
test "a rejected source span keeps exact bytes and does not eat the next declaration" {
  let bad = "fn bad() {\r\n  println(\"🌱\") // 🌱\r\n  ...\r\n}"
  let text = "// 🌊\r\n" + bad + "\r\nfn after() -> Int { 4 }"
  let (items, reports) = @moonbitlang/parser.parse_string(text)
  assert_eq(reports.length(), 0)
  let output = to_rust_project(items, text)
  assert_true(output.contains(bad), msg=output)
  assert_true(output.contains("fn after() -> i32"), msg=output)
  assert_eq(output.split("compile_error!(").count(), 2)
}

///|
test "source notes follow their statements exactly once" {
  let input = "/// 🐳 docs\r\nfn sum() -> Int {\n  // first\n  let x = 1 // value\n  // next\n  x\n} // end"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = to_rust_project(items, input)
  for piece in ["/// 🐳 docs", "// first", "// value", "// next", "// end"] {
    assert_eq(result.split(piece).count(), 2, msg=result)
  }
  assert_true(
    result.contains("// first\n    let x = 1; // value\n    // next\n    x"),
    msg=result,
  )
}

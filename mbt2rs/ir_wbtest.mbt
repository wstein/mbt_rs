///|
test "control planning keeps loop origins and refuses jumps across a step" {
  for
    pair in [
      ("fn f() { for i = 0; i < 3; i = i + 1 { () } }", true),
      ("fn f() { for i = 0; i < 3; i = i + 1 { continue } }", false),
      ("fn f() { for ;; { break } nobreak { () } }", false),
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(pair.0)
    assert_eq(diagnostics.length(), 0)
    guard items is More(TopFuncDef(decl_body=DeclBody(expr~), ..), ..) else {
      fail("missing fn")
    }
    let control = plan_control(expr)
    assert_eq(control.start, 9)
    assert_eq(control.node is Counted(_, _, _, _, _), pair.1, msg=pair.0)
  }
}

///|
test "control planning assigns separate success and failure branches" {
  let (items, diagnostics) = @moonbitlang/parser.parse_string(
    "fn f() -> Int { try task() catch { _ => 41 } }",
  )
  assert_eq(diagnostics.length(), 0)
  guard items is More(TopFuncDef(decl_body=DeclBody(expr~), ..), ..) else {
    fail("missing fn")
  }
  guard plan_control(expr).node is Handle(_, errors, success) else {
    fail("missing Result edge")
  }
  assert_eq(errors.length(), 1)
  assert_true(success is Identity)
}

///|
test "line interpolation keeps its physical and abstract shape" {
  let s = "fn label(s : String) -> String {\n  $|{{\\{s}}}\n}"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(s)
  assert_eq(diagnostics.length(), 0)
  guard items is More(item, ..) else { fail("missing line") }
  assert_true(audited_source(item), msg=item.json_repr().stringify())
  let cst = @untyped_cst.parse_structure(s)
  let (other, errors) = cst.to_impls()
  assert_eq(errors.length(), 0)
  guard other is More(candidate, ..) else { fail("no tree") }
  assert_eq(candidate.json_repr().stringify(), item.json_repr().stringify())
  let doc = read_source(s, items).unwrap()
  assert_eq(doc.rebuild(), s)
  assert_eq(
    doc.parts.filter(fn(part) { part.raw.has_prefix("$|") }).length(),
    1,
  )
}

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

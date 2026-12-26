///|
/// Round-trip tests: MoonBit → Rust → (verify structure preserved).
/// These verify the Rust output contains expected patterns.

///|
fn assert_roundtrip(source : String, checks : Array[String]) -> Unit raise {
  let (impls, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let rust = @mbt2rs.to_rust(impls)
  for check in checks {
    assert_true(
      rust.contains(check),
      msg="Rust output missing: '\{check}'\n--- output ---\n\{rust}",
    )
  }
}

///|
test "roundtrip: simple fn" {
  assert_roundtrip(
    (
      #|fn add(x : Int, y : Int) -> Int { x + y }
    ),
    ["fn add(", "x: i32", "y: i32", "-> i32", "x + y"],
  )
}

///|
test "roundtrip: struct" {
  assert_roundtrip(
    (
      #|pub struct Point { x : Int; y : Int }
    ),
    ["pub struct Point", "pub x: i32", "pub y: i32"],
  )
}

///|
test "roundtrip: enum" {
  assert_roundtrip(
    (
      #|enum Shape { Circle(Double); Rect(Double, Double) }
    ),
    ["enum Shape", "Circle(f64)", "Rect(f64, f64)"],
  )
}

///|
test "roundtrip: generic fn" {
  assert_roundtrip(
    (
      #|fn[T] identity(x : T) -> T { x }
    ),
    ["fn identity<T>(", "x: T", "-> T"],
  )
}

///|
test "roundtrip: option match" {
  assert_roundtrip(
    (
      #|fn unwrap_or(opt : Int?, default : Int) -> Int {
      #|  match opt {
      #|    Some(v) => v
      #|    None => default
      #|  }
      #|}
    ),
    [
      "fn unwrap_or(", "Option<i32>", "match opt", "Some(v) => v", "None => default",
    ],
  )
}

///|
test "roundtrip: if else" {
  assert_roundtrip(
    (
      #|fn max(a : Int, b : Int) -> Int {
      #|  if a > b { a } else { b }
      #|}
    ),
    ["fn max(", "-> i32", "if a > b", "a", "b"],
  )
}

///|
test "roundtrip: let mut" {
  assert_roundtrip(
    (
      #|fn counter() -> Int {
      #|  let mut x = 0
      #|  x = 10
      #|  x
      #|}
    ),
    ["fn counter(", "let mut x = 0", "x = 10"],
  )
}

///|
test "roundtrip: while loop" {
  assert_roundtrip(
    (
      #|fn sum_to(n : Int) -> Int {
      #|  let mut total = 0
      #|  let mut i = 1
      #|  while i <= n {
      #|    total = total + i
      #|    i = i + 1
      #|  }
      #|  total
      #|}
    ),
    ["fn sum_to(", "while i <= n", "total = total + i", "i = i + 1"],
  )
}

///|
test "roundtrip: derive" {
  assert_roundtrip(
    (
      #|struct Point { x : Int; y : Int } derive(Show, Eq)
    ),
    ["#[derive(Debug", "PartialEq, Eq", "struct Point"],
  )
}

///|
test "roundtrip: const" {
  assert_roundtrip(
    (
      #|const MAX : Int = 100
    ),
    ["const MAX: i32 = 100"],
  )
}

///|
test "roundtrip: type alias" {
  assert_roundtrip(
    (
      #|type Score = Int
    ),
    ["type Score = i32"],
  )
}

///|
test "roundtrip: array literal" {
  assert_roundtrip(
    (
      #|fn nums() -> Array[Int] { [1, 2, 3] }
    ),
    ["fn nums(", "Vec<i32>", "vec![1, 2, 3]"],
  )
}

///|
test "project rejects holes and continue arguments but preserves ordinary strings" {
  let source =
    #|fn placeholder() -> Int { ... }
    #|fn advance(n : Int) -> Int { for i = n { continue i + 1 } }
    #|fn greeting() -> String { "todo!()" }
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let output = @mbt2rs.to_rust_project(items, source)
  assert_eq(output.split("compile_error!(").count(), 3)
  assert_true(output.contains("fn placeholder() -> Int { ... }"))
  assert_true(output.contains("continue i + 1"))
  assert_true(output.contains("fn greeting() -> String"))
}

///|
test "direct record return gets its constructor from the signature" {
  let source = "fn point(x : Int) -> Point { { x, y: 1 } }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let output = @mbt2rs.to_rust_project(items, source)
  assert_true(output.contains("-> Point {"))
  assert_true(output.contains("Point { x, y: 1 }"))
}

///|
test "an alias binds both alternatives in a Rust match" {
  assert_roundtrip(
    "fn pick(n : Int) -> Int { match n { 1 | 2 as x => x; _ => 0 } }",
    ["x @ (1 | 2) => x"],
  )
}

///|
test "an explicit method receiver belongs in an inherent implementation" {
  assert_roundtrip(
    "fn Point::x(self : Point) -> Int { self.x }",
    ["impl Point {", "fn x(self: Point) -> i32", "self.x"],
  )
}

///|
test "string and array parameters use distinct iteration protocols" {
  let source = "fn each(s : String, xs : Array[Int]) -> Unit { for c in s { println(c) }; for n in xs { println(n) } }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let output = @mbt2rs.to_rust_project(items, source)
  assert_true(output.contains("for c in s.chars()"))
  assert_true(output.contains("for n in xs {"))
}

///|
test "project rejects reordered labels and unsafe loop exits with original source" {
  for source in [
    "fn named() { call(second=2, first=1) }",
    "fn stepped() { for i = 0; i < 10; i = i + 1 { continue } }",
    "fn stopped() { while true { break } nobreak { println(1) } }",
  ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let rust = @mbt2rs.to_rust_project(items, source)
    assert_true(rust.contains("compile_error!("), msg=rust)
    assert_true(rust.contains(source), msg=rust)
  }
}

///|
test "length of a non-BMP literal counts UTF-16 code units" {
  let source = "fn size() -> Int { \"🌊\".length() }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, source)
  assert_true(rust.contains("encode_utf16().count()"),msg=rust)
}

///|
test "an imported async signature resolves a labelled default and a caught result" {
  let api = "pub async fn query(root : String, stale~ : Bool = false) -> String { abort(\"interface only\") }"
  let source = "pub async fn run(root : String) -> String { query(root, stale=true) catch { _ => root } }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  let (imports, reports) = @moonbitlang/parser.parse_string(api)
  assert_eq(errors.length()+reports.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, source, interfaces=[imports])
  assert_true(rust.contains("Some(true)).await"), msg=rust)
  assert_true(rust.contains("Err("),msg=rust)
  assert_false(rust.contains("interface only"))
}

///|
test "defer on a receiver must also run when the future is dropped" {
  let source = "fn Gate::release(self : Gate) { defer { self.busy = false }; return }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(),0)
  let rust = @mbt2rs.to_rust_project(items, source)
  assert_true(rust.contains("std::ops::Drop"),msg=rust)
  assert_true(rust.contains("fn release(&mut self)"),msg=rust)
  assert_true(rust.contains(".busy = false"),msg=rust)
}

///|
test "project distinguishes one replacement from all and resolves optional puns" {
  let source =
    #|fn words(text : String, all? : Bool = false) -> String {
    #|  if all { text.replace_all(old=":", new=" ") } else { text.replace(old=":", new=" ") }
    #|}
    #|fn display(text : String, all : Bool) -> String { words(text, all~) }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, source)
  assert_false(rust.contains("compile_error!("),msg=rust)
  assert_true(rust.contains(".replace(\":\", \" \")"),msg=rust)
  assert_true(rust.contains(".replacen(\":\", \" \", 1)"),msg=rust)
  assert_true(rust.contains("Some(all)"),msg=rust)
}

///|
test "an if chain keeps bindings in scope across nested conjunctions" {
  assert_roundtrip(
    "fn pick(a : Int?, b : Int?) -> Int { if a is Some(x) && x > 0 && b is Some(y) && y > x { y } else { 0 } }",
    ["if let Some(x) = a && x > 0 && let Some(y) = b && y > x {"],
  )
}

///|
test "guard-bound variables and exclusive ranges remain usable" {
  assert_roundtrip(
    "fn sum(last : Int?) -> Int { guard last is Some(n) else { return 0 }; let mut x = 0; for i in 0..<n { x += i }; x }",
    ["let Some(n) = last else {", "for i in 0..n {"],
  )
}

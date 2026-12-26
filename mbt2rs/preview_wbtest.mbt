///|
/// Exact syntax snapshots of the former preview are retained as private tests.
fn preview_rust(impls : @syntax.Impls) -> String {
  let buf = RustWriter::new()
  for impl_ in impls {
    rust_print_impl(buf, impl_)
    buf.write_char('\n')
  }
  let parts = buf.to_string().split("\u0000")
  let output = StringBuilder()
  while parts.next() is Some(text) {
    output.write_string(text.to_owned())
    ignore(parts.next())
  }
  output.to_string()
}

///|
/// Round-trip tests: MoonBit → Rust → (verify structure preserved).
/// These verify the Rust output contains expected patterns.

///|
fn assert_roundtrip(source : String, checks : Array[String]) -> Unit raise {
  let (impls, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let rust = preview_rust(impls)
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
test "an alias binds both alternatives in a Rust match" {
  assert_roundtrip(
    "fn pick(n : Int) -> Int { match n { 1 | 2 as x => x; _ => 0 } }",
    ["x @ (1 | 2) => x"],
  )
}

///|
test "an explicit method receiver belongs in an inherent implementation" {
  assert_roundtrip("fn Point::x(self : Point) -> Int { self.x }", [
    "impl Point {", "fn x(self: Point) -> i32", "self.x",
  ])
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

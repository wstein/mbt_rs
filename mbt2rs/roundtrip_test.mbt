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
  for
    source in [
      "fn named() { call(second=2, first=1) }", "fn stepped() { for i = 0; i < 10; i = i + 1 { continue } }",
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
  assert_true(rust.contains("encode_utf16().count()"), msg=rust)
}

///|
test "an imported async signature resolves a labelled default and a caught result" {
  let api = "pub async fn query(root : String, stale~ : Bool = false) -> String { abort(\"interface only\") }"
  let source = "pub async fn run(root : String) -> String { query(root, stale=true) catch { _ => root } }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  let (imports, reports) = @moonbitlang/parser.parse_string(api)
  assert_eq(errors.length() + reports.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, source, interfaces=[imports])
  assert_true(rust.contains("Some(true)).await"), msg=rust)
  assert_true(rust.contains("Err("), msg=rust)
  assert_false(rust.contains("interface only"))
}

///|
test "defer on a receiver must also run when the future is dropped" {
  let source = "fn Gate::release(self : Gate) { defer { self.busy = false }; return }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, source)
  assert_true(rust.contains("std::ops::Drop"), msg=rust)
  assert_true(rust.contains("fn release(&mut self)"), msg=rust)
  assert_true(rust.contains(".busy = false"), msg=rust)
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
  assert_false(rust.contains("compile_error!("), msg=rust)
  assert_true(rust.contains(".replace(\":\", \" \")"), msg=rust)
  assert_true(rust.contains(".replacen(\":\", \" \", 1)"), msg=rust)
  assert_true(rust.contains("Some(all)"), msg=rust)
}

///|
test "project must preserve wraparound, optional defaults and UTF16 even outside parameters" {
  for
    (input, evidence) in [
      ("fn overflow() -> Int { 2147483647 + 1 }", "wrapping_add"),
      ("fn sum(x : Int, y : Int) -> Int { x + y }", "wrapping_add"),
      (
        "fn size() -> Int { let thing = \"🌱\"; let again = thing; again.length() }",
        "encode_utf16()",
      ),
      (
        "struct Note { text : String }\nfn size(row : Note) -> Int { row.text.length() }",
        "encode_utf16()",
      ),
      (
        "fn defaulted(arg? : Int = 41) -> Int { arg }\nfn answer() -> Int { defaulted() }",
        "defaulted(None)",
      ),
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0, msg=input)
    let rust = @mbt2rs.to_rust_project(items, input)
    if rust.contains("compile_error!(") {
      assert_true(
        rust.contains(input.split("\n").last().unwrap().to_owned()),
        msg=rust,
      )
    } else {
      assert_true(rust.contains(evidence), msg=rust)
    }
  }
}

///|
test "an unknown receiver and a semantic field with no Rust lowering fail closed" {
  for
    input in [
      "fn size(x : Mystery) -> Int { x.length() }", "fn sized(x : String) -> Int { let s = unknown(x); s.length() }",
      "trait Bad { call(Self) -> Unit raise }", "fn unsafe_exit() { for i = 0; i < 10; i = i + 1 { continue } }",
      "fn no_break() { while true { break } nobreak { println(1) } }", "fn width() -> Int { call(y=1, x=2) }",
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0, msg=input)
    let rust = @mbt2rs.to_rust_project(items, input)
    assert_true(rust.contains("compile_error!("), msg=rust)
    assert_true(rust.contains(input), msg=rust)
  }
}

///|
test "strict public API requires the original spelling, including defaults" {
  let source = "fn greet(name? : String = \"world\") -> String { name }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  assert_true(@mbt2rs.to_rust(items).contains("world"))
  let rust = @mbt2rs.to_rust(items, source~)
  assert_true(rust.contains("world"), msg=rust)
}

///|
test "a rejected reordered call preserves both effects in original order" {
  let source = "fn attempt() -> Int { choose(second=effect(1), first=effect(2)) }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let rust = @mbt2rs.to_rust(items, source~)
  assert_true(rust.contains("compile_error!("), msg=rust)
  assert_true(rust.contains(source), msg=rust)
}

///|
test "even known labels cannot reorder effectful arguments" {
  let api = "fn choose(first~ : Int, second~ : Int) -> Int { first }"
  let caller = "fn choose_it() -> Int { choose(second=effect(1), first=effect(2)) }"
  let (signatures, reports) = @moonbitlang/parser.parse_string(api)
  let (items, diagnostics) = @moonbitlang/parser.parse_string(caller)
  assert_eq(reports.length() + diagnostics.length(), 0)
  let rust = @mbt2rs.to_rust_project(items, caller, interfaces=[signatures])
  assert_true(rust.contains("compile_error!("), msg=rust)
  assert_true(rust.contains(caller), msg=rust)
  assert_false(rust.contains("choose(effect(1), effect(2))"), msg=rust)
}

///|
test "the public project path must raise a visible diagnostic for omitted fields" {
  for
    input in [
      "fn guarded(v : Int?) -> Int { guard! v is Some(x) else { return 0 }; x }",
      "fn choose(x : Array[Int]) -> Unit { for element in x; seen = 0 { println(element) } }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
    assert_eq(diagnostics.length(), 0, msg=input)
    let rust = @mbt2rs.to_rust_project(items, input)
    assert_true(rust.contains("compile_error!("), msg=rust)
    assert_true(rust.contains(input), msg=rust)
  }
}

///|
test "an AST-only call emits safe declarations but never invents missing source" {
  let inputs = [
    "fn id(s : String) -> String { s }", "pub struct Pair { a : Int; b : Int }",
    "fn add(a : Int, b : Int) -> Int { a+b }",
  ]
  for source in inputs {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0)
    let result = @mbt2rs.to_rust(items)
    assert_false(result.contains("compile_error!("), msg=result)
    assert_true(result.contains("MoonBit declaration 1"))
    assert_eq(result, @mbt2rs.to_rust_project(items, source))
  }
}

///|
test "anonymous effects and variant tags cannot disappear" {
  for
    source in [
      "fn make() { let callback = async fn() -> Int { 1 }; () }", "fn make() { let callback = fn() nocancel { () }; () }",
      "fn make() { let callback = fn() -> Int raise { 1 }; () }", "fn make() { let callback = fn(x? : Int = 41) -> Int { x }; () }",
      "enum Kind { A = 5; B = 9 }", "fn answer() -> Int { let mut result = 0; for i = 1, j = 2; i < 3; i = j, j = i + 1 { result += i * 10 + j; if result > 100 { break } }; result }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let result = @mbt2rs.to_rust_project(items, source)
    assert_true(result.contains("compile_error!("), msg=result)
    assert_true(result.contains(source), msg=result)
    let bare = @mbt2rs.to_rust(items)
    assert_true(bare.contains("compile_error!("), msg=bare)
    assert_true(bare.contains("source unavailable"), msg=bare)
  }
}

///|
test "an explicitly typed unit error is not boxed" {
  let source = "suberror Failure { Failed }\nfn attempt() -> Int raise Failure { raise Failed }\nfn answer() -> Int { try attempt() catch { _ => 41 } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  for rust in [@mbt2rs.to_rust(items), @mbt2rs.to_rust_project(items, source)] {
    assert_true(rust.contains("return Err(Failure::Failed)"), msg=rust)
    assert_false(rust.contains("Box::new(Failure::Failed)"), msg=rust)
  }
}

///|
test "an erased error never binds a constructor name as an irrefutable pattern" {
  let source = "suberror Failure { First; Second }\nfn attempt() -> Int raise { raise Second }\nfn answer() -> Int { try attempt() catch { First => 1; Second => 2; _ => 3 } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  for output in [@mbt2rs.to_rust(items), @mbt2rs.to_rust_project(items, source)] {
    assert_true(output.contains("compile_error!("), msg=output)
    assert_false(output.contains("First => 1,"), msg=output)
  }
  assert_true(
    @mbt2rs.to_rust_project(items, source).contains(
      "fn answer() -> Int { try attempt() catch { First => 1; Second => 2; _ => 3 } }",
    ),
  )
}

///|
test "raise an unsupported diagnostic when a record field attribute has no Rust equivalent" {
  let source = "struct Point {\n#deprecated\nx : Int\n}"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  assert_true(@mbt2rs.to_rust(items).contains("compile_error!("))
  assert_true(@mbt2rs.to_rust_project(items, source).contains(source))
}

///|
test "break with a value cannot be emitted in a Rust while loop" {
  let source = "fn answer() -> Int { for ;; { break 42 } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  assert_true(@mbt2rs.to_rust(items).contains("compile_error!("))
  assert_true(@mbt2rs.to_rust_project(items, source).contains(source))
}

///|
test "arithmetic on local and unsigned operands must wrap or reject explicitly" {
  for
    input in [
      "fn answer() -> Int { let x = 2147483647; let y = 1; x + y }", "fn answer() -> UInt { 4294967295U + 1U }",
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0)
    for
      result in [@mbt2rs.to_rust(items), @mbt2rs.to_rust_project(items, input)] {
      assert_true(
        result.contains("wrapping_add") || result.contains("compile_error!("),
        msg=result,
      )
    }
  }
}

///|
test "nested payload mutability and generic constraints cannot disappear" {
  for
    input in [
      "enum Item { Value(mut Int) }", "fn[T : Show] identity(input : T) -> T { input }",
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0, msg=input)
    let result = @mbt2rs.to_rust_project(items, input)
    assert_true(
      result.contains("compile_error!(") && result.contains(input),
      msg=result,
    )
    assert_true(@mbt2rs.to_rust(items).contains("compile_error!("), msg=input)
  }
}

///|
test "byte conversion and local collection returns provide concrete widths" {
  let input = "fn data() -> Array[Int] { [1] }\nfn value(b : Byte) -> Int { let n = b.to_int(); let cells = data(); n - cells.length() }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(result.contains("i32::wrapping_sub"), msg=result)
}

///|
test "a string search binds a UTF16 index only inside its successful arm" {
  let input = "fn index(s : String) -> Int { if s[1:].find(\"a\") is Some(n) { n + 1 } else { 0 } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(
    result.contains("i32::wrapping_add(n, 1)") &&
    result.contains("mbt_string_find("),
    msg=result,
  )
}

///|
test "signed trimming offsets survive conditional joins and reject unknown sizes" {
  let input = "fn indent(text : String, active : Bool) -> Int { let n = text.length() - text.trim_start().length(); let width = if active { n } else { 0 }; width + 1 }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(
    result.contains("i32::wrapping_add(width, 1)") &&
    result.contains("i32::wrapping_sub"),
    msg=result,
  )
  let unknown = "fn mystery(s : Custom) -> Int { s.trim_start().length() - 1 }"
  let (other, errors) = @moonbitlang/parser.parse_string(unknown)
  assert_eq(errors.length(), 0)
  assert_true(
    @mbt2rs.to_rust_project(other, unknown).contains("compile_error!("),
  )
}

///|
test "an unproven vector slice cannot be used to index with a signed count" {
  let input = "fn items(data : Array[String], n : Int) -> Unit { for cell in data[:n] { println(cell) } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(
    result.contains("compile_error!(") && result.contains(input),
    msg=result,
  )
}

///|
test "compound updates use the assigned local width and reject unknown fields" {
  for
    (symbol, intrinsic) in [
      ("+", "wrapping_add"),
      ("-", "wrapping_sub"),
      ("*", "wrapping_mul"),
    ] {
    let source = "fn update(x : Int) -> Int { let mut n = x; n \{symbol}= 1; n }"
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0)
    let result = @mbt2rs.to_rust_project(items, source)
    assert_true(result.contains("n = i32::\{intrinsic}(n, 1)"), msg=result)
    let field = "fn adjust(point : Point) -> Unit { point.x \{symbol}= 1 }"
    let (fields, errors) = @moonbitlang/parser.parse_string(field)
    assert_eq(errors.length(), 0)
    let rejected = @mbt2rs.to_rust_project(fields, field)
    assert_true(
      rejected.contains("compile_error!(") && rejected.contains(field),
      msg=rejected,
    )
  }
}

///|
test "receiver, try, formatting and ordering gaps fail with the original" {
  for
    source in [
      "fn f() -> Unit { let g : Array[Array[Int]] = [[1], [2]]; g[0].push(9) }",
      "fn f() -> Unit { let g : Array[Array[Int]] = [[1], [2]]; g[0][0] = 7 }", "suberror E { Bad }\nfn g(x : Int) -> Int raise E { x }\nfn f(x : Int) -> Int raise E { let r = { if x > 1 { raise Bad }; g(x) } catch { _ => 7 }; r }",
      "fn less(x : String, y : String) -> Bool { x < y }", "fn greater(x : String, y : String) -> Bool { x >= y }",
      "fn flip(n : Int) -> Int { -n }", "fn quotient(a : Int, b : Int) -> Int { a / b }",
      "fn shift(a : Int, b : Int) -> Int { a << b }", "fn down(a : Int, b : Int) -> Int { a >> b }",
      "fn upper(s : String) -> String { s.to_upper() }", "fn number(n : Double) -> String { \"\\{n}\" }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let result = @mbt2rs.to_rust_project(items, source)
    assert_true(result.contains("compile_error!("), msg=result)
    assert_true(@mbt2rs.to_rust(items).contains("compile_error!("), msg=result)
  }
}

///|
test "raw text and interpolation literals survive the target string grammar" {
  let source = "fn show(s : String) -> String { \"{{\\{s}}}\" }\nfn raw() -> String {\n  #|a\\nb\n}"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, source)
  assert_true(result.contains("{{{{{}}}}}"), msg=result)
  assert_true(result.contains("a\\\\nb"), msg=result)
}

///|
test "ordering at unknown joins keeps the declaration; signed integers still compare" {
  let source = "fn less(x : String, y : String, yes : Bool) -> Bool { let a = if yes { x } else { y }; let b = if yes { y } else { x }; a < b }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, source)
  assert_true(
    result.contains("compile_error!(") && result.contains(source),
    msg=result,
  )
  let input = "fn less(a : Int, b : Int) -> Bool { a < b }"
  let (good, _) = @moonbitlang/parser.parse_string(input)
  assert_true(@mbt2rs.to_rust_project(good, input).contains("a < b"))
}

///|
test "an indexed method spelling alone is not evidence for a string receiver" {
  let input = "fn update(data : Array[Bag]) -> Unit { data[0].split(\"-\") }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  assert_true(@mbt2rs.to_rust_project(items, input).contains("compile_error!("))
}

///|
test "an inferred alias must not hide an indexed update" {
  for
    input in [
      "fn update(data : Array[Array[Int]]) -> Unit { let inner = data[0]; inner.push(4) }",
      "fn update(data : Array[Array[Int]]) -> Unit { let inner = data[0]; inner[0] = 4 }",
      "fn update(data : Array[Array[Int]]) -> Unit { let inner = data[0]; let alias = inner; alias.push(4) }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
    assert_eq(diagnostics.length(), 0)
    let result = @mbt2rs.to_rust_project(items, input)
    assert_true(
      result.contains("compile_error!(") && result.contains(input),
      msg=result,
    )
  }
}

///|
test "an interpolated line uses an owned expression instead of concat on format" {
  let input = "fn label(s : String) -> String {\n  $|{{\\{s}}}\n}"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(
    result.contains("{{{{{}}}}}") && !result.contains("concat!(&format!"),
    msg=result,
  )
}

///|
test "only unshared, freshly allocated, local maps enter the owned runtime" {
  let source = "fn example() -> Int { let m : Map[String, Int] = Map([]); m[\"a\"] = 4; m.length() }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let owned = @mbt2rs.to_rust_project(items, source)
  assert_true(
    owned.contains("let mut m: MbtMap<String, i32>") &&
    !owned.contains("Rc<") &&
    !owned.contains("RefCell") &&
    !owned.contains(".clone()"),
    msg=owned,
  )
  for
    input in [
      "fn receive(m : Map[String, Int]) -> Unit { m[\"a\"] = 3 }", "fn alias() -> Unit { let m : Map[String, Int] = Map([]); let a = m; a[\"a\"] = 1 }",
      "fn leak() -> Map[String, Int] { let m : Map[String, Int] = Map([]); m }",
      "struct Boxed { m : Map[String, Int] }", "fn escape() -> Unit { let m : Map[String, Int] = Map([]); take(m) }",
      "fn capture() -> Unit { let m : Map[String, Int] = Map([]); let f = fn() { m.length() }; () }",
      "fn literal() -> Int { let m = { \"k\": 3 }; let copy = m; copy.length() }",
      "fn field(s : Holder) -> Unit { let m : Map[String, Int] = s.m; m[\"k\"] = 2 }",
    ] {
    let (tree, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0, msg=input)
    let result = @mbt2rs.to_rust_project(tree, input)
    assert_true(
      result.contains("compile_error!(") && result.contains(input),
      msg=result,
    )
    assert_true(@mbt2rs.to_rust(tree).contains("compile_error!("))
  }
}

///|
test "typed map fields prevent a receiver copy even if the use site omits Map" {
  let signature = "struct Registry { entries : Map[String, Int] }"
  let input = "fn update(registry : Registry) -> Unit { registry.entries[\"x\"] = 1 }"
  let (defs, problems) = @moonbitlang/parser.parse_string(signature)
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(problems.length() + diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input, interfaces=[defs])
  assert_true(
    result.contains("compile_error!(") && result.contains(input),
    msg=result,
  )
}

///|
test "an unused synchronous error cannot be dropped by a statement or catch" {
  let prefix = "suberror Failure { Failed }\nfn probe(x : Int) -> Int raise Failure { if x > 1 { raise Failed }; x }\n"
  for
    body in [
      "probe(x); 1", "ignore(probe(x)); 1", "let _ = probe(x); 1", "let r = { probe(x); probe(1) } catch { _ => 7 }; r",
    ] {
    let source = prefix +
      "fn use(x : Int) -> Int raise Failure { " +
      body +
      " }"
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let target = @mbt2rs.to_rust_project(items, source)
    assert_true(
      target.contains("compile_error!(") && target.contains(body),
      msg=target,
    )
  }
}

///|
test "an index result cannot escape through a variable, branch, match or sequence" {
  for
    body in [
      "let mut alias : Array[Int] = []; alias = data[0]; alias[0] = 7", "let mut alias = if active { data[0] } else { data[1] }; alias[0] = 7",
      "(if active { data[0] } else { data[1] })[0] = 7", "let tmp = match active { true => data[0]; false => data[1] }; tmp.push(7)",
      "let tmp = { ignore(active); data[0] }; tmp.push(7)",
    ] {
    let source = "fn example(data : Array[Array[Int]], active : Bool) -> Unit { " +
      body +
      " }"
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let result = @mbt2rs.to_rust_project(items, source)
    assert_true(
      result.contains("compile_error!(") && result.contains(source),
      msg=result,
    )
  }
}

///|
test "numeric and split mappings require semantic evidence" {
  for
    source in [
      "fn rem(a : Int, b : Int) -> Int { a % b }", "fn magnitude(a : Int) -> Int { a.abs() }",
      "fn float(d : Double) -> String { d.to_string() }", "fn parts(s : String) -> Array[String] { s.split(\"\").collect() }",
      "fn split(text : String, sep : String) -> Int { text.split(sep).count() }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let result = @mbt2rs.to_rust_project(items, source)
    assert_true(
      result.contains("compile_error!(") && result.contains(source),
      msg=result,
    )
  }
}

///|
test "unicode escapes and literal braces have independent target grammars" {
  let source = "fn text(s : String) -> String { \"\\u{41}{{\\{s}}}\" }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, source)
  assert_true(result.contains("\\u{41}{{{{{}}}}}"), msg=result)
}

///|
test "an owned map iteration proves the integer formatting receiver lexically" {
  let input = "fn text() -> String { let m : Map[String,Int] = Map([]); m[\"a\"] = 4; let out = StringBuilder(); for k,v in m { out.write_string(k); out.write_string(v.to_string()) }; out.to_string() }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, input)
  assert_true(
    result.contains("for (k, v) in m") &&
    result.contains("v.to_string()") &&
    !result.contains("compile_error!("),
    msg=result,
  )
}

///|
test "split on a known non-empty pattern survives an optional string extraction" {
  let s = "fn parts(text : String) -> String { let rest = text.strip_prefix(\"x\"); if rest is Some(suffix) { suffix.split(\"/\").next().unwrap_or(\"\"[:]).to_owned() } else { \"\" } }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(s)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, s)
  assert_true(
    result.contains(".split(\"/\")") && !result.contains("compile_error!("),
    msg=result,
  )
}

///|
test "PS11 effects also cover static, instance and unknown discarded calls" {
  let prefix = "suberror ErrorCode { Invalid }\nstruct Packet { value : Int }\nfn Packet::check(p : Packet) -> Int raise ErrorCode { if p.value > 1 { raise Invalid }; 0 }\n"
  for
    body in [
      "Packet::check(p); 1", "p.check(); 1", "ignore(p.check()); 1", "let _ = p.check(); 1",
      "unknown(p); 1", "p.unproven(); 1",
    ] {
    let source = prefix +
      "fn use(p : Packet) -> Int raise ErrorCode { " +
      body +
      " }"
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let target = @mbt2rs.to_rust_project(items, source)
    assert_true(
      target.contains("compile_error!(") && target.contains(body),
      msg=target,
    )
  }
}

///|
test "PS11 an implicit copy has to be proved at the point where it enters Rust" {
  for
    input in [
      "fn id(x : Array[Int]) -> Array[Int] { x }\nfn f(g : Array[Array[Int]]) -> Unit { let mut r = []; for xs in g { r = id(xs); r[0] = 7 } }",
      "struct Boxed { items : Array[Int]? }\nfn f(p : Boxed) -> Unit { p.items.unwrap_or([]).push(9) }",
      "fn f(g : Array[Array[Int]]) -> Unit { let c = g.copy(); if c.pop() is Some(inner) { inner[0] = 7 } }",
      "fn f(g : Array[Array[Int]]) -> Array[Int] { g[0] }", "fn f(g : Array[Array[Int]]) -> Unit { let x = g[0]; pass(x) }",
      "fn f(v : Json) -> Json { let x = clean(v); x }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(input)
    assert_eq(diagnostics.length(), 0, msg=input)
    let target = @mbt2rs.to_rust_project(items, input)
    assert_true(target.contains("compile_error!("), msg=target)
  }
}

///|
test "PS11 spelling does not prove a method, a formatter or string sorting" {
  for
    s in [
      "fn f(xs : Array[Int]) -> Int { let a = xs.copy(); a.set(0,7); a.length() }",
      "fn f(v : Double) -> Unit { println(v) }", "fn f() -> Unit { println(1.0e21) }",
      "fn f(xs : Array[String]) -> Array[String] { xs.sort(); xs }", "fn f(xs : Array[String]) -> Array[String] { xs.sorted() }",
      "fn f(text : String) -> String { text.unknown() }", "fn f(xs : Mystery) -> Int { xs.size() }",
      "fn f(xs : Mystery) -> Bool { xs.contains(1) }", "fn f(xs : Mystery) -> Unit { xs.push(3) }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(s)
    assert_eq(diagnostics.length(), 0, msg=s)
    let target = @mbt2rs.to_rust_project(items, s)
    assert_true(
      target.contains("compile_error!(") && target.contains(s),
      msg=target,
    )
  }
}

///|
test "PS11 aliased receivers and sorting cannot use the rendering dictionary" {
  for
    s in [
      "fn f(xs : Array[Int]) -> Unit { xs.set(0,7) }", "fn f(xs : Array[Int]) -> Unit { xs.insert(0,7) }",
      "fn f(xs : Array[String]) -> Array[String] { xs.sort(); xs }", "fn f(xs : Array[Array[Int]]) -> Array[Array[Int]] { xs.copy() }",
      "fn f(xs : Array[Array[Int]]) -> Array[Int] { let data = xs; data[0] }", "fn f(xs : Array[Array[Int]]) -> Unit { let text = \"abc\"; for text in xs { text.sort() } }",
      "fn f(xs : Array[Array[Int]]) -> Unit { let text = \"abc\"; for text in xs { println(text) } }",
      "fn f(xs : Array[String]) -> Unit { xs.all(x => true) |> ignore }", "fn f(xs : Array[Array[Int]]) -> Unit { xs[0][0] = 9 }",
      "fn f(d : Double) -> Unit { print(d) }", "fn f(d : Double) -> Unit { println(d.to_string()) }",
      "fn f(d : Double) -> Unit { debug(d) }", "fn f() -> Unit { println(1.0e21) }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(s)
    assert_eq(diagnostics.length(), 0, msg=s)
    let target = @mbt2rs.to_rust_project(items, s)
    assert_true(
      target.contains("compile_error!(") && target.contains(s),
      msg=target,
    )
  }
}

///|
test "PS11 imported methods require an effect-free signature on that receiver" {
  let s = "fn next(p : Packet) -> Int { p.read(); 1 }"
  let (items, errs) = @moonbitlang/parser.parse_string(s)
  assert_eq(errs.length(), 0)
  for
    api in [
      "fn Packet::read(self : Packet) -> Int raise { 0 }", "async fn Packet::read(self : Packet) -> Int { 0 }",
      "fn Other::read(self : Other) -> Int { 0 }", "fn read(self : Packet) -> Int { 0 }",
    ] {
    let (exports, reports) = @moonbitlang/parser.parse_string(api)
    assert_eq(reports.length(), 0, msg=api)
    let target = @mbt2rs.to_rust_project(items, s, interfaces=[exports])
    assert_true(
      target.contains("compile_error!(") && target.contains(s),
      msg=target,
    )
  }
  let (api, reports) = @moonbitlang/parser.parse_string(
    "fn Packet::read(self : Packet) -> Int { 0 }",
  )
  assert_eq(reports.length(), 0)
  let target = @mbt2rs.to_rust_project(items, s, interfaces=[api])
  assert_true(
    target.contains("p.read()") && !target.contains("compile_error!("),
    msg=target,
  )
}

///|
test "PS11 formatting accepts only checked values and keeps typed text leaves" {
  let s = "fn echo(v : Int) -> Unit { println(v); println(\"ok\") }\nfn size(t : String) -> Int { t.length() }\nfn lower(n : Int) -> Int { n.min(2) }"
  let (items, errors) = @moonbitlang/parser.parse_string(s)
  assert_eq(errors.length(), 0)
  let target = @mbt2rs.to_rust_project(items, s)
  assert_true(
    !target.contains("compile_error!(") &&
    target.contains("println!") &&
    target.contains("encode_utf16") &&
    target.contains(".min(2)"),
    msg=target,
  )
}

///|
test "PS11 double formatting and receiver identity survive binding changes" {
  for
    s in [
      "fn show(v : Double) -> Unit { let alias = v; println(alias) }", "fn show(v : Double) -> Unit { let d = if true { v } else { 1.0 }; println(d) }",
      "fn show() -> Unit { let d = 1.0e21; println(d.to_string()) }", "fn show() -> Unit { println(0.01) }",
      "fn use(p : Mystery) -> Unit { let xs = p; xs.get(0) |> ignore }", "fn f(v : Data) -> Unit { v.length() |> ignore }",
      "fn test_api(v : String) -> Unit { v.size() |> ignore }", "fn f(xs : Array[Int]) -> Unit { xs.push(7) }",
      "fn copy(xs : Array[Int]) -> Unit { let a = xs; a[0] = 9 }", "fn f(xs : Array[Int]) -> Unit { let a = xs; a.set(0, 7) }",
      "fn f(xs : Array[Int]) -> Unit { let a = xs; a[0] = 9 }", "fn swap(keys : Array[String]) -> Array[String] { keys.rev(); keys }",
      "fn demo(x : Double) -> Unit { println(x) }", "fn unknown_callback(f : (Int) -> Int raise) -> Unit raise { f(1) |> ignore }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(s)
    assert_eq(diagnostics.length(), 0, msg=s)
    let target = @mbt2rs.to_rust_project(items, s)
    assert_true(
      target.contains("compile_error!(") && target.contains(s),
      msg=target,
    )
  }
}

///|
test "PS11 imported Json is borrowed and a shadowed name loses the adapter contract" {
  let api = "fn read(v : Json, key : String) -> String { key }"
  let source = "fn f(v : Json) -> String { let a = read(v, \"a\"); read(v, \"b\") }"
  let (items, reports) = @moonbitlang/parser.parse_string(source)
  let (interfaces, faults) = @moonbitlang/parser.parse_string(api)
  assert_eq(reports.length() + faults.length(), 0)
  let target = @mbt2rs.to_rust_project(items, source, interfaces=[interfaces])
  assert_true(
    target.contains("read(&(v), \"a\")") &&
    target.contains("read(&(v), \"b\")") &&
    !target.contains("clone()") &&
    !target.contains("compile_error!("),
    msg=target,
  )
  for
    body in [
      "let read = fn(v : Json, key : String) { key }; read(v, \"a\")", "unknown(v)",
    ] {
    let code = "fn f(v : Json) -> String { " + body + " }"
    let (tree, diagnostics) = @moonbitlang/parser.parse_string(code)
    assert_eq(diagnostics.length(), 0)
    let result = @mbt2rs.to_rust_project(tree, code, interfaces=[interfaces])
    assert_true(
      result.contains("compile_error!(") && result.contains(code),
      msg=result,
    )
  }
}

///|
test "PS11 sibling stream callbacks may reuse a binder" {
  let src = "fn pieces(s : String) -> Array[String] { s.split(\",\").filter(fn(piece) { !piece.is_empty() }).map(fn(piece) { piece.to_owned() }).collect() }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(src)
  assert_eq(diagnostics.length(), 0)
  let result = @mbt2rs.to_rust_project(items, src)
  assert_true(
    result.contains(".filter(") &&
    result.contains(".map(") &&
    result.contains(".collect::<Vec<_>>") &&
    !result.contains("compile_error!("),
    msg=result,
  )
}

///|
test "PS12 a constructor binder cannot inherit the outer method effects" {
  let input =
    #|fn f(p : Packet, item : Reply?) -> Int raise Fault {
    #|  match item { Some(p) => { p.check(); 1 }; None => 0 }
    #|}
  let api =
    #|suberror Fault { Invalid }
    #|struct Packet { n : Int }
    #|struct Reply { n : Int }
    #|fn Packet::check(self : Packet) -> Unit { () }
    #|fn Reply::check(self : Reply) -> Unit raise Fault { raise Invalid }
  let (declarations, errors) = @moonbitlang/parser.parse_string(api)
  assert_eq(errors.length(), 0)
  for
    source in [
      input,
      input
      .replace_all(old="Some(p)", new="Some(q)")
      .replace_all(old="p.check", new="q.check"),
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(source)
    assert_eq(reports.length(), 0, msg=source)
    let target = @mbt2rs.to_rust_project(items, source, interfaces=[
      declarations,
    ])
    assert_true(
      target.contains("compile_error!(") && target.contains(source),
      msg=target,
    )
  }
}

///|
test "PS12 pattern names cannot inherit primitive widths" {
  for
    source in [
      "fn f(x : Int, o : Double?) -> String { match o { Some(x) => x.to_string(); None => \"-\" } }",
      "fn f(x : Int, o : Double?) -> String { if o is Some(x) { x.to_string() } else { \"-\" } }",
      "fn f(x : Int, o : Double?) -> String { guard o is Some(x) else { return \"-\" }; x.to_string() }",
      "fn f(x : Int, o : (Double,Int)) -> String { let (x, y) = o; x.to_string() }",
      "fn f(x : Int, o : (Int,Double)?) -> String { match o { Some((_, x)) => x.to_string(); None => \"-\" } }",
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(source)
    assert_eq(reports.length(), 0, msg=source)
    for
      result in [@mbt2rs.to_rust_project(items, source), @mbt2rs.to_rust(items)] {
      assert_true(result.contains("compile_error!("), msg=result)
    }
    assert_true(@mbt2rs.to_rust_project(items, source).contains(source))
  }
}

///|
test "PS12 nested binders and aliases use the whole pattern" {
  for
    source in [
      "fn f(x : Int, pair : (Int,Double)) -> String { let (_, x) = pair; x.to_string() }",
      "fn f(x : Int, pair : ((Int,Double),Int)) -> String { let ((_, x),_) = pair; x.to_string() }",
      "fn f(x : Int, xs : Array[Double]) -> String { if xs is [x] { x.to_string() } else { \"-\" } }",
      "fn f(x : Int, o : Double?) -> String { match o { Some(_ as x) => x.to_string(); None => \"-\" } }",
    ] {
    let (items, issues) = @moonbitlang/parser.parse_string(source)
    assert_eq(issues.length(), 0, msg=source)
    let code = @mbt2rs.to_rust_project(items, source)
    assert_true(
      code.contains("compile_error!(") && code.contains(source),
      msg=code,
    )
  }
}

///|
test "PS12 fresh patterns and independent arms keep their own facts" {
  let source = "fn f(x : Int, o : Int?) -> Int { match o { Some(y) => y; None => x } }\nfn g(x : Int) -> Int { let one = 1; x + one }"
  let (items, errors) = @moonbitlang/parser.parse_string(source)
  assert_eq(errors.length(), 0)
  let result = @mbt2rs.to_rust_project(items, source)
  assert_true(
    !result.contains("compile_error!(") &&
    result.contains("Some(y)") &&
    result.contains("wrapping_add"),
    msg=result,
  )
}

///|
test "PS12 custom search paths reject a conflicting binder before evidence is installed" {
  for
    source in [
      "fn f(n : Double, s : String) -> Int { if s[:].find(\"a\") is Some(n) { n } else { -1 } }",
      "fn f(n : Double, s : String) -> Int { if s != \"\" && s[:].find(\"a\") is Some(n) { n } else { -1 } }",
      "fn f(n : Double, s : String) -> Int { match s[:].find(\"a\") { Some(n) => n; None => -1 } }",
      "fn f(n : Int, s : String) -> String { if s.strip_prefix(\"x\") is Some(n) { n.to_owned() } else { \"\" } }",
      "fn f(n : Int, s : String) -> String { if s.strip_prefix(\"x\") is Some(n) && n.contains(\"y\") { n.to_owned() } else { \"\" } }",
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let target = @mbt2rs.to_rust_project(items, source)
    assert_true(
      target.contains("compile_error!(") && target.contains(source),
      msg=target,
    )
  }
}

///|
test "PS12 catch, try else and a destructuring loop check their pattern binders" {
  for
    input in [
      "fn f(x : Int, rows : Array[(Double,Int)]) -> Unit { for (x, _) in rows { println(x) } }",
      "suberror Fault { Bad }\nfn fail() -> String raise Fault { raise Bad }\nfn f(x : Int) -> String { try fail() catch { x => x.to_string() } }",
      "fn f(x : Int) -> String { try 0.1 catch { _ => \"-\" } noraise { x => x.to_string() } }",
    ] {
    let (items, reports) = @moonbitlang/parser.parse_string(input)
    assert_eq(reports.length(), 0, msg=input)
    let result = @mbt2rs.to_rust_project(items, input)
    let original = input.split("\n").last().unwrap().to_owned()
    assert_true(
      result.contains(original) && result.contains("compile_error!("),
      msg=result,
    )
  }
}

///|
test "WI110 reasons align report and output with original declaration" {
  let sources = [
    ("fn good(x : Int) -> Int { x }", ""),
    ("fn mystery(v : Mystery) -> Int { v.length() }", "method length"),
    ("fn read() -> Unit { unknown(1) }", "call unknown"),
    ("fn scalar(x : Double) -> Unit { println(x) }", "println"),
    ("fn size(table : Map[String,Int]) -> Int { table.length() }", "Map"),
    ("fn external() -> Unit { @fs.touch(\"x\") }", "@fs.touch"),
    ("fn width(x : Int,y : Int) -> Int { x / y }", "division"),
    (
      "fn nested(x : Int, y : Double?) -> String { match y { Some(x) => x.to_string(); None => \"-\" } }",
      "shadow",
    ),
    ("fn after() -> Int { 42 }", ""),
  ]
  let source = sources.iter().map(p => p.0).collect().join("\n")
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  let rust = @mbt2rs.to_rust_project(items, source, report~)
  assert_eq(report.length(), 7, msg=rust)
  let mut j = 0
  for i, example in sources {
    let (original, expected) = example
    if expected != "" {
      let entry = report[j]
      assert_true(
        entry.contains(
          "declaration " +
          (i + 1).to_string() +
          ", line " +
          (i + 1).to_string() +
          ": ",
        ) &&
        entry.contains(expected),
        msg=entry,
      )
      assert_true(
        rust.contains("untranslated MoonBit: " + entry + "\n" + original),
        msg=rust,
      )
      j += 1
    }
  }
  assert_true(rust.contains("fn good(") && rust.contains("fn after("))
  assert_eq(rust.split("compile_error!(").count(), 8)
  assert_eq(rust, @mbt2rs.to_rust_project(items, source))
}

///|
test "WI110 reasons distinguish source, effects and a printer blocker without losing fences" {
  let sections = [
    ("fn absent() -> Int { ... }", "Hole"),
    ("fn divide(v : Int,w : Int) -> Int { v / w }", "division"),
    (
      "fn print_shadow(w : Int, f : Double?) -> String { match f { Some(w)=>w.to_string();None=>\"none\" } }",
      "shadow",
    ),
    ("fn does_throw() -> Unit raise { abort(\"fault\") }", "abort"),
    ("fn lost() -> Int raise { does_throw(); 9 }", "error handler"),
    ("fn quoted() -> Int { // \"#\n  unknown() }", "unknown"),
  ]
  let source = sections.iter().map(p => p.0).collect().join("\n")
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  let rust = @mbt2rs.to_rust_project(items, source, report~)
  assert_eq(report.length(), sections.length(), msg=rust)
  let ast = @mbt2rs.to_rust(items)
  for i, pair in sections {
    let (original, reason) = pair
    let row = report[i]
    assert_true(row.contains(reason), msg=row)
    assert_true(rust.contains(row + "\n" + original), msg=rust)
    assert_true(
      ast.contains(row) && ast.contains("original source unavailable"),
      msg=ast,
    )
  }
  assert_true(
    rust.contains("compile_error!(r##\"untranslated MoonBit: "),
    msg=rust,
  )
}

///|
test "WI110 reasons identify the rejected form without printer output" {
  let cases = [
    (
      "fn big() -> Unit { let x = 1N; println(\"hi\"); ignore(x) }", "BigInt literal has no built-in Rust type",
    ),
    (
      "fn read(lines : Array[String]) -> String { lines[0].trim() }", "method trim: indexed element type not verified",
    ),
    (
      "fn write(lines : Array[Array[Int]]) -> Unit { lines[0].push(1) }", "indexed copy may lose writes",
    ),
    ("fn sum(x : Int,y : Int) -> Int { x + y }", ""),
    ("fn join(s : String) -> String { s + \".dirty\" }", "text concatenation"),
    ("fn neg(x : Int) -> Int { -x }", "unary minus"),
    ("fn guarded(x : Bool) -> Unit { guard! x else { return }; () }", "guard!"),
    ("fn dec(v : Context) -> Unit { v.count -= 1 }", "compound field update"),
    (
      "fn change(xs : Array[Context]) -> Unit { xs[0].count = 1 }", "indexed field update",
    ),
    ("fn between(x : Int) -> Bool { x is 1..=4 }", "range pattern"),
    (
      "fn socket(s : @socket.Tcp) -> Unit { s.read() }", "no verified Rust mapping for the receiver type",
    ),
    ("fn labelled() -> Unit { outer~: while true { break } }", "labelled while"),
  ]
  for pair in cases {
    let (source, expected) = pair
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let report : Array[String] = []
    let rust = @mbt2rs.to_rust_project(items, source, report~)
    if expected.is_empty() {
      assert_true(report.is_empty() && rust.contains("wrapping_add"), msg=rust)
      continue
    }
    assert_eq(report.length(), 1, msg=rust)
    let entry = report[0]
    assert_true(entry.contains(expected), msg=entry)
    assert_false(
      entry.contains("\n") || entry.contains("\"") || entry.contains("TODO"),
      msg=entry,
    )
    assert_true(rust.contains(entry + "\n" + source), msg=rust)
    let ast = @mbt2rs.to_rust(items)
    assert_true(ast.contains(entry + ", original source unavailable"), msg=ast)
  }
}

///|
test "WI110 draft keeps strict causes and translates unproven items in place" {
  let source =
    #|fn before() -> Int { 42 }
    #|fn neg(x : Int) -> Int { -x }
    #|fn join(s : String) -> String { s + ".dirty" }
    #|fn missing() -> Int { // "# */
    #|  ... }
    #|fn after() -> Int { 7 }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  let strict = @mbt2rs.to_rust_project(items, source, report~)
  let reasons : Array[String] = []
  let draft = @mbt2rs.to_rust_project(items, source, draft=true, report=reasons)
  assert_false(draft.contains("// Draft runtime helpers:"))
  assert_eq(report.length(), 3, msg=strict)
  assert_eq(reasons, report)
  assert_eq(strict.split("compile_error!(").count(), 4)
  assert_false(strict.contains("// UNPROVEN:"))
  assert_eq(draft.split("// MoonBit declaration ").count(), 6)
  assert_eq(draft.split("// UNPROVEN: ").count(), 4)
  for entry in report {
    assert_true(draft.contains("// UNPROVEN: " + entry + "\n"), msg=draft)
  }
  assert_true(
    draft.contains("// | fn missing() -> Int { // \"# */\n// |   ... }"),
    msg=draft,
  )
  for name in ["before", "neg", "join", "missing", "after"] {
    assert_eq(
      draft.split("fn " + name + "(").count(),
      if name is ("before" | "after") {
        2
      } else {
        3
      },
      msg=draft,
    )
  }
  assert_true(
    draft.contains("fn neg(x: i32) -> i32") &&
    draft.contains("fn join(s: String) -> String"),
    msg=draft,
  )
  assert_false(
    draft.contains("compile_error!") || draft.contains("\u0000"),
    msg=draft,
  )
  assert_eq(strict, @mbt2rs.to_rust_project(items, source))
}

///|
test "WI110 draft refuses mismatched source and preserves a printer gap" {
  let source = "fn wide() -> Unit { let x = 1N; ignore(x) }"
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(
    draft.contains(
      "// UNPROVEN: declaration 1, line 1: fn wide: printer: BigInt literal",
    ),
    msg=draft,
  )
  assert_true(
    draft.contains("// | " + source) && draft.contains("fn wide()"),
    msg=draft,
  )
  assert_false(draft.contains("\u0000"))
  let other = "fn other() -> Int { 5 }"
  let mismatch = @mbt2rs.to_rust_project(items, other, draft=true)
  assert_true(mismatch.contains("compile_error!") && mismatch.contains(other))
  assert_false(mismatch.contains("fn wide()"))
}

///|
test "WI110 draft keeps a TODO-only item next to strict Rust" {
  let source =
    #|using @pkg { named }
    #|fn safe(x : Int) -> Int { x + 1 }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  let draft = @mbt2rs.to_rust_project(items, source, draft=true, report~)
  assert_eq(report.length(), 1, msg=draft)
  assert_true(
    draft.contains(
      "// UNPROVEN: " + report[0] + "\n// | using @pkg { named }\n/* TODO(",
    ),
    msg=draft,
  )
  assert_true(
    draft.contains("fn safe(x: i32) -> i32") && draft.contains("wrapping_add"),
    msg=draft,
  )
  assert_false(draft.contains("\u0000"))
}

///|
test "WI110 draft control gaps have an executable TODO at the missing edge" {
  let cases = [
    (
      "for i = 0, j = 0; i < 2; i = i + 1, j = j + 1 { n = n + 1 }", "steps must run simultaneously",
    ),
    (
      "for i = 0; i < 2; i = i + 1 { continue }", "continue must execute the step",
    ),
    (
      "for i = 0; i < 2; i = i + 1 { break } nobreak { n = 7 }", "break bypasses nobreak",
    ),
    (
      "while n < 5 { n = n + 1; if n == 3 { break } } nobreak { n = 100 }", "break bypasses nobreak",
    ),
    ("outer~: while true { break }", "unrepresented control transfer"),
    (
      "try attempt() catch { err if err == 1 => n = 42; _ => n = 0 }", "guarded or incomplete result arm",
    ),
  ]
  for pair in cases {
    let (control, issue) = pair
    let source = "fn compute() -> Int { let mut n = 0; " + control + "; n }"
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0, msg=source)
    let draft = @mbt2rs.to_rust_project(items, source, draft=true)
    assert_true(draft.contains("todo!(\"TODO: " + issue + "\")"), msg=draft)
    assert_true(draft.contains("// | " + source))
    assert_true(
      @mbt2rs.to_rust_project(items, source).contains("compile_error!"),
      msg=source,
    )
  }
}

///|
test "WI110 draft identifies every site even after source rejection" {
  let source =
    #|fn inspect(n : Int, a : String, b : String) -> String {
    #|  let x = -n
    #|  let r = if a < b { "lt" } else { "ge" }
    #|  let width = a.length()
    #|  let another = b.trim().length()
    #|  let fraction = 1.5.to_string()
    #|  r
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  for
    site in [
      "line 2: unary minus", "line 3: comparison:", "line 4: length:", "line 5: length:",
      "line 6: method to_string:",
    ] {
    assert_true(draft.contains("//   " + site), msg=draft)
  }
  assert_true(draft.contains("fn inspect("))
}

///|
test "WI110 draft contains comment delimiters inside hints" {
  let source =
    #|fn closed() -> Int { defer cleanup("*/"); 3 }
    #|fn opened() -> Int { defer cleanup("/*"); 4 }
    #|fn later(n : Int) -> Int { -n }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(
    draft.contains("// | fn opened() -> Int { defer cleanup(\"/*\"); 4 }"),
  )
  assert_true(
    draft.contains("cleanup(\"* /\")") && draft.contains("cleanup(\"/ *\")"),
    msg=draft,
  )
  assert_true(
    draft.contains("// UNPROVEN: declaration 3, line 3: fn later: unary minus"),
  )
}

///|
test "WI110 draft keeps nested and repeated failures and prior unrelated reasons" {
  let source =
    #|fn repeated(n : Int) -> Int {
    #|  let k = if n is 1..=4 { 1 } else { 0 }
    #|  for i = 0, j = 0; i < 2; i = i + 1, j = j + 1 { ignore(k) }
    #|  let x = unknown(unknown(n))
    #|  k
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(draft.contains("line 2: range pattern"), msg=draft)
  assert_true(draft.contains("line 3: for has multiple steps"), msg=draft)
  assert_true(
    draft.contains("//   line 3: steps must run simultaneously"),
    msg=draft,
  )
  assert_true(
    draft.contains("todo!(\"TODO: steps must run simultaneously\")"),
    msg=draft,
  )
  assert_eq(draft.split("//   line 4: call unknown:").count(), 3, msg=draft)
}

///|
test "WI110 draft reports repeated effect mismatches beyond a source gap" {
  let source =
    #|fn wanted(x : Int, y? : Int = 0) -> Int { x }
    #|fn uses(n : Int) -> Int {
    #|  let a = -n
    #|  let b = wanted()
    #|  let c = wanted(n, 5)
    #|  c
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(
    draft.contains("//   line 4: call wanted: missing required argument"),
    msg=draft,
  )
  assert_true(
    draft.contains(
      "//   line 5: call wanted: an optional argument was passed positionally",
    ),
    msg=draft,
  )
}

///|
test "WI110 draft keeps the text whitespace set after earlier rejections" {
  let source =
    #|fn inspect(s : String, n : Int) -> String {
    #|  ignore(-n)
    #|  let a = s.trim().to_owned()
    #|  let b = s.trim_start().to_owned()
    #|  let c = s.trim_end().to_owned()
    #|  let blank = s.trim().is_empty()
    #|  let same = s.trim() == "a"
    #|  let width = s.trim_end().length()
    #|  let fixed = s.trim(chars="x").to_owned()
    #|  a
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  let strict = @mbt2rs.to_rust_project(items, source, report~)
  let reasons : Array[String] = []
  let draft = @mbt2rs.to_rust_project(items, source, draft=true, report=reasons)
  assert_true(strict.contains("compile_error!(") && strict.contains(source))
  assert_eq(reasons, report)
  assert_eq(report.length(), 1)
  assert_true(report[0].contains("unary minus"))
  let sketch = draft.split("// | }\n").last().unwrap().to_owned()
  // U+0085 is a Rust whitespace character but must survive MoonBit trim.
  let sample = "\u0085a\u0085"
  assert_eq(sample.trim().to_owned(), sample)
  assert_eq(sample.trim_start().to_owned(), sample)
  assert_eq(sample.trim_end().to_owned(), sample)
  for
    pair in [
      (3, "trim"),
      (4, "trim_start"),
      (5, "trim_end"),
      (6, "trim"),
      (7, "trim"),
      (8, "trim_end"),
    ] {
    let (line, name) = pair
    assert_true(draft.contains("//   line \{line}: \{name}: "), msg=draft)
    assert_false(sketch.contains("." + name + "()"), msg=sketch)
    assert_true(
      sketch.contains("." + name + "_matches(|ch| \"\\t\\n\\r \".contains(ch))"),
      msg=sketch,
    )
  }
  assert_true(
    draft.contains("//   line 9: trim:") &&
    sketch.contains(".trim_matches(|ch| \"x\".contains(ch))"),
    msg=sketch,
  )
  assert_true(sketch.contains("encode_utf16().count()"), msg=sketch)
  assert_false(sketch.contains(".len()"), msg=sketch)
}

///|
test "WI110 draft trims under a rejected parent without guessing user methods" {
  let source =
    #|fn hidden(s : String) -> Unit { unknown(s.trim_end(), s.trim_start()) }
    #|fn mystery(s : Custom) -> Unit { ignore(s.trim()) }
    #|fn clean(s : String) -> String { s.trim().to_owned() }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let strict = @mbt2rs.to_rust_project(items, source)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(
    draft.contains(".trim_end_matches(") &&
    draft.contains(".trim_start_matches("),
    msg=draft,
  )
  assert_true(
    draft.contains("//   line 2: method trim:") &&
    draft.contains("let _ = s.trim()"),
    msg=draft,
  )
  assert_eq(draft.split("// UNPROVEN:").count(), 3, msg=draft)
  assert_eq(strict.split("compile_error!(").count(), 3, msg=strict)
  assert_eq(
    draft.split("// MoonBit declaration 3,").last().unwrap().to_owned(),
    strict.split("// MoonBit declaration 3,").last().unwrap().to_owned(),
  )
}

///|
test "WI110 draft separates nested trim sites starting at one receiver" {
  let source =
    #|fn repeated(s : String, n : Int) -> String {
    #|  ignore(-n)
    #|  s.trim().trim().to_owned()
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_eq(draft.split("//   line 3: trim:").count(), 3, msg=draft)
  assert_eq(draft.split(".trim_matches(").count(), 3, msg=draft)
}

///|
test "WI110 draft lists trim sites when a later gate rejects a lowered body" {
  let source =
    #|fn version(s : String) -> String {
    #|  let tag = s.trim().to_owned()
    #|  tag + ".dirty"
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(draft.contains("trim_matches("), msg=draft)
  assert_true(
    draft.contains("//   line 2: trim:") &&
    draft.contains("//   line 3: operator +:"),
    msg=draft,
  )
}

///|
test "draft identifies only missing runtime helpers" {
  for
    (source, expected) in [
      ("fn f(x : Int) -> UInt64 { let y = x |> g; @env.now() }", "mbt_now_ms"),
      ("fn f() -> Int { 42 }", ""),
      (
        "fn clock() -> UInt64 { @env.now() }\nfn f(x : Int) -> UInt64 { let y = x |> g; @env.now() }",
        "",
      ),
      ("fn f() -> Int { 42 }\nfn bad() -> Int { ... }", ""),
    ] {
    let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
    assert_eq(diagnostics.length(), 0)
    let draft = @mbt2rs.to_rust_project(items, source, draft=true)
    if expected == "" {
      assert_false(draft.contains("// Draft runtime helpers:"), msg=draft)
    } else {
      assert_true(
        draft.has_prefix(
          "// Draft runtime helpers: " + expected + " may need definitions.\n",
        ),
        msg=draft,
      )
    }
  }
}

///|
test "draft interpolation gaps refer to source lines" {
  let source =
    #|fn[T] show(a : T, b : T) -> String {
    #|  let n = "\{a < b}"
    #|  let c = "\{a.length()}"
    #|  "\{-a}"
    #|}
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  ignore(@mbt2rs.to_rust_project(items, source, report~))
  assert_true(report[0].contains("unary minus"), msg=report[0])
  let draft = @mbt2rs.to_rust_project(items, source, draft=true)
  assert_true(draft.contains("line 4: unary minus"), msg=draft)
  assert_true(draft.contains("source offset 73)"), msg=draft)
  assert_true(draft.contains("line 3: length:"), msg=draft)
  assert_true(draft.contains("line 2: comparison:"), msg=draft)
  assert_false(draft.contains("//   line 1:"), msg=draft)
}

///|
test "strict interpolation reports the outer refusal first" {
  let source =
    #|fn show(a : String, b : String) -> String { "\{a < b}" }
  let (items, diagnostics) = @moonbitlang/parser.parse_string(source)
  assert_eq(diagnostics.length(), 0)
  let report : Array[String] = []
  ignore(@mbt2rs.to_rust_project(items, source, report~))
  assert_true(report[0].contains("interpolation:"), msg=report[0])
}

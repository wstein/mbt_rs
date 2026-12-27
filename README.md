# mbt_rs

Bidirectional transpiler between MoonBit and Rust.

**This is not a fully automated transpiler.** It generates a starting point to make porting code between Rust and MoonBit easier. The output will likely require manual adjustments — especially around trait implementations, complex generics, and Rust-specific patterns like ownership. Unconvertible patterns are marked with `// WARNING:` comments explaining what needs to be fixed and how.

Covers: syntax-level conversion, standard library API mapping, ownership/lifetime stripping, Drop→defer conversion, `cargo expand` integration for macro expansion, and async syntax support.

## Install

```bash
# rs2mbt (Rust → MoonBit) CLI
cargo install --git https://github.com/mizchi/mbt_rs rs2mbt

# mbt2rs (MoonBit → Rust) library
moon add mizchi/mbt_rs
```

## Usage

### Rust → MoonBit (CLI)

```bash
# Single file
rs2mbt input.rs > output.mbt

# With macro expansion (recommended for real projects)
rs2mbt --expand src/lib.rs > output.mbt

# Quality report
rs2mbt --report input.rs

# Convert + auto format
just convert input.rs
```

### MoonBit → Rust (Library)

```
// moon.pkg
import {
  "mizchi/mbt_rs/mbt2rs",
  "moonbitlang/parser",
}
```

```moonbit
let source = "fn add(x : Int, y : Int) -> Int { x + y }"
let (impls, _) = @moonbitlang/parser.parse_string(source)
let rust_code = @mbt2rs.to_rust(impls, source~)
// Project output includes a numbered declaration and i32::wrapping_add(x, y).
```

### MoonBit → Rust project mode

Use a JSON manifest to regenerate a named set of files in an existing Rust
crate. Paths are relative to the manifest. Create the crate's
`src/generated/` directory and connect the generated modules from your
handwritten Rust adapter.

```json
{
  "crate_dir": "rust",
  "sources": [{"input": "moonbit/domain.mbt", "output": "domain.rs"}],
  "adapters": ["src/lib.rs"],
  "check": ["cargo", "check", "--locked"]
}
```

```sh
moon run --target native cmd/mbt2rs-project -- /path/to/project.json
moon run --target native cmd/mbt2rs-project -- /path/to/project.json --check
```

Each output is a filename directly under `src/generated/`. Regeneration
replaces only files carrying this tool's generation marker. The listed
adapter files are verified and left untouched. With `--check`, the tool
runs the manifest's argument vector in the Rust crate directory and reports
failure if the command fails. Use that option with a manifest you trust.
The selected files are generated independently. Existing generated modules
that are removed from the manifest remain on disk.

The project command numbers declarations in source order. For each rejection
it prints the input path, declaration number, source line and a blocking reason
on stderr. The Rust `compile_error!` carries the same entry followed by the
original MoonBit declaration. Other declarations remain available for review.
The command does not supply missing Rust APIs or runtime adapters.

The library uses the same declaration checks. Pass the original source
to `to_rust(items, source~)` or `to_rust_project(items, source)`.
To collect the same entries without the CLI path prefix, pass a fresh
`Array[String]` as `report~` to `to_rust_project`. Entries are appended in
declaration order. A reason names one blocker; another may surface after a fix.
The AST-only `to_rust(items)` checks the same fields. It identifies
a rejected declaration by number and states that its source is unavailable.

### Rust drafts for manual porting

Create `src/draft/` beside `src/generated/` in the Rust crate. Use the same
manifest and add `--draft` to write the draft files there.

```sh
moon run --target native cmd/mbt2rs-project -- /path/to/project.json --draft
```

The default stays strict. The draft uses the same checks and stderr report.
When sketches use runtime helpers missing from the file, the first comment names them.
At every rejected declaration, `// UNPROVEN:` repeats the first blocking reason.
The preceding comments list the checks that failed, by source line and
zero-based character offset. Multiple failures on one line have separate
entries. A `todo!()` with a reason stops a missing control transfer in place.
The `// | ` lines preserve the MoonBit declaration, followed by a Rust sketch
or a TODO where the printer has no translation. Review the whole marked
declaration. Draft Rust can fail to compile or behave differently.

The command replaces only files with its draft header in `src/draft/`.
Keep manual edits in separate files. Use `--check` with strict generation.
In the library, request a draft with
`@mbt2rs.to_rust_project(items, source, draft=true, report~)`.
A source and syntax tree mismatch still produces a hard error.

### Compiler types on the fixed Markdown sample

WI-0110 stopped below the 24/30 strict emission cutoff. The baseline translated
15/30 declarations. The experiment replaced name rules for integer width,
text and method receivers with `moon-ide hover` results. Its 9/30 measures
a conservative policy. Only `String` counted as owned text, and 26 of 195
identifier spans had no matching type evidence. The experiment had no fallback
for those spans. It lost declarations 2, 9, 20, 22, 23 and 26 and gained none.

The independent review repeated the trial with `StringView` accepted as text
and the existing rule as a fallback for missing evidence. It recovered the
same 15/30 as the baseline. The reviewer also compared 13 of the 15 baseline
declarations with MoonBit, including the six lost ones, and found matching
results in 13,756 observations.

Types alone can reach at most 16/30 under the existing checks. At least
14 of 15 baseline rejections also involve a separate obstacle. Declarations
1, 3, 7, 8, 10, 11, 21, 24, 25 and 28 need `Json` constructors. In 4, 5 and
27 the `Map` ownership or case conversion rules intervene. Declaration 30
requires an `@utf8` adapter. This bound even grants declaration 17 a translation
despite its updates to an array field.

The input is a private snapshot of the viewer package from review 2.
It is not distributed with this repository. The script pins the SHA-256 of
`markdown.mbt`. Run the tests from this checkout. To replay the conservative
experiment, set `viewer` to the snapshot directory and use a fresh scratch
subdirectory with this checkout's MoonBit dependencies installed.

```sh
python3 -B cmd/mbt2rs-project/compiler_trial_test.py
python3 -B cmd/mbt2rs-project/compiler_trial.py "$viewer" "$scratch/trial"
```

The script builds both strict translators in scratch and queries a fresh copy
of the viewer package. Reordered replies fail the run. Missing types and
imprecise ranges give no evidence. The trial matched 169 of 195 distinct
identifier spans. Both Rust outputs, diagnostics and the lookup trace stay
in scratch. Strict emission alone gives no evidence that the whole Rust module
builds or behaves like MoonBit.

### Quality Report

```bash
rs2mbt --report input.rs
rs2mbt --expand --report src/lib.rs  # with macro expansion
```

Results on real projects:

| File | Lines | Conversion | Notes |
|------|-------|-----------|-------|
| calculator.rs | 211 | 100% | Expression tree + eval + simplify |
| stack.rs | 114 | 100% | Generic stack |
| quality_test.rs | 181 | 97% | Mixed patterns |
| linear_map.rs | 606 | 96% | Vec-based map |
| hex crate | 525 | 96% | Hex encode/decode |
| After `cargo expand` | — | 99% | Macro expansion eliminates most WARNINGs |

## Conversion Reference

### Types

| Rust | MoonBit |
|------|---------|
| `i32` | `Int` |
| `u32` | `UInt` |
| `i64` | `Int64` |
| `u64` | `UInt64` |
| `f32` | `Float` |
| `f64` | `Double` |
| `bool` | `Bool` |
| `char` | `Char` |
| `u8` | `Byte` |
| `String` / `&str` | `String` |
| `Vec<T>` | `Array[T]` |
| `HashMap<K,V>` | `Map[K,V]` |
| `Option<T>` | `Option[T]` |
| `Result<T,E>` | `Result[T,E]` |
| `&[u8]` | `Bytes` |
| `Box<T>` / `Rc<T>` / `Arc<T>` | `T` (GC'd, wrapper stripped) |

### Syntax

| Rust | MoonBit |
|------|---------|
| `fn foo<T>(x: T) -> T` | `fn[T] foo(x: T) -> T` |
| `impl<T> S<T> { fn m(&self) }` | `fn S::m(self: S[T])` |
| `trait Foo { fn bar(&self) -> T; }` | `trait Foo { bar(Self) -> T }` |
| `impl Foo for Bar { fn bar(&self) { } }` | `impl Foo for Bar with bar(self: Bar) { }` |
| `fn f(x: &dyn Trait)` | `fn[X: Trait] f(x: X)` |
| `#[derive(Debug, Eq)]` | `} derive(Show, Eq)` |
| `if let Some(x) = opt` | `if opt is Some(x)` |
| `expr.await` | `expr` (no await needed) |
| `vec![1,2,3]` | `[1,2,3]` |
| `format!("{} {}", a, b)` | `"\{a} \{b}"` |
| `assert_eq!(a, b)` | `assert_eq(a, b)` |
| `println!("hi")` | `println("hi")` |
| `matches!(x, Pat)` | `x is Pat` |
| `String::from("s")` | `"s"` |
| `Vec::new()` | `[]` |
| `Box::new(x)` | `x` |
| `x.clone()` | `x` (GC'd) |
| `x.len()` | `x.length()` |
| `x.iter().map(f).collect()` | `x.map(f)` |
| `x.and_then(f)` | `x.bind(f)` |
| `x as f64` | `x.to_double()` |
| `!expr` | `not(expr)` |
| `#[test] fn test_foo()` | `test "foo" { }` |
| `struct Unit;` | `struct Unit {}` |
| `let e = Unit;` | `let e = Unit::{ }` |
| `loop { }` | `while true { }` |
| `while let Some(x) = v.next()` | `for x in v { }` |
| `for (a,b) in v` | `for _item in v { let (a,b) = _item }` |

### Ownership / Lifetimes

All stripped. MoonBit is garbage-collected.

| Rust | MoonBit |
|------|---------|
| `&T` / `&mut T` | `T` |
| `*const T` / `*mut T` | `T` |
| `Box<T>` | `T` |
| `Rc<T>` / `Arc<T>` | `T` (with NOTE comment) |
| `Cell<T>` / `RefCell<T>` | `T` |
| `'a` lifetime params | removed |
| `*expr` (deref) | `expr` |
| `impl Drop for X { fn drop() { body } }` | `defer { body }` at creation site |

### Iterator / Collection Trait Impls

| Rust | MoonBit |
|------|---------|
| `impl Iterator for X` | skipped (use `.iter()` / `for-in`) |
| `impl IntoIterator` | skipped |
| `impl Clone` / `Copy` | removed |
| `impl Index` | skipped (`op_get` / `op_set`) |
| `impl Extend` | skipped |

### Option / Result

| Rust | MoonBit |
|------|---------|
| `.map(f)` | `.map(f)` |
| `.and_then(f)` | `.bind(f)` |
| `.unwrap_or(v)` | `.unwrap_or(v)` |
| `.unwrap_or_else(f)` | `.or_else(f)` |
| `.flatten()` | `.flatten()` |
| `.is_some()` / `.is_none()` | same |
| `.is_ok()` / `.is_err()` | same |
| `.map_err(f)` | `.map_err(f)` |

### Unsupported (emits WARNING comments)

- `macro_rules!` definitions — use `cargo expand` or `rs2mbt --expand`
- `unsafe` blocks — stripped with comment
- Blanket trait impls (`impl<T> Foo for T`)
- Complex trait objects / dynamic dispatch

## Testing

```bash
# All tests
just test-all

# Individual suites
just test            # mbt2rs MoonBit tests (100)
just cargo-test      # rs2mbt Rust tests (139)
just behavioral-test # Behavioral equivalence (Rust 159 + MoonBit 161)
```

The behavioral test runs the same assertions in both Rust (`cargo test`) and MoonBit (`moon test`) to verify that converted code produces identical results.

## CI

GitHub Actions with 3 jobs:
- **MoonBit**: lint + type check + mbt2rs tests
- **Rust**: rs2mbt unit tests + roundtrip tests
- **Behavioral equivalence**: Rust cargo test + converted MoonBit moon test

## License

MIT

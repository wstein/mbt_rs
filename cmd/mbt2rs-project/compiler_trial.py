"""WI-0110 D: frozen Markdown experiment. Never load a hover into the shipping CLI."""

import hashlib
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MARKDOWN = "fe58e691112cb2fb0cc3202093e8c6730301bff501a08a7c20abbf9f802c7f50"
# Only plain value types, not method documentation, functions, effects, or
# claims about aliases. In particular a StringView is not an owned String.
TYPES = frozenset(
    [
        "String",
        "StringView",
        "Int",
        "UInt",
        "Int64",
        "UInt64",
        "Bool",
        "Char",
        "Byte",
        "UInt16",
        "StringBuilder",
        "Array[String]",
        "Array[Int]",
    ]
)


def positions(text):
    """Candidates only. The MoonBit side looks up actual syntax identifiers."""
    offset = 0
    for line, raw in enumerate(text.splitlines(keepends=True), 1):
        for match in re.finditer(r"\b[a-zA-Z_][a-zA-Z0-9_]*\b", raw):
            before = raw[: match.start()]
            col = 1 + len(before.encode("utf-16-le")) // 2
            yield line, col, match[0], offset + match.start()
        offset += len(raw)


def query(line, column, *_):
    return f"markdown.mbt:{line}:{column}"


def evidence(points, responses):
    facts = {}
    if len(points) != len(responses):
        raise ValueError("incomplete hover batch")
    for point, entry in zip(points, responses):
        line, col, token, offset = point
        if entry.get("loc") != query(*point):
            raise ValueError("hover batch does not match requests")
        result = entry.get("result") or {}
        if result.get("range") != f"{line}:{col}-{line}:{col + len(token)}":
            continue
        chunks = result.get("contents", [])
        if chunks and isinstance(chunks[0], str):
            parts = chunks[0].split("\n")
            if (
                len(parts) == 3
                and parts[0] == "```moonbit"
                and parts[2] == "```"
                and parts[1] in TYPES
            ):
                facts[offset, offset + len(token), token] = parts[1]
    return facts


def decide(count):
    return "stop" if count < 24 else "continue"


def partition(source, rust, reasons):
    """Require the 30 original items in order. A draft can never score."""
    lines = source.splitlines(keepends=True)
    starts = [
        i
        for i, line in enumerate(lines, 1)
        if re.match(r"^(?:(?:pub|priv) )?(?:fn |struct )", line)
    ]
    markers = list(
        re.finditer(r"^// MoonBit declaration (\d+), line (\d+)\n", rust, re.MULTILINE)
    )
    actual = [tuple(map(int, marker.groups())) for marker in markers]
    if (
        len(starts) != 30
        or actual != list(enumerate(starts, 1))
        or "// UNPROVEN:" in rust
        or "// DRAFT" in rust
    ):
        raise ValueError("expected the 30 original strict declarations")
    accepted, refused = set(), []
    for i, marker in enumerate(markers):
        raw = "".join(lines[starts[i] - 1 :])
        original = raw.split("\n///|", 1)[0].rstrip("\r\n")
        name = re.match(r"(?:(?:priv|pub) )?(?:fn |struct )([\w:]+)", raw)[1]
        block = rust[
            marker.end() : markers[i + 1].start() if i + 1 < len(markers) else len(rust)
        ]
        if block.startswith("compile_error!("):
            fence = "#"
            while '"' + fence in original:
                fence += "#"
            header = f'compile_error!(r{fence}"untranslated MoonBit: '
            reason = block.partition("\n")[0].removeprefix(header)
            label = f"declaration {i + 1}, line {starts[i]}: "
            kind = "fn " if "fn " in lines[starts[i] - 1] else "type "
            expected = label + kind + name + ": "
            if (
                not reason.startswith(expected)
                or not reason[len(expected) :].strip()
                or not block.startswith(f'{header}{reason}\n{original}"{fence});\n')
            ):
                raise ValueError(f"{name}: rejection lost its reason or source")
            refused.append("probe/markdown.mbt: " + reason)
        else:
            title = name.split("::")[-1]
            if not re.search(r"\b(?:fn|struct) " + re.escape(title) + r"\b", block):
                raise ValueError(f"{name}: missing translation")
            accepted.add(i + 1)
    if rust.count("compile_error!(") != len(refused) or refused != reasons:
        raise ValueError("strict report differs from the generated Rust")
    return accepted


# These changes exist only in the disposable experiment. An unexpected gate
# shape aborts the measurement instead of producing a score for a stale build.
def instrument(code, facts):
    def edit(fn, body):
        nonlocal code
        anchor = re.compile(
            r"(fn ProjectLowering::" + fn + r"\([^{}]*\{\n)  match e \{"
        )
        code, n = anchor.subn(lambda m: m[1] + body + "  match e {", code)
        if n != 1:
            raise ValueError("missing or ambiguous gate: " + fn)

    edit(
        "integer_width",
        """  if e is Ident(..) {
    return match trial_type(e) {
      "Int" => Some("i32")
      "Int64" => Some("i64")
      "UInt" => Some("u32")
      "UInt64" => Some("u64")
      _ => None
    }
  }
""",
    )
    edit(
        "is_text",
        """  if e is Ident(..) { return trial_type(e) == "String" }
  if e is ArrayGet(array=Ident(..) as input, ..) {
    return trial_type(input) == "Array[String]"
  }
""",
    )
    edit(
        "receiver_type",
        """  if e is Ident(..) {
    return match trial_type(e) {
      "Array[String]" | "Array[Int]" => "Array"
      other => other
    }
  }
""",
    )
    # Never paste compiler documentation, locals or source into syntax.
    rows = []
    for (a, b, name), ty in sorted(facts.items()):
        if ty not in TYPES or not re.fullmatch(r"[a-zA-Z_][a-zA-Z_0-9]*", name):
            raise ValueError("unexpected compiler proof")
        rows.append(
            f'  {a} => if end == {b} && name == "{name}" {{ "{ty}" }} else {{ "" }}'
        )
    return (
        code
        + """
///|
fn trial_type(e : @syntax.Expr) -> String {
  guard e is Ident(id={ name: Ident(name~), .. }, ..) else { return "" }
  let start = e.loc().start.cnum
  let end = e.loc().end.cnum
  let proof = match start {
"""
        + "\n".join(rows)
        + r"""
    _ => ""
  }
  println("proof \{start} \{end} \{name} = \{proof}")
  proof
}
"""
    )


def usage(trace, facts):
    """Count distinct AST identifiers consulted, not tokens in comments/docs."""
    hits, misses = set(), set()
    for line in trace.splitlines():
        if line.startswith("proof "):
            _, start, stop, name, eq, ty = line.split(" ", 5)
            key = (int(start), int(stop), name)
            if eq != "=" or ty != facts.get(key, ""):
                raise ValueError("lookup disagrees with compiler evidence")
            (hits if ty else misses).add(key)
    if not hits:
        raise ValueError("the trial used no compiler evidence")
    return len(hits), len(misses)


def checked(cmd, directory):
    result = subprocess.run(
        cmd, cwd=directory, text=True, capture_output=True, check=False
    )
    if result.returncode:
        raise ValueError(result.stderr or result.stdout)
    return result


def collect(probe, source):
    checked(["moon", "check", "--target", "native", "."], probe)
    points = list(positions(source))
    facts = {}
    for start in range(0, len(points), 400):
        batch = points[start : start + 400]
        argv = ["moon-ide", "hover", "--json"]
        argv += ["--no-check"] if start else ["--target", "native"]
        for pos in batch:
            argv += ["--loc", query(*pos)]
        proc = subprocess.run(
            argv, cwd=probe, text=True, capture_output=True, check=False
        )
        if proc.returncode not in (0, 1):
            raise ValueError(proc.stderr)
        # The CLI exits 1 if individual tokens have no hover. A broken
        # protocol or a compiler-wide failure is not a negative result.
        replies = json.loads(proc.stdout)
        if any("no metadata" in row.get("error", "") for row in replies):
            raise ValueError("moon-ide has no package metadata")
        facts.update(evidence(batch, replies))
    if not facts:
        raise ValueError("no aligned type observations")
    return facts


def run_trial(viewer, scratch):
    # The test is about this snapshot, not the current viewer on main.
    code = (viewer / "markdown.mbt").read_bytes()
    if hashlib.sha256(code).hexdigest() != MARKDOWN:
        raise ValueError("wrong markdown.mbt snapshot")
    source = code.decode()
    scratch.mkdir()
    probe = scratch / "probe"
    probe.mkdir()
    for path in viewer.iterdir():
        if path.name in ("moon.mod", "moon.pkg") or path.suffix in (".mbt", ".c"):
            shutil.copyfile(path, probe / path.name)
    facts = collect(probe, source)
    print("hover", len(facts), "exact type tokens")
    module = scratch / "module"
    module.mkdir()
    shutil.copyfile(ROOT / "moon.mod", module / "moon.mod")
    for package in ("mbt2rs", "cmd/mbt2rs-project"):
        path = module / package
        path.mkdir(parents=True)
        for file in (ROOT / package).iterdir():
            if file.name == "moon.pkg" or (
                file.suffix == ".mbt" and not file.name.endswith("test.mbt")
            ):
                shutil.copyfile(file, path / file.name)
    shutil.copytree(ROOT / ".mooncakes", module / ".mooncakes")
    path = module / "mbt2rs/project.mbt"
    base = path.read_text()
    params = {
        "crate_dir": "cohort",
        "sources": [{"input": "probe/markdown.mbt", "output": "markdown.rs"}],
        "interfaces": [
            "probe/" + f + ".mbt" for f in ("git", "github_home", "operations", "model")
        ],
        "adapters": [],
        "check": [],
    }
    (scratch / "project.json").write_text(json.dumps(params))
    generated = scratch / "cohort/src/generated"
    generated.mkdir(parents=True)
    results = {}
    for mode in ("base", "typed"):
        if mode == "typed":
            path.write_text(instrument(base, facts))
        checked(["moon", "build", "--target", "native", "cmd/mbt2rs-project"], module)
        cli = module / "_build/native/debug/build/cmd/mbt2rs-project/mbt2rs-project.exe"
        invocation = checked([cli, "project.json"], scratch)
        # Move the output aside so a second invocation cannot score stale Rust.
        output = scratch / f"{mode}.rs"
        (generated / "markdown.rs").rename(output)
        rust = output.read_text()
        reasons = invocation.stderr.splitlines()
        results[mode] = partition(source, rust, reasons)
        for suffix, data in [
            ("reasons", invocation.stderr),
            ("trace", invocation.stdout),
        ]:
            (scratch / f"{mode}.{suffix}").write_text(data)
        print(
            mode,
            len(results[mode]),
            "/ 30; accepted",
            sorted(results[mode]),
            flush=True,
        )
        if mode == "typed":
            used, missing = usage(invocation.stdout, facts)
            print(
                "distinct identifier lookups:",
                used,
                "confirmed,",
                missing,
                "without proof",
            )
    if (probe / "markdown.mbt").read_bytes() != code:
        raise ValueError("input changed during the trial")
    print("gained", sorted(results["typed"] - results["base"]))
    print("lost", sorted(results["base"] - results["typed"]))
    print("WI-0110 D:", decide(len(results["typed"])))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: compiler_trial.py REVIEW_VIEWER FRESH_SCRATCH_SUBDIRECTORY")
    run_trial(Path(sys.argv[1]), Path(sys.argv[2]).absolute())

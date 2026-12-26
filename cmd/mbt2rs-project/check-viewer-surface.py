"""Check the exact declaration partition before isolating executable Rust leaves."""

import re
import sys
from pathlib import Path


# Every declaration by source name. A policy change in either direction
# requires an explicit adjustment of the comparison surface.
SURFACES = {
    "model": (
        "Commit InvalidLog parse_log Aliases Aliases::new get_alias "
        "Aliases::changes_build_count Aliases::commit Aliases::ref_id "
        "Aliases::object_id Aliases::object_oid Aliases::commit_oid "
        "Aliases::ref_name commit_json clean_text viewer_date".split(),
        {4, 5, 6, 8, 9, 10, 11, 12, 13, 14},
    ),
    "ci": (
        "CiRuns CiRuns::new CiRuns::answer CiRuns::take CiRuns::settle "
        "CiRuns::finish CiRuns::refresh".split(),
        {1, 2, 3, 4, 5, 7},
    ),
}


def check(source, rust, kind):
    names, expected = SURFACES[kind]
    lines = source.splitlines(keepends=True)
    markers = list(re.finditer(r"^// MoonBit declaration (\d+), line (\d+)\n", rust, re.M))
    if len(markers) != len(names):
        raise ValueError(f"{kind}: {len(markers)} declarations, expected {len(names)}")
    rejected = set()
    leaves = []
    for index, (name, marker) in enumerate(zip(names, markers), 1):
        number, line = map(int, marker.groups())
        raw = "".join(lines[line-1:])
        if number != index or not re.match(
                r"(?:(?:pub|priv|async) )*(?:struct |fn |suberror )?" + re.escape(name) + r"(?=[ ({:])", raw):
            raise ValueError(f"{kind}: unexpected declaration {index} at {line}, expected {name}")
        end = markers[index].start() if index < len(names) else len(rust)
        block = rust[marker.end():end]
        if block.startswith("compile_error!("):
            original = raw.split("\n///|", 1)[0].rstrip("\r\n")
            fence = "#"
            while '"' + fence in original:
                fence += "#"
            prefix = f'compile_error!(r{fence}"untranslated MoonBit: declaration {index}, line {line}: '
            header, sep, _ = block.partition("\n")
            detail = header.removeprefix(prefix)
            if not (header.startswith(prefix) and sep and detail.startswith(("fn ", "type "))
                    and detail.partition(": ")[2].strip()):
                raise ValueError(f"{kind}: missing rejection reason at {name}")
            diagnostic = f'{header}\n{original}"{fence});\n'
            if not block.startswith(diagnostic):
                raise ValueError(f"{kind}: changed diagnostic or source for {name}")
            rejected.add(index)
            # Runtime helpers may be emitted just before the next item.
            block = block[len(diagnostic):]
        if "compile_error!(" in block:
            raise ValueError(f"{kind}: extra error in declaration {index}")
        leaves.append(block)
    if rust.count("compile_error!(") != len(rejected):
        raise ValueError(f"{kind}: error outside an item")
    if rejected and rejected != expected:
        raise ValueError(f"{kind}: rejected {sorted(rejected)} expected {sorted(expected)}")
    return rejected, "".join(leaves)


def main():
    kind, source_path, rust_path, destination = sys.argv[1:]
    source = Path(source_path).read_text()
    rust = Path(rust_path).read_text()
    rejected, leaves = check(source, rust, kind)
    if not rejected:
        print("full")
        return
    names, _ = SURFACES[kind]
    print(f"{kind}: checked original-source diagnostics for " +
          ", ".join(names[n-1] for n in sorted(rejected)), file=sys.stderr)
    for mutation in [
        re.sub(r'(untranslated MoonBit: declaration [0-9]+, line [0-9]+: )[^\n]*', r'\1', rust, count=1),
        re.sub(r'(untranslated MoonBit: declaration [0-9]+, line [0-9]+: (?:type|fn) [^ ]+: )[^\n]*', r'\1', rust, count=1),
        rust.replace("untranslated MoonBit", "untranslated MBT", 1),
        rust.replace("compile_error!(", "panic!(", 1),
        rust + '\ncompile_error!("unexpected");',
        rust.replace("// MoonBit declaration 2,", "// MoonBit declaration 3,", 1),
    ]:
        try:
            check(source, mutation, kind)
        except ValueError:
            continue
        raise ValueError(f"{kind}: changed diagnostic escaped")
    Path(destination).write_text(leaves)
    print("owned")


if __name__ == "__main__":
    main()

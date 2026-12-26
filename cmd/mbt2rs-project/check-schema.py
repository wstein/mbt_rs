"""Audit the parser dependency used by this build, including nested payloads."""
from pathlib import Path
import re

PARSER = Path(".mooncakes/moonbitlang/parser/syntax/pkg.generated.mbti")
CONTRACT = Path("mbt2rs/contract.mbt")
SCHEMA = Path("mbt2rs/schema.mbt")


def reachable(interface):
    nodes = {
        name: (kind, body.splitlines())
        for kind, name, body in re.findall(
            r"pub\(all\) (enum|struct) (\w+) \{\n(.*?)\n\}", interface, re.S
        )
    }
    todo = ["Impl"]
    while todo:
        name = todo.pop()
        if name not in nodes:
            continue
        kind, body = nodes.pop(name)
        yield name, kind, body
        for line in body:
            payload = line.partition("(")[2] if kind == "enum" else line.split(":", 1)[1]
            todo.extend(re.findall(r"(?<![.])\b[A-Z]\w+", payload))


def check(interface, contract, rules):
    handlers = dict(re.findall(
        r"for SourceAudit with fn visit_(\w+)\([^)]*\) \{(.*?)\n\}", contract, re.S
    ))
    for name, kind, rows in reachable(interface):
        if name not in rules:
            raise ValueError(f"{name}: no field policy")
        handler, fields = rules[name]
        if handler not in handlers:
            raise ValueError(f"{name}: missing handler {handler}")
        if fields != [row.strip() for row in rows]:
            raise ValueError(f"{name}: parser payload changed: {rows}")
        if handler == name and kind == "struct":
            pattern = handlers[name].split("} =", 1)[0]
            for field in fields:
                key = field.split(":")[0].strip().removeprefix("mut ")
                if not re.search(rf"\b{key}\b", pattern):
                    raise ValueError(f"{name}: missing field {key}")


def main():
    interface = PARSER.read_text()
    contract = CONTRACT.read_text() + "\n" + SCHEMA.read_text()
    policies = {}
    for row in Path("cmd/mbt2rs-project/fields.txt").read_text().splitlines():
        if not row or row.startswith("#"):
            continue
        node, visitor, *fields = row.split(" | ")
        if node in policies:
            raise ValueError(f"duplicate parser policy for {node}")
        policies[node] = visitor, fields
    check(interface, contract, policies)
    for parser, source, expected in [
        (interface.replace("struct FieldDecl {", "struct FieldDecl {\n  fresh : Bool"), contract, "FieldDecl: parser payload"),
        (interface.replace("QuestionOptional(binder~", "QuestionOptional(fresh~ : Bool, binder~"), contract, "Parameter: parser payload"),
        (interface, contract.replace("fn visit_Func(", "fn removed_Func("), "missing handler Func"),
        (interface, contract.replace("fn visit_ConstrParam(", "fn removed_ConstrParam("), "missing handler ConstrParam"),
    ]:
        try:
            check(parser, source, policies)
        except ValueError as err:
            if expected not in str(err):
                raise
        else:
            raise ValueError(f"schema mutation escaped: {expected}")
    print(f"{len(policies)} syntax nodes checked, four schema mutations detected")


if __name__ == "__main__":
    main()

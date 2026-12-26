"""Targeted checks for the fixed compiler-type experiment, without a Rust build."""

import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from compiler_trial import (
    collect,
    decide,
    evidence,
    instrument,
    partition,
    positions,
    query,
    run_trial,
    usage,
)


class Trial(unittest.TestCase):
    def test_exact_utf16_hover_and_distinct_occurrences(self):
        points = list(positions('let icon = "🌈"; x + x\r\nx'))
        points = [pt for pt in points if pt[2] == "x"]
        self.assertEqual(points, [(1, 18, "x", 16), (1, 22, "x", 20), (2, 1, "x", 23)])
        entries = [
            {
                "loc": "markdown.mbt:1:18",
                "result": {"range": "1:18-1:19", "contents": ["```moonbit\nInt\n```"]},
            },
            {
                "loc": "markdown.mbt:1:22",
                "result": {
                    "range": "1:22-1:23",
                    "contents": ["```moonbit\nString\n```"],
                },
            },
            {
                "loc": "markdown.mbt:2:1",
                "result": {
                    "range": "2:1-2:2",
                    "contents": ["```moonbit\nStringView\n```"],
                },
            },
        ]
        self.assertEqual(
            evidence(points, entries),
            {
                (16, 17, "x"): "Int",
                (20, 21, "x"): "String",
                (23, 24, "x"): "StringView",
            },
        )
        for wrong in ("1:17-1:19", "1:18-1:20", "2:18-2:19"):
            entries[0]["result"]["range"] = wrong
            self.assertNotIn((16, 17, "x"), evidence(points, entries))
        with self.assertRaises(ValueError):
            evidence(points, entries[::-1])
        with self.assertRaises(ValueError):
            evidence(points, entries[:-1])

    def test_documentation_or_unknown_type_is_no_proof(self):
        point = (1, 1, "k", 0)
        for msg in (
            "Int",
            "```moonbit\nfn k() -> String\n```",
            '```moonbit\nString"\n```',
        ):
            item = {
                "loc": "markdown.mbt:1:1",
                "result": {"range": "1:1-1:2", "contents": [msg]},
            }
            self.assertEqual(evidence([point], [item]), {})
        self.assertEqual(
            evidence([point], [{"loc": "markdown.mbt:1:1", "error": "missing"}]), {}
        )

    def test_fixed_denominator_not_draft_marker_count(self):
        src, output, reasons = "", "", []
        for i in range(1, 31):
            if i > 1:
                src += "///|\n"
            original = f"fn p{i}() {{ () }}"
            src += original + "\n"
            output += f"// MoonBit declaration {i}, line {2 * i - 1}\n"
            if i <= 23:
                output += f"fn p{i}() {{}}\n"
            else:
                message = f"declaration {i}, line {2 * i - 1}: fn p{i}: unknown"
                output += f'compile_error!(r#"untranslated MoonBit: {message}\n{original}"#);\n'
                reasons.append("probe/markdown.mbt: " + message)
        accepted = partition(src, output, reasons)
        self.assertEqual(accepted, set(range(1, 24)))
        self.assertEqual(decide(len(accepted)), "stop")
        self.assertEqual(decide(24), "continue")
        for bad in [
            output.replace("declaration 29,", "declaration 28,"),
            output.replace("fn p4()", ""),
            output.replace("compile_error!", "// UNPROVEN:"),
            output.replace("p27() { () }", "edited"),
            output.replace("fn p24: unknown", "fn p25: unknown"),
            output.replace("fn p24: unknown", "fn p24: "),
            "// DRAFT by mbt2rs-project\n" + output,
        ]:
            with self.assertRaises(ValueError):
                partition(src, bad, reasons)
        with self.assertRaises(ValueError):
            partition(src, output, reasons[:-1])

    def test_trial_replaces_each_value_gate_and_only_consumes_matching_tokens(self):
        tree = (Path(__file__).resolve().parents[2] / "mbt2rs/project.mbt").read_text()
        trial = instrument(tree, {(23, 24, "x"): "Int", (31, 32, "x"): "String"})
        for gate in ["integer_width", "receiver_type", "is_text"]:
            body = trial.split("::" + gate + "(", 1)[1].split("  match e {", 1)[0]
            self.assertIn("return ", body)
            self.assertIn("trial_type(e)", body)
        self.assertIn('23 => if end == 24 && name == "x" { "Int" }', trial)
        self.assertIn('31 => if end == 32 && name == "x" { "String" }', trial)
        with self.assertRaises(ValueError):
            instrument(tree, {(12, 13, 'x"'): "String"})
        with self.assertRaises(ValueError):
            instrument(tree, {(12, 13, "x"): "Array[Map[String,Int]]"})
        with self.assertRaises(ValueError):
            instrument(tree + tree, {})

    def test_missing_or_unsubstantiated_lookups_are_not_a_measurement(self):
        facts = {(0, 1, "p"): "String", (2, 3, "p"): "Int"}
        log = "proof 0 1 p = String\nproof 2 3 p = Int\nproof 2 3 p = Int\nproof 10 11 x = \n"
        self.assertEqual(usage(log, facts), (2, 1))
        for bad in [
            "",
            "proof 10 11 x = \n",
            log.replace("0 1", "1 2"),
            log.replace("= String", "= Int"),
            log.replace("= Int", "= "),
        ]:
            with self.assertRaises(ValueError):
                usage(bad, facts)

    def test_changed_input_or_empty_evidence_cannot_be_scored(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "markdown.mbt").write_text("fn changed() -> Int { 42 }\n")
            with self.assertRaisesRegex(ValueError, "snapshot"):
                run_trial(root, root / "fresh")
        no_hover = subprocess.CompletedProcess(
            [], 1, '[{"loc":"markdown.mbt:1:1","error":"absent"}]', ""
        )
        with (
            self.assertRaisesRegex(ValueError, "no aligned"),
            patch("compiler_trial.checked"),
            patch("compiler_trial.subprocess.run", return_value=no_hover),
        ):
            collect(None, "name")

    def test_foreign_token_or_unverified_generated_span(self):
        point = (1, 1, "x", 0)
        # Ranges given in the wrong encoding or with a different end are missing.
        other = {
            "loc": query(*point),
            "result": {"contents": ["```moonbit\nInt\n```"], "range": "1:2-1:3"},
        }
        self.assertEqual(evidence([point], [other]), {})
        with self.assertRaises(ValueError):
            usage("proof 0 2 x = Int", {(0, 1, "x"): "Int"})

    def test_missing_lowering_hook_is_fatal(self):
        with self.assertRaises(ValueError):
            instrument("fn unrelated() {}", {})


if __name__ == "__main__":
    unittest.main()

"""Verify single-file math-once.typ works standalone with no external files."""

import importlib.util
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
MATH_ONCE = ROOT / "math-once.typ"

SPEC = importlib.util.spec_from_file_location("build_wasm", ROOT / "tools" / "build-wasm.py")
build_wasm = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build_wasm)


class SingleFileWasmTests(unittest.TestCase):
    def test_assemble_replaces_placeholders(self):
        out = build_wasm.assemble(
            "boot=__BOOT_WASM_BYTES__\neng=__ENGINE_WASM_B64__\n",
            b"\x00asm",
            b"\x01\x02\x03",
        )
        self.assertEqual(out, "boot=(0,97,115,109)\neng=AQID\n")

    def test_math_once_has_no_external_wasm_or_local_file_dependencies(self):
        text = MATH_ONCE.read_text()
        self.assertIn("plugin(bytes(", text)
        self.assertIn("_boot.b64(bytes(", text)
        self.assertNotIn('.wasm"', text)
        self.assertNotIn("#import \"", text)

    def test_wrapper_matches_generated_file_outside_embedded_blobs(self):
        import re
        generated = MATH_ONCE.read_text()
        wrapper = (ROOT / "engine" / "wrapper.typ").read_text()
        stripped = re.sub(
            r"#let _boot = plugin\(bytes\(\([0-9,]+\)\)\)",
            "#let _boot = plugin(bytes(__BOOT_WASM_BYTES__))",
            generated,
            count=1,
        )
        stripped = re.sub(
            r'#let _wasm = plugin\(_boot\.b64\(bytes\("[A-Za-z0-9+/=]+"\)\)\)',
            '#let _wasm = plugin(_boot.b64(bytes("__ENGINE_WASM_B64__")))',
            stripped,
            count=1,
        )
        self.assertEqual(stripped, wrapper)

    def test_boot_b64_stub_handles_all_padding_modes_and_rejects_bad_lengths(self):
        import base64
        import re
        generated = MATH_ONCE.read_text()
        m = re.search(r"#let _boot = plugin\(bytes\(\(([0-9,]+)\)\)\)", generated)
        self.assertIsNotNone(m)
        boot_tuple = "(" + m.group(1) + ")"
        cases = [b"", b"A", b"AB", b"ABC", b"ABCD", b"ABCDE", b"ABCDEF", b"ABCDEFG", b"ABCDEFGH", bytes(range(100))]
        checks = []
        for raw in cases:
            b64 = base64.b64encode(raw).decode("ascii")
            expected = "(" + ",".join(str(b) for b in raw) + ("," if len(raw) == 1 else "") + ")"
            checks.append(f'#assert(_boot.b64(bytes("{b64}")) == bytes({expected}))')
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            doc = tmp_dir / "boot_ok.typ"
            doc.write_text(f"#let _boot = plugin(bytes({boot_tuple}))\n" + "\n".join(checks) + "\n")
            res = subprocess.run(
                ["typst", "compile", "--root", str(tmp_dir), str(doc), str(tmp_dir / "ok.pdf")],
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)

            bad = tmp_dir / "boot_bad.typ"
            bad.write_text(f'#let _boot = plugin(bytes({boot_tuple}))\n#let _ = _boot.b64(bytes("ABC"))\n')
            res_bad = subprocess.run(
                ["typst", "compile", "--root", str(tmp_dir), str(bad), str(tmp_dir / "bad.pdf")],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_bad.returncode, 0)
            self.assertIn("multiple of 4", res_bad.stderr)

    def test_review_regressions_cas_snapshot_rounding_and_int_types(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            shutil.copyfile(MATH_ONCE, tmp_dir / "math-once.typ")
            doc = tmp_dir / "regressions.typ"
            doc.write_text(
                '#import "math-once.typ": calculate, calculation-builder\n'
                '// M1: typst_round matches calc.round for digits >= 15 and |x| >= 2^53\n'
                '#assert(calculate(`0.1 + 0.2`, digits: 16).value == calc.round(0.1 + 0.2, digits: 16))\n'
                '#assert(calculate(`1 / 3`, digits: 15).value == calc.round(1 / 3, digits: 15))\n'
                '#let big = calculate(`1.5 "ThermUS"^2 * 2 / s`, digits: 4)\n'
                '#assert(big.value == calc.round(big.exact, digits: 4))\n'
                '// L1: int initial-state stays int in snapshot\n'
                '#let b_int = calculation-builder(key: "int-check", initial-state: (hz: 2))\n'
                '#context {\n'
                '  let snap = b_int()\n'
                '  assert(type(snap.hz) == int and snap.hz == 2)\n'
                '}\n'
                '// H1: snapshot containing CAS result works in calculate(scope:) and initial-state:\n'
                '#let b_cas = calculation-builder(key: "cas-snap", strict: true)\n'
                '#b_cas(`k := 3 m`)\n'
                '#b_cas(`f := simplify(x^2 + 2*x + 1)`)\n'
                '#b_cas(`expected := diff(x^2 + 2*x + 1, x)`)\n'
                '#context {\n'
                '  let snap = b_cas()\n'
                '  let r = calculate(`k + 1 m`, scope: snap)\n'
                '  assert(r.value == 4.0)\n'
                '  let b2 = calculation-builder(key: "cas-copy", initial-state: snap, strict: true)\n'
                '  b2(`z := k`)\n'
                '  b2(`df := diff(f, x)`)\n'
                '}\n'
                '#context {\n'
                '  // Read with the same initial values: another builder has its own, as in 0.54.0.\n'
                '  let b2 = calculation-builder(key: "cas-copy", initial-state: b_cas(), strict: true)\n'
                '  let snap2 = b2()\n'
                '  assert(snap2.z.exact == 3.0)\n'
                '  assert(snap2.f.symbolic and snap2.f.symbolic-kind == "expression")\n'
                '  assert(snap2.df.symbolic and snap2.df.symbolic-kind == "expression")\n'
                '  // Verify diff(f, x) matches diff(x^2 + 2*x + 1, x) = 2x + 2, not 0\n'
                '  assert(snap2.df.expression == b_cas().expected.expression)\n'
                '}\n'
            )
            pdf = tmp_dir / "regressions.pdf"
            res = subprocess.run(
                ["typst", "compile", "--root", str(tmp_dir), str(doc), str(pdf)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)

    def test_standalone_single_file_compile_in_isolated_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            shutil.copyfile(MATH_ONCE, tmp_dir / "math-once.typ")
            doc = tmp_dir / "standalone.typ"
            doc.write_text(
                '#import "math-once.typ": calculate, calculation-builder, reset, unload, rename-unit, text-unit, matrix\n'
                '#let speed = calculate($10 m/s + 1 "km"/h$, digits: 2)\n'
                '#assert(speed.value == 10.28)\n'
                '#let eq = calculation-builder(initial-state: (grav: 9.82), digits: 2)\n'
                '#eq($f(x) := 2 x + "grav"$)\n'
                '#eq($y := f(5)$)\n'
                '#unload($m$)\n'
                '#eq($m := 4 "kg"$)\n'
                '#rename-unit($s$, "sec")\n'
                '#eq($"dur" := 2 "sec"$)\n'
                '#eq($arrow(v) := vec(3, 4)$)\n'
                '#eq($"mag" := |arrow(v)|$)\n'
                '#eq($"count" := 5$, unit: $#text-unit("items")$)\n'
                '#context {\n'
                '  let s = eq()\n'
                '  assert(s.y.exact == 19.82)\n'
                '  assert(s.m.unit == "kg")\n'
                '  assert(s.dur.si-value == 2.0)\n'
                '  assert(s.mag.exact == 5.0)\n'
                '  assert(s.count.unit == "items")\n'
                '}\n'
                '#reset()\n'
                '#eq($"val" := 6 * 7$)\n'
                '#context {\n'
                '  let s = eq()\n'
                '  assert("grav" not in s and "y" not in s)\n'
                '  assert(s.val.exact == 42.0)\n'
                '}\n'
            )
            pdf = tmp_dir / "standalone.pdf"
            res = subprocess.run(
                ["typst", "compile", "--root", str(tmp_dir), str(doc), str(pdf)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            self.assertTrue(pdf.exists() and pdf.stat().st_size > 0)


if __name__ == "__main__":
    unittest.main()

"""Run ModelSim simulation for the 5-stage pipeline and verify testbench output."""

from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
SRC_DIR = ROOT / "src"
TB_FILE = ROOT / "tb" / "top_tb.sv"
WORK_DIR = ROOT / "sim" / "work_tmp"


def main() -> int:
    for tool in ("vlib", "vlog", "vsim"):
        if shutil.which(tool) is None:
            print(f"ERROR: '{tool}' not found in PATH. Add ModelSim bin to PATH.", file=sys.stderr)
            return 1

    WORK_DIR.mkdir(parents=True, exist_ok=True)
    sv_files = sorted(str(p) for p in SRC_DIR.glob("*.sv"))

    subprocess.run(["vlib", "work"], cwd=WORK_DIR, check=True)
    subprocess.run(["vlog", "-sv", *sv_files, str(TB_FILE)], cwd=WORK_DIR, check=True)

    result = subprocess.run(
        ["vsim", "-c", "-do", "run -all; quit -f", "work.top_tb"],
        cwd=WORK_DIR,
        text=True,
        capture_output=True,
        check=True,
    )
    print(result.stdout)

    if "TEST PASSED" not in result.stdout or "INVARIANT FAIL" in result.stdout:
        print("SIMULATION CHECK FAILED", file=sys.stderr)
        return 1

    print("PYTHON VERIFICATION WRAPPER: ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

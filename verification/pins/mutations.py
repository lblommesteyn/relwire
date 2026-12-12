"""Run the real pin tests on one isolated RTL mutation at a time."""
import os
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
core = (here.parents[1] / "hw/rpm_core.v").read_text()
mutants = [
    ("inverted output", "drive(p_dbit ^ lvl)", "drive(~(p_dbit ^ lvl))", "uart_external_rx"),
    ("discard observed data", "else dmem[p_addr[5:0]] <= p_bus;", "else dmem[p_addr[5:0]] <= 0;", "uart_external_tx"),
    ("ignore held clock", "if (!p_cf && p_bus == lvl) begin", "if (!p_cf) begin", "i2c_external_target"),
]
with tempfile.TemporaryDirectory() as folder:
    for name, old, new, test in mutants:
        assert old in core
        path = Path(folder) / "rpm_core.v"
        path.write_text(core.replace(old, new, 1))
        proc = subprocess.run([here / "run.sh"], env={**os.environ, "RELWIRE_CORE":str(path),
                              "COCOTB_TEST_FILTER":test+"$"}, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
        if not proc.returncode or f"peers.{test} failed" not in proc.stdout:
            raise RuntimeError(name+" survived or infrastructure failed\n"+proc.stdout)
        print(name, "detected by", test)

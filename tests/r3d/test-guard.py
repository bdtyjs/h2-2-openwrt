"""Compile the test against the actual patched driver. No board or kernel access."""
import pathlib
import subprocess
import sys
import tempfile

here = pathlib.Path(__file__).resolve().parent
driver = pathlib.Path(sys.argv[1]) / "drivers/net/ethernet/zte/zx279128s-main.c"
source = driver.read_text()

def section(start, stop):
    i = source.index(start)
    return source[i:source.index(stop, i)]

guard = (section("#define H2_DMA_PROGRESS", "/* Only metadata.")
         + section("static void h2_copy_tail", "static int h2_trace_show")
         + section("static void h2_dma_watch", "/* ---- TX path"))
with tempfile.TemporaryDirectory() as tmp:
    base = pathlib.Path(tmp)
    (base / "guard-under-test.inc").write_text(guard)
    exe = base / "guard"
    subprocess.run(["cc", "-std=gnu11", "-O2", "-I", tmp,
                    str(here / "guard-test.c"), "-o", str(exe)], check=True)
    subprocess.run([exe], check=True)

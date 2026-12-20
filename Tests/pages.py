"""Build a multi-page R2000 object index and verify record growth twice."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import ezdxf

libre, patch, reader = map(Path, sys.argv[1:4])
with TemporaryDirectory(dir=".build") as directory:
    root = Path(directory)
    drawing = ezdxf.new("R2000")
    space = drawing.modelspace()
    ids = []
    for i in range(2300):
        entity = space.add_line((i, 0), (i, 15))
        if i in (12, 1200, 2299):
            ids.append(entity.dxf.handle)
    drawing.saveas(root / "input.dxf")
    subprocess.run([libre / "dxf2dwg.exe", "--as", "r2000", "-o", root / "a.dwg", root / "input.dxf"], check=True)
    for stage, (before, after) in enumerate([("a", "b"), ("b", "c")]):
        source = root / (before + ".dwg")
        target = root / (after + ".dwg")
        original = source.read_bytes()
        assert int.from_bytes(original[48:52], "little") > 4064
        subset = ids[:2] if stage == 0 else ids[2:]
        subprocess.run([patch, "--pages", source, target, *subset], check=True)
        assert source.read_bytes() == original
        assert target.stat().st_size >= len(original) + 8 * len(subset)
        subprocess.run([reader, target], check=True)
        result = root / (after + ".dxf")
        subprocess.run([libre / "dwg2dxf.exe", "-o", result, target], check=True)
        check = ezdxf.readfile(result)
        lines = list(check.modelspace().query("LINE"))
        assert len(lines) == 2300
        for i, line in enumerate(lines):
            assert line.dxf.handle == space[i].dxf.handle
            assert line.dxf.start == (i, 0, 0)
            assert line.dxf.end == ((-30 if line.dxf.handle in ids[:2+stage] else i), 15, 0)
    print("Verified two successive relocations across three index pages and 2300 lines")

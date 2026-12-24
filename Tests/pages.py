"""Build a multi-page R2000 object index and verify record growth twice."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import ezdxf

libre, patch, reader = map(Path, sys.argv[1:4])
def verify_batch(source, target, count, layer, seed, old_count):
    original = source.read_bytes()
    subprocess.run([patch, "--batch", source, target, str(count), layer], check=True)
    assert original == source.read_bytes()
    subprocess.run([reader, target], check=True)
    result = target.with_suffix(".dxf")
    subprocess.run([libre / "dwg2dxf.exe", "-o", result, target], check=True)
    doc = ezdxf.readfile(result)
    entities = list(doc.modelspace())
    assert len(entities) == old_count + count
    for i, entity in enumerate(entities[old_count:]):
        assert int(entity.dxf.handle, 16) == seed + i
        assert entity.dxf.layer == layer
        assert entity.dxf.start == (i, -10, 0) and entity.dxf.end == (i, -20, 0)
    if len(sys.argv) == 5:
        subprocess.run(["dotnet", sys.argv[4], "--verify-batch", source, target,
                        str(count), layer, str(seed)], check=True)
    return entities[:old_count]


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
    old = verify_batch(root / "c.dwg", root / "large.dwg", 1500, "0", 0x92f, 2300)
    for line, baseline in zip(old, lines):
        assert line.dxf.handle == baseline.dxf.handle
        assert line.dxf.start == baseline.dxf.start and line.dxf.end == baseline.dxf.end

    def cut(source, name, removed, expected):
        output = root / (name + ".dwg")
        raw = source.read_bytes()
        subprocess.run([patch, "--cut", source, output, *removed], check=True)
        assert source.read_bytes() == raw
        subprocess.run([reader, output], check=True)
        dxf = output.with_suffix(".dxf")
        subprocess.run([libre / "dwg2dxf.exe", "-o", dxf, output], check=True)
        actual = list(ezdxf.readfile(dxf).modelspace())
        assert len(actual) == len(expected)
        for a, b in zip(actual, expected):
            assert a.dxf.handle == b.dxf.handle
            assert a.dxf.start == b.dxf.start and a.dxf.end == b.dxf.end
        return output

    removed = {0, 1, 127, 256, 1000, 1001, 1200, 2298, 2299}
    remaining = [line for i, line in enumerate(lines) if i not in removed]
    trimmed = cut(root / "c.dwg", "trimmed", [lines[i].dxf.handle for i in sorted(removed)], remaining)
    cut(trimmed, "again", [remaining[i].dxf.handle for i in (0, 125, -1)],
        [e for i, e in enumerate(remaining) if i not in (0, 125, len(remaining)-1)])
    print("Verified repeated first, interior and last entity removals on a three-page map")

    linked = ezdxf.new("R2000")
    a, b, c, d = [linked.modelspace().add_line((i, 0), (i, 10)) for i in range(4)]
    linked.groups.new("Fixed").set_data([a, b])
    linked.saveas(root / "grouped.dxf")
    subprocess.run([libre / "dxf2dwg.exe", "--as", "r2000", "-o", root / "grouped.dwg",
                    root / "grouped.dxf"], check=True)
    subprocess.run([patch, "--deny-cut", root / "grouped.dwg", root / "denied.dwg",
                    a.dxf.handle, d.dxf.handle], check=True)
    assert not (root / "denied.dwg").exists()
    cut(root / "grouped.dwg", "ungrouped-tail", [d.dxf.handle], [a, b, c])
    print("Blocked grouped DWG deletion and allowed independent tail deletion")

    studio = Path("Fixtures/Studio.dwg")
    verify_batch(studio, root / "first.dwg", 182, "Walls", 0x4a, 19)
    verify_batch(root / "first.dwg", root / "second.dwg", 400, "Walls", 0x100, 201)
    high = ezdxf.new("R2000")
    high.entitydb.handles.reset("FFF0")
    high.layers.add("Top")
    for i in range(4):
        high.modelspace().add_line((i, 0), (i, 15), dxfattribs={"layer": "Top"})
    high.saveas(root / "high.dxf")
    subprocess.run([libre / "dxf2dwg.exe", "--as", "r2000", "-o", root / "high.dwg", root / "high.dxf"], check=True)
    verify_batch(root / "high.dwg", root / "wide.dwg", 32, "Top", 0xfff9, 4)
    last = high.modelspace()[-1]
    cut(root / "high.dwg", "single", [e.dxf.handle for e in list(high.modelspace())[:-1]], [last])
    subprocess.run([patch, "--deny-cut", root / "high.dwg", root / "empty.dwg",
                    *[e.dxf.handle for e in high.modelspace()]], check=True)
    assert not (root / "empty.dwg").exists()
    print("Verified widening at 256 and 65536, including repeated append and multi-page growth")

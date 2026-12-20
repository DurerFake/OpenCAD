"""Read the simulator's synthetic DXF copies with a second CAD parser."""
from math import isclose
from pathlib import Path
import sys
import ezdxf

folder = Path(sys.argv[1])


def read(name, count):
    doc = ezdxf.readfile(folder / f"{name}.dxf")
    fills = list(doc.modelspace().query("HATCH"))
    assert len(fills) == count, name
    audit = doc.audit()
    assert not audit.errors and not audit.fixes, (name, audit.errors, audit.fixes)
    return doc, fills


doc, fills = read("linked", 4)
new = fills[-1]
assert new.dxf.associative == 1 and new.dxf.true_color == 0xFF8800
assert len(new.paths) == 3
for loop, handle in zip(new.paths, ["35", "36", "37"]):
    parent = doc.entitydb[handle]
    assert parent.get_reactors() == [new.dxf.handle]
    assert loop.source_boundary_objects == [handle] and loop.is_closed
    assert list(loop.vertices) == list(parent.get_points("xyb"))
assert doc.entitydb["36"][2][0] == 50
assert new.paths[2].vertices[0][2] == 1

for style, rows in [("solid", 0), ("gradient", 0), ("lines", 1), ("grid", 2), ("pat", 2)]:
    doc, fills = read(style, 3)
    for handle, loops in [("30", 2), ("34", 1)]:
        h = doc.entitydb[handle]
        assert len(h.paths) == loops and h.dxf.true_color == 0x112233
        assert h.dxf.solid_fill == int(rows == 0)
        if rows:
            assert len(h.pattern.lines) == rows
            assert isclose(h.pattern.lines[0].angle, 27.0)
            if style == "pat":
                assert list(h.pattern.lines[1].dash_length_items) == [7.5, -7.5]
        if style == "gradient":
            assert isclose(h.gradient.rotation, 27.0)
            assert h.gradient.color1 == (17, 34, 51)
            assert h.gradient.color2 == (68, 85, 102)
        else:
            assert h.gradient is None
print("ezdxf verified linked boundaries, bulges, reactors and five hatch styles")

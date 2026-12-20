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

for name in ("relinked", "restyled"):
    doc, fills = read(name, 4)
    changed = fills[-1]
    assert changed.dxf.associative == 1 and len(changed.paths) == 3
    for loop, handle in zip(changed.paths, ["35", "36", "37"]):
        parent = doc.entitydb[handle]
        assert parent.get_reactors() == [changed.dxf.handle]
        assert loop.source_boundary_objects == [handle] and loop.is_closed
        assert list(loop.vertices) == list(parent.get_points("xyb"))
    assert changed.paths[0].vertices[1][0] == 200
    assert changed.paths[1].vertices[2] == (38, -27, 0)
    assert changed.paths[2].vertices[0][2] == 0.65
    if name == "restyled":
        assert isclose(changed.gradient.rotation, 19)
        assert changed.gradient.color2 == (17, 119, 68)
    else:
        assert changed.gradient is None and changed.dxf.true_color == 0x4488AA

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
doc, profiles = read("profiles", 4)
source = ezdxf.readfile(Path(__file__).resolve().parents[1] / "Fixtures" / "Profiles.dxf")
for h in profiles:
    before = source.entitydb[h.dxf.handle]
    assert len(before.paths) == len(h.paths)
    assert isclose(h.gradient.rotation, 32)
    assert h.gradient.color2 == (51, 221, 170)
    for old, new in zip(before.paths, h.paths):
        assert old.path_type_flags == new.path_type_flags
        assert len(old.edges) == len(new.edges)
        for left, right in zip(old.edges, new.edges):
            assert type(left) is type(right)
            assert vars(left) == vars(right), h.dxf.layer
tiles, _ = read("tiles", 0)
units = [r for r in tiles.modelspace().query("INSERT") if r.dxf.name == "Unit"]
assert len(units) == 3 and [r.dxf.insert.x for r in units] == [14, 55, 114]
assert units[1].dxf.xscale == -1
assert len(tiles.blocks["Unit"].query("INSERT")) == 1
paint = list(tiles.blocks["Tile"].query("HATCH"))
assert len(paint) == 2 and len(paint[0].paths) == 2
assert paint[0].gradient.color1 == (42, 111, 204)
assert paint[1].dxf.pattern_name == "ANSI31"
doc, splines = read("splines", 1)
assert splines[0].gradient.color2 == (51, 221, 170)
for weights in (doc.modelspace().query("SPLINE")[0].weights, splines[0].paths[0].edges[0].weights):
    assert len(weights) == 3
    assert all(isclose(x, y) for x, y in zip(weights, (1, 0.5**0.5, 1)))
print("ezdxf verified eleven copies including nested inserts, curve records, linked boundaries and five hatch styles")

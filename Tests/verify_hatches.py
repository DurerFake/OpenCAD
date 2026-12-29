"""Read the simulator's synthetic DXF copies with a second CAD parser."""
from math import isclose, pi
from pathlib import Path
import sys
import ezdxf
from ezdxf.lldxf.encoding import decode_dxf_unicode

folder = Path(sys.argv[1])
started = Path(sys.argv[2]).stat().st_mtime_ns if len(sys.argv) > 2 else 0
verified = set()


def read(name, count):
    path = folder / f"{name}.dxf"
    assert path.stat().st_mtime_ns >= started, f"Stale simulator copy: {name}"
    doc = ezdxf.readfile(path)
    verified.add(name)
    fills = list(doc.modelspace().query("HATCH"))
    assert len(fills) == count, name
    audit = doc.audit()
    assert not audit.errors and not audit.fixes, (name, audit.errors, audit.fixes)
    return doc, fills


doc, _ = read("block-colors", 0)
assert [i.dxf.color for i in doc.modelspace().query("INSERT")] == [256, 256, 4]
assert [i.dxf.color for i in doc.blocks["PAIR"].query("INSERT")] == [0, 256]
assert [e.dxf.color for e in doc.blocks["MARK"]] == [0, 256, 0, 2, 0, 0, 0]
assert [doc.layers.get(name).dxf.true_color for name in ("North", "Trim", "Parts")] == [0x0000ff, 0xff0000, 0x00ff00]

doc, fills = read("fill-colors", 4)
ring = next(f for f in fills if f.dxf.layer == "Ring")
assert ring.dxf.color == 30 and not ring.dxf.hasattr("true_color")
added = fills[-1]
assert added.dxf.color == 256 and not added.dxf.hasattr("true_color")
assert added.paths[0].source_boundary_objects == ["35"]
assert doc.entitydb["35"].get_reactors() == [added.dxf.handle]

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
doc, gallery = read("gradient-gallery", 9)
profiles = ["LINEAR", "CYLINDER", "INVCYLINDER", "SPHERICAL", "HEMISPHERICAL",
            "CURVED", "INVSPHERICAL", "INVHEMISPHERICAL", "INVCURVED"]
for i, paint in enumerate(gallery):
    g = paint.gradient
    assert g.name == profiles[(i + 1) % 9]
    assert isclose(g.rotation, 30+i) and isclose(g.centered, i/8)
    assert g.color1 == (30, 61, 130)
    assert g.one_color == int(i == 8)
    assert isclose(g.tint, .75 if i == 8 else 0)
    assert g.color2 == ((143, 158, 193) if i == 8 else (75, 236, 195))
    assert len(paint.paths) == 1 and len(paint.paths[0].vertices) == 4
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
for name, fill_count in (("dimsStudio", 0), ("dimsProfiles", 4)):
    doc, _ = read(name, fill_count)
    dims = list(doc.modelspace().query("DIMENSION ARC_DIMENSION"))
    expected = {"L=50.00": (1, 50), "30.00": (0, 30), "40.00": (0, 40),
                "-20.00": (6, -20), "10.00": (6, 10),
                "R8.00": (4, 8), "⌀16.00": (3, 16), "90.00°": (5, 90)}
    if fill_count:
        expected["⌒15.71"] = (5, 5 * pi)
    assert len(dims) == len(expected)
    assert len({d.dxf.geometry for d in dims}) == len(dims)
    for dim in dims:
        label = decode_dxf_unicode(dim.dxf.text)
        kind, value = expected.pop(label)
        assert dim.dxf.dimtype & 15 == kind
        assert dim.dxf.geometry.startswith("*D")
        block = doc.blocks[dim.dxf.geometry]
        assert block.block.dxf.flags & 1
        assert len(block.query("LINE")) >= 3
        text, = block.query("MTEXT")
        assert decode_dxf_unicode(text.text) == label
        assert text.dxf.insert.isclose(dim.dxf.text_midpoint)
        if kind == 6:
            x_axis = value == -20
            assert dim.dxftype() == "DIMENSION"
            assert bool(dim.dxf.dimtype & 64) == x_axis
            assert dim.dxf.defpoint.isclose((150, 110 if x_axis else 90, 0))
            assert dim.dxf.defpoint2.isclose((130, 140, 0) if x_axis else (160, 100, 0))
            assert dim.dxf.defpoint3.isclose((130, 131, 0) if x_axis else (168, 100, 0))
            assert isclose(dim.get_measurement()[0 if x_axis else 1], value)
            assert text.dxf.text_direction.isclose((0, 1, 0) if x_axis else (1, 0, 0))
        elif label.startswith("⌒"):
            assert dim.dxftype() == "ARC_DIMENSION"
            a = dim.dxf.defpoint2 - dim.dxf.defpoint4
            b = dim.dxf.defpoint3 - dim.dxf.defpoint4
            assert isclose(a.magnitude * a.angle_between(b), value)
        else:
            assert dim.dxftype() == "DIMENSION"
            assert isclose(dim.get_measurement(), value)
    assert not expected
group, _ = read("group", 0)
original = ezdxf.readfile(Path(__file__).resolve().parents[1] / "Fixtures" / "Studio.dxf")
assert len(group.modelspace()) == len(original.modelspace())
assert group.entitydb["3B"].dxf.start.isclose((150, 0, 0))
assert group.entitydb["40"].dxf.center.isclose((195, 70, 0))
assert group.entitydb["3F"].dxf.center.isclose((150, 60, 0))
for p, q in zip(group.entitydb["3A"], original.entitydb["3A"], strict=True):
    assert p[0] == q[0] + 120 and tuple(p[1:]) == tuple(q[1:])
guided, _ = read("guidedPath", 0)
assert len(guided.modelspace()) == len(original.modelspace()) + 3
assert guided.entitydb["3B"].dxf.end.isclose((30, 90, 0))
assert guided.entitydb["40"].dxf.center.isclose((30, 0, 0))
assert sorted(c.dxf.center.y for c in guided.modelspace().query("CIRCLE")
              if c.dxf.center.x == 30 and c.dxf.radius == 6) == [0, 30, 60, 90]
skipped, _ = read("skipped", 0)
assert len(skipped.modelspace()) == len(original.modelspace()) + 10
old_handles = {e.dxf.handle for e in original.modelspace()}
new = [e for e in skipped.modelspace() if e.dxf.handle not in old_handles]
assert len(new) == 10
assert {tuple(e.dxf.center)[:2] for e in new if e.dxftype() == "CIRCLE"} == {
    (475, 70), (75, 220), (475, 220)}
assert {tuple(e.dxf.start)[:2] for e in new if e.dxftype() == "LINE"} == {
    (435, 0), (35, 150), (435, 150)}
assert {tuple(e[0][:2]) for e in new if e.dxftype() == "LWPOLYLINE"} == {
    (200, 0), (400, 0), (0, 150), (400, 150)}
snapshot, _ = read("arraySnapshot", 0)
assert len(snapshot.modelspace()) == len(original.modelspace()) + 26
wall_starts = {(35 + 200*x, 150*y) for x in range(5) for y in range(5)}
for line in snapshot.modelspace().query("LINE"):
    if line.dxf.layer == "Walls" and tuple(line.dxf.start)[:2] in wall_starts:
        x, y, z = line.dxf.start
        assert z == 0 and line.dxf.end.isclose((x, y+60, 0))
        wall_starts.remove((x, y))
assert not wall_starts
path_centers = {(75, 70), (275, 70), (275, 270)}
for circle in snapshot.modelspace().query("CIRCLE"):
    if tuple(circle.dxf.center)[:2] in path_centers:
        assert circle.dxf.radius == 8 and circle.dxf.center.z == 0
        path_centers.remove(tuple(circle.dxf.center)[:2])
assert not path_centers
combined, _ = read("arrayWithDimension", 0)
dimensions = list(combined.modelspace().query("DIMENSION"))
assert len(dimensions) == 1 and isclose(dimensions[0].get_measurement(), 60)
assert any(line.dxf.start.isclose((230, 0, 0)) and line.dxf.end.isclose((230, 60, 0))
           for line in combined.modelspace().query("LINE"))
stretch, _ = read("stretch", 0)
assert len(stretch.modelspace()) == len(original.modelspace())
assert stretch.entitydb["3B"].dxf.start.isclose((35, 0, 0))
assert stretch.entitydb["3B"].dxf.end.isclose((30, 60, 0))
assert stretch.entitydb["3A"].closed
assert list(stretch.entitydb["3A"].get_points("xy")) == [(5, 0), (180, 0), (180, 100), (0, 100)]
for line in original.modelspace().query("LINE"):
    if line.dxf.handle != "3B":
        other = stretch.entitydb[line.dxf.handle]
        assert other.dxf.start.isclose(line.dxf.start) and other.dxf.end.isclose(line.dxf.end)
aligned, _ = read("aligned", 0)
assert len(aligned.modelspace()) == len(original.modelspace())
assert aligned.entitydb["3B"].dxf.start.isclose((250, 80, 0))
assert aligned.entitydb["3B"].dxf.end.isclose((130, 80, 0))
assert aligned.entitydb["40"].dxf.center.isclose((110, 170, 0))
assert aligned.entitydb["40"].dxf.radius == 12
assert aligned.entitydb["3F"].dxf.center.isclose(original.entitydb["3F"].dxf.center)
for p, q in zip(aligned.entitydb["3A"], original.entitydb["3A"], strict=True):
    assert tuple(p) == (250 - 2*q[1], 20 + 2*q[0], *q[2:])
erased, _ = read("erased", 0)
removed = {"3A", "3B", "3F", "40"}
assert {e.dxf.handle for e in erased.modelspace()} == {e.dxf.handle for e in original.modelspace()} - removed
assert all(h not in erased.entitydb for h in removed)
# Removing model-space records must leave every other byte intact, including
# the original handle seed, layouts, definitions and object dictionaries.
raw = (Path(__file__).resolve().parents[1] / "Fixtures" / "Studio.dxf").read_bytes().splitlines(keepends=True)
kept = []
skip = False
for i in range(0, len(raw), 2):
    if int(raw[i]) == 0:
        skip = i+3 < len(raw) and int(raw[i+2]) == 5 and raw[i+3].decode().strip() in removed
    if not skip:
        kept.extend(raw[i:i+2])
assert (folder / "erased.dxf").read_bytes() == b"".join(kept)
replaced, _ = read("replaced", 0)
assert "3B" not in replaced.entitydb and len(replaced.modelspace()) == len(original.modelspace())
new_line, = [e for e in replaced.modelspace() if e.dxf.handle not in original.entitydb]
assert new_line.dxf.start.isclose((55, 10, 0)) and new_line.dxf.end.isclose((55, 70, 0))
joined, _ = read("joined", 0)
merged, = [e for e in joined.modelspace().query("LWPOLYLINE") if e.dxf.handle != "3A"]
assert list(merged.get_points("xyb")) == [(200, 0, 0.5), (210, 0, 0), (210, 10, 0), (225, 15, 0), (230, 15, 0)]
trimmed, _ = read("trimmed", 0)
arc = trimmed.entitydb["40"]
assert arc.dxftype() == "ARC" and arc.dxf.layer == "Symbols"
assert arc.dxf.center.isclose((75, 70, 0)) and arc.dxf.radius == 6
assert arc.dxf.start_angle == 0 and arc.dxf.end_angle == 180
fitted, _ = read("fitted", 0)
frame = fitted.entitydb["3A"]
assert frame.closed and frame.dxf.layer == "Walls"
assert list(frame.get_points("xy")) == list(original.entitydb["3A"].get_points("xy"))
assert all(isclose(b, 2**0.5 - 1) for b, in frame.get_points("b"))
curve, = [p for p in fitted.modelspace().query("LWPOLYLINE") if p.dxf.handle != "3A"]
assert not curve.closed and curve.dxf.layer == "Walls"
nodes = list(curve.get_points("xy"))
assert nodes[0] == (200, 0) and (210, 10) in nodes and nodes[-1] == (220, 0)
for x, y, bulge in curve.get_points("xyb"):
    t = (10-abs(x-210))/10
    assert not bulge and 0 <= t <= 1 and abs(y-(15*t-5*t**3)) < 1e-8
offset, _ = read("offset", 0)
paths = list(offset.modelspace().query("LWPOLYLINE"))
assert len(paths) == 3 and all(p.closed and p.dxf.layer == "Walls" for p in paths)
assert list(offset.entitydb["3A"].get_points("xy")) == list(original.entitydb["3A"].get_points("xy"))
inner, = [p for p in paths if p.dxf.handle != "3A" and len(p) == 4]
outer, = [p for p in paths if len(p) == 8]
assert list(inner.get_points("xy")) == [(5, 5), (175, 5), (175, 95), (5, 95)]
assert list(outer.get_points("xy")) == [(0, -3), (180, -3), (183, 0), (183, 100),
                                       (180, 103), (0, 103), (-3, 100), (-3, 0)]
for i, (bulge,) in enumerate(outer.get_points("b")):
    assert isclose(bulge, 2**0.5 - 1 if i % 2 else 0)
edited, _ = read("text", 0)
label = edited.entitydb["45"]
assert label.dxftype() == "TEXT" and decode_dxf_unicode(label.dxf.text) == "一层平面 A-02"
assert label.dxf.insert.isclose((0, 110, 0)) and label.dxf.height == 4 and label.dxf.layer == "Symbols"
src = (Path(__file__).resolve().parents[1] / "Fixtures" / "Studio.dxf").read_bytes()
assert src.count(b"OpenCAD") == 1
assert (folder / "text.dxf").read_bytes() == src.replace(b"OpenCAD", br"\U+4E00\U+5C42\U+5E73\U+9762 A-02")
notes = (Path(__file__).resolve().parents[1] / "Fixtures" / "Notes.dxf").read_bytes()
prefix, suffix = notes.split(b"  1\r\nLEVEL 01\\PScale 1:100")
for name, expected in [("mtext", "一层平面\n\n"+"设备A"*60+"\n1:100"), ("short-note", "B\n图")]:
    doc, _ = read(name, 0)
    note = doc.entitydb["45"]
    assert note.dxftype() == "MTEXT" and note.dxf.insert.isclose((0, 120, 0))
    assert note.dxf.width == 90 and note.dxf.attachment_point == 1 and note.dxf.char_height == 4
    assert decode_dxf_unicode(note.text).replace(r"\P", "\n") == expected
    raw = (folder / f"{name}.dxf").read_bytes()
    assert raw.startswith(prefix) and raw.endswith(suffix)
    chunks = raw[len(prefix):-len(suffix)].split(b"\r\n")
    assert chunks[::2] == ([b"  3"]*3 if name == "mtext" else []) + [b"  1"]
    assert all(0 < len(part) <= 250 for part in chunks[1::2])
for name in ("circle-links", "circle-resized", "circle-new"):
    doc, fills = read(name, 4 if name == "circle-new" else 2)
    selected = fills[-1:] if name == "circle-new" else fills
    for fill in selected:
        assert fill.dxf.associative == 1
        for loop in fill.paths:
            handle, = loop.source_boundary_objects
            source = doc.entitydb[handle]
            assert source.get_reactors() == [fill.dxf.handle]
            if source.dxftype() == "CIRCLE":
                edge, = loop.edges
                assert edge.center.isclose(source.dxf.center.xy) and edge.radius == source.dxf.radius
                assert edge.ccw and edge.start_angle == 0 and edge.end_angle == 360
            else:
                assert source.dxftype() == "LWPOLYLINE" and loop.is_closed
                assert list(loop.vertices) == list(source.get_points("xyb"))
    if name == "circle-new":
        assert fills[-1].paths[1].edges[0].radius == 10
    else:
        assert doc.entitydb["30"].dxf.center.isclose((2, 0, 0)) and doc.entitydb["30"].dxf.radius == 7
        resized = name == "circle-resized"
        assert doc.entitydb["32"].dxf.radius == (27 if resized else 25)
        assert doc.entitydb["33"].dxf.center.x == (67 if resized else 65)
        assert doc.entitydb["33"].dxf.radius == (8 if resized else 9)
        assert doc.entitydb["34"][0][0] == (48 if resized else 49)
for name, mode, flags in [("island-outer", 1, [3, 2, 18]), ("island-ignore", 2, [3, 2, 2])]:
    doc, fills = read(name, 4)
    h = fills[-1]
    assert h.dxf.hatch_style == mode and h.dxf.associative == 1
    assert [p.path_type_flags for p in h.paths] == flags
    visible = list(h.paths.rendering_paths(h.dxf.hatch_style))
    assert len(visible) == 3-mode
    def square_area(path):
        x = [p[0] for p in path.vertices]
        return (max(x)-min(x))**2
    assert sum((-1)**i*square_area(p) for i,p in enumerate(visible)) == (256 if mode == 1 else 400)
    for p in h.paths:
        handle, = p.source_boundary_objects
        parent = doc.entitydb[handle]
        assert parent.get_reactors() == [h.dxf.handle]
        assert list(p.vertices) == list(parent.get_points("xyb"))
doc, fills = read("trace", 4)
trace = fills[-1]
assert trace.dxf.associative == 1 and len(trace.paths) == 2
for loop, count in zip(trace.paths, [4, 3]):
    handle, = loop.source_boundary_objects
    edge = doc.entitydb[handle]
    assert edge.dxftype() == "LWPOLYLINE" and edge.closed and len(edge) == count
    assert list(loop.vertices) == list(edge.get_points("xyb"))
    assert edge.get_reactors() == [trace.dxf.handle]
assert isclose(max(v[2] for v in trace.paths[0].vertices), 1)
assert len([e for e in doc.modelspace().query("LINE") if e.dxf.start.x >= 2000]) == 6
assert len([e for e in doc.modelspace().query("ARC") if e.dxf.center.x == 2010]) == 1

doc, fills = read("region", 4)
region = fills[-1]
assert region.dxf.associative == 1 and region.dxf.hatch_style == 1
assert [p.path_type_flags for p in region.paths] == [3, 16]
for loop, kind in zip(region.paths, ["LWPOLYLINE", "CIRCLE"]):
    handle, = loop.source_boundary_objects
    entity = doc.entitydb[handle]
    assert entity.dxftype() == kind and entity.get_reactors() == [region.dxf.handle]
arc, = region.paths[1].edges
assert arc.radius == 4 and tuple(arc.center) == (2010, 10)
doc, fills = read("island-relocated", 4)
relocated = fills[-1]
assert relocated.dxf.hatch_style == 1 and relocated.dxf.associative == 1
assert [p.path_type_flags for p in relocated.paths] == [3, 18, 18]
assert len(list(relocated.paths.rendering_paths(1))) == 3
for path in relocated.paths:
    handle, = path.source_boundary_objects
    assert doc.entitydb[handle].get_reactors() == [relocated.dxf.handle]
    assert list(path.vertices) == list(doc.entitydb[handle].get_points("xyb"))
assert {v[0] for v in relocated.paths[1].vertices} == {201, 203}
doc, fills = read("pat-library", 4)
selected = fills[-1]
assert selected.dxf.associative == 1 and selected.dxf.color == 30
first, second = selected.pattern.lines
assert first.base_point.isclose((203, 7)) and first.offset.isclose((0, 10))
assert list(first.dash_length_items) == [6, -4]
assert second.base_point.isclose((201, 3)) and second.offset.isclose((-12, 0), abs_tol=1e-9)
assert isclose(second.angle, 90) and not second.dash_length_items
boundary, = selected.paths[0].source_boundary_objects
assert doc.entitydb[boundary].get_reactors() == [selected.dxf.handle]

doc, _ = read("poly-corner", 0)
rounded = doc.entitydb["3A"]
assert rounded.closed and len(rounded) == 8 and rounded.dxf.layer == "Walls"
arcs = [e for e in rounded.virtual_entities() if e.dxftype() == "ARC"]
assert len(arcs) == 4 and all(isclose(e.dxf.radius, 10) for e in arcs)
assert {(round(e.dxf.center.x, 8), round(e.dxf.center.y, 8)) for e in arcs} == {
    (10, 10), (170, 10), (170, 90), (10, 90)}
beveled, = [p for p in doc.modelspace().query("LWPOLYLINE") if not p.closed]
assert list(beveled.get_points("xy")) == [(200, 0), (215, 0), (220, 8), (220, 30)]

doc, _ = read("touch-draw", 0)
mixed, = [p for p in doc.modelspace().query("LWPOLYLINE") if len(p) == 5]
assert mixed.closed and mixed.dxf.layer == "Walls"
assert list(mixed.get_points("xy")) == [(240, 0), (250, 0), (260, 10), (270, 10), (270, 20)]
assert isclose(mixed[1][4], 2**0.5 - 1) and isclose(mixed[2][4], -1)
assert [e.dxftype() for e in mixed.virtual_entities()] == ["LINE", "ARC", "ARC", "LINE", "LINE"]
hexagon, = [p for p in doc.modelspace().query("LWPOLYLINE") if len(p) == 6]
assert hexagon.closed and hexagon.dxf.layer == "Walls"
points = list(hexagon.get_points("xy"))
assert points[:2] == [(200, 0), (210, 0)]
assert isclose(points[2][1], 75**0.5)
for (x, y), (u, v) in zip(points, points[1:] + points[:1]):
    assert isclose((x-u)**2 + (y-v)**2, 100)

doc, _ = read("poly-break", 0)
cuts = list(doc.modelspace().query("LWPOLYLINE"))
assert len(cuts) == 3 and all(not p.closed and p.dxf.layer == "Walls" for p in cuts)
assert list(doc.entitydb["3A"].get_points("xy")) == [(30, 0), (180, 0), (180, 100), (0, 100), (0, 20)]
left, right = sorted((p for p in cuts if p.dxf.handle != "3A"), key=lambda p: p[0][0])
assert len(left) == len(right) == 3
assert isclose(left[2][0], 220 - 50**0.5) and isclose(right[0][0], 220 + 50**0.5)
assert isclose(left[2][1], 50**0.5) and isclose(right[0][1], 50**0.5)
assert isclose(left[1][2], 2) and isclose(left[1][3], 4)
assert isclose(right[0][2], 8) and isclose(right[0][3], 10)
assert isclose(left[1][4], -0.198912367379658) and isclose(right[0][4], left[1][4])
doc, _ = read("lengthen", 0)
assert doc.entitydb["3B"].dxf.start.isclose((30, -15, 0))
assert doc.entitydb["3B"].dxf.end.isclose((30, 60, 0))
assert isclose(doc.entitydb["3F"].dxf.start_angle, 0)
assert isclose(doc.entitydb["3F"].dxf.end_angle, 45)
shortened, = [p for p in doc.modelspace().query("LWPOLYLINE") if not p.closed]
assert len(shortened) == 3 and shortened.dxf.layer == "Walls"
assert all(isclose(a, b) for a, b in zip(shortened[1], (210, 0, 2, 4, 1-2**0.5)))
assert isclose(shortened[2][0], 215) and isclose(shortened[2][1], 5)
doc, _ = read("vertical", 0)
assert doc.styles.get("Column").dxf.flags & 4 and not doc.styles.get("Row").dxf.flags & 4
assert [t.dxf.text for t in doc.modelspace().query("TEXT")] == ["工程中心", "中心", "CAD"]
vertical = list(doc.modelspace().query("MTEXT"))[0]
assert vertical.dxf.flow_direction == 3 and vertical.dxf.attachment_point == 3
assert vertical.text == r"工程A\P中心"
doc, _ = read("mixed-han", 0)
style = doc.styles.get("OpenStroke")
assert style.dxf.font == "OpenStroke.shx" and style.dxf.bigfont == "OpenHan.shx"
assert [text.dxf.text for text in doc.modelspace().query("TEXT")] == [
    "工程图 CAD 01", "中心 A-01", "工程图", "CAD", "中心"]
assert list(doc.modelspace().query("MTEXT"))[0].text == r"工程图 CAD\PA-01 中心"
doc, _ = read("paragraph", 0)
paragraphs = list(doc.modelspace().query("MTEXT"))
assert [m.text for m in paragraphs] == [r"CAD\PCAD", r"CAD\P\PFLOW", r"{\C1;\H1.5x;CAD}\P{\L01\l}"]
assert [m.dxf.attachment_point for m in paragraphs] == [1, 5, 9]
assert [m.dxf.width for m in paragraphs] == [22, 48, 48]
assert paragraphs[1].dxf.text_direction.isclose((0.8, 0.6, 0))
for m in paragraphs:
    assert m.dxf.style == "OpenStroke" and m.dxf.char_height == 6
    assert m.dxf.line_spacing_style == 2 and m.dxf.line_spacing_factor == 1.5
assert doc.styles.get("OpenStroke").dxf.font == "OpenStroke.shx"
doc, _ = read("spline-loops", 0)
periodic, closed = sorted(doc.modelspace().query("SPLINE"), key=lambda s: len(s.control_points))
assert closed.dxf.flags == 9 and periodic.dxf.flags == 15
assert closed.dxf.degree == periodic.dxf.degree == 3
assert len(closed.control_points) == 13 and len(periodic.control_points) == 7
assert list(closed.control_points[0]) == list(closed.control_points[-1]) == [-1,0,0]
assert list(periodic.knots) == list(range(11))
assert list(periodic.weights) == [1,3,1,1,1,3,1]
assert list(periodic.control_points[1]) == [30,-4,0]
for i in range(3):
    assert list(periodic.control_points[i]) == list(periodic.control_points[4+i])
for curve in (periodic,closed):
    tool = curve.construction_tool()
    assert tool.point(curve.knots[3]).isclose(tool.point(curve.knots[-4]))

doc, _ = read("spline-new", 0)
quarter, cubic, fit = sorted(doc.modelspace().query("SPLINE"), key=lambda s: len(s.control_points))
assert quarter.dxf.degree == 2 and quarter.dxf.flags == 12
assert list(quarter.knots) == [0, 0, 0, 1, 1, 1]
assert list(quarter.weights) == [1, .5**.5, 1]
assert quarter.construction_tool().point(.5).isclose((50**.5, 50**.5, 0))
assert cubic.dxf.degree == 3 and list(cubic.knots) == [0, 0, 0, 0, 1, 2, 2, 2, 2]
assert list(cubic.control_points[3]) == [30, 10, 0]
assert fit.dxf.degree == 3 and len(fit.control_points) == 7
# Check stored chord lengths before ezdxf rounds to the declared knot tolerance.
expected_knots = [0] * 4 + [200**.5] * 3 + [2 * 200**.5] * 4
assert len(fit.knots) == len(expected_knots)
assert all(isclose(a, b, rel_tol=1e-14) for a, b in zip(fit.knots, expected_knots))
tool = fit.construction_tool()
assert tool.point(tool.knots()[4] / 2).isclose((205, 6.875, 0))
assert all(s.dxf.layer == "Walls" for s in (quarter, cubic, fit))
revised, _ = read("spline-revised", 0)
changed = {s.dxf.handle: s for s in revised.modelspace().query("SPLINE")}
assert fit.dxf.handle not in changed and len(changed) == 3
moved = changed.pop(quarter.dxf.handle)
weighted = changed.pop(cubic.dxf.handle)
duplicate = next(iter(changed.values()))
assert list(moved.control_points[1]) == [18, 7, 0]
assert list(duplicate.control_points[1]) == [68, 7, 0]
assert list(moved.weights) == list(duplicate.weights) == list(quarter.weights)
assert list(weighted.weights) == [1, 2, 1, 1, 1] and weighted.dxf.flags == 12
assert list(weighted.knots) == list(cubic.knots)
print(f"ezdxf verified {len(verified)} copies including MTEXT spacing, native dimensions and anonymous blocks")

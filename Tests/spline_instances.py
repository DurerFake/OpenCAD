"""Nested weighted spline occurrences for DWG and DXF measurement tests."""
from pathlib import Path
import ezdxf

doc = ezdxf.new("R2000")
doc.layers.add("Assembly")
doc.layers.add("Guide")
leaf = doc.blocks.new("BEND", base_point=(1, 2, 0))
curve = leaf.add_spline(degree=2, dxfattribs={"layer": "Guide"})
curve.set_open_rational([(1, 2, 0), (6, 12, 0), (11, 2, 0)], [1, 2, 1], degree=2)
group = doc.blocks.new("PART")
group.add_blockref("BEND", (2, 3, 0), dxfattribs={"xscale": 2, "yscale": 0.5})
model = doc.modelspace()
for x, y, z, sx, angle in [(0, 0, 0, 1, 0), (60, 0, 0, -1, 0), (90, 0, 4, 1, 90)]:
    model.add_blockref("PART", (x, y, z), dxfattribs={
        "layer": "Assembly", "xscale": sx, "rotation": angle})
path = Path(__file__).resolve().parents[1] / "Fixtures" / "Bends.dxf"
doc.saveas(path)
# Interleave weight tags so stock dxf2dwg also reads each point's weight.
tags = path.read_text(encoding="ascii").splitlines()
start = tags.index(" 41", tags.index("AcDbSpline"))
assert tags[start:start+6:2] == [" 41"]*3
weights, points = tags[start:start+6], tags[start+6:start+24]
tags[start:start+24] = [tag for i in range(3)
                        for tag in points[6*i:6*i+6] + weights[2*i:2*i+2]]
path.write_bytes(("\n".join(tags)+"\n").encode("ascii"))

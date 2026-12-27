"""Synthetic nested INSERT colors, including a fixed reference and an override."""
from pathlib import Path
import ezdxf

doc = ezdxf.new("R2007")
for name, aci in [("North", 1), ("South", 3), ("Parts", 5), ("Trim", 6)]:
    doc.layers.add(name, color=aci)
leaf = doc.blocks.new("MARK")
by_block = {"color": 0, "layer": "Parts"}
leaf.add_line((0, 0), (30, 0), dxfattribs=by_block)
leaf.add_line((0, 3), (30, 3), dxfattribs={"layer": "Parts"})
leaf.add_line((0, 6), (30, 6), dxfattribs={"layer": "0", "color": 0})
leaf.add_line((0, 9), (30, 9), dxfattribs={"layer": "Parts", "color": 2})
leaf.add_text("MARK", height=3, dxfattribs=by_block).set_placement((0, 12))
leaf.add_3dface([(18, 12), (23, 12), (18, 17)], dxfattribs=by_block)
nested = doc.blocks.new("PAIR")
nested.add_blockref("MARK", (0, 0), dxfattribs={"color": 0, "layer": "0"})
nested.add_blockref("MARK", (0, 23), dxfattribs={"layer": "Trim"})
model = doc.modelspace()
for i, (layer, color) in enumerate([("North", 256), ("South", 256), ("North", 4)]):
    attrs = {"layer": layer}
    if color != 256:
        attrs["color"] = color
    model.add_blockref("PAIR", (i*40, 0), dxfattribs=attrs)

folder = Path(__file__).resolve().parents[1] / "Fixtures"
doc.saveas(folder / "BlockColors.dxf")
fill = leaf.add_hatch(color=0, dxfattribs={"layer": "Parts"})
fill.paths.add_polyline_path([(25,12),(30,12),(30,17),(25,17)], is_closed=True)
doc.saveas(folder / "BlockPaint.dxf")

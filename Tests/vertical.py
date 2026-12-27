"""Synthetic vertical STYLE and explicit MTEXT flow with a horizontal control."""
from pathlib import Path
import sys
import ezdxf
from ezdxf.enums import TextEntityAlignment

doc = ezdxf.new("R2007")
for name, flags in [("Column",4),("Row",0)]:
    doc.styles.add(name,font="OpenStroke.shx",dxfattribs={"flags":flags,"bigfont":"OpenHan.shx"})
space = doc.modelspace()
space.add_text("工程图",height=6,dxfattribs={"style":"Column"}).set_placement((60,45))
space.add_text("中心",height=6,rotation=30,dxfattribs={"style":"Column"}).set_placement(
    (38,40),align=TextEntityAlignment.MIDDLE_CENTER)
space.add_mtext(r"工程A\P中心",dxfattribs={"insert":(24,48),"char_height":6,
    "attachment_point":3,"style":"Row","flow_direction":3})
space.add_text("CAD",height=6,dxfattribs={"style":"Row"}).set_placement((12,8))
root = Path(__file__).resolve().parents[1]
doc.saveas(root/"Fixtures"/"Vertical.dxf")
if "--dwg-input" in sys.argv:
    # Only for the LibreDWG 0.15 dxf2dwg fixture generator, which
    # interprets DXF bit 1 as vertical instead of bit 4.
    doc.styles.get("Column").dxf.flags = 1
    doc.saveas(root/".build"/"Vertical.dxf")

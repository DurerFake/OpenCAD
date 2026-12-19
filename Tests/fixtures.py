"""Generate the redistributable, synthetic OpenCAD verification drawing."""
from pathlib import Path
import ezdxf

target = Path(__file__).resolve().parents[1] / "Fixtures"
target.mkdir(exist_ok=True)
doc = ezdxf.new("R2000")
doc.header["$DIMSTYLE"] = "Standard"
for name in ("Walls", "Grid", "Symbols", "Model"):
    doc.layers.add(name)
m = doc.modelspace()
for x in (0, 60, 120, 180):
    m.add_line((x,-8),(x,108),dxfattribs={"layer":"Grid"})
for y in (0,50,100):
    m.add_line((-8,y),(188,y),dxfattribs={"layer":"Grid"})
m.add_lwpolyline([(0,0),(180,0),(180,100),(0,100)], close=True,dxfattribs={"layer":"Walls"})
for a,b in [((30,0),(30,60)), ((30,78),(30,100)), ((30,60),(48,60)), ((120,30),(180,30))]:
    m.add_line(a,b,dxfattribs={"layer":"Walls"})
m.add_arc((30,60),18,0,90,dxfattribs={"layer":"Symbols"})
for x in (75,95,115,135):
    m.add_circle((x,70),6,dxfattribs={"layer":"Symbols"})
m.add_3dface([(140,5,0),(170,5,40),(140,25,0)],dxfattribs={"layer":"Model"})
m.add_text("OpenCAD",height=4,dxfattribs={"layer":"Symbols"}).set_placement((0,110))
doc.saveas(target / "Studio.dxf")

# Two nested, independently rotated references, both with nonzero bases.
doc = ezdxf.new("R2000")
doc.header["$DIMSTYLE"] = "Standard"
doc.layers.add("Doors")
leaf = doc.blocks.new("Leaf",base_point=(2,1))
leaf.add_line((2,1),(5,1))
frame = doc.blocks.new("Frame",base_point=(1,1))
frame.add_blockref("Leaf",(4,1),dxfattribs={"rotation":90,"xscale":2})
for x in (10,30):
    doc.modelspace().add_blockref("Frame",(x,5),dxfattribs={"rotation":90,"layer":"Doors"})
doc.saveas(target/"Nested.dxf")

doc = ezdxf.new("R2010")
mesh = doc.modelspace().add_mesh()
mesh.dxf.subdivision_levels = 0
with mesh.edit_data() as data:
    data.vertices = [(0,0,0),(3,0,4),(0,2,0),(3,2,4)]
    data.faces = [(0,1,3,2)]
doc.saveas(target/"Mesh.dxf")

doc = ezdxf.new("R2010")
m = doc.modelspace()
m.add_polyline2d([(0,0),(3,0),(3,4)],close=True)
m.add_ellipse((30,4),(6,0),0.5)
m.add_solid([(5,0),(10,0),(5,5),(10,5)])
m.add_text("构件 甲",height=1).set_placement((0,8))
doc.saveas(target/"Plan.dxf")

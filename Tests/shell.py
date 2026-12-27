"""Two disconnected 3DFACE shells with opposite winding and a removable lid."""
from pathlib import Path
import ezdxf

doc = ezdxf.new("R2000")
for name, color in [("Body",4),("Lid",2)]:
    doc.layers.add(name,color=color)
space = doc.modelspace()
for x in [0,10]:
    corners = [(x+i,j,k) for k in (0,5) for i,j in [(0,0),(3,0),(3,4),(0,4)]]
    for n,indices in enumerate([(0,1,2,3),(4,5,6,7),(0,4,5,1),(1,2,6,5),(2,3,7,6),(3,0,4,7)]):
        if x and n == 1:
            continue
        space.add_3dface([corners[i] for i in indices],dxfattribs={"layer":"Lid" if n == 1 else "Body"})
doc.saveas(Path(__file__).resolve().parents[1]/"Fixtures"/"Shell.dxf")

"""Three identical sets of nested squares, with distinct island styles."""
import ezdxf
from pathlib import Path

doc = ezdxf.new("R2007")
space = doc.modelspace()
for mode in range(3):
    hatch = space.add_hatch(color=4)
    hatch.set_solid_fill(color=4,style=mode)
    for size,flag in [(10,1),(6,16),(2,0)]:
        x = 26*mode
        hatch.paths.add_polyline_path([(x-size,-size),(x+size,-size),(x+size,size),(x-size,size)],
                                     is_closed=True,flags=flag)
doc.saveas(Path(__file__).resolve().parents[1]/"Fixtures"/"Islands.dxf")

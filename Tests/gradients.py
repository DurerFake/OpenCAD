"""Rebuild the synthetic nine-profile DXF sample for the offline viewer."""
from pathlib import Path
import ezdxf

profiles = ["LINEAR", "CYLINDER", "INVCYLINDER",
            "SPHERICAL", "HEMISPHERICAL", "CURVED",
            "INVSPHERICAL", "INVHEMISPHERICAL", "INVCURVED"]
doc = ezdxf.new("R2007")
model = doc.modelspace()
doc.layers.add("Paint")
doc.layers.add("Names")
for i, profile in enumerate(profiles):
    x, y = i % 3 * 48, (2 - i // 3) * 48
    hatch = model.add_hatch(dxfattribs={"layer": "Paint"})
    hatch.set_gradient(color1=(30, 61, 130), color2=(75, 236, 195),
                       rotation=15, centered=0.25, name=profile)
    hatch.paths.add_polyline_path([(x, y), (x+42, y), (x+42, y+36), (x, y+36)],
                                  is_closed=True)
    model.add_text(profile, height=1.85, dxfattribs={"layer": "Names"}).set_placement((x, y-4))
doc.saveas(Path(__file__).resolve().parents[1] / "Fixtures" / "Gradients.dxf")

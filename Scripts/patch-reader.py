"""Apply scoped DXF compatibility edits to the build copy of LibreDWG 0.15."""
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text(encoding="utf8")


def change(old, new):
    global source
    if source.count(old) != 1:
        raise RuntimeError("Unexpected LibreDWG source at " + old[:60])
    source = source.replace(old, new)


change('if (strEQc (subclass, "AcDb3dPolylineVertex"))',
       '''if (strEQc (subclass, "AcDbPolygonMeshVertex"))
                    strcpy (subclass, "AcDbPolyFaceMeshVertex");
                  if (strEQc (subclass, "AcDb3dPolylineVertex"))''')

# A complete list of weights can precede all control points, follow them,
# or be interleaved. Use an independent index scoped to this entity.
change("  BITCODE_RS flag = 0;", "  BITCODE_RS flag = 0;\n  unsigned spline_weight = 0;")
change("BITCODE_RS *restrict flagp)", "BITCODE_RS *restrict flagp, unsigned *weight_index)")
change("add_SPLINE (obj->tio.entity->tio.SPLINE, dat, pair, &j,\n                              &flag)",
       "add_SPLINE (obj->tio.entity->tio.SPLINE, dat, pair, &j,\n                              &flag, &spline_weight)")
start = source.index("  else if (pair->code == 41) // ctrl_pts[].w")
end = source.index("  else if (pair->code == 11) // fit_pts[].x", start)
source = source[:start] + """  else if (pair->code == 41)
    {
      if (o->ctrl_pts && *weight_index < o->num_ctrl_pts)
        {
          o->ctrl_pts[(*weight_index)++].w = pair->value.d;
          o->weighted = 1;
        }
      return 1;
    }
""" + source[end:]

# Keep legacy 40 weights and polyline bulge 42 intact.
change("      else if (pair->code == 42 && is_plpath)", """      else if (pair->code == 42 && !is_plpath)
        {
          CHK_paths;
          CHK_segs;
          if (o->paths[j].segs[k].curve_type != 4
              || !o->paths[j].segs[k].is_rational
              || knots_left > 0 || !o->paths[j].segs[k].control_points)
            goto unknown_HATCH;
          CHK_control_points;
          o->paths[j].segs[k].control_points[l].weight = pair->value.d;
        }
      else if (pair->code == 42 && is_plpath)""")
# ANG3PT has no field for the optional DXF point 16. Generic point
# parsing can consume the following entity. The picture and defpoint
# already supply the arc location. Do not skip point 16 on ANG2LN.
anchor = "      // The ATTRIB attribute type (1 single, 2 multi-line, 4 constant) is 71"
change(anchor, """      if (obj->fixedtype == DWG_TYPE_DIMENSION_ANG3PT
          && strEQc (subclass, "AcDb3PointAngularDimension")
          && (pair->code == 16 || pair->code == 26 || pair->code == 36))
        goto next_pair;
""" + anchor)
Path(sys.argv[2]).write_text(source, encoding="utf8")

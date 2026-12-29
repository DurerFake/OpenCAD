// Run after spline_instances.py with stock LibreDWG 0.15.
// Write to a new file and verify it with Tests/read.c before using as a fixture.
#include <stdio.h>
#include <dwg.h>

int main(int argc, char **argv) {
    Dwg_Data d = {0};
    if (argc != 2 || dxf_read_file("Fixtures/Bends.dxf", &d) >= DWG_ERR_CRITICAL) return 1;
    int found = 0;
    for (unsigned i = 0; i < d.num_objects; ++i) {
        if (d.object[i].fixedtype != DWG_TYPE_SPLINE) continue;
        Dwg_Entity_SPLINE *s = d.object[i].tio.entity->tio.SPLINE;
        if (!s || s->num_ctrl_pts != 3 || !s->ctrl_pts || s->ctrl_pts[1].w != 2) return 2;
        // The stock DXF importer fills the weights but omits the DWG flag.
        s->weighted = 1;
        ++found;
    }
    d.header.version = R_2000;
    int status = found == 1 ? dwg_write_file(argv[1], &d) : 3;
    dwg_free(&d);
    return status;
}

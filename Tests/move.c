// Experimental only. Accept the small fixture, never an arbitrary production export.
#include <dwg.h>
#include <string.h>
#include <stdio.h>
#include "OpenCAD.h"
int main(int argc,char **argv){
    if(argc!=3) return 2;
    Dwg_Data d={0};
    int err=strstr(argv[1],".dxf") ? dxf_read_file(argv[1],&d) : dwg_read_file(argv[1],&d);
    if(err) return 3;
    Dwg_Object *model=dwg_model_space_object(&d);
    int moved=0;
    for(Dwg_Object *o=model?get_first_owned_entity(model):NULL;o;o=get_next_owned_entity(model,o)){
        if(o->fixedtype!=DWG_TYPE_LINE) continue;
        Dwg_Entity_LINE *l=o->tio.entity->tio.LINE;
        OCPoint a={l->start.x,l->start.y,l->start.z},b={l->end.x,l->end.y,l->end.z};
        if(a.x!=0 || a.y!=0 || b.x!=3 || b.y!=4 || !oc_move_line(&a,&b,120,0)) return 4;
        l->start.x=a.x;
        l->end.x=b.x;
        moved++;
    }
    if(moved!=1) return 5;
    d.header.version=R_2000;
    err=strstr(argv[2],".dxf") ? dxf_write_file(argv[2],&d,0) : dwg_write_file(argv[2],&d);
    dwg_free(&d);
    return err?6:0;
}

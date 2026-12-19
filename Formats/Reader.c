#include "OpenCAD.h"
#include <stdlib.h>
#include <math.h>
#include <dwg.h>
#include <dwg_api.h>
#ifdef _WIN32
#include <windows.h>
#endif

typedef struct {
    void *context;
    OCVisitor visit;
    uint64_t id;
    const char *kind, *layer;
    unsigned remaining;
    OCTextVisitor label;
    int wide;
} Sink;
#define POINT(p) ((OCPoint){(p).x,(p).y,(p).z})
static const double tau = 6.283185307179586;
static void line(Sink *s, OCPoint a, OCPoint b) {
    if (!s->remaining) return;
    if (!isfinite(a.x+a.y+a.z+b.x+b.y+b.z)) {
        s->visit(s->context,s->id,"INVALID",s->layer,NULL,NULL);
        return;
    }
    --s->remaining;
    s->visit(s->context,s->id,s->kind,s->layer,&a,&b);
}
static void arc(Sink *s, OCPoint c, double r, double start, double sweep) {
    if (!isfinite(start+sweep+r) || r<=0 || fabs(sweep)>tau+1e-8) {
        s->visit(s->context,s->id,"INVALID ARC",s->layer,NULL,NULL);
        return;
    }
    int n = 1+(int)(fabs(sweep)*24);
    OCPoint a={c.x+r*cos(start),c.y+r*sin(start),c.z};
    for(int i=1;i<=n && s->remaining;i++){
        double t=start+sweep*i/n;
        OCPoint b={c.x+r*cos(t),c.y+r*sin(t),c.z};
        line(s,a,b);
        a=b;
    }
}
#define PLANAR(p) ((p)->extrusion.x==0 && (p)->extrusion.y==0 && (p)->extrusion.z>=0)
static void geometry(Sink *s, Dwg_Object *o) {
    Dwg_Object_Entity *e=o->tio.entity;
    switch(o->fixedtype) {
    case DWG_TYPE_TEXT: {
        Dwg_Entity_TEXT *p=e->tio.TEXT;
        if (!s->label || !p || !p->text_value || !PLANAR(p)) break;
        OCPoint a={p->ins_pt.x,p->ins_pt.y,p->elevation};
        s->label(s->context,s->id,s->layer,p->text_value,s->wide,a,p->height,p->rotation);
        return;
    }
    case DWG_TYPE_MTEXT: {
        Dwg_Entity_MTEXT *p=e->tio.MTEXT;
        if (!s->label || !p || !p->text || !PLANAR(p)) break;
        s->label(s->context,s->id,s->layer,p->text,s->wide,POINT(p->ins_pt),
                 p->text_height,atan2(p->x_axis_dir.y,p->x_axis_dir.x));
        return;
    }
    case DWG_TYPE_LINE: {
        Dwg_Entity_LINE *p=e->tio.LINE;
        if (!p) break;
        line(s,POINT(p->start),POINT(p->end)); return;
    }
    case DWG_TYPE_CIRCLE: {
        Dwg_Entity_CIRCLE *p=e->tio.CIRCLE;
        if (!p || !PLANAR(p)) break;
        arc(s,POINT(p->center),p->radius,0,tau); return;
    }
    case DWG_TYPE_ARC: {
        Dwg_Entity_ARC *p=e->tio.ARC;
        if (!p || !PLANAR(p)) break;
        double sweep=p->end_angle-p->start_angle;
        arc(s,POINT(p->center),p->radius,p->start_angle,sweep<0?sweep+tau:sweep); return;
    }
    case DWG_TYPE__3DFACE: {
        Dwg_Entity__3DFACE *p=e->tio._3DFACE;
        if (!p) break;
        OCPoint v[]={POINT(p->corner1),POINT(p->corner2),POINT(p->corner3),POINT(p->corner4)};
        for(int i=0;i<4;i++) if(!(p->invis_flags&(1<<i))) line(s,v[i],v[(i+1)%4]);
        return;
    }
    case DWG_TYPE_LWPOLYLINE: {
        Dwg_Entity_LWPOLYLINE *p=e->tio.LWPOLYLINE;
        if (!p || !PLANAR(p) || !p->points || p->num_points<2 || p->num_points>2000000) break;
        unsigned n=p->num_points;
        for (unsigned i=0;i<n-1+!!(p->flag&512) && s->remaining;i++){
            unsigned j=(i+1)%n;
            OCPoint a={p->points[i].x,p->points[i].y,p->elevation};
            OCPoint b={p->points[j].x,p->points[j].y,p->elevation};
            double k=(p->bulges && i<p->num_bulges)?p->bulges[i]:0;
            if(fabs(k)<1e-12) line(s,a,b);
            else {
                double h=(1/k-k)/4;
                OCPoint c={(a.x+b.x)/2-h*(b.y-a.y),(a.y+b.y)/2+h*(b.x-a.x),a.z};
                const char *saved=s->kind;
                s->kind="LWPOLYLINE_ARC";
                arc(s,c,hypot(a.x-c.x,a.y-c.y),atan2(a.y-c.y,a.x-c.x),4*atan(k));
                s->kind=saved;
            }
        }
        return;
    }
    default: break;
    }
    s->visit(s->context,s->id,s->kind,s->layer,NULL,NULL);
}
int oc_read(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label) {
    if(!path || !visit) return -1;
    Dwg_Data *d=calloc(1,sizeof *d);
    if(!d) return -1;
    int err=isDXF?dxf_read_file(path,d):dwg_read_file(path,d);
    Sink s={context,visit,0,NULL,NULL,1000000,label,
            d->header.from_version>=R_2007 && !(d->opts&DWG_OPTS_IN)};
    if(err>=0 && err<DWG_ERR_CRITICAL){
        Dwg_Object *model=dwg_model_space_object(d);
        if(!model) err=-2;
        unsigned seen=0;
        for(Dwg_Object *o=model?get_first_owned_entity(model):NULL;o;o=get_next_owned_entity(model,o)){
            if(++seen>d->num_objects || !s.remaining){err=-3; break;}
            if(o->supertype!=DWG_SUPERTYPE_ENTITY || !o->tio.entity) continue;
            Dwg_Object_Entity *e=o->tio.entity;
            s.id=o->handle.value;
            s.kind=o->name?o->name:"UNKNOWN";
            int bad=0;
            Dwg_Object *layer=e->layer?e->layer->obj:NULL;
            char *name=NULL;
            int owned=0;
            if(layer && layer->fixedtype==DWG_TYPE_LAYER && layer->tio.object && layer->tio.object->tio.LAYER){
                char *raw=layer->tio.object->tio.LAYER->name;
#ifdef _WIN32
                // The Windows release DLL may use a different CRT heap.
                if(raw && d->header.from_version>=R_2007 && !(d->opts&DWG_OPTS_IN)){
                    const WCHAR *w=(const WCHAR *)raw;
                    int n=WideCharToMultiByte(CP_UTF8,0,w,-1,NULL,0,NULL,NULL);
                    if(n>0 && (name=malloc(n))){
                        WideCharToMultiByte(CP_UTF8,0,w,-1,name,n,NULL,NULL);
                        owned=1;
                    }
                } else name=raw;
#else
                name=dwg_obj_table_get_name(layer,&bad);
                owned=name && name!=raw;
#endif
            }
            s.layer=name?name:"?";
            geometry(&s,o);
            if(owned) free(name);
        }
        if(!s.remaining) err=-3;
    } else err=-1;
    dwg_free(d);
    free(d);
    return err;
}

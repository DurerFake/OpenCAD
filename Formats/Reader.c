#include "OpenCAD.h"
#include <stdlib.h>
#include <stdio.h>
#include <math.h>
#include <string.h>
#include <dwg.h>
#include <dwg_api.h>
#ifdef _WIN32
#include <windows.h>
#endif

typedef struct {
    Dwg_Object *block;
    OCPoint base, origin, scale;
    double cosine, sine;
} Instance;
typedef struct { uint64_t view,layer; } Freeze;
typedef struct { uint64_t owner; Dwg_Object *object; } Attribute;
typedef struct {
    void *context;
    OCVisitor visit;
    uint64_t id;
    const char *kind, *layer;
    unsigned remaining;
    OCTextVisitor label;
    int wide;
    OCFaceVisitor face;
    OCBlockVisitor instance;
    OCVertexVisitor vertex;
    OCHatchVisitor hatch;
    OCStyleVisitor style;
    uint32_t rgb,layer_rgb;
    unsigned flags;
    Instance stack[24];
    unsigned depth, objects;
    int dimension;
    OCCircleVisitor circle;
    OCArcVisitor curve;
    OCConicVisitor conic;
    OCWindowVisitor window;
    unsigned viewport_number;
    int dxf;
    Freeze *freezes;
    size_t freeze_count;
    Attribute *attributes;
    size_t attribute_count;
    const void *tag;
    int codepage;
    unsigned mesh_budget;
    OCSplineVisitor spline;
    const char *color_layer;
} Sink;
#define POINT(p) ((OCPoint){(p).x,(p).y,(p).z})
static const double tau = 6.283185307179586;
static OCPoint world(const Sink *s, OCPoint p) {
    for(unsigned depth=s->depth;depth>0;depth--) {
        const Instance *i=&s->stack[depth-1];
        double x=(p.x-i->base.x)*i->scale.x, y=(p.y-i->base.y)*i->scale.y;
        p=(OCPoint){i->origin.x+x*i->cosine-y*i->sine,
                    i->origin.y+x*i->sine+y*i->cosine,
                    i->origin.z+(p.z-i->base.z)*i->scale.z};
    }
    return p;
}
static OCPoint world_vector(const Sink *s,OCPoint p){
    for(unsigned depth=s->depth;depth>0;depth--){
        const Instance *i=&s->stack[depth-1];
        double x=p.x*i->scale.x,y=p.y*i->scale.y;
        p=(OCPoint){x*i->cosine-y*i->sine,x*i->sine+y*i->cosine,0};
    }
    return p;
}
static void line(Sink *s, OCPoint a, OCPoint b) {
    if (!s->remaining) return;
    a=world(s,a);
    b=world(s,b);
    if (!isfinite(a.x+a.y+a.z+b.x+b.y+b.z)) {
        s->visit(s->context,s->id,"INVALID",s->layer,NULL,NULL);
        return;
    }
    --s->remaining;
    // Block definition handles are shared. Do not expose them as top-level
    // editable lines until a specific instance has been selected.
    const char *kind=s->kind;
    if(s->depth) kind=(s->instance && !strcmp(kind,"LINE")) ? "BLOCK_LINE" : "BLOCK_EDGE";
    if(s->dimension) kind="DIMENSION";
    s->visit(s->context,s->id,kind,s->layer,&a,&b);
}
static void arc(Sink *s, OCPoint c, double r, double start, double sweep) {
    if (!isfinite(start+sweep+r) || r<=0 || fabs(sweep)>tau+1e-8) {
        s->visit(s->context,s->id,"INVALID ARC",s->layer,NULL,NULL);
        return;
    }
    int n = 1+(int)(fabs(sweep)*24);
    if(s->depth && s->conic && !s->dimension && s->remaining)
        s->conic(s->context,s->id,world(s,c),world_vector(s,(OCPoint){r,0,0}),
                 world_vector(s,(OCPoint){0,r,0}),start,sweep,(unsigned)n);
    OCPoint a={c.x+r*cos(start),c.y+r*sin(start),c.z};
    for(int i=1;i<=n && s->remaining;i++){
        double t=start+sweep*i/n;
        OCPoint b={c.x+r*cos(t),c.y+r*sin(t),c.z};
        line(s,a,b);
        a=b;
    }
}
#define PLANAR(p) ((p)->extrusion.x==0 && (p)->extrusion.y==0 && (p)->extrusion.z>=0)
static void traverse(Sink *sink,Dwg_Object *model,const char *inherited);
static void font_info(OCTextFrame *frame,Dwg_Object *object,Dwg_Object_Ref *ref){
    if(!ref)return;
    Dwg_Object *style=ref->obj?ref->obj:dwg_resolve_handle(object->parent,ref->absolute_ref);
    if(!style || style->fixedtype!=DWG_TYPE_STYLE || !style->tio.object)return;
    Dwg_Object_STYLE *data=style->tio.object->tio.STYLE;
    if(!data)return;
    frame->style=style->handle.value;
    frame->styleName=data->name;
    frame->fontFile=data->font_file;
    frame->bigFont=data->bigfont_file;
    // LibreDWG 0.15 swaps the shape and vertical bits on DXF input.
    // Group 70 itself is intact. DWG stores these as separate fields.
    frame->vertical=(object->parent->opts&DWG_OPTS_INDXF) ? !!(data->flag&4) : data->is_vertical;
}
static int single_text(Sink *s,const void *text,OCPoint p,OCPoint q,double height,double angle,
                       unsigned h,unsigned v,double width,double oblique,unsigned flags,int type,Dwg_Object *o,Dwg_Object_Ref *style){
    if(h>5 || v>3 || (h>=3 && v) || !(height>0) || width<0 || (flags&~6u) ||
       !isfinite(height+angle+width+oblique) || fabs(oblique)>=tau/4)return 0;
    if(!width)width=1; // Some legacy readers leave an omitted DXF 41 zero.
    int fit=h==3 || h==5;
    double length=0;
    if(fit){
        length=hypot(q.x-p.x,q.y-p.y);
        if(!(length>0) || !isfinite(length))return 0;
        angle=atan2(q.y-p.y,q.x-p.x);
    }else if(h || v)p=q;
    unsigned anchor=fit?7:h==4?5:1+(v==3?0:v==2?3:6)+h;
    OCPoint start=world(s,p);
    OCPoint x=world_vector(s,(OCPoint){cos(angle),sin(angle),0});
    OCPoint y=world_vector(s,(OCPoint){-sin(angle),cos(angle),0});
    double sx=hypot(x.x,x.y),sy=hypot(y.x,y.y);
    double w=height*width*(flags&2?-1:1),u=height*(flags&4?-1:1);
    double skew=tan(oblique)*u;
    OCTextFrame frame={{x.x*w,x.y*w,0},{y.x*u+x.x*skew,y.y*u+x.y*skew,0},
                       length*sx,h==3,!v && h!=4};
    if(!(sx>0 && sy>0) || !isfinite(start.x+start.y+start.z+frame.length+height*sy+
       frame.across.x+frame.across.y+frame.up.x+frame.up.y))return 0;
    font_info(&frame,o,style);
    s->label(s->context,s->id,s->layer,text,s->wide,start,height*sy,atan2(x.y,x.x),anchor,
             s->tag,s->codepage,s->depth || s->dimension ? 0 : type,-1,frame);
    return 1;
}
static void emit_text(Sink *s,const void *text,OCPoint p,double height,double angle,unsigned attachment,int type,double box_width,Dwg_Object *o){
    OCTextFrame frame={0};
    const Dwg_Entity_MTEXT *m=o->tio.entity->tio.MTEXT;
    font_info(&frame,o,m->style);
    frame.spacing=m->linespace_factor;
    frame.spacingStyle=m->linespace_style;
    frame.flow=m->flow_dir;
    OCPoint x=world_vector(s,(OCPoint){cos(angle),sin(angle),0});
    OCPoint y=world_vector(s,(OCPoint){-sin(angle),cos(angle),0});
    frame.across=(OCPoint){x.x*height,x.y*height,0};
    frame.up=(OCPoint){y.x*height,y.y*height,0};
    s->label(s->context,s->id,s->layer,text,s->wide,world(s,p),
             height*hypot(y.x,y.y),atan2(x.y,x.x),attachment,s->tag,s->codepage,s->depth || s->dimension ? 0 : type,
             box_width>0 && isfinite(box_width) ? box_width*hypot(x.x,x.y) : 0,frame);
}
static void triangle(Sink *s,OCPoint a,OCPoint b,OCPoint c,unsigned index,unsigned count) {
    if(!s->face || !s->remaining) return;
    if(b.x==c.x && b.y==c.y && b.z==c.z) return;
    --s->remaining;
    s->face(s->context,s->layer,world(s,a),world(s,b),world(s,c),(uint16_t)index,(uint16_t)count);
}
static void poly_edge(Sink *s, OCPoint a, OCPoint b, double k) {
    if(fabs(k)<1e-12) { line(s,a,b); return; }
    double h=(1/k-k)/4;
    OCPoint c={(a.x+b.x)/2-h*(b.y-a.y),(a.y+b.y)/2+h*(b.x-a.x),a.z};
    const char *saved=s->kind;
    s->kind="LWPOLYLINE_ARC";
    arc(s,c,hypot(a.x-c.x,a.y-c.y),atan2(a.y-c.y,a.x-c.x),4*atan(k));
    s->kind=saved;
}
#include "Surface.inc"
#include "Spline.inc"
#include "HatchEdges.inc"
uint32_t oc_aci_rgb(unsigned index) {
    return index && index<=255 ? dwg_rgb_palette_index((unsigned short)index) : 0;
}

// LibreDWG 0.15 reports explicit DXF group 62 = 256 as black truecolor
// without the group 420 flag. An actual RGB black has that flag set.
static int explicit_dxf_bylayer(const Dwg_Color *c) {
    return c->index==256 && c->rgb==0xc2000000u && !(c->flag&0x80);
}
static int hatch(Sink *s, Dwg_Entity_HATCH *p,unsigned aci,Dwg_Data *drawing) {
    if(!p || !s->hatch || (s->depth && (!s->instance || s->dimension)) || !PLANAR(p) || p->style>2 || !p->paths ||
       !p->num_paths || p->num_paths>512 || p->num_deflines>128 ||
       (p->num_deflines && !p->deflines) || (!p->is_solid_fill && !p->is_gradient_fill && !p->num_deflines)) return 0;
    OCHatchRow rows[128];
    for(unsigned i=0;i<p->num_deflines;i++){
        Dwg_HATCH_DefLine *line=p->deflines+i;
        if(line->num_dashes>64 || (line->num_dashes && !line->dashes)) return 0;
        rows[i]=(OCHatchRow){line->angle,line->pt0.x,line->pt0.y,line->offset.x,line->offset.y,
                             line->num_dashes,line->dashes};
    }
    HatchContour contour={0};
    if(!hatch_contours(&contour,p) || contour.count>s->remaining) {
        if(contour.count>s->remaining) s->remaining=0;
        free(contour.v);
        return 0;
    }
    unsigned total=contour.count;
    OCHatchVertex *points=contour.v;
    OCHatch value={p->elevation,p->gradient_angle,p->is_gradient_fill,total,p->num_deflines,points,rows};
    value.origin=world(s,(OCPoint){0,0,p->elevation});
    value.axisX=world_vector(s,(OCPoint){1,0,0});
    value.axisY=world_vector(s,(OCPoint){0,1,0});
    if(p->is_gradient_fill && p->num_colors==2 && p->colors){
        int first=p->colors[0].shift_value>p->colors[1].shift_value;
        value.hasColors=1;
        value.firstRGB=p->colors[first].color.rgb & 0xffffff;
        value.lastRGB=p->colors[1-first].color.rgb & 0xffffff;
    }
    s->remaining-=total;
    uint8_t roles[512];
    for(unsigned i=0;i<p->num_paths;i++)roles[i]=(uint8_t)(p->paths[i].flag&17);
    value.roles=roles;
    value.islandMode=p->style;
    value.colorIndex=aci<=256?aci:0;
    if((aci || s->dxf) && p->is_associative && drawing){
        value.verifiedReactors=1;
        for(unsigned i=0;i<p->num_paths;i++){
            Dwg_HATCH_Path *path=p->paths+i;
            Dwg_Object *obj=(path->num_boundary_handles==1 && path->boundary_handles && path->boundary_handles[0])
                ?dwg_resolve_handle(drawing,path->boundary_handles[0]->absolute_ref):NULL;
            const Dwg_Object_Entity *e=obj && obj->supertype==DWG_SUPERTYPE_ENTITY?obj->tio.entity:NULL;
            if(!e || e->num_reactors!=1 || !e->reactors || !e->reactors[0] ||
               e->reactors[0]->absolute_ref!=s->id){value.verifiedReactors=0;break;}
        }
    }
    char *gradient=NULL;
    int allocated=0;
    if(p->is_gradient_fill){
        if(p->gradient_name && dwg_dynapi_entity_utf8text(p,"HATCH","gradient_name",&gradient,&allocated,NULL))
            value.gradientName=gradient;
        value.gradientShift=p->gradient_shift;
        value.gradientTint=p->gradient_tint;
        value.singleColor=p->single_color_gradient;
    }
    s->hatch(s->context,s->id,s->layer,&value);
    if(allocated)free(gradient);
    free(points);
    return 1;
}
// Some R2000 text writers use 331 instead of 341 for viewport freezes.
// Only inspect VIEWPORT records. Never interpret LAYOUT's active viewport
// or another entity's reactor pointers as frozen layers.
static int read_tag_line(FILE *file,char *line,size_t capacity){
    if(!fgets(line,(int)capacity,file)) return 0;
    if(!strchr(line,'\n') && !feof(file)){
        int c;
        while((c=fgetc(file))!=EOF && c!='\n') {}
        *line=0;
    }
    line[strcspn(line,"\r\n")]=0;
    return 1;
}
static int by_view(const void *a,const void *b){
    uint64_t i=((const Freeze*)a)->view,j=((const Freeze*)b)->view;
    return (i>j)-(i<j);
}
static int supplemental_freezes(Sink *s,const char *path){
    FILE *file=fopen(path,"rb");
    if(!file) return 0;
    char code[80],value[128];
    int inside=0,valid=1;
    size_t capacity=0;
    uint64_t id=0;
    while(read_tag_line(file,code,sizeof code)){
        if(!strncmp(code,"AutoCAD Binary DXF",18)) break;
        if(!read_tag_line(file,value,sizeof value)) break;
        char *end;
        long tag=strtol(code,&end,10);
        if(end==code) continue;
        if(!tag){
            inside=!strcmp(value,"VIEWPORT");
            id=0;
        } else if(inside && (tag==5 || tag==331)){
            uint64_t ref=strtoull(value,&end,16);
            if(!ref || end==value){ valid=0; break; }
            if(tag==5){ id=ref; continue; }
            if(!id || s->freeze_count>=1000000){ valid=0; break; }
            if(s->freeze_count==capacity){
                capacity=capacity?capacity*2:32;
                Freeze *entries=realloc(s->freezes,capacity*sizeof *entries);
                if(!entries){ valid=0; break; }
                s->freezes=entries;
            }
            s->freezes[s->freeze_count++]=(Freeze){id,ref};
        }
    }
    if(ferror(file)) valid=0;
    fclose(file);
    if(s->freeze_count) qsort(s->freezes,s->freeze_count,sizeof(Freeze),by_view);
    return valid;
}
static char *set_layer(Sink *,Dwg_Data *,Dwg_Object *,const Sink *,const char *);
static int send_window(Sink *s,Dwg_Object *o,const Dwg_Entity_VIEWPORT *v,const OCSheetWindow *w){
    size_t lo=0,hi=s->freeze_count;
    while(lo<hi){
        size_t mid=(lo+hi)/2;
        if(s->freezes[mid].view<o->handle.value) lo=mid+1;
        else hi=mid;
    }
    size_t stop=lo;
    while(stop<s->freeze_count && s->freezes[stop].view==o->handle.value) stop++;
    size_t count=v->num_frozen_layers+stop-lo;
    if(!count){ s->window(s->context,w,NULL,0); return 1; }
    if(count>65536 || (v->num_frozen_layers && !v->frozen_layers)) return 0;
    const char **names=calloc(count,sizeof *names);
    char **owned=calloc(count,sizeof *owned);
    int valid=0;
    if(names && owned){
        for(size_t i=0;i<count;i++){
            uint64_t id;
            if(i<v->num_frozen_layers){
                if(!v->frozen_layers[i]) goto done;
                id=v->frozen_layers[i]->absolute_ref;
            } else id=s->freezes[lo+i-v->num_frozen_layers].layer;
            Dwg_Object *layer=dwg_resolve_handle(o->parent,id);
            if(!layer || layer->fixedtype!=DWG_TYPE_LAYER) goto done;
            Sink copy=*s;
            owned[i]=set_layer(&copy,o->parent,layer,NULL,NULL);
            if(!copy.layer || !strcmp(copy.layer,"?")) goto done;
            names[i]=copy.layer;
        }
        s->window(s->context,w,names,(unsigned)count);
        valid=1;
    }
done:
    if(owned) for(size_t i=0;i<count;i++) free(owned[i]);
    free(owned);
    free(names);
    return valid;
}
static void attributes(Sink *,Dwg_Object *,Dwg_Object *);
static void geometry(Sink *s, Dwg_Object *o) {
    Dwg_Object_Entity *e=o->tio.entity;
    switch(o->fixedtype) {
    case DWG_TYPE_VIEWPORT: {
        Dwg_Entity_VIEWPORT *v=e->tio.VIEWPORT;
        if(!s->window || s->depth || !v) break;
        // Group 69 identifies the overall paper view only in DXF. Modern
        // DWG stores the overall viewport first in each layout block.
        s->viewport_number++;
        if(s->dxf ? v->id==1 : s->viewport_number==1) return;
        if((s->dxf && !v->on_off) || (v->status_flag&0x20000)) return;
        uint64_t boundary=v->clip_boundary?v->clip_boundary->absolute_ref:0;
        if((v->status_flag&7) || ((v->status_flag&0x10000) && !boundary) ||
           (!v->VIEWDIR.x && !v->VIEWDIR.y && !v->VIEWDIR.z) ||
           !(v->width>0 && v->height>0 && v->VIEWSIZE>0)) break;
        OCSheetWindow w={POINT(v->center),POINT(v->view_target),POINT(v->VIEWDIR),v->width,v->height,
                         v->VIEWCTR.x,v->VIEWCTR.y,v->VIEWSIZE,v->VIEWTWIST,boundary};
        if(send_window(s,o,v,&w)) return;
        break;
    }
    case DWG_TYPE_SPLINE:
        if(e->tio.SPLINE && spline(s,e->tio.SPLINE)) return;
        break;
    case DWG_TYPE_POINT:
        if(s->dimension && !strcmp(s->layer,"Defpoints")) return;
        break;
    case DWG_TYPE_ARC_DIMENSION:
    case DWG_TYPE_DIMENSION_LINEAR:
    case DWG_TYPE_DIMENSION_ALIGNED:
    case DWG_TYPE_DIMENSION_ANG2LN:
    case DWG_TYPE_DIMENSION_ANG3PT:
    case DWG_TYPE_DIMENSION_RADIUS:
    case DWG_TYPE_DIMENSION_DIAMETER:
    case DWG_TYPE_DIMENSION_ORDINATE: {
        Dwg_DIMENSION_common *p=(Dwg_DIMENSION_common *)e->tio.DIMENSION_LINEAR;
        if(!p || !p->block || !PLANAR(p) || s->dimension || s->depth>=24) break;
        Dwg_Object *block=p->block->obj;
        if(!block || block->fixedtype!=DWG_TYPE_BLOCK_HEADER || !block->tio.object ||
           block==dwg_model_space_object(o->parent)) break;
        Dwg_Object_BLOCK_HEADER *header=block->tio.object->tio.BLOCK_HEADER;
        if(!header || header->blkisxref) break;
        for(unsigned i=0;i<s->depth;i++) if(block==s->stack[i].block) return;
        // The cached dimension picture is already in the parent's coordinates.
        // Traverse arrow inserts without exposing them as editable block members.
        s->stack[s->depth++]=(Instance){block,{0,0,0},{0,0,0},{1,1,1},1,0};
        OCBlockVisitor saved=s->instance;
        s->instance=NULL;
        s->dimension=1;
        unsigned before=s->objects;
        traverse(s,block,s->layer);
        s->dimension=0;
        s->instance=saved;
        --s->depth;
        if(before==s->objects) break;
        return;
    }
    case DWG_TYPE_HATCH: {
        unsigned aci=0,method=e->color.rgb>>24;
        if(!s->dxf && o->parent->header.version==R_2000) aci=e->color.index;
        if(s->dxf && e->tio.HATCH && !e->tio.HATCH->is_gradient_fill &&
           method!=0xc1 && method!=0xc2 && !(method==0 && (e->color.flag&0x80)))
            aci=method==0xc0 ? 256 : e->color.index;
        if(s->dxf && e->tio.HATCH && !e->tio.HATCH->is_gradient_fill && explicit_dxf_bylayer(&e->color)) aci=256;
        if(hatch(s,e->tio.HATCH,aci,o->parent)) return;
        break;
    }
    case DWG_TYPE_INSERT: {
        Dwg_Entity_INSERT *p=e->tio.INSERT;
        if(!p || !PLANAR(p) || !p->block_header || s->depth>=24) break;
        Dwg_Object *block=p->block_header->obj;
        if(!block || block->fixedtype!=DWG_TYPE_BLOCK_HEADER || !block->tio.object) break;
        Dwg_Object_BLOCK_HEADER *header=block->tio.object->tio.BLOCK_HEADER;
        if(!header || header->blkisxref || block==dwg_model_space_object(o->parent)) break;
        for(unsigned i=0;i<s->depth;i++) if(block==s->stack[i].block){
            s->visit(s->context,s->id,"CYCLIC INSERT",s->layer,NULL,NULL);
            return;
        }
        s->stack[s->depth++]=(Instance){block,POINT(header->base_pt),POINT(p->ins_pt),
                                        POINT(p->scale),cos(p->rotation),sin(p->rotation)};
        OCPoint origin=world(s,POINT(header->base_pt));
        OCPoint x=world_vector(s,(OCPoint){1,0,0});
        OCPoint y=world_vector(s,(OCPoint){0,1,0});
        if(s->instance) s->instance(s->context,1,s->id,block->handle.value,origin,x,y);
        traverse(s,block,s->layer);
        attributes(s,o,block);
        if(s->instance) s->instance(s->context,0,s->id,block->handle.value,origin,x,y);
        --s->depth;
        return;
    }
    // Attributes are indexed by owner because legacy entity iteration may
    // skip some ATTDEF records and expose others as ordinary geometry.
    case DWG_TYPE_ATTDEF: case DWG_TYPE_ATTRIB: return;
    case DWG_TYPE_TEXT: {
        Dwg_Entity_TEXT *p=e->tio.TEXT;
        if (!s->label || !p || !p->text_value || !PLANAR(p)) break;
        OCPoint a={p->ins_pt.x,p->ins_pt.y,p->elevation};
        OCPoint b={p->alignment_pt.x,p->alignment_pt.y,p->elevation};
        if(single_text(s,p->text_value,a,b,p->height,p->rotation,p->horiz_alignment,p->vert_alignment,
                       p->width_factor,p->oblique_angle,p->generation,1,o,p->style))return;
        break;
    }
    case DWG_TYPE_MTEXT: {
        Dwg_Entity_MTEXT *p=e->tio.MTEXT;
        if (!s->label || !p || !p->text || !PLANAR(p)) break;
        emit_text(s,p->text,POINT(p->ins_pt),p->text_height,atan2(p->x_axis_dir.y,p->x_axis_dir.x),p->attachment,2,p->rect_width,o);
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
        if(s->circle && !s->depth && !s->dimension && p->radius>0 && isfinite(p->radius))
            s->circle(s->context,s->id,POINT(p->center),p->radius);
        arc(s,POINT(p->center),p->radius,0,tau); return;
    }
    case DWG_TYPE_ELLIPSE: {
        Dwg_Entity_ELLIPSE *p=e->tio.ELLIPSE;
        if(!p || !PLANAR(p) || p->sm_axis.z!=0 || !(p->axis_ratio>0)) break;
        double sweep=p->end_angle-p->start_angle;
        if(!isfinite(sweep) || fabs(sweep)>tau+1e-8) break;
        if(sweep<=0) sweep+=tau;
        int steps=1+(int)(sweep*24);
        if(s->conic && !s->dimension && s->remaining){
            OCPoint u=POINT(p->sm_axis);
            OCPoint v={-u.y*p->axis_ratio,u.x*p->axis_ratio,0};
            s->conic(s->context,s->id,world(s,POINT(p->center)),world_vector(s,u),
                     world_vector(s,v),p->start_angle,sweep,(unsigned)steps);
        }
        OCPoint prev={0};
        for(int i=0;i<=steps && s->remaining;i++) {
            double t=p->start_angle+sweep*i/steps;
            double a=cos(t), b=sin(t)*p->axis_ratio;
            OCPoint q={p->center.x+p->sm_axis.x*a-p->sm_axis.y*b,
                       p->center.y+p->sm_axis.y*a+p->sm_axis.x*b,p->center.z};
            if(i) line(s,prev,q);
            prev=q;
        }
        return;
    }
    case DWG_TYPE_SOLID: {
        Dwg_Entity_SOLID *p=e->tio.SOLID;
        if(!p || !PLANAR(p)) break;
        OCPoint a={p->corner1.x,p->corner1.y,p->elevation};
        OCPoint b={p->corner2.x,p->corner2.y,p->elevation};
        OCPoint c={p->corner3.x,p->corner3.y,p->elevation};
        OCPoint d={p->corner4.x,p->corner4.y,p->elevation};
        line(s,a,b); line(s,b,d); line(s,d,c); line(s,c,a);
        unsigned count=(c.x==d.x && c.y==d.y && c.z==d.z)?1:2;
        triangle(s,a,b,c,0,count);
        if(count==2)triangle(s,b,c,d,1,2);
        return;
    }
    case DWG_TYPE_ARC: {
        Dwg_Entity_ARC *p=e->tio.ARC;
        if (!p || !PLANAR(p)) break;
        if(s->curve && !s->depth && !s->dimension)
            s->curve(s->context,s->id,POINT(p->center),p->radius,p->start_angle,p->end_angle);
        double sweep=p->end_angle-p->start_angle;
        arc(s,POINT(p->center),p->radius,p->start_angle,sweep<0?sweep+tau:sweep); return;
    }
    case DWG_TYPE__3DFACE: {
        Dwg_Entity__3DFACE *p=e->tio._3DFACE;
        if (!p) break;
        OCPoint v[]={POINT(p->corner1),POINT(p->corner2),POINT(p->corner3),POINT(p->corner4)};
        for(int i=0;i<4;i++) if(!(p->invis_flags&(1<<i))) line(s,v[i],v[(i+1)%4]);
        unsigned count=(v[2].x==v[3].x && v[2].y==v[3].y && v[2].z==v[3].z)?1:2;
        triangle(s,v[0],v[1],v[2],0,count);
        if(count==2)triangle(s,v[0],v[2],v[3],1,2);
        return;
    }
    case DWG_TYPE_POLYLINE_2D: {
        Dwg_Entity_POLYLINE_2D *p=e->tio.POLYLINE_2D;
        if(!p || !PLANAR(p) || (p->flag & 6)) break;
        OCPoint first={0},prev={0};
        double bulge=0;
        unsigned n=0;
        for(Dwg_Object *child=get_first_owned_subentity(o); child && s->remaining;
            child=get_next_owned_subentity(o,child)){
            if(child->fixedtype!=DWG_TYPE_VERTEX_2D || !child->tio.entity ||
               !child->tio.entity->tio.VERTEX_2D || n>=o->parent->num_objects) break;
            Dwg_Entity_VERTEX_2D *v=child->tio.entity->tio.VERTEX_2D;
            OCPoint q={v->point.x,v->point.y,p->elevation};
            if(!s->depth && s->vertex)
                s->vertex(s->context,s->id,s->layer,n,p->flag&1,q,v->bulge,
                          v->start_width ? v->start_width : p->start_width,
                          v->end_width ? v->end_width : p->end_width);
            if(n++==0) first=q;
            else poly_edge(s,prev,q,bulge);
            prev=q;
            bulge=v->bulge;
        }
        if(n<2) break;
        if(p->flag&1) poly_edge(s,prev,first,bulge);
        return;
    }
    case DWG_TYPE_POLYLINE_3D: {
        if(!e->tio.POLYLINE_3D) break;
        OCPoint first={0},last={0};
        unsigned n=0;
        for(Dwg_Object *child=get_first_owned_subentity(o); child && s->remaining;
            child=get_next_owned_subentity(o,child)){
            if(child->fixedtype!=DWG_TYPE_VERTEX_3D || !child->tio.entity ||
               !child->tio.entity->tio.VERTEX_3D || n>=o->parent->num_objects) break;
            OCPoint v=POINT(child->tio.entity->tio.VERTEX_3D->point);
            if(n++==0) first=v;
            else line(s,last,v);
            last=v;
        }
        if(n<2) break;
        if(e->tio.POLYLINE_3D->flag&1) line(s,last,first);
        return;
    }
    case DWG_TYPE_POLYLINE_MESH:
    case DWG_TYPE_POLYLINE_PFACE:
        if(!legacy_mesh(s,o)) s->visit(s->context,s->id,"POLYLINE MESH (partial)",s->layer,NULL,NULL);
        return;
    case DWG_TYPE_MESH: {
        Dwg_Entity_MESH *p=e->tio.MESH;
        if(!p || !p->vertex || !p->num_vertex || !p->faces || !p->num_faces ||
           p->num_faces>4000000 || p->num_vertex>1000000) break;
        unsigned cursor=0;
        int partial=0;
        while(cursor<p->num_faces && s->remaining) {
            unsigned n=p->faces[cursor++];
            if(n<3 || n>p->num_faces-cursor){ partial=1; break; }
            unsigned *indices=p->faces+cursor;
            cursor+=n;
            int valid=1;
            for(unsigned i=0;i<n;i++) if(indices[i]>=p->num_vertex){ valid=0; break; }
            if(!valid){ partial=1; continue; }
            for(unsigned i=0;i<n && s->remaining;i++)
                line(s,POINT(p->vertex[indices[i]]),POINT(p->vertex[indices[(i+1)%n]]));
            if(n>2048){ partial=1; continue; }
            OCPoint local[4],*face=n<=4?local:malloc(n*sizeof *face);
            if(!face){ partial=1; continue; }
            for(unsigned i=0;i<n;i++) face[i]=(OCPoint)POINT(p->vertex[indices[i]]);
            if(!mesh_face(s,face,n)) partial=1;
            if(face!=local) free(face);
        }
        if(partial || p->num_subdiv_vertex>0) s->visit(s->context,s->id,"MESH (partial)",s->layer,NULL,NULL);
        return;
    }
    case DWG_TYPE_LWPOLYLINE: {
        Dwg_Entity_LWPOLYLINE *p=e->tio.LWPOLYLINE;
        if (!p || !PLANAR(p) || !p->points || p->num_points<2 || p->num_points>2000000) break;
        unsigned n=p->num_points;
        if(!s->depth && s->vertex && n<=s->remaining+1) {
            for(unsigned i=0;i<n;i++) {
                OCPoint q={p->points[i].x,p->points[i].y,p->elevation};
                double k=p->bulges && i<p->num_bulges ? p->bulges[i] : 0;
                double start=p->const_width,end=start;
                if(p->widths && i<p->num_widths && !start){
                    start=p->widths[i].start;
                    end=p->widths[i].end;
                }
                s->vertex(s->context,s->id,s->layer,i,!!(p->flag&512),q,k,start,end);
            }
        }
        for (unsigned i=0;i<n-1+!!(p->flag&512) && s->remaining;i++){
            unsigned j=(i+1)%n;
            OCPoint a={p->points[i].x,p->points[i].y,p->elevation};
            OCPoint b={p->points[j].x,p->points[j].y,p->elevation};
            double k=(p->bulges && i<p->num_bulges)?p->bulges[i]:0;
            poly_edge(s,a,b,k);
        }
        return;
    }
    default: break;
    }
    s->visit(s->context,s->id,s->kind,s->layer,NULL,NULL);
}
int oc_read(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label, OCFaceVisitor face) {
    return oc_read_blocks(path,isDXF,context,visit,label,face,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
}
static void layer_table(Sink *,Dwg_Data *);
static int attr_order(const void *a,const void *b){
    const Attribute *l=a,*r=b;
    if(l->owner!=r->owner) return l->owner<r->owner?-1:1;
    return (l->object->index>r->object->index)-(l->object->index<r->object->index);
}
static int index_attributes(Sink *s,Dwg_Data *d){
    size_t n=0;
    for(unsigned i=0;i<d->num_objects;i++){
        Dwg_Object *o=d->object+i;
        if(o->fixedtype==DWG_TYPE_ATTRIB || o->fixedtype==DWG_TYPE_ATTDEF) n++;
    }
    if(!n) return 1;
    if(n>1000000 || !(s->attributes=malloc(n*sizeof(Attribute)))) return 0;
    for(unsigned i=0;i<d->num_objects;i++){
        Dwg_Object *o=d->object+i;
        if(o->fixedtype!=DWG_TYPE_ATTRIB && o->fixedtype!=DWG_TYPE_ATTDEF) continue;
        Dwg_Object_Entity *e=o->tio.entity;
        if(!e || !e->ownerhandle || !e->ownerhandle->absolute_ref){
            s->visit(s->context,o->handle.value,"UNRESOLVED ATTRIBUTE OWNER","0",NULL,NULL);
            continue;
        }
        if(o->fixedtype==DWG_TYPE_ATTDEF && e->tio.ATTDEF && !(e->tio.ATTDEF->flags&2)) continue;
        s->attributes[s->attribute_count++]=(Attribute){e->ownerhandle->absolute_ref,o};
    }
    qsort(s->attributes,s->attribute_count,sizeof(Attribute),attr_order);
    return 1;
}
int oc_read_blocks(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label, OCFaceVisitor face, OCBlockVisitor instance, OCVertexVisitor vertex, OCHatchVisitor fill, OCStyleVisitor style, OCCircleVisitor circle, OCArcVisitor curve, OCConicVisitor conic) {
    return oc_read_space(path,isDXF,context,visit,label,face,instance,vertex,fill,style,circle,curve,conic,0,NULL,NULL,NULL);
}
int oc_read_space(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label, OCFaceVisitor face, OCBlockVisitor instance, OCVertexVisitor vertex, OCHatchVisitor fill, OCStyleVisitor style, OCCircleVisitor circle, OCArcVisitor curve, OCConicVisitor conic,uint64_t layout_id,OCLayoutVisitor layout,OCWindowVisitor window,OCSplineVisitor spline) {
    if(!path || !visit) return -1;
    Dwg_Data *d=calloc(1,sizeof *d);
    if(!d) return -1;
    int err=isDXF?dxf_read_file(path,d):dwg_read_file(path,d);
    Sink s={context,visit,0,NULL,NULL,1000000,label,
            d->header.from_version>=R_2007 && !(d->opts&DWG_OPTS_IN),face,instance,vertex,fill,style,0xffffff,0xffffff};
    s.mesh_budget=32000000;
    s.codepage=d->header.from_version<R_2007?d->header.codepage:0;
    s.circle=circle;
    s.curve=curve;
    s.conic=conic;
    s.spline=spline;
    if(err>=0 && err<DWG_ERR_CRITICAL){
        Dwg_Object *model=dwg_model_space_object(d);
        Dwg_Object *space=layout_id?NULL:model;
        if(layout || layout_id) for(unsigned i=0;i<d->num_objects;i++){
            Dwg_Object *o=&d->object[i];
            if(o->fixedtype!=DWG_TYPE_LAYOUT || !o->tio.object || !o->handle.value) continue;
            Dwg_Object_LAYOUT *l=o->tio.object->tio.LAYOUT;
            if(!l || !l->block_header) continue;
            Dwg_Object *block=l->block_header->obj;
            if(!block) block=dwg_resolve_handle(d,l->block_header->absolute_ref);
            if(!block || block==model || block->fixedtype!=DWG_TYPE_BLOCK_HEADER ||
               !block->tio.object || !block->tio.object->tio.BLOCK_HEADER) continue;
            if(layout) layout(context,o->handle.value,l->layout_name,s.wide,l->tab_order);
            if(layout_id==o->handle.value) space=block;
        }
        if(!space) err=-2;
        s.dxf=isDXF;
        s.window=layout_id?window:NULL;
        if(layout_id && isDXF && d->header.from_version<R_2004a && !supplemental_freezes(&s,path)){
            space=NULL;
            err=-2;
        }
        if(space && !index_attributes(&s,d)){ space=NULL; err=-3; }
        if(space && style) layer_table(&s,d);
        if(space) traverse(&s,space,NULL);
        if(!s.remaining) err=-3;
    } else err=-1;
    free(s.attributes);
    free(s.freezes);
    dwg_free(d);
    free(d);
    return err;
}
static uint32_t resolve_color(const Dwg_Color *c,uint32_t layer,uint32_t parent){
    unsigned method=c->rgb>>24;
    if(method==0xc2 || ((c->flag&0x80) && method==0)) return c->rgb&0xffffff;
    int index=abs((int)c->index);
    if(method==0xc1 || index==0) return parent;
    if(method==0xc0 || index>=256) return layer;
    return dwg_rgb_palette_index((unsigned short)index);
}
static char *set_layer(Sink *s,Dwg_Data *d,Dwg_Object *layer,const Sink *sink,const char *inherited){
    int bad=0;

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
    s->layer=name?name:"?";
    s->layer_rgb=0xffffff;
    s->flags=0;
    if(inherited && name && !strcmp(name,"0")){
        s->layer=inherited;
        s->flags=sink->flags;
        s->layer_rgb=sink->layer_rgb;
    } else if(layer && layer->fixedtype==DWG_TYPE_LAYER && layer->tio.object && layer->tio.object->tio.LAYER){
        Dwg_Object_LAYER *l=layer->tio.object->tio.LAYER;
        s->layer_rgb=resolve_color(&l->color,0xffffff,0xffffff);
        if(l->off || l->color.index<0) s->flags|=1;
        if(l->frozen || (l->flag&1)) s->flags|=2;
        if(l->locked || (l->flag&4)) s->flags|=4;
    }
    return owned?name:NULL;
}
// Resolve the color and remember its origin separately. An entity on
// another layer may still derive its color from a distant parent INSERT.
// The ancestor owns its layer string until recursive traversal returns.
static void entity_style(Sink *s,const Sink *parent,const Dwg_Color *c,int hidden){
    unsigned method=c->rgb>>24;
    int rgb=method==0xc2 || (!method && (c->flag&0x80));
    int by_block=!rgb && (method==0xc1 || !c->index);
    int by_layer=!rgb && !by_block && (method==0xc0 || abs((int)c->index)>=256);
    if(s->dxf && explicit_dxf_bylayer(c))by_layer=1;
    s->rgb=by_layer?s->layer_rgb:resolve_color(c,s->layer_rgb,parent->rgb);
    s->color_layer=by_layer?s->layer:by_block?parent->color_layer:NULL;
    if(s->style)s->style(s->context,s->layer,s->layer_rgb,s->rgb,
                         s->flags|(hidden?8:0)|(by_layer?16:0),by_block?s->color_layer:NULL);
}
static size_t attr_start(const Sink *s,uint64_t owner){
    size_t lo=0,hi=s->attribute_count;
    while(lo<hi){
        size_t mid=lo+(hi-lo)/2;
        if(s->attributes[mid].owner<owner) lo=mid+1;
        else hi=mid;
    }
    return lo;
}
static int same_tag(const void *a,const void *b,int wide){
    if(!a || !b) return 0;
    for(size_t i=0;i<1024;i++){
        unsigned x=wide?((const uint16_t*)a)[i]:((const unsigned char*)a)[i];
        unsigned y=wide?((const uint16_t*)b)[i]:((const unsigned char*)b)[i];
        if(x>='a' && x<='z') x-=32;
        if(y>='a' && y<='z') y-=32;
        if(x!=y) return 0;
        if(!x) return 1;
    }
    return 0;
}
static void attributes(Sink *sink,Dwg_Object *ref,Dwg_Object *block){
    Dwg_Data *d=ref->parent;
    const uint64_t owner=ref->handle.value;
    const size_t first=attr_start(sink,owner);
    if(ref->tio.entity->tio.INSERT->has_attribs &&
       (first==sink->attribute_count || sink->attributes[first].owner!=owner))
        sink->visit(sink->context,owner,"UNRESOLVED INSERT ATTRIBUTES",sink->layer,NULL,NULL);
    if(!d->header_vars.ATTMODE) return;
    for(int constant=0;constant<=1;constant++){
        uint64_t key=constant?block->handle.value:owner;
        for(size_t i=attr_start(sink,key);i<sink->attribute_count && sink->attributes[i].owner==key;i++){
            if(++sink->objects>1000000){sink->remaining=0;return;}
            Dwg_Object *o=sink->attributes[i].object;
            Dwg_Object_Entity *e=o->tio.entity;
            Dwg_Entity_ATTDEF *def=constant && o->fixedtype==DWG_TYPE_ATTDEF?e->tio.ATTDEF:NULL;
            Dwg_Entity_ATTRIB *val=!constant && o->fixedtype==DWG_TYPE_ATTRIB?e->tio.ATTRIB:NULL;
            if(!def && !val) continue;
            #define ATTR(field) (def?def->field:val->field)
            if(def){
                int supplied=0;
                for(size_t j=first;j<sink->attribute_count && sink->attributes[j].owner==owner;j++){
                    if(++sink->objects>1000000){sink->remaining=0;return;}
                    Dwg_Object *a=sink->attributes[j].object;
                    if(a->fixedtype==DWG_TYPE_ATTRIB && a->tio.entity->tio.ATTRIB &&
                       same_tag(a->tio.entity->tio.ATTRIB->tag,def->tag,sink->wide)){ supplied=1; break; }
                }
                if(supplied) continue;
            }
            Sink s=*sink;
            // ATTRIB is already in the containing space. ATTDEF uses the
            // full definition-to-world transform, including this INSERT.
            if(val) --s.depth;
            s.id=(ATTR(flags)&2)?0:o->handle.value; // Constant definitions are read-only labels.
            s.tag=ATTR(tag);
            char *owned=set_layer(&s,d,e->layer?e->layer->obj:NULL,sink,sink->layer);
            int hidden=e->invisible || ((ATTR(flags)&1) && d->header_vars.ATTMODE!=2);
            entity_style(&s,sink,&e->color,hidden);
            if(!hidden){
                const void *text=def?def->default_value:val->text_value;
                unsigned h=ATTR(horiz_alignment),v=ATTR(vert_alignment);
                OCPoint a={ATTR(ins_pt.x),ATTR(ins_pt.y),ATTR(elevation)};
                OCPoint b={ATTR(alignment_pt.x),ATTR(alignment_pt.y),ATTR(elevation)};
                if(!s.label || !text || !s.tag || (def?!PLANAR(def):!PLANAR(val)) ||
                   ATTR(mtext_type)>1 || !single_text(&s,text,a,b,ATTR(height),ATTR(rotation),h,v,
                       ATTR(width_factor),ATTR(oblique_angle),ATTR(generation),0,o,ATTR(style)))
                    s.visit(s.context,s.id,"UNSUPPORTED ATTRIBUTE",s.layer,NULL,NULL);
            }
            free(owned);
            #undef ATTR
        }
    }
}
static void layer_table(Sink *sink,Dwg_Data *d){
    Sink s=*sink;
    for(unsigned i=0;i<d->num_objects;i++){
        Dwg_Object *o=&d->object[i];
        if(o->fixedtype!=DWG_TYPE_LAYER || !o->tio.object || !o->tio.object->tio.LAYER) continue;
        char *owned=set_layer(&s,d,o,NULL,NULL);
        s.style(s.context,s.layer,s.layer_rgb,s.layer_rgb,s.flags|32,NULL);
        free(owned);
    }
}
static void traverse(Sink *sink,Dwg_Object *model,const char *inherited) {
        Sink s=*sink;
        Dwg_Data *d=model->parent;
        unsigned seen=0;
        for(Dwg_Object *o=model?get_first_owned_entity(model):NULL;o;o=get_next_owned_entity(model,o)){
            if(++seen>d->num_objects || !s.remaining || ++s.objects>1000000){s.remaining=0; break;}
            if(o->supertype!=DWG_SUPERTYPE_ENTITY || !o->tio.entity) continue;
            if(o->fixedtype==DWG_TYPE_ATTDEF || o->fixedtype==DWG_TYPE_ATTRIB) continue;
            Dwg_Object_Entity *e=o->tio.entity;
            s.id=o->handle.value;
            s.kind=o->name?o->name:"UNKNOWN";
            char *owned=set_layer(&s,d,e->layer?e->layer->obj:NULL,sink,inherited);
            entity_style(&s,sink,&e->color,e->invisible);
            if(!e->invisible) geometry(&s,o);
            else if(o->fixedtype==DWG_TYPE_VIEWPORT && !s.depth) s.viewport_number++;
            free(owned);
        }
        sink->remaining=s.remaining;
        sink->objects=s.objects;
        sink->mesh_budget=s.mesh_budget;
}

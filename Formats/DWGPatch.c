#include "OpenCAD.h"
#include <dwg.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <strings.h>
#endif
#include <math.h>
#include <stdio.h>

// AC1015 stores uncompressed object records with an independent CRC16.
// Fixed-width edits keep all boundaries. Growth requires a verified object map.
static uint16_t record_crc(const uint8_t *p,size_t n){
    uint16_t crc=0xc0c1;
    while(n--){
        crc^=*p++;
        for(int i=0;i<8;i++) crc=(crc>>1)^((crc&1)?0xa001:0);
    }
    return crc;
}
static unsigned bits(const uint8_t *p,size_t pos,unsigned n){
    unsigned v=0;
    for(unsigned i=0;i<n;i++,pos++) v=(v<<1)|((p[pos/8]>>(7-pos%8))&1);
    return v;
}
static void put(uint8_t *p,size_t pos,unsigned n,unsigned value){
    for(unsigned i=0;i<n;i++,pos++){
        unsigned mask=1u<<(7-pos%8);
        if(value & (1u<<(n-i-1))) p[pos/8]|=mask;
        else p[pos/8]&=(uint8_t)~mask;
    }
}
static uint64_t raw(double x){
    uint64_t u;
    memcpy(&u,&x,sizeof u);
    return u;
}
static const unsigned widths[]={0,4,6,8};
static unsigned order(unsigned mode,unsigned i){
    static const unsigned six[]={4,5,0,1,2,3};
    return mode==2?six[i]:i;
}
// RD is a little-endian double. DD inherits any omitted high bytes from RD.
static int check_axis(const uint8_t *p,size_t *pos,size_t end,double a,double b,unsigned *mode){
    if(*pos>end || end-*pos<66) return 0;
    uint64_t u=raw(a);
    for(unsigned i=0;i<8;i++,*pos+=8)
        if(bits(p,*pos,8)!=((u>>(8*i))&255)) return 0;
    *mode=bits(p,*pos,2);
    *pos+=2;
    if(end-*pos<8*widths[*mode]) return 0;
    for(unsigned i=0;i<widths[*mode];i++,*pos+=8){
        unsigned shift=8*order(*mode,i);
        u=(u&~(UINT64_C(255)<<shift))|((uint64_t)bits(p,*pos,8)<<shift);
    }
    return u==raw(b);
}
static int fits(unsigned mode,double a,double b){
    return mode==3 || ((raw(a)^raw(b))>>(widths[mode]*8))==0;
}
static void axis(uint8_t *p,size_t *pos,double a,double b,unsigned mode){
    for(unsigned i=0;i<8;i++,*pos+=8) put(p,*pos,8,(unsigned)(raw(a)>>(8*i)));
    put(p,*pos,2,mode);
    *pos+=2;
    for(unsigned i=0;i<widths[mode];i++,*pos+=8)
        put(p,*pos,8,(unsigned)(raw(b)>>(8*order(mode,i))));
}
// Enlarge only the geometry bitstream. The handle stream begins at an
// arbitrary bit offset. Copy its containing byte too, then overwrite the
// geometry bits with the new values. The caller reserves up to 48 extra bytes.
static int expand(uint8_t *p,const Dwg_Object *o,size_t extra,size_t *growth){
    if(!growth || !extra || extra>48 || o->size+extra>=32768 || o->bitsize<42) return 0;
    for(int i=0;i<4;i++)
        if(bits(p,10+8*i,8)!=((o->bitsize>>(8*i))&255)) return 0;
    size_t offset=o->bitsize/8;
    memmove(p+offset+extra,p+offset,o->size-offset);
    size_t n=o->size+extra;
    p[-2]=(uint8_t)n;
    p[-1]=(uint8_t)(n>>8);
    for(int i=0;i<4;i++) put(p,10+8*i,8,(unsigned)((o->bitsize+8*extra)>>(8*i)));
    *growth=extra;
    return 1;
}
static int patch(uint8_t *data,size_t size,const Dwg_Object *o,const OCLineUpdate *change,size_t *growth){
    Dwg_Object_Entity *e=o->tio.entity;
    if(!e || !e->tio.LINE || e->num_reactors || e->num_eed ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    const Dwg_Entity_LINE *l=e->tio.LINE;
    OCPoint a=change->a,b=change->b;
    if(!l->z_is_zero || l->thickness || l->extrusion.x || l->extrusion.y || l->extrusion.z!=1 ||
       a.z!=0 || b.z!=0 || !isfinite(a.x+a.y+b.x+b.y) || (a.x==b.x && a.y==b.y)) return 0;
    size_t addr=o->address,n=o->size;
    if(addr<2 || addr>size || n<24 || n>=32768 || size-addr<n+2 ||
       o->bitsize>n*8 || o->bitsize!=o->hdlpos || o->common_size>=o->bitsize) return 0;
    uint8_t *p=data+addr;
    if((size_t)(p[-2]+256*p[-1])!=n || record_crc(p-2,n+2)!=p[n]+256*p[n+1]) return 0;
    // LINE type is a bit-short (01 followed by 0x13). The decoder reports
    // common_size relative to the end of the type, bitsize from the start.
    const size_t flag=10+o->common_size;
    if(bits(p,0,10)!=0x113 || flag>=o->bitsize || !bits(p,flag,1)) return 0;
    size_t pos=flag+1;
    unsigned x,y;
    if(!check_axis(p,&pos,o->bitsize,l->start.x,l->end.x,&x) ||
       !check_axis(p,&pos,o->bitsize,l->start.y,l->end.y,&y) ||
       pos+2!=o->bitsize || bits(p,pos,2)!=3) return 0;
    // Keep the combined width unchanged. This also permits swapping the
    // default coordinate of a horizontal and a vertical line.
    if(!fits(x,a.x,b.x) || !fits(y,a.y,b.y)){
        unsigned t=x; x=y; y=t;
        if(!fits(x,a.x,b.x) || !fits(y,a.y,b.y)){
            size_t extra=16-widths[x]-widths[y];
            if(!expand(p,o,extra,growth)) return 0;
            n+=extra;
            x=y=3;
        }
    }
    pos=flag+1;
    axis(p,&pos,a.x,b.x,x);
    axis(p,&pos,a.y,b.y,y);
    put(p,pos,2,3);
    uint16_t crc=record_crc(p-2,n+2);
    p[n]=(uint8_t)crc;
    p[n+1]=(uint8_t)(crc>>8);
    return 1;
}
// A shared member lives in definition space. Its local origin is the
// BLOCK_HEADER base point, independent of any particular INSERT transform.
static int patch_member(uint8_t *record,size_t size,Dwg_Data *d,Dwg_Object *o,
                        const OCAddition *a,size_t *growth){
    if(o->fixedtype!=DWG_TYPE_LINE || !o->tio.entity || !a->parent) return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    if(e->entmode || !e->ownerhandle || e->ownerhandle->absolute_ref!=a->parent ||
       !e->tio.LINE || !(hypot(a->b.x,a->b.y)>0)) return 0;
    Dwg_Object *owner=dwg_resolve_handle(d,a->parent);
    if(!owner || owner->fixedtype!=DWG_TYPE_BLOCK_HEADER || !owner->tio.object) return 0;
    const Dwg_Object_BLOCK_HEADER *b=owner->tio.object->tio.BLOCK_HEADER;
    if(!b || b->anonymous || b->blkisxref || b->xrefoverlaid || b->hasattrs ||
       (b->layout && b->layout->absolute_ref) || b->preview_size ||
       owner->tio.object->num_reactors || owner->tio.object->num_eed ||
       (owner->tio.object->xdicobjhandle && owner->tio.object->xdicobjhandle->absolute_ref)) return 0;
    const Dwg_Entity_LINE *line=e->tio.LINE;
    OCPoint points[2]={{line->start.x,line->start.y,0},{line->end.x,line->end.y,0}};
    for(unsigned i=0;i<2;i++){
        double x=points[i].x-b->base_pt.x,y=points[i].y-b->base_pt.y;
        points[i].x=b->base_pt.x+a->a.x+a->b.x*x-a->b.y*y;
        points[i].y=b->base_pt.y+a->a.y+a->b.y*x+a->b.x*y;
    }
    OCLineUpdate update={o->handle.value,points[0],points[1]};
    o->address=2;
    return patch(record,size,o,&update,growth);
}

// A bit-double stores 0 and 1 as short tags, other values as raw doubles.
// Reallocate the available raw slots only within this object's geometry.
static int patch_curve(uint8_t *data,size_t size,const Dwg_Object *o,const OCCurveUpdate *change,size_t *growth,int linked){
    int arc=change->arc;
    if(o->fixedtype!=(arc?DWG_TYPE_ARC:DWG_TYPE_CIRCLE)) return 0;
    Dwg_Object_Entity *e=o->tio.entity;
    if(!e || (linked ? e->num_reactors!=1 : e->num_reactors!=0) || e->num_eed || (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    size_t addr=o->address,n=o->size,begin=10+o->common_size;
    if(addr<2 || addr>size || n<8 || n>=32768 || size-addr<n+2 ||
       o->bitsize>n*8 || o->bitsize!=o->hdlpos || begin>=o->bitsize) return 0;
    uint8_t *p=data+addr;
    if((size_t)(p[-2]+256*p[-1])!=n || record_crc(p-2,n+2)!=p[n]+256*p[n+1] ||
       bits(p,0,10)!=(arc?0x111:0x112)) return 0;
    const Dwg_Entity_ARC *a=arc?e->tio.ARC:NULL;
    const Dwg_Entity_CIRCLE *c=arc?NULL:e->tio.CIRCLE;
    if(!a && !c) return 0;
    if(arc ? (a->thickness || a->extrusion.x || a->extrusion.y || a->extrusion.z!=1)
           : (c->thickness || c->extrusion.x || c->extrusion.y || c->extrusion.z!=1)) return 0;
    double prior[]={arc?a->center.x:c->center.x,arc?a->center.y:c->center.y,
                    arc?a->center.z:c->center.z,arc?a->radius:c->radius,
                    arc?a->start_angle:0,arc?a->end_angle:0};
    double next[]={change->center.x,change->center.y,change->center.z,change->radius,change->start,change->end};
    if(next[2]!=prior[2] || !(next[3]>0) || (arc && (next[4]==next[5] || next[4]<0 || next[5]<0 ||
        next[4]>=2*acos(-1.) || next[5]>=2*acos(-1.)))) return 0;
    unsigned fields=arc?6:4,slots=0,required=0;
    size_t pos=begin;
    for(unsigned i=0;i<fields;i++){
        if(!isfinite(next[i]) || pos+2>o->bitsize) return 0;
        unsigned tag=bits(p,pos,2);
        pos+=2;
        if(tag==0){
            if(pos+64>o->bitsize) return 0;
            for(unsigned j=0;j<8;j++,pos+=8)
                if(bits(p,pos,8)!=((raw(prior[i])>>(8*j))&255)) return 0;
            slots++;
        } else if(tag==3 || prior[i]!=(tag==1?1.:0.)) return 0;
        if(next[i]!=0 && next[i]!=1) required++;
        if(i==3){
            if(pos+2>o->bitsize || bits(p,pos,2)!=3) return 0;
            pos+=2;
        }
    }
    if(pos!=o->bitsize) return 0;
    if(required>slots){
        size_t extra=8*(required-slots);
        if(!expand(p,o,extra,growth)) return 0;
        n+=extra;
        slots=required;
    }
    unsigned spare=slots-required;
    pos=begin;
    for(unsigned i=0;i<fields;i++){
        int short_value=next[i]==0 || next[i]==1;
        if(short_value && !spare){
            put(p,pos,2,next[i]==0?2:1);
            pos+=2;
        } else {
            if(short_value) --spare;
            put(p,pos,2,0);
            pos+=2;
            for(unsigned j=0;j<8;j++,pos+=8) put(p,pos,8,(unsigned)(raw(next[i])>>(8*j)));
        }
        if(i==3){ put(p,pos,2,3); pos+=2; }
    }
    if(pos!=o->bitsize+8*(n-o->size)) return 0;
    uint16_t crc=record_crc(p-2,n+2);
    p[n]=(uint8_t)crc;
    p[n+1]=(uint8_t)(crc>>8);
    return 1;
}
static int compare_curve(const void *a,const void *b){
    uint64_t x=((const OCCurveUpdate*)a)->handle,y=((const OCCurveUpdate*)b)->handle;
    return (x>y)-(x<y);
}
static int compare_update(const void *a,const void *b){
    uint64_t x=((const OCLineUpdate*)a)->handle,y=((const OCLineUpdate*)b)->handle;
    return (x>y)-(x<y);
}
int oc_patch_dwg(const char *path,uint8_t *bytes,size_t size,const OCLineUpdate *updates,size_t count){
    return oc_patch_geometry(path,bytes,size,updates,count,NULL,0);
}
int oc_patch_geometry(const char *path,uint8_t *bytes,size_t size,const OCLineUpdate *updates,size_t count,
                      const OCCurveUpdate *curves,size_t curve_count){
    if(!path || !bytes || size<6 || memcmp(bytes,"AC1015",6) || (!count && !curve_count) ||
       count>100000 || curve_count>100000 || (count && (!updates || !updates[0].handle)) ||
       (curve_count && (!curves || !curves[0].handle))) return 1;
    for(size_t i=1;i<curve_count;i++) if(curves[i-1].handle>=curves[i].handle) return 1;
    for(size_t i=1;i<count;i++) if(updates[i-1].handle>=updates[i].handle) return 1;
    Dwg_Data *d=calloc(1,sizeof *d);
    if(!d) return 1;
    int result=2;
    if(dwg_read_file(path,d)!=0 || d->header.from_version!=R_2000) goto finish;
    Dwg_Object *model=dwg_model_space_object(d);
    if(!model) goto finish;
    result=3;
    for(unsigned i=0;i<d->num_objects;i++){
        const Dwg_Object *o=&d->object[i];
        if((o->fixedtype>=DWG_TYPE_DIMENSION_ORDINATE && o->fixedtype<=DWG_TYPE_DIMENSION_DIAMETER) ||
           (o->name && strstr(o->name,"ASSOC"))) goto finish;
        // The repacker audits forward and reverse references before editing.
        if(o->fixedtype==DWG_TYPE_HATCH){ result=4; goto finish; }
    }
    result=4;
    size_t found=0,visited=0;
    for(Dwg_Object *o=get_first_owned_entity(model);o;o=get_next_owned_entity(model,o)){
        if(++visited>d->num_objects) goto finish;
        OCLineUpdate key={.handle=o->handle.value};
        OCCurveUpdate ck={.handle=o->handle.value};
        const OCCurveUpdate *curve=curve_count?bsearch(&ck,curves,curve_count,sizeof *curves,compare_curve):NULL;
        const OCLineUpdate *update=count?bsearch(&key,updates,count,sizeof *updates,compare_update):NULL;
        if(curve){
            if(update || !patch_curve(bytes,size,o,curve,NULL,0)) goto finish;
            found++;
            continue;
        }
        if(!update) continue;
        if(o->fixedtype!=DWG_TYPE_LINE || !patch(bytes,size,o,update,NULL)) goto finish;
        found++;
    }
    if(found==count+curve_count) result=0;
finish:
    dwg_free(d);
    free(d);
    return result;
}

static uint32_t read32(const uint8_t *p){
    return (uint32_t)p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);
}
static void write32(uint8_t *p,size_t value){
    for(unsigned i=0;i<4;i++) p[i]=(uint8_t)(value>>(8*i));
}
static void write_crc(uint8_t *p,size_t n,int big){
    uint16_t crc=record_crc(p,n);
    p[n+big]=(uint8_t)crc;
    p[n+1-big]=(uint8_t)(crc>>8);
}
static size_t modular(uint8_t *p,uint64_t v,int signed_offset){
    size_t n=0;
    while(v>=(signed_offset?64u:128u)){
        p[n++]=(uint8_t)(v|128);
        v>>=7;
    }
    p[n++]=(uint8_t)v;
    return n;
}
typedef struct {
    const Dwg_Object *object;
    size_t offset;
    int model,erase,repair,linked;
    unsigned previous,next,fill_index;
    uint64_t handle;
} Record;

static int compare_record(const void *a,const void *b){
    size_t x=((const Record*)a)->offset,y=((const Record*)b)->offset;
    return (x>y)-(x<y);
}
// Positive offsets only. Reproduce the source page partition exactly before
// permitting any changes. Each page restarts its handle and offset deltas.
static size_t write_map(uint8_t *p,const Record *records,size_t count){
    size_t page=0,pos=2,previous=0;
    uint64_t handle=0;
    for(size_t i=0;i<count;i++){
        const uint64_t id=records[i].handle;
        const size_t offset=records[i].offset;
        if(id<=handle || offset<=previous) return 0;
        uint8_t entry[16];
        size_t n=modular(entry,id-handle,0);
        n+=modular(entry+n,offset-previous,1);
        if(pos-page+n>2032){
            p[page]=(uint8_t)((pos-page)>>8);
            p[page+1]=(uint8_t)(pos-page);
            write_crc(p+page,pos-page,1);
            page=pos+2;
            pos=page+2;
            n=modular(entry,id,0);
            n+=modular(entry+n,offset,1);
        }
        memcpy(p+pos,entry,n);
        pos+=n;
        handle=id;
        previous=offset;
    }
    p[page]=(uint8_t)((pos-page)>>8);
    p[page+1]=(uint8_t)(pos-page);
    write_crc(p+page,pos-page,1);
    pos+=2;
    p[pos]=0;
    p[pos+1]=2;
    write_crc(p+pos,2,1);
    return pos+4;
}

// Handle payloads are big-endian even when embedded between unaligned bits.
static unsigned handle_bytes(unsigned v){
    return (v>0xffffff)?4:(v>65535)?3:(v>255)?2:v?1:0;
}
static void emit(uint8_t *p,size_t *pos,unsigned width,unsigned value){
    put(p,*pos,width,value);
    *pos+=width;
}
static void emit_handle(uint8_t *p,size_t *pos,unsigned code,unsigned v){
    unsigned n=handle_bytes(v);
    emit(p,pos,8,16*code+n);
    emit(p,pos,8*n,v);
}
static int match_handle(const uint8_t *p,size_t *pos,size_t end,unsigned code,uint64_t v){
    if(v>UINT32_MAX) return 0;
    unsigned n=handle_bytes((unsigned)v);
    if(*pos+8+8*n>end || bits(p,*pos,8)!=16*code+n || bits(p,*pos+8,8*n)!=v) return 0;
    *pos+=8+8*n;
    return 1;
}
// Move the byte containing the start of the old handle as well. Rewriting
// the entire handle below restores the shared leading/trailing partial bytes.
static int widen_reference(uint8_t *p,size_t n,size_t at,unsigned old,unsigned value,
                           unsigned code,size_t *growth){
    if(value<old || at/8>=n) return 0;
    size_t extra=handle_bytes(value)-handle_bytes(old);
    if(n+extra>=32768) return 0;
    memmove(p+at/8+extra,p+at/8,n-at/8);
    emit_handle(p,&at,code,value);
    n+=extra;
    p[-2]=(uint8_t)n;
    p[-1]=(uint8_t)(n>>8);
    write_crc(p-2,n+2,0);
    *growth+=extra;
    return 1;
}
static int prepare_append(uint8_t *out,size_t n,const uint8_t *aux,Dwg_Data *d,
                          size_t count,unsigned *seed,size_t *growth){
    if(n<40 || n>1048576 || read32(out+16)!=n-38 ||
       record_crc(out+16,n-34)!=out[n-18]+256*out[n-17]) return 0;
    Dwg_Object_Ref *h=d->header_vars.HANDSEED;
    if(!h || h->handleref.code || !h->absolute_ref || h->absolute_ref>=UINT32_MAX-count ||
       h->handleref.size!=handle_bytes((unsigned)h->absolute_ref) ||
       read32(aux+79)!=h->absolute_ref+1 || read32(aux+83)) return 0;
    *seed=(unsigned)h->absolute_ref;
    for(unsigned j=0;j<d->num_object_refs;j++){
        Dwg_Object_Ref *r=d->object_ref[j];
        if(r && r!=h && r->absolute_ref>=*seed && r->absolute_ref<*seed+count) return 0;
    }
    size_t match=0;
    for(size_t i=160;i+16<=(n-18)*8;i++){
        size_t at=i;
        // R2000 stores the active layer, text style and linetype directly
        // after HANDSEED. The raw seed alone can also occur in a bit-double.
        const Dwg_Header_Variables *vars=&d->header_vars;
        size_t end=(n-18)*8;
        if(!match_handle(out,&at,end,0,*seed) || !vars->CLAYER || !vars->TEXTSTYLE || !vars->CELTYPE ||
           !match_handle(out,&at,end,5,vars->CLAYER->absolute_ref) ||
           !match_handle(out,&at,end,5,vars->TEXTSTYLE->absolute_ref) ||
           !match_handle(out,&at,end,5,vars->CELTYPE->absolute_ref))continue;
        if(match) return 0;
        match=i;
    }
    if(!match) return 0;
    unsigned next=*seed+(unsigned)count;
    *growth=handle_bytes(next)-handle_bytes(*seed);
    memmove(out+match/8+*growth,out+match/8,n-match/8);
    emit_handle(out,&match,0,next);
    n+=*growth;
    write32(out+16,n-38);
    write_crc(out+16,n-34,0);
    return 1;
}
static int replace_last(uint8_t *p,const Dwg_Object *model,unsigned last,size_t *growth){
    const Dwg_Object_BLOCK_HEADER *b=model->tio.object->tio.BLOCK_HEADER;
    if(!b->first_entity || !b->last_entity || !b->endblk_entity) return 0;
    size_t match=0,end=model->size*8;
    for(size_t i=model->bitsize;i+48<=end;i+=8){
        size_t at=i;
        if(!match_handle(p,&at,end,4,b->first_entity->absolute_ref)) continue;
        size_t target=at;
        if(!match_handle(p,&at,end,4,b->last_entity->absolute_ref) ||
           !match_handle(p,&at,end,3,b->endblk_entity->absolute_ref)) continue;
        if(match) return 0;
        match=target;
    }
    return match && widen_reference(p,model->size,match,(unsigned)b->last_entity->absolute_ref,last,4,growth);
}
static int link_next(uint8_t *p,const Dwg_Object *o,size_t *growth,unsigned seed){
    const Dwg_Object_Entity *e=o->tio.entity;
    size_t n=o->size+*growth,i=o->bitsize+8*(*growth);
    if(!e || e->entmode!=2 || e->num_reactors || e->nolinks || !e->prev_entity ||
       !e->next_entity || e->next_entity->absolute_ref || !e->layer ||
       !match_handle(p,&i,n*8,3,0) || i+8>n*8) return 0;
    if(bits(p,i,8)==0x80) i+=8;
    else if((bits(p,i,8)>>4)==12 && e->prev_entity->absolute_ref<o->handle.value){
        if(!match_handle(p,&i,n*8,12,o->handle.value-e->prev_entity->absolute_ref)) return 0;
    } else if(!match_handle(p,&i,n*8,4,e->prev_entity->absolute_ref)) return 0;
    size_t target=i;
    if(!match_handle(p,&i,n*8,4,0) || !match_handle(p,&i,n*8,5,e->layer->absolute_ref)) return 0;
    return widen_reference(p,n,target,0,seed,4,growth);
}
typedef struct {
    const char *name;
    unsigned handle;
} LayerEntry;

static int compare_layer(const void *a,const void *b){
    return strcmp(((const LayerEntry*)a)->name,((const LayerEntry*)b)->name);
}

static void emit_double(uint8_t *p,size_t *pos,double x){
    uint64_t value=raw(x);
    for(unsigned i=0;i<8;i++) emit(p,pos,8,(unsigned)(value>>(8*i)));
}
static void emit_bd(uint8_t *p,size_t *pos,double x){
    if(x==0 || x==1) emit(p,pos,2,x==0?2:1);
    else {
        emit(p,pos,2,0);
        emit_double(p,pos,x);
    }
}
static void emit_count(uint8_t *p,size_t *pos,unsigned value){
    emit(p,pos,2,value<256?1:0);
    for(unsigned j=0;j<(value<256?1u:4u);j++) emit(p,pos,8,value>>(8*j));
}
// Encode the actual vertices, not their preview tessellation. Preserve the
// linetype generation flag on existing records. Widths use start/end pairs.
static int path_data(uint8_t *p,size_t *pos,const OCAddition *a,unsigned flags){
    const OCVertexData *v=a->vertices;
    unsigned n=a->vertex_count;
    if(!v || n<2 || n>20000 || !isfinite(a->a.z)) return 0;
    if(a->closed) flags|=512;
    if(a->a.z) flags|=8;
    for(unsigned i=0;i<n;i++){
        if(!isfinite(v[i].x) || !isfinite(v[i].y) || !isfinite(v[i].bulge) ||
           !isfinite(v[i].start) || !isfinite(v[i].end) || v[i].start<0 || v[i].end<0) return 0;
        if(i || a->closed){
            unsigned j=i?i-1:n-1;
            if(v[i].x==v[j].x && v[i].y==v[j].y) return 0;
        }
        if(v[i].bulge) flags|=16;
        if(v[i].start || v[i].end) flags|=32;
    }
    emit(p,pos,2,0);
    emit(p,pos,8,flags);
    emit(p,pos,8,flags>>8);
    if(flags&8) emit_bd(p,pos,a->a.z);
    emit_count(p,pos,n);
    if(flags&16) emit_count(p,pos,n);
    if(flags&32) emit_count(p,pos,n);
    for(unsigned i=0;i<n;i++){
        double coords[]={v[i].x,v[i].y};
        for(unsigned j=0;j<2;j++){
            if(i){
                double prior=j?v[i-1].y:v[i-1].x;
                emit(p,pos,2,prior==coords[j]?0:3);
                if(prior==coords[j]) continue;
            }
            emit_double(p,pos,coords[j]);
        }
    }
    if(flags&16) for(unsigned i=0;i<n;i++) emit_bd(p,pos,v[i].bulge);
    if(flags&32) for(unsigned i=0;i<n;i++){
        emit_bd(p,pos,v[i].start);
        emit_bd(p,pos,v[i].end);
    }
    return 1;
}

static int compare_path(const void *a,const void *b){
    uint64_t x=((const OCAddition*)a)->target,y=((const OCAddition*)b)->target;
    return (x>y)-(x<y);
}
// Reposition the unchanged handle stream after variable-width geometry.
static int finish_entity(uint8_t *record,const uint8_t *old,Dwg_Object *o,size_t pos){
    uint8_t *p=record+2;
    size_t tail=(o->size*8-o->bitsize)/8;
    size_t size=(pos+7)/8+tail;
    if(size>=32768) return 0;
    for(unsigned j=0;j<4;j++) put(p,10+8*j,8,(unsigned)(pos>>(8*j)));
    for(size_t i=0;i<tail;i++) put(p,pos+8*i,8,bits(old,o->bitsize+8*i,8));
    for(size_t i=pos+tail*8;i<size*8;i++) put(p,i,1,1);
    record[0]=(uint8_t)size;
    record[1]=(uint8_t)(size>>8);
    write_crc(record,size+2,0);
    o->bitsize=(unsigned)pos;
    o->size=(unsigned)size;
    return 1;
}

// Keep the original handle, common entity fields and handle stream.
static int trim_circle(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a){
    if(o->fixedtype!=DWG_TYPE_CIRCLE || !o->tio.entity || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || 10+o->common_size>=o->bitsize || bits(old,0,10)!=0x112) return 0;
    Dwg_Object_Entity *e=o->tio.entity;
    const Dwg_Entity_CIRCLE *c=e->tio.CIRCLE;
    if(!c || e->entmode!=2 || e->num_reactors || e->num_eed ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref) || c->thickness ||
       c->extrusion.x || c->extrusion.y || c->extrusion.z!=1 || c->center.z!=a->a.z ||
       !isfinite(a->a.x) || !isfinite(a->a.y) || !isfinite(a->a.z) ||
       !isfinite(a->radius) || !(a->radius>0) || a->start==a->end ||
       !(a->start>=0 && a->start<2*acos(-1.) && a->end>=0 && a->end<2*acos(-1.))) return 0;
    uint8_t *p=record+2;
    put(p,0,10,0x111);
    size_t pos=10+o->common_size;
    emit_bd(p,&pos,a->a.x);
    emit_bd(p,&pos,a->a.y);
    emit_bd(p,&pos,a->a.z);
    emit_bd(p,&pos,a->radius);
    emit(p,&pos,2,3);
    emit_bd(p,&pos,a->start);
    emit_bd(p,&pos,a->end);
    return finish_entity(record,old,o,pos);
}

static int skip_bd(const uint8_t *old,size_t *pos,size_t end){
    if(*pos+2>end)return 0;
    unsigned tag=bits(old,*pos,2);
    *pos+=2+(tag==0?64:0);
    return tag!=3 && *pos<=end;
}
static int read_bs(const uint8_t *old,size_t *pos,size_t end,unsigned *v){
    if(*pos+2>end)return 0;
    unsigned tag=bits(old,*pos,2);
    *pos+=2;
    if(tag>=2){ *v=tag==2?0:256; return 1; }
    if(*pos+(tag?8:16)>end)return 0;
    *v=bits(old,*pos,8);
    *pos+=8;
    if(!tag){ *v+=256*bits(old,*pos,8); *pos+=8; }
    return 1;
}

// R2000 MTEXT has eleven bit-doubles, two bit-shorts and two cached
// extents before the text. Retain the cache and original spacing/style.
static int replace_mtext(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a){
    if(o->fixedtype!=DWG_TYPE_MTEXT || !o->tio.entity || !a->value || a->parent ||
       o->bitsize>o->size*8 || o->bitsize!=o->hdlpos || o->common_size+10>=o->bitsize ||
       bits(old,0,10)!=0x12c)return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    const Dwg_Entity_MTEXT *m=e->tio.MTEXT;
    if(e->entmode!=2 || e->num_eed || e->num_reactors || !m || !m->text || strstr(m->text,"%<") ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref))return 0;
    size_t pos=10+o->common_size;
    for(int i=0;i<11;i++)if(!skip_bd(old,&pos,o->bitsize))return 0;
    unsigned attach,flow,n;
    if(!read_bs(old,&pos,o->bitsize,&attach) || attach!=m->attachment ||
       !read_bs(old,&pos,o->bitsize,&flow) || flow!=m->flow_dir ||
       !skip_bd(old,&pos,o->bitsize) || !skip_bd(old,&pos,o->bitsize))return 0;
    size_t tail=pos;
    if(!read_bs(old,&tail,o->bitsize,&n) || !n || n!=strlen(m->text) || tail+n*8>o->bitsize)return 0;
    for(unsigned i=0;i<n;i++,tail+=8)if(bits(old,tail,8)!=(unsigned char)m->text[i])return 0;
    size_t len=strlen(a->value);
    if(!len || len>16384)return 0;
    uint8_t *p=record+2;
    if(len==256)emit(p,&pos,2,3);
    else{
        emit(p,&pos,2,len<256?1:0);
        emit(p,&pos,8,(unsigned)len&255);
        if(len>255)emit(p,&pos,8,(unsigned)(len>>8));
    }
    for(size_t i=0;i<len;i++){
        unsigned char ch=(unsigned char)a->value[i];
        if(ch<32 || ch==127)return 0;
        emit(p,&pos,8,ch);
    }
    for(;tail<o->bitsize;tail++)emit(p,&pos,1,bits(old,tail,1));
    return finish_entity(record,old,o,pos);
}

// R2000 TEXT and ATTRIB share a prefix. Verify its data flags and the
// original string before shifting the untouched suffix and handle stream.
static int replace_text(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a){
    int single=a->kind==8;
    if(o->fixedtype!=(single?DWG_TYPE_TEXT:DWG_TYPE_ATTRIB) || !o->tio.entity || !a->value ||
       o->bitsize>o->size*8 || o->bitsize!=o->hdlpos || o->common_size+18>=o->bitsize ||
       bits(old,0,10)!=(single?0x101:0x102)) return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    if(e->num_eed || e->num_reactors || (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    const char *prior;
    unsigned dataflags;
    if(single){
        const Dwg_Entity_TEXT *t=e->tio.TEXT;
        if(!t || a->parent || e->entmode!=2 || !t->text_value || strstr(t->text_value,"%<")) return 0;
        prior=t->text_value;
        dataflags=t->dataflags;
    }else{
        const Dwg_Entity_ATTRIB *r=e->tio.ATTRIB;
        if(!r || !r->text_value || !r->tag || (r->flags&3) || !a->parent ||
           !e->ownerhandle || e->ownerhandle->absolute_ref!=a->parent) return 0;
        prior=r->text_value;
        dataflags=r->dataflags;
    }
    size_t n=strlen(prior),length=strlen(a->value);
    if(!n || n>255 || !length || length>255) return 0;
    unsigned cp=o->parent->header.codepage;
    for(size_t j=0;j<length;j++){
        unsigned char ch=(unsigned char)a->value[j];
        if(ch<32 || ch==127) return 0;
        if(ch>127 && cp!=39 && cp!=41 && cp!=24) return 0;
    }
    size_t pos=10+o->common_size;
    unsigned flags=bits(old,pos,8);
    if(flags!=dataflags) return 0;
    pos+=8+128+((flags&1)?0:64);
    if(!(flags&2)) for(int i=0;i<2;i++){
        if(pos+2>o->bitsize) return 0;
        pos+=2+8*widths[bits(old,pos,2)];
    }
    if(pos+2>o->bitsize || bits(old,pos,2)!=3) return 0; // default extrusion and thickness
    pos+=2+64+((flags&4)?0:64)+((flags&8)?0:64)+((flags&16)?0:64);
    if(pos+10+n*8>o->bitsize || bits(old,pos,10)!=256+n) return 0;
    size_t tail=pos+10;
    for(size_t i=0;i<n;i++,tail+=8)
        if(bits(old,tail,8)!=(unsigned char)prior[i]) return 0;
    uint8_t *p=record+2;
    emit(p,&pos,10,256+(unsigned)length);
    for(size_t i=0;i<length;i++) emit(p,&pos,8,(unsigned char)a->value[i]);
    for(;tail<o->bitsize;tail++) emit(p,&pos,1,bits(old,tail,1));
    return finish_entity(record,old,o,pos);
}

static void insert_fields(uint8_t *p,size_t *pos,const Dwg_Entity_INSERT *r,
                          double px,double py,double sx,double sy,double angle){
    emit_bd(p,pos,px);
    emit_bd(p,pos,py);
    emit_bd(p,pos,r->ins_pt.z);
    if(sx==1 && sy==1 && r->scale.z==1) emit(p,pos,2,3);
    else {
        emit(p,pos,2,0);
        emit_double(p,pos,sx);
        emit(p,pos,2,3);
        emit_double(p,pos,sy);
        emit(p,pos,2,3);
        emit_double(p,pos,r->scale.z);
    }
    emit_bd(p,pos,angle);
    emit_bd(p,pos,0);
    emit_bd(p,pos,0);
    emit_bd(p,pos,1);
    emit(p,pos,1,0);
}

// A model instance or a shared nested reference. Reuse the source Z
// parameters. A non-uniform scale followed by rotation can require shear.
static int replace_insert(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a,int model){
    if(o->fixedtype!=DWG_TYPE_INSERT || o->size<12 || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || o->common_size+10>=o->bitsize || bits(old,0,10)!=0x107) return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    if(!e || e->num_reactors || e->num_eed || e->entmode!=(model?2:0) ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    const Dwg_Entity_INSERT *r=e->tio.INSERT;
    if(!r || r->has_attribs || !r->block_header || !a->parent ||
       r->block_header->absolute_ref!=a->parent || r->extrusion.x || r->extrusion.y ||
       r->extrusion.z!=1 || !r->scale.z || !isfinite(r->scale.z) || !isfinite(r->ins_pt.z)) return 0;
    double c=cos(r->rotation),s=sin(r->rotation);
    double xx=c*r->scale.x,xy=s*r->scale.x,yx=-s*r->scale.y,yy=c*r->scale.y;
    double px=r->ins_pt.x+xx*a->a.x+yx*a->a.y,py=r->ins_pt.y+xy*a->a.x+yy*a->a.y;
    double u=a->b.x,v=a->b.y;
    double ax=xx*u+yx*v,ay=xy*u+yy*v,bx=yx*u-xx*v,by=yy*u-xy*v;
    double sx=copysign(hypot(ax,ay),r->scale.x),sy=copysign(hypot(bx,by),r->scale.y);
    if(!isfinite(px) || !isfinite(py) || !isfinite(sx) || !isfinite(sy) || !sx || !sy ||
       hypot(ax/sx-by/sy,ay/sx+bx/sy)>1e-12) return 0;
    double angle=atan2(ay/sx,ax/sx);
    uint8_t *p=record+2;
    size_t pos=10+o->common_size;
    insert_fields(p,&pos,r,px,py,sx,sy,angle);
    return finish_entity(record,old,o,pos);
}

// Preserve common properties, the original object ID and the complete
// handle stream. Its bit alignment may change as vertices are inserted.
static int replace_path(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a,int linked){
    if(o->fixedtype!=DWG_TYPE_LWPOLYLINE || o->size<12 || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || o->common_size+10>=o->bitsize || bits(old,0,10)!=0x14d) return 0;
    Dwg_Object_Entity *e=o->tio.entity;
    if(!e || e->num_reactors!=(unsigned)linked || e->num_eed || e->entmode!=2 ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    Dwg_Entity_LWPOLYLINE *path=e->tio.LWPOLYLINE;
    if(!path || (path->flag&~(512|256|32|16|8|4)) || path->thickness ||
       path->elevation!=a->a.z || (path->const_width && path->num_widths)) return 0;
    size_t pos=10+o->common_size;
    uint8_t *p=record+2;
    if(!path_data(p,&pos,a,path->flag&256)) return 0;
    return finish_entity(record,old,o,pos);
}

// A reference to an existing block keeps the definition, layer, insertion
// elevation and Z scale. X and Y basis vectors are supplied in world space.
static const Dwg_Entity_INSERT *source_insert(Dwg_Data *d,const OCAddition *a){
    Dwg_Object *o=dwg_resolve_handle(d,a->parent);
    if(!o || o->fixedtype!=DWG_TYPE_INSERT || !o->tio.entity || o->tio.entity->entmode!=2) return NULL;
    const Dwg_Entity_INSERT *r=o->tio.entity->tio.INSERT;
    if(!r || r->has_attribs || !r->block_header || !r->block_header->absolute_ref ||
       r->block_header->absolute_ref>UINT32_MAX || r->extrusion.x || r->extrusion.y ||
       r->extrusion.z!=1 || !r->scale.z || !isfinite(r->scale.z) || !isfinite(r->ins_pt.z)) return NULL;
    return r;
}

// In R2000 each BLOCK_HEADER has a byte per reference before its description
// and a soft-pointer vector between ENDBLK and layout. Some writers omit
// the vector entirely. Reconstruct those entries from actual INSERT records.
typedef struct { unsigned definition,handle; } BlockRef;
static int compare_ref(const void *a,const void *b){
    const BlockRef *x=a,*y=b;
    if(x->definition!=y->definition) return x->definition<y->definition?-1:1;
    return (x->handle>y->handle)-(x->handle<y->handle);
}
static int update_refs(uint8_t *record,const uint8_t *old,Dwg_Object *o,
                       const BlockRef *refs,size_t count,unsigned seed,unsigned removed){
    if(o->fixedtype!=DWG_TYPE_BLOCK_HEADER || !o->tio.object || o->bitsize!=o->hdlpos ||
       o->bitsize>o->size*8 || o->bitsize<64 || count>10000) return 0;
    const Dwg_Object_BLOCK_HEADER *b=o->tio.object->tio.BLOCK_HEADER;
    if(!b || b->blkisxref || b->preview_size || (b->description && *b->description) ||
       !b->endblk_entity || !b->layout || b->layout->absolute_ref ||
       b->num_inserts>count+(removed?1:0) || (b->num_inserts && !b->inserts)) return 0;
    size_t n=b->num_inserts, end=o->size*8;
    if(o->bitsize<64+8*n || bits(old,o->bitsize-12,12)!=10) return 0;
    size_t marker=o->bitsize-12-8*n;
    for(size_t k=0;k<n;k++) if(bits(old,marker+8*k,8)!=1) return 0;
    size_t at=o->bitsize,match=0;
    while(at+8<=end){
        size_t test=at;
        if(match_handle(old,&test,end,3,b->endblk_entity->absolute_ref)){
            if(match) return 0;
            match=test;
        }
        unsigned len=bits(old,at,8)&15;
        if(len>4) return 0;
        at+=8+8*len;
    }
    if(!match) return 0;
    at=match;
    size_t kept=0;
    for(size_t i=0;i<n;i++){
        if(!b->inserts[i] || !match_handle(old,&at,end,4,b->inserts[i]->absolute_ref)) return 0;
        if(removed && b->inserts[i]->absolute_ref==removed) continue;
        if(kept>=count || b->inserts[i]->absolute_ref!=refs[kept++].handle) return 0;
    }
    if((n && (kept+(removed?1:0)!=n || (kept<count && refs[kept].handle<seed))) || !match_handle(old,&at,end,5,0) || end-at>=8) return 0;
    uint8_t *p=record+2;
    size_t pos=marker;
    for(size_t i=0;i<count;i++) emit(p,&pos,8,1);
    emit(p,&pos,12,10);
    for(unsigned j=0;j<4;j++) put(p,10+8*j,8,(unsigned)(pos>>(8*j)));
    for(size_t i=o->bitsize;i<match;i+=8) emit(p,&pos,8,bits(old,i,8));
    for(size_t i=0;i<count;i++) emit_handle(p,&pos,4,refs[i].handle);
    emit_handle(p,&pos,5,0);
    while(pos%8) emit(p,&pos,1,1);
    if(pos/8>=32768) return 0;
    o->size=(unsigned)(pos/8);
    record[0]=(uint8_t)o->size;
    record[1]=(uint8_t)(o->size>>8);
    write_crc(record,o->size+2,0);
    return 1;
}

// R2000 scenario 1, open planar curve with explicit knots and controls.
static int spline_data(uint8_t *p,size_t *pos,const OCSplineData *s,double kt,double ct){
    const unsigned n=s->count,d=s->degree;
    if(!s->controls || !s->knots || d<2 || d>10 || n<=d || n>1024)return 0;
    emit_count(p,pos,1);
    emit_count(p,pos,d);
    const unsigned flags=s->topology,periodic=flags&2;
    if(flags>3 || (periodic && n<=2*d))return 0;
    unsigned unique=n-(periodic?d:(flags&1));
    for(unsigned i=unique;i<n;i++){
        OCPoint a=s->controls[i],b=s->controls[i-unique];
        if(a.x!=b.x || a.y!=b.y || a.z!=b.z ||
           (s->weights && s->weights[i]!=s->weights[i-unique]))return 0;
    }
    emit(p,pos,3,(s->weights?4:0)|((flags&1)<<1)|(periodic>>1));
    emit_bd(p,pos,kt);emit_bd(p,pos,ct);
    emit_count(p,pos,n+d+1);
    emit_count(p,pos,n);
    emit(p,pos,1,s->weights!=NULL);
    double lo=s->knots[0],hi=s->knots[n];
    if(!(lo<hi))return 0;
    for(unsigned i=0;i<=n+d;i++){
        double t=s->knots[i];
        if(!isfinite(t) || (i && t<s->knots[i-1]))return 0;
        if(periodic){
            if(i && !(t>s->knots[i-1]))return 0;
            if(i>unique && t-s->knots[i-1]!=s->knots[i-unique]-s->knots[i-unique-1])return 0;
        }else if((i<=d && t!=lo) || (i>=n && t!=hi) ||
                 (i>d && i<n && (t<=lo || t>=hi || t==s->knots[i-d])))return 0;
        emit_bd(p,pos,t);
    }
    for(unsigned i=0;i<n;i++){
        OCPoint q=s->controls[i];
        if(!isfinite(q.x+q.y+q.z) || q.z!=s->controls[0].z)return 0;
        emit_bd(p,pos,q.x);emit_bd(p,pos,q.y);emit_bd(p,pos,q.z);
        if(s->weights){
            if(!isfinite(s->weights[i]) || !(s->weights[i]>0))return 0;
            emit_bd(p,pos,s->weights[i]);
        }
    }
    return 1;
}

// Keep model ownership, style, handle stream, knots and native tolerances.
static int replace_spline(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a){
    if(o->fixedtype!=DWG_TYPE_SPLINE || o->size<12 || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || o->common_size+10>=o->bitsize || bits(old,0,10)!=0x124)return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    if(!e || e->num_reactors || e->num_eed || e->entmode!=2 ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref))return 0;
    const Dwg_Entity_SPLINE *src=e->tio.SPLINE;
    const OCSplineData *s=&a->spline;
    if(!src || src->scenario!=1 || (src->closed_b | (src->periodic<<1))!=s->topology || src->num_fit_pts ||
       !src->knots || !src->ctrl_pts || !s->knots || !s->controls ||
       src->degree!=s->degree || src->num_ctrl_pts!=s->count ||
       src->num_knots!=s->count+s->degree+1 || src->weighted!=src->rational ||
       (src->weighted && !s->weights) || !isfinite(src->knot_tol+src->ctrl_tol))return 0;
    for(unsigned i=0;i<src->num_knots;i++)if(s->knots[i]!=src->knots[i])return 0;
    for(unsigned i=0;i<src->num_ctrl_pts;i++)if(s->controls[i].z!=src->ctrl_pts[i].z)return 0;
    size_t pos=10+o->common_size;
    if(!spline_data(record+2,&pos,s,src->knot_tol,src->ctrl_tol))return 0;
    return finish_entity(record,old,o,pos);
}

// Geometry copies are independent objects. Permit one verified HATCH
// reactor on a source boundary, but never emit it on the copy.
static int boundary_template(Dwg_Data *d,const Dwg_Object *o){
    const Dwg_Object_Entity *e=o->tio.entity;
    if((o->fixedtype!=DWG_TYPE_CIRCLE && o->fixedtype!=DWG_TYPE_LWPOLYLINE) ||
       e->entmode!=2 || e->num_reactors!=1 || !e->reactors || !e->reactors[0])return 0;
    const Dwg_Object *owner=dwg_resolve_handle(d,e->reactors[0]->absolute_ref);
    if(!owner || owner->fixedtype!=DWG_TYPE_HATCH || !owner->tio.entity ||
       owner->tio.entity->entmode!=2)return 0;
    const Dwg_Entity_HATCH *h=owner->tio.entity->tio.HATCH;
    if(!h || !h->is_associative || !h->paths || h->num_paths>512)return 0;
    unsigned matches=0;
    for(unsigned i=0;i<h->num_paths;i++){
        const Dwg_HATCH_Path *path=h->paths+i;
        if(path->num_boundary_handles!=1 || !path->boundary_handles || !path->boundary_handles[0])return 0;
        if(path->boundary_handles[0]->absolute_ref!=o->handle.value)continue;
        if(o->fixedtype==DWG_TYPE_CIRCLE){
            if((path->flag&2) || path->num_segs_or_paths!=1 || !path->segs || path->segs[0].curve_type!=2)return 0;
        }else if(!(path->flag&2) || !path->closed || !path->polyline_paths)return 0;
        matches++;
    }
    return matches==1;
}

// Reserve 128 bytes for fixed-size additions including four-byte handles.
static size_t encode_new(uint8_t *record,Dwg_Data *d,const uint8_t *source,const OCAddition *a,
                         unsigned id,unsigned prev,unsigned next,unsigned layer){
    const Dwg_Entity_INSERT *insert=NULL;
    if(a->kind==4 && !a->parent) return 0;
    if((a->kind!=3 && a->a.z) || !isfinite(a->a.x+a->a.y)) return 0;
    if(a->parent){
        Dwg_Object *o=dwg_resolve_handle(d,a->parent);
        size_t flags=50+8*handle_bytes((unsigned)a->parent);
        if(!o || o->supertype!=DWG_SUPERTYPE_ENTITY || !o->tio.entity)return 0;
        const int linked=o->tio.entity->num_reactors!=0;
        const size_t style=flags+(linked?16:8);
        if((linked && !boundary_template(d,o)) || o->common_size!=style+8 ||
           o->size*8<style+18 || bits(source+o->address,flags,linked?15:7)!=(linked?0x4901:0x4a) ||
           bits(source+o->address,style,18)!=0x3421d ||
           !o->tio.entity->layer || o->tio.entity->layer->absolute_ref!=layer ||
           o->tio.entity->num_eed ||
           (o->tio.entity->xdicobjhandle && o->tio.entity->xdicobjhandle->absolute_ref)) return 0;
        const Dwg_Object_Entity *e=o->tio.entity;
        if(a->kind==4){
            insert=source_insert(d,a);
            if(!insert) return 0;
        } else if(a->kind==0 && o->fixedtype==DWG_TYPE_LINE){
            const Dwg_Entity_LINE *l=e->tio.LINE;
            if(!l || !l->z_is_zero || l->thickness || l->extrusion.x ||
               l->extrusion.y || l->extrusion.z!=1) return 0;
        } else if(a->kind==1 && o->fixedtype==DWG_TYPE_CIRCLE){
            const Dwg_Entity_CIRCLE *c=e->tio.CIRCLE;
            if(!c || c->center.z || c->thickness || c->extrusion.x ||
               c->extrusion.y || c->extrusion.z!=1) return 0;
        } else if(a->kind==2 && o->fixedtype==DWG_TYPE_ARC){
            const Dwg_Entity_ARC *arc=e->tio.ARC;
            if(!arc || arc->center.z || arc->thickness || arc->extrusion.x ||
               arc->extrusion.y || arc->extrusion.z!=1) return 0;
        } else if(a->kind==11 && o->fixedtype==DWG_TYPE_SPLINE){
            const Dwg_Entity_SPLINE *s=e->tio.SPLINE;
            if(!s || s->scenario!=1 || (s->closed_b | (s->periodic<<1))!=a->spline.topology || s->num_fit_pts ||
               s->degree!=a->spline.degree || s->num_ctrl_pts!=a->spline.count)return 0;
        } else if(a->kind==3 && o->fixedtype==DWG_TYPE_LWPOLYLINE){
            const Dwg_Entity_LWPOLYLINE *path=e->tio.LWPOLYLINE;
            if(!path || (path->flag&~(512|32|16|8|4)) || path->thickness ||
               path->elevation!=a->a.z || (path->const_width && path->num_widths)) return 0;
        } else return 0;
    }
    memset(record,255,128+42*a->vertex_count+(a->kind==11?256:0));
    uint8_t *p=record+2;
    size_t pos=0;
    emit(p,&pos,10,insert?0x107:a->kind==11?0x124:a->kind==3?0x14d:0x113-a->kind);
    pos+=32;
    emit_handle(p,&pos,0,id);
    emit(p,&pos,8,0x94); // no EED/preview, model space, no reactors, explicit links
    emit(p,&pos,18,0x3421d); // ByLayer, scale 1, visible
    if(insert){
        double sx=copysign(hypot(a->b.x,a->b.y),insert->scale.x);
        double sy=copysign(hypot(a->start,a->end),insert->scale.y);
        if(!sx || !sy || !isfinite(sx) || !isfinite(sy) ||
           hypot(a->b.x/sx-a->end/sy,a->b.y/sx+a->start/sy)>1e-12) return 0;
        insert_fields(p,&pos,insert,a->a.x,a->a.y,sx,sy,atan2(a->b.y/sx,a->b.x/sx));
    } else if(a->kind==11){
        if(!spline_data(p,&pos,&a->spline,1e-7,1e-7))return 0;
    } else if(a->kind==3){
        if(!path_data(p,&pos,a,0)) return 0;
    } else if(!a->kind){
        if(a->b.z || !isfinite(a->b.x+a->b.y) || (a->a.x==a->b.x && a->a.y==a->b.y)) return 0;
        emit(p,&pos,1,1);
        axis(p,&pos,a->a.x,a->b.x,3);
        axis(p,&pos,a->a.y,a->b.y,3);
        emit(p,&pos,2,3);
    } else {
        if(a->kind>2 || !(a->radius>0) || (a->kind==2 && (a->start==a->end ||
           a->start<0 || a->end<0 || a->start>=2*acos(-1.) || a->end>=2*acos(-1.)))) return 0;
        double fields[]={a->a.x,a->a.y,0,a->radius,a->start,a->end};
        for(unsigned j=0;j<(a->kind==2?6u:4u);j++){
            if(!isfinite(fields[j])) return 0;
            emit(p,&pos,2,0);
            for(unsigned k=0;k<8;k++) emit(p,&pos,8,(unsigned)(raw(fields[j])>>(8*k)));
            if(j==3) emit(p,&pos,2,3);
        }
    }
    for(unsigned j=0;j<4;j++) put(p,10+8*j,8,(unsigned)(pos>>(8*j)));
    emit(p,&pos,8,0x30);
    emit_handle(p,&pos,4,prev);
    emit_handle(p,&pos,4,next);
    emit_handle(p,&pos,5,layer);
    if(insert) emit_handle(p,&pos,5,(unsigned)insert->block_header->absolute_ref);
    size_t n=(pos+7)/8;
    if(n>=32768) return 0;
    record[0]=(uint8_t)n;
    record[1]=(uint8_t)(n>>8);
    write_crc(record,n+2,0);
    return n+4;
}

int oc_repack_dwg(const char *path,const uint8_t *bytes,size_t size,const OCLineUpdate *updates,
                  size_t count,const OCCurveUpdate *curves,size_t curve_count,uint8_t **output,size_t *length){
    return oc_append_dwg(path,bytes,size,updates,count,curves,curve_count,NULL,0,NULL,output,length);
}
#include "DWGHatch.inc"
#include "DWGNewHatch.inc"
#include "DWGClone.inc"
#include "DWGErase.inc"
#include "DWGProperties.inc"
#include "DWGNewLayers.inc"

static int repack(const char *path,const uint8_t *bytes,size_t size,const OCLineUpdate *updates,
                  size_t count,const OCCurveUpdate *curves,size_t curve_count,
                  const OCAddition *added,size_t num,unsigned *first,uint8_t **output,size_t *length,ClonePlan *clone,size_t capacity,ErasePlan *erase,
                  const OCStyleUpdate *properties,size_t property_count,NewLayers *new_layers){
    if(!output || !length) return 1;
    *output=NULL;
    *length=0;
    if(!path || !bytes || size<128 || size>0x3fffffff || memcmp(bytes,"AC1015",6) ||
       (!count && !curve_count && !num && !clone && !erase && !property_count && !new_layers) || num>10000 || (num && (!added || !first)) || count>100000 || curve_count>100000 ||
       (count && (!updates || !updates[0].handle)) || (curve_count && (!curves || !curves[0].handle))) return 1;
    for(size_t i=1;i<count;i++) if(updates[i-1].handle>=updates[i].handle) return 1;
    for(size_t i=1;i<curve_count;i++) if(curves[i-1].handle>=curves[i].handle) return 1;

    const OCAddition *paths=added;
    size_t path_count=0,vertex_total=0,text_total=0,hatch_total=0,hatches=0,spline_total=0,new_fills=0;
    for(size_t i=0;i<num;i++){
        if(added[i].target){
            if(i!=path_count || (added[i].kind<3 || added[i].kind>11) || (i && added[i-1].target>=added[i].target)) return 1;
            if(added[i].kind==10){
                if(!hatch_budget(added+i,&hatch_total))return 1;
                hatches++;
            }
            // Reserve the full encoded payload as TEXT and ATTRIB may grow
            // beyond the 128-byte per-record allowance, even in mixed edits.
            if(added[i].kind==6 || added[i].kind==8 || added[i].kind==9){
                if(!added[i].value)return 1;
                size_t length=strlen(added[i].value);
                if(!length || length>(added[i].kind==9?16384u:255u))return 1;
                text_total+=length;
                if(text_total>16000000)return 1;
            }
            path_count++;
        }
        if(added[i].kind==12){
            if(!added[i].hatch_color || added[i].parent || !added[i].loops || !added[i].loop_count ||
               added[i].loop_count>512 || !hatch_budget(added+i,&hatch_total))return 1;
            new_fills++;
        }
        if(added[i].kind==11){
            if((added[i].target && added[i].parent) || added[i].spline.count!=added[i].vertex_count || added[i].vertex_count>1024)return 1;
            spline_total+=256;
        }else if(added[i].vertex_count>20000 || (added[i].kind!=3 && added[i].vertex_count))return 1;
        vertex_total+=added[i].vertex_count;
    }
    if(new_fills && (new_fills!=num || count || curve_count || clone || erase))return 1;
    // Copies are checked by encode_new and receive no boundary reactors.
    // Keep additions out of the sorted list of linked replacements.
    int independent=!clone && !erase && !property_count && !new_layers;
    for(size_t i=path_count;independent && i<num;i++)
        if(added[i].kind>3 && added[i].kind!=11)independent=0;
    for(size_t i=0;independent && i<path_count;i++)
        if(added[i].kind!=3 && added[i].kind!=6 && added[i].kind!=8 &&
           added[i].kind!=9 && added[i].kind!=10 && added[i].kind!=11)independent=0;
    if(hatches){
        if(!independent)return 1;
        hatch_total+=25*vertex_total;
    }
    int has_fill=0;
    if(vertex_total>2000000) return 1;
    if(path_count) added+=path_count;
    num-=path_count;
    // Only the contiguous six-section layout without a secondary directory,
    // object free space, or unknown trailing data can be relocated here.
    if(read32(bytes+21)!=6 || record_crc(bytes,79)!=bytes[79]+256*bytes[80]) return 5;
    size_t addr[6],sz[6];
    for(int i=0;i<6;i++){
        const uint8_t *s=bytes+25+9*i;
        addr[i]=read32(s+1);
        sz[i]=read32(s+5);
        if(*s!=i || addr[i]>size || sz[i]>size-addr[i]) return 5;
    }
    const size_t start=addr[1]+sz[1]+4, map=addr[2];
    if(addr[0]!=97 || addr[0]+sz[0]!=addr[1] || start+2>=map || sz[2]<6 ||
       read32(bytes+start-4)!=0xdca || addr[3] || sz[3] ||
       map+sz[2]!=addr[4] || sz[4]!=4 || addr[4]+4!=addr[5] ||
       sz[5]!=123 || addr[5]+sz[5]!=size ||
       record_crc(bytes+start,map-start-2)!=bytes[map-2]+256*bytes[map-1]) return 5;
    Dwg_Data *d=calloc(1,sizeof *d);
    BlockRef *refs=NULL;
    size_t ref_count=0,ref_index=0;
    Record *records=NULL;
    LayerEntry *layers=NULL;
    StyleRecord *styles=NULL;
    size_t styled=0;
    size_t layer_count=0;
    uint8_t *index=NULL,*candidate=NULL;
    int result=5;
    if(!d) return 1;
    if(dwg_read_file(path,d)!=0 || d->header.from_version!=R_2000) goto done;
    Dwg_Object *model=dwg_model_space_object(d);
    if(!model || !d->num_objects || d->num_objects>1000000) goto done;
    size_t total=d->num_objects;
    if(clone && !plan_clone(clone,d,model,capacity)) goto done;
    size_t extra=clone?clone->count:new_layers?new_layers->count:num;
    records=calloc(total+extra,sizeof *records);
    index=malloc(20*(total+extra)+8);
    if(num || property_count || new_layers) layers=calloc(total+extra,sizeof *layers);
    if(!records || !index || ((num || property_count || new_layers) && !layers)) goto done;
    for(size_t i=0;i<total;i++){
        const Dwg_Object *o=&d->object[i];
        if((o->fixedtype>=DWG_TYPE_DIMENSION_ORDINATE && o->fixedtype<=DWG_TYPE_DIMENSION_DIAMETER) ||
           (o->fixedtype==DWG_TYPE_HATCH && !new_fills && !erase && !property_count && !new_layers && !independent) || (o->name && strstr(o->name,"ASSOC"))) { result=3; goto done; }
        if(o->fixedtype==DWG_TYPE_HATCH)has_fill=1;
        if(o->address<2 || o->size>=32768 || o->address>=map) goto done;
        if((num || property_count || new_layers) && o->fixedtype==DWG_TYPE_LAYER){
            if(!o->tio.object || !o->tio.object->tio.LAYER)goto done;
            const char *name=o->tio.object->tio.LAYER->name;
            if(!name || !*name || !o->handle.value || o->handle.value>UINT32_MAX) goto done;
            layers[layer_count++]=(LayerEntry){name,(unsigned)o->handle.value};
        }
        records[i].object=o;
        records[i].handle=o->handle.value;
        records[i].offset=o->address-2;
    }
    if(new_layers && !plan_layers(new_layers,d,layers,layer_count))goto done;
    if(num || property_count){
        qsort(layers,layer_count,sizeof *layers,compare_layer);
        for(size_t i=1;i<layer_count;i++)
            if(!compare_layer(layers+i-1,layers+i)) goto done;
    }
    if(property_count){
        styles=calloc(property_count,sizeof *styles);
        if(!styles || !plan_styles(styles,properties,property_count,layers,layer_count))goto done;
    }
    Dwg_Object *last=NULL;
    size_t visited=0;
    for(Dwg_Object *o=get_first_owned_entity(model);o;o=get_next_owned_entity(model,o)){
        if(++visited>total || o->index>=total || records[o->index].object!=o) goto done;
        records[o->index].model=1;
        last=o;
    }
    if(new_fills && !plan_fills(d,records,added,num,&hatch_total))goto done;
    if(has_fill && (count || curve_count || path_count) &&
       !check_hatch_links(d,records,curves,curve_count,paths,path_count,updates,count))goto done;
    if(erase && !plan_erase(erase,d,model,records)) goto done;
    qsort(records,total,sizeof *records,compare_record);
    if(write_map(index,records,total)!=sz[2] || memcmp(bytes+map,index,sz[2])) goto done;
    for(size_t i=0;i<num;i++) if(added[i].kind==4){
        if(!refs) refs=malloc((total+num)*sizeof *refs);
        const Dwg_Entity_INSERT *r=source_insert(d,added+i);
        if(!refs || !r) goto done;
        refs[ref_count++]=(BlockRef){(unsigned)r->block_header->absolute_ref,0};
    }
    if(clone){
        refs=malloc((total+extra)*sizeof *refs);
        if(!refs) goto done;
        refs[ref_count++]=(BlockRef){clone->definition,0};
        for(size_t i=3;i<extra;i++) if(clone->objects[i]->fixedtype==DWG_TYPE_INSERT){
            unsigned child=(unsigned)clone->objects[i]->tio.entity->tio.INSERT->block_header->absolute_ref;
            refs[ref_count++]=(BlockRef){child,0};
        }
    }
    if(ref_count){
        qsort(refs,ref_count,sizeof *refs,compare_ref);
        size_t wanted=ref_count;
        for(size_t i=0;i<total;i++){
            const Dwg_Object *o=records[i].object;
            if(clone && o->handle.value==clone->reference) continue;
            if(o->fixedtype==DWG_TYPE_MINSERT) goto done;
            if(o->fixedtype!=DWG_TYPE_INSERT) continue;
            const Dwg_Entity_INSERT *r=o->tio.entity->tio.INSERT;
            if(!r || !r->block_header || r->block_header->absolute_ref>UINT32_MAX ||
               o->handle.value>UINT32_MAX) goto done;
            BlockRef key={(unsigned)r->block_header->absolute_ref,0};
            if(bsearch(&key,refs,wanted,sizeof *refs,compare_ref)){
                key.handle=(unsigned)o->handle.value;
                refs[ref_count++]=key;
            }
        }
        size_t j=0;
        for(size_t i=0;i<num;i++) if(added[i].kind==4){
            const Dwg_Entity_INSERT *r=source_insert(d,added+i);
            refs[j++]=(BlockRef){(unsigned)r->block_header->absolute_ref,(unsigned)i};
        }
    }
    candidate=malloc(size+(new_layers?328*extra:0)+16*property_count+(erase?20*erase->count+10:0)+(clone?clone->bytes+128:0)+48*(count+curve_count)+128*num+text_total+hatch_total+spline_total+320*path_count+42*vertex_total+6*ref_count+12);
    if(!candidate) goto done;
    if(new_fills)memset(candidate,0,size+128*num+hatch_total+12);
    memcpy(candidate,bytes,start);
    size_t header_growth=0;
    unsigned seed=0;
    if(new_layers && (!prepare_append(candidate+addr[0],sz[0],bytes+addr[5],d,extra,&seed,&header_growth) ||
                      records[total-1].handle>=seed))goto done;
    if(num && (!last || !model->tio.object->tio.BLOCK_HEADER->last_entity ||
       model->tio.object->tio.BLOCK_HEADER->last_entity->absolute_ref!=last->handle.value ||
       !prepare_append(candidate+addr[0],sz[0],bytes+addr[5],d,num,&seed,&header_growth) ||
       records[total-1].handle>=seed)) goto done;
    if(clone){
        if(!prepare_append(candidate+addr[0],sz[0],bytes+addr[5],d,extra,&seed,&header_growth) ||
           records[total-1].handle>=seed) goto done;
        snprintf(clone->name,sizeof clone->name,"OpenCAD_%X",seed);
        for(size_t i=0;i<total;i++) if(records[i].object->fixedtype==DWG_TYPE_BLOCK_HEADER){
            const char *name=records[i].object->tio.object->tio.BLOCK_HEADER->name;
            if(!name || !strcasecmp(name,clone->name)) goto done;
        }
        refs[0]=(BlockRef){clone->definition,0};
        size_t j=1;
        for(unsigned i=3;i<extra;i++) if(clone->objects[i]->fixedtype==DWG_TYPE_INSERT){
            unsigned child=(unsigned)clone->objects[i]->tio.entity->tio.INSERT->block_header->absolute_ref;
            refs[j++]=(BlockRef){child,seed+i};
        }
    }
    if(ref_count){
        size_t j=0;
        for(size_t i=0;i<num;i++) if(added[i].kind==4) refs[j++].handle+=seed;
        qsort(refs,ref_count,sizeof *refs,compare_ref);
    }
    if(header_growth){
        memcpy(candidate+addr[1]+header_growth,bytes+addr[1],start-addr[1]);
        write32(candidate+30,sz[0]+header_growth);
        write32(candidate+35,addr[1]+header_growth);
    }
    const size_t new_start=start+header_growth;
    size_t cursor=start,pos=new_start,found=0,paths_found=0;
    for(size_t i=0;i<total;i++){
        const Dwg_Object *o=records[i].object;
        size_t record_size=o->size+4;
        if(records[i].offset!=cursor || cursor>map-2 || record_size>map-2-cursor ||
           (size_t)(bytes[cursor]+256*bytes[cursor+1])!=o->size ||
           record_crc(bytes+cursor,record_size-2)!=bytes[cursor+record_size-2]+256*bytes[cursor+record_size-1]) goto done;
        if(records[i].erase){
            cursor+=record_size;
            continue;
        }
        memcpy(candidate+pos,bytes+cursor,record_size);
        records[i].offset=pos;
        if(records[i].repair){
            size_t n=0;
            if(!erase || !repair_links(candidate+pos,bytes+cursor+2,records+i,o==model,&n)) goto done;
            cursor+=record_size;
            pos+=n+4;
            continue;
        }
        size_t growth=0;
        OCLineUpdate key={.handle=o->handle.value};
        OCCurveUpdate ck={.handle=o->handle.value};
        const OCCurveUpdate *curve=curve_count?bsearch(&ck,curves,curve_count,sizeof *curves,compare_curve):NULL;
        const OCLineUpdate *line=count?bsearch(&key,updates,count,sizeof *updates,compare_update):NULL;
        OCAddition pk={.target=o->handle.value};
        const OCAddition *shape=path_count?bsearch(&pk,paths,path_count,sizeof *paths,compare_path):NULL;
        Dwg_Object local=*o;
        if(new_layers && o->handle.value==new_layers->control){
            if(!extend_layers(candidate+pos,bytes+cursor+2,&local,seed,new_layers->count))goto done;
        }else if(property_count){
            StyleRecord key={.handle=o->handle.value};
            const StyleRecord *style=bsearch(&key,styles,property_count,sizeof *styles,compare_style);
            if(style){
                if(style->table){
                    if(!patch_layer_style(candidate+pos,bytes+cursor+2,&local,style))goto done;
                }else if(!records[i].model || !patch_object_style(d,candidate+pos,bytes+cursor+2,&local,style))goto done;
                styled++;
            }
        }else if(ref_index<ref_count && refs[ref_index].definition==o->handle.value){
            size_t begin=ref_index;
            while(ref_index<ref_count && refs[ref_index].definition==o->handle.value) ref_index++;
            unsigned removed=0;
            if(clone && o->handle.value==clone->definition){ begin++; removed=clone->reference; }
            if(shape || curve || line || o==model ||
               !update_refs(candidate+pos,bytes+cursor+2,&local,refs+begin,ref_index-begin,seed,removed)) goto done;
        } else if(clone && o->handle.value==clone->control){
            if(!extend_table(candidate+pos,&local,seed)) goto done;
        } else if(clone && o->handle.value==clone->reference){
            if(!redirect_insert(candidate+pos,&local,clone->definition,seed)) goto done;
        } else if(shape){
            if(curve || line) goto done;
            if(shape->kind==11){
                if(!records[i].model || !replace_spline(candidate+pos,bytes+cursor+2,&local,shape))goto done;
            } else if(shape->kind==10){
                if(!records[i].model || !replace_hatch(candidate+pos,bytes+cursor+2,&local,shape,curves,curve_count,paths,path_count))goto done;
            } else if(shape->kind==9){
                if(!records[i].model || !replace_mtext(candidate+pos,bytes+cursor+2,&local,shape)) goto done;
            } else if(shape->kind==7){
                if(!records[i].model || !trim_circle(candidate+pos,bytes+cursor+2,&local,shape)) goto done;
            } else if(shape->kind==6 || shape->kind==8){
                if(shape->kind==8 && !records[i].model) goto done;
                if(!replace_text(candidate+pos,bytes+cursor+2,&local,shape)) goto done;
            } else if(shape->kind==5){
                if(records[i].model || !patch_member(candidate+pos,record_size,d,&local,shape,&growth)) goto done;
            } else if(shape->kind==4){
                if(!replace_insert(candidate+pos,bytes+cursor+2,&local,shape,records[i].model)) goto done;
            } else if(!records[i].model || !replace_path(candidate+pos,bytes+cursor+2,&local,shape,records[i].linked)) goto done;
            paths_found++;
        } else if(curve || line){
            if(!records[i].model || (curve && line) || ++found>count+curve_count) goto done;
            local.address=2;
            if(curve){
                if(!patch_curve(candidate+pos,record_size,&local,curve,&growth,records[i].linked)) goto done;
            } else if(o->fixedtype!=DWG_TYPE_LINE || !patch(candidate+pos,record_size,&local,line,&growth)) goto done;
        }
        if(num && o==model && !replace_last(candidate+pos+2,model,seed+(unsigned)num-1,&growth)) goto done;
        if(num && o==last){
            if(!link_next(candidate+pos+2,&local,&growth,seed)) goto done;
        }
        if(records[i].fill_index && !attach_fill(candidate+pos,&local,&growth,seed+records[i].fill_index-1))goto done;
        cursor+=record_size;
        pos+=local.size+4+growth;
    }
    if(ref_index!=ref_count || found!=count+curve_count || cursor!=map-2 || paths_found!=path_count || styled!=property_count || (!property_count && !erase && !clone && !path_count && !has_fill && pos<=cursor)) goto done;
    if(erase){
        size_t kept=0;
        for(size_t i=0;i<total;i++) if(!records[i].erase) records[kept++]=records[i];
        if(kept+erase->count!=total) goto done;
        total=kept;
    }
    for(unsigned i=0;i<num;i++){
        unsigned id=seed+i;
        records[total+i].handle=id;
        records[total+i].offset=pos;
        LayerEntry key={.name=added[i].layer};
        if(!key.name) goto done;
        const LayerEntry *layer=bsearch(&key,layers,layer_count,sizeof *layers,compare_layer);
        if(!layer) goto done;
        unsigned prev=i?id-1:(unsigned)last->handle.value,next=i+1<num?id+1:0;
        size_t added_size=new_fills?encode_fill(candidate+pos,d,added+i,id,prev,next,layer->handle):
                                    encode_new(candidate+pos,d,bytes,added+i,id,prev,next,layer->handle);
        if(!added_size) goto done;
        pos+=added_size;
    }
    if(new_layers) for(unsigned i=0;i<extra;i++){
        records[total+i].handle=seed+i;
        records[total+i].offset=pos;
        size_t written=new_layer_record(candidate+pos,new_layers,i,seed+i);
        if(!written)goto done;
        pos+=written;
    }
    if(clone) for(unsigned i=0;i<extra;i++){
        records[total+i].handle=seed+i;
        records[total+i].offset=pos;
        size_t written=clone_record(candidate+pos,bytes,clone,i,seed);
        if(!written) goto done;
        pos+=written;
    }
    total+=extra;
    write_crc(candidate+new_start,pos-new_start,0);
    pos+=2;
    size_t new_size=write_map(index,records,total);
    if(!new_size) goto done;
    size_t tail=size-addr[4], final_size=pos+new_size+tail;
    uint8_t *resized=realloc(candidate,final_size);
    if(!resized) goto done;
    candidate=resized;
    memcpy(candidate+pos,index,new_size);
    memcpy(candidate+pos+new_size,bytes+addr[4],tail);
    if(extra){
        *first=seed;
        write32(candidate+pos+new_size+4+79,seed+extra+1);
    }
    write32(candidate+44,pos);
    write32(candidate+48,new_size);
    write32(candidate+62,pos+new_size);
    write32(candidate+71,pos+new_size+4);
    write_crc(candidate,79,0);
    *output=candidate;
    *length=final_size;
    candidate=NULL;
    result=0;
done:
    free(candidate);
    free(index);
    free(refs);
    free(styles);
    free(layers);
    free(records);
    dwg_free(d);
    free(d);
    return result;
}

int oc_append_dwg(const char *path,const uint8_t *bytes,size_t size,const OCLineUpdate *updates,
                  size_t count,const OCCurveUpdate *curves,size_t curve_count,
                  const OCAddition *added,size_t num,unsigned *first,uint8_t **output,size_t *length){
    return repack(path,bytes,size,updates,count,curves,curve_count,added,num,first,output,length,NULL,0,NULL,NULL,0,NULL);
}
int oc_create_layers_dwg(const char *path,const uint8_t *bytes,size_t size,
                         const OCStyleUpdate *items,size_t count,uint8_t **output,size_t *length){
    if(!items || !count || count>4096)return 1;
    unsigned first=0;
    NewLayers plan={.items=items,.count=(unsigned)count};
    return repack(path,bytes,size,NULL,0,NULL,0,NULL,0,&first,output,length,NULL,0,NULL,NULL,0,&plan);
}
int oc_style_dwg(const char *path,const uint8_t *bytes,size_t size,
                 const OCStyleUpdate *items,size_t count,uint8_t **output,size_t *length){
    if(!items || !count || count>10000)return 1;
    return repack(path,bytes,size,NULL,0,NULL,0,NULL,0,NULL,output,length,NULL,0,NULL,items,count,NULL);
}
int oc_erase_dwg(const char *path,const uint8_t *bytes,size_t size,
                 const OCRemoval *items,size_t count,uint8_t **output,size_t *length){
    if(!items || !count || count>10000) return 1;
    ErasePlan plan={.items=items,.count=count};
    int status=repack(path,bytes,size,NULL,0,NULL,0,NULL,0,NULL,output,length,NULL,0,&plan,NULL,0,NULL);
    free(plan.allowed);
    return status;
}
int oc_clone_dwg(const char *path,const uint8_t *bytes,size_t size,unsigned reference,
                 unsigned definition,OCBlockPart *parts,size_t capacity,size_t *used,
                 unsigned *first,uint8_t **output,size_t *length){
    if(!reference || !definition || !parts || !used || !first || !capacity || capacity>10000) return 1;
    ClonePlan c={.reference=reference,.definition=definition,.parts=parts};
    int status=repack(path,bytes,size,NULL,0,NULL,0,NULL,0,first,output,length,&c,capacity,NULL,NULL,0,NULL);
    *used=status?0:c.count-3;
    free(c.objects);
    return status;
}

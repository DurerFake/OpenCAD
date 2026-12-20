#include "OpenCAD.h"
#include <dwg.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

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
// A bit-double stores 0 and 1 as short tags, other values as raw doubles.
// Reallocate the available raw slots only within this object's geometry.
static int patch_curve(uint8_t *data,size_t size,const Dwg_Object *o,const OCCurveUpdate *change,size_t *growth){
    int arc=change->arc;
    if(o->fixedtype!=(arc?DWG_TYPE_ARC:DWG_TYPE_CIRCLE)) return 0;
    Dwg_Object_Entity *e=o->tio.entity;
    if(!e || e->num_reactors || e->num_eed || (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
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
           o->fixedtype==DWG_TYPE_HATCH || (o->name && strstr(o->name,"ASSOC"))) goto finish;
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
            if(update || !patch_curve(bytes,size,o,curve,NULL)) goto finish;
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
    int model;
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
        const uint64_t id=records[i].object->handle.value;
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

int oc_repack_dwg(const char *path,const uint8_t *bytes,size_t size,const OCLineUpdate *updates,
                  size_t count,const OCCurveUpdate *curves,size_t curve_count,uint8_t **output,size_t *length){
    if(!output || !length) return 1;
    *output=NULL;
    *length=0;
    if(!path || !bytes || size<128 || size>0x3fffffff || memcmp(bytes,"AC1015",6) ||
       (!count && !curve_count) || count>100000 || curve_count>100000 ||
       (count && (!updates || !updates[0].handle)) || (curve_count && (!curves || !curves[0].handle))) return 1;
    for(size_t i=1;i<count;i++) if(updates[i-1].handle>=updates[i].handle) return 1;
    for(size_t i=1;i<curve_count;i++) if(curves[i-1].handle>=curves[i].handle) return 1;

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
    Record *records=NULL;
    uint8_t *index=NULL,*candidate=NULL;
    int result=5;
    if(!d) return 1;
    if(dwg_read_file(path,d)!=0 || d->header.from_version!=R_2000) goto done;
    Dwg_Object *model=dwg_model_space_object(d);
    if(!model || !d->num_objects || d->num_objects>1000000) goto done;
    size_t total=d->num_objects;
    records=calloc(total,sizeof *records);
    index=malloc(20*total+8);
    if(!records || !index) goto done;
    for(size_t i=0;i<total;i++){
        const Dwg_Object *o=&d->object[i];
        if((o->fixedtype>=DWG_TYPE_DIMENSION_ORDINATE && o->fixedtype<=DWG_TYPE_DIMENSION_DIAMETER) ||
           o->fixedtype==DWG_TYPE_HATCH || (o->name && strstr(o->name,"ASSOC"))) { result=3; goto done; }
        if(o->address<2 || o->size>=32768 || o->address>=map) goto done;
        records[i].object=o;
        records[i].offset=o->address-2;
    }
    size_t visited=0;
    for(Dwg_Object *o=get_first_owned_entity(model);o;o=get_next_owned_entity(model,o)){
        if(++visited>total || o->index>=total || records[o->index].object!=o) goto done;
        records[o->index].model=1;
    }
    qsort(records,total,sizeof *records,compare_record);
    if(write_map(index,records,total)!=sz[2] || memcmp(bytes+map,index,sz[2])) goto done;
    candidate=malloc(size+48*(count+curve_count));
    if(!candidate) goto done;
    memcpy(candidate,bytes,start);
    size_t cursor=start,pos=start,found=0;
    for(size_t i=0;i<total;i++){
        const Dwg_Object *o=records[i].object;
        size_t record_size=o->size+4;
        if(records[i].offset!=cursor || cursor>map-2 || record_size>map-2-cursor ||
           (size_t)(bytes[cursor]+256*bytes[cursor+1])!=o->size ||
           record_crc(bytes+cursor,record_size-2)!=bytes[cursor+record_size-2]+256*bytes[cursor+record_size-1]) goto done;
        memcpy(candidate+pos,bytes+cursor,record_size);
        records[i].offset=pos;
        size_t growth=0;
        OCLineUpdate key={.handle=o->handle.value};
        OCCurveUpdate ck={.handle=o->handle.value};
        const OCCurveUpdate *curve=curve_count?bsearch(&ck,curves,curve_count,sizeof *curves,compare_curve):NULL;
        const OCLineUpdate *line=count?bsearch(&key,updates,count,sizeof *updates,compare_update):NULL;
        if(curve || line){
            if(!records[i].model || (curve && line) || ++found>count+curve_count) goto done;
            Dwg_Object local=*o;
            local.address=2;
            if(curve){
                if(!patch_curve(candidate+pos,record_size,&local,curve,&growth)) goto done;
            } else if(o->fixedtype!=DWG_TYPE_LINE || !patch(candidate+pos,record_size,&local,line,&growth)) goto done;
        }
        cursor+=record_size;
        pos+=record_size+growth;
    }
    if(found!=count+curve_count || cursor!=map-2 || pos<=cursor) goto done;
    write_crc(candidate+start,pos-start,0);
    pos+=2;
    size_t new_size=write_map(index,records,total);
    if(!new_size) goto done;
    size_t tail=size-addr[4], final_size=pos+new_size+tail;
    uint8_t *resized=realloc(candidate,final_size);
    if(!resized) goto done;
    candidate=resized;
    memcpy(candidate+pos,index,new_size);
    memcpy(candidate+pos+new_size,bytes+addr[4],tail);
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
    free(records);
    dwg_free(d);
    free(d);
    return result;
}

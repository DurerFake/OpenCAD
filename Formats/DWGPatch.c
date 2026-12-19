#include "OpenCAD.h"
#include <dwg.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// AC1015 stores uncompressed object records with an independent CRC16.
// Do not move object boundaries or rewrite the rest of the database.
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
static int patch(uint8_t *data,size_t size,const Dwg_Object *o,const OCLineUpdate *change){
    Dwg_Object_Entity *e=o->tio.entity;
    if(!e || !e->tio.LINE || e->num_reactors || e->num_eed ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    const Dwg_Entity_LINE *l=e->tio.LINE;
    OCPoint a=change->a,b=change->b;
    if(!l->z_is_zero || l->thickness || l->extrusion.x || l->extrusion.y || l->extrusion.z!=1 ||
       a.z!=0 || b.z!=0 || !isfinite(a.x+a.y+b.x+b.y) || (a.x==b.x && a.y==b.y)) return 0;
    const size_t addr=o->address,n=o->size;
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
        if(!fits(x,a.x,b.x) || !fits(y,a.y,b.y)) return 0;
    }
    pos=flag+1;
    axis(p,&pos,a.x,b.x,x);
    axis(p,&pos,a.y,b.y,y);
    uint16_t crc=record_crc(p-2,n+2);
    p[n]=(uint8_t)crc;
    p[n+1]=(uint8_t)(crc>>8);
    return 1;
}
static int compare_update(const void *a,const void *b){
    uint64_t x=((const OCLineUpdate*)a)->handle,y=((const OCLineUpdate*)b)->handle;
    return (x>y)-(x<y);
}
int oc_patch_dwg(const char *path,uint8_t *bytes,size_t size,const OCLineUpdate *updates,size_t count){
    if(!path || !bytes || size<6 || memcmp(bytes,"AC1015",6) || !updates ||
       !count || count>100000 || !updates[0].handle) return 1;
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
        const OCLineUpdate *update=bsearch(&key,updates,count,sizeof *updates,compare_update);
        if(!update) continue;
        if(o->fixedtype!=DWG_TYPE_LINE || !patch(bytes,size,o,update)) goto finish;
        found++;
    }
    if(found==count) result=0;
finish:
    dwg_free(d);
    free(d);
    return result;
}

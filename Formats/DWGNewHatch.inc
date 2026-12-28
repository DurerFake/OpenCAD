// Second-pass R2000 append. Read geometry from the actual output records,
// not the preview. Each boundary can acquire exactly one new reactor.
static int plan_fills(Dwg_Data *d,Record *records,const OCAddition *added,size_t num,size_t *total){
    for(unsigned i=0;i<num;i++){
        const OCAddition *a=added+i;
        size_t bytes=128;
        if(!isfinite(a->a.z) || !hatch_budget(a,&bytes))return 0;
        for(unsigned j=0;j<a->loop_count;j++){
            uint64_t id=a->loops[j];
            if(!id || id>UINT32_MAX)return 0;
            Dwg_Object *o=dwg_resolve_handle(d,id);
            if(!o || o->index>=d->num_objects || records[o->index].object!=o ||
               !records[o->index].model || records[o->index].fill_index ||
               o->supertype!=DWG_SUPERTYPE_ENTITY || o->num_unknown_bits || o->num_unknown_rest)return 0;
            const Dwg_Object_Entity *e=o->tio.entity;
            if(!e || e->num_reactors || e->num_eed || e->entmode!=2 || e->invisible ||
               (e->xdicobjhandle && e->xdicobjhandle->absolute_ref))return 0;
            records[o->index].fill_index=i+1;
            // Includes the path header, reference and reverse reactor growth.
            bytes+=80;
            if(o->fixedtype==DWG_TYPE_CIRCLE){
                const Dwg_Entity_CIRCLE *c=e->tio.CIRCLE;
                if(!c || c->center.z!=a->a.z || !(c->radius>0) || c->thickness ||
                   !isfinite(c->center.x+c->center.y+c->radius) ||
                   c->extrusion.x || c->extrusion.y || c->extrusion.z!=1)return 0;
            }else if(o->fixedtype==DWG_TYPE_LWPOLYLINE){
                const Dwg_Entity_LWPOLYLINE *v=e->tio.LWPOLYLINE;
                if(!v || !(v->flag&512) || (v->flag&~(512|256|32|16|8|4)) || v->thickness ||
                   v->elevation!=a->a.z || !v->points || v->num_points<2 || v->num_points>2000 ||
                   (v->num_bulges && (!v->bulges || v->num_bulges>v->num_points)))return 0;
                bytes+=25*v->num_points;
            }else return 0;
        }
        if(bytes>=32768 || *total+bytes>16000000)return 0;
        *total+=bytes;
    }
    return 1;
}

// After any last-entity link expansion, insert BL(1) in place of BL(0)
// and put a soft pointer first in the existing handle stream.
static int attach_fill(uint8_t *record,const Dwg_Object *o,size_t *growth,unsigned id){
    uint8_t *p=record+2;
    size_t n=o->size+*growth,flags=50+8*o->handle.size;
    size_t extra=2+handle_bytes(id);
    if(n+extra>=32768 || flags+8>=o->bitsize || o->hdlpos!=o->bitsize ||
       o->bitsize+8>n*8 || bits(p,flags,7)!=0x4a || bits(p,o->bitsize,8)!=0x30)return 0;
    memset(p+n,0,extra);
    for(size_t k=n*8;k>o->bitsize;k--)put(p,k-1+extra*8,1,bits(p,k-1,1));
    for(size_t k=o->bitsize;k>flags+7;k--)put(p,k-1+8,1,bits(p,k-1,1));
    size_t at=flags+5;
    emit_count(p,&at,1);
    at=o->bitsize+8;
    for(unsigned j=0;j<4;j++)put(p,10+8*j,8,(unsigned)(at>>(8*j)));
    emit_handle(p,&at,4,id);
    n+=extra;
    record[0]=(uint8_t)n;
    record[1]=(uint8_t)(n>>8);
    write_crc(record,n+2,0);
    *growth+=extra;
    return 1;
}

// plan_fills bounds each full record (including CRC) before allocation.
static size_t encode_fill(uint8_t *record,Dwg_Data *d,const OCAddition *a,
                          unsigned id,unsigned prev,unsigned next,unsigned layer){
    uint8_t *p=record+2;
    size_t pos=0;
    emit(p,&pos,10,0x14e);
    pos+=32;
    emit_handle(p,&pos,0,id);
    emit(p,&pos,8,0x94);
    if(a->hatch_color==256)emit(p,&pos,2,3);
    else hatch_bs(p,&pos,a->hatch_color);
    emit(p,&pos,16,0x421d);
    emit_bd(p,&pos,a->a.z);
    emit_bd(p,&pos,0); emit_bd(p,&pos,0); emit_bd(p,&pos,1);
    const char *name=a->rows?"OPENCAD":"SOLID";
    hatch_bs(p,&pos,(unsigned)strlen(name));
    while(*name)emit(p,&pos,8,*name++);
    emit(p,&pos,1,!a->rows);
    emit(p,&pos,1,1);
    hatch_bl(p,&pos,a->loop_count);
    for(unsigned j=0;j<a->loop_count;j++){
        unsigned role=a->roles?a->roles[j]:(j?0:1);
        Dwg_Object *o=dwg_resolve_handle(d,a->loops[j]);
        if(!o || !o->tio.entity)return 0;
        if(o->fixedtype==DWG_TYPE_CIRCLE){
            const Dwg_Entity_CIRCLE *c=o->tio.entity->tio.CIRCLE;
            hatch_bl(p,&pos,role);
            hatch_bl(p,&pos,1);
            emit(p,&pos,8,2);
            emit_double(p,&pos,c->center.x); emit_double(p,&pos,c->center.y);
            emit_bd(p,&pos,c->radius);
            emit_bd(p,&pos,0); emit_bd(p,&pos,2*acos(-1.));
            emit(p,&pos,1,1);
        }else{
            const Dwg_Entity_LWPOLYLINE *v=o->tio.entity->tio.LWPOLYLINE;
            hatch_bl(p,&pos,role|2);
            emit(p,&pos,1,v->num_bulges!=0);
            emit(p,&pos,1,1);
            hatch_bl(p,&pos,v->num_points);
            for(unsigned k=0;k<v->num_points;k++){
                double x=v->points[k].x,y=v->points[k].y,b=k<v->num_bulges?v->bulges[k]:0;
                if(!isfinite(x+y+b))return 0;
                emit_double(p,&pos,x); emit_double(p,&pos,y);
                if(v->num_bulges)emit_bd(p,&pos,b);
            }
        }
        hatch_bl(p,&pos,1);
    }
    hatch_bs(p,&pos,a->hatch_mode?a->hatch_mode-1:0);
    hatch_bs(p,&pos,a->rows?2:1);
    if(a->rows){
        emit_bd(p,&pos,0); emit_bd(p,&pos,1); emit(p,&pos,1,0);
        hatch_bs(p,&pos,a->rows);
        for(unsigned i=0;i<a->rows;i++)hatch_row(p,&pos,a->pattern+i);
    }
    hatch_bl(p,&pos,0);
    for(unsigned j=0;j<4;j++)put(p,10+8*j,8,(unsigned)(pos>>(8*j)));
    emit(p,&pos,8,0x30);
    emit_handle(p,&pos,4,prev);
    emit_handle(p,&pos,4,next);
    emit_handle(p,&pos,5,layer);
    for(unsigned j=0;j<a->loop_count;j++)emit_handle(p,&pos,4,(unsigned)a->loops[j]);
    while(pos%8)emit(p,&pos,1,1);
    size_t n=pos/8;
    if(n>=32768)return 0;
    record[0]=(uint8_t)n;
    record[1]=(uint8_t)(n>>8);
    write_crc(record,n+2,0);
    return n+4;
}

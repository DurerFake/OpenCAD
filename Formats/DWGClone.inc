// Included by DWGPatch.c. Clone one definition for one INSERT at a time.
// Every cloned entity has explicit new owner and neighbour handles.
typedef struct {
    unsigned reference,definition,control;
    size_t count,bytes;
    const Dwg_Object **objects;
    OCBlockPart *parts;
    char name[32];
} ClonePlan;

static int plan_clone(ClonePlan *c,Dwg_Data *d,const Dwg_Object *model,size_t capacity){
    Dwg_Object *ref=dwg_resolve_handle(d,c->reference);
    if(!ref || ref->fixedtype!=DWG_TYPE_INSERT || !ref->tio.entity) return 0;
    Dwg_Object_Entity *e=ref->tio.entity;
    Dwg_Entity_INSERT *r=e->tio.INSERT;
    if(!r || !r->block_header || r->block_header->absolute_ref!=c->definition ||
       r->has_attribs || e->num_reactors || e->num_eed || e->entmode==1 ||
       (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
    Dwg_Object *o=dwg_resolve_handle(d,c->definition);
    if(!o || o==model || o->fixedtype!=DWG_TYPE_BLOCK_HEADER || !o->tio.object) return 0;
    Dwg_Object_Object *obj=o->tio.object;
    Dwg_Object_BLOCK_HEADER *b=obj->tio.BLOCK_HEADER;
    if(!b || b->anonymous || b->hasattrs || b->blkisxref || b->xrefoverlaid ||
       b->preview_size || (b->description && *b->description) || !b->name || !*b->name ||
       strlen(b->name)>255 || !b->layout || b->layout->absolute_ref ||
       !b->block_entity || !b->endblk_entity || !obj->ownerhandle ||
       obj->ownerhandle->absolute_ref>UINT32_MAX || obj->num_eed || obj->num_reactors ||
       (obj->xdicobjhandle && obj->xdicobjhandle->absolute_ref)) return 0;
    c->control=(unsigned)obj->ownerhandle->absolute_ref;
    Dwg_Object *table=dwg_resolve_handle(d,c->control);
    if(!table || table->fixedtype!=DWG_TYPE_BLOCK_CONTROL) return 0;
    c->objects=calloc(capacity+3,sizeof *c->objects);
    if(!c->objects) return 0;
    c->objects[0]=o;
    c->objects[1]=dwg_resolve_handle(d,b->block_entity->absolute_ref);
    c->objects[2]=dwg_resolve_handle(d,b->endblk_entity->absolute_ref);
    if(!c->objects[1] || c->objects[1]->fixedtype!=DWG_TYPE_BLOCK ||
       !c->objects[2] || c->objects[2]->fixedtype!=DWG_TYPE_ENDBLK) return 0;
    c->count=3;
    for(Dwg_Object *m=get_first_owned_entity(o);m;m=get_next_owned_entity(o,m)){
        if(c->count>=capacity+3) return 0;
        switch(m->fixedtype){
            case DWG_TYPE_LINE: case DWG_TYPE_ARC: case DWG_TYPE_CIRCLE:
            case DWG_TYPE_ELLIPSE: case DWG_TYPE_LWPOLYLINE: case DWG_TYPE__3DFACE:
            case DWG_TYPE_INSERT: break;
            default:return 0;
        }
        c->objects[c->count++]=m;
    }
    if(c->count==3 || !b->first_entity || !b->last_entity ||
       b->first_entity->absolute_ref!=c->objects[3]->handle.value ||
       b->last_entity->absolute_ref!=c->objects[c->count-1]->handle.value) return 0;
    for(size_t i=0;i<c->count;i++){
        const Dwg_Object *m=c->objects[i];
        if(!m->handle.value || m->handle.value>UINT32_MAX || m->size>=32768 ||
           m->bitsize!=m->hdlpos || m->bitsize>m->size*8 || m->common_size+10>m->bitsize) return 0;
        c->bytes+=m->size+128;
        if(c->bytes>64000000) return 0;
        if(!i) continue;
        const Dwg_Object_Entity *ent=m->tio.entity;
        if(!ent || ent->entmode || ent->num_reactors || ent->num_eed ||
           !ent->ownerhandle || ent->ownerhandle->absolute_ref!=c->definition ||
           !ent->layer || ent->layer->absolute_ref>UINT32_MAX ||
           (ent->xdicobjhandle && ent->xdicobjhandle->absolute_ref)) return 0;
        if(m->fixedtype==DWG_TYPE_INSERT){
            const Dwg_Entity_INSERT *child=ent->tio.INSERT;
            if(!child || child->has_attribs || !child->block_header ||
               child->block_header->absolute_ref>UINT32_MAX ||
               child->block_header->absolute_ref==c->definition) return 0;
        }
    }
    return 1;
}

static size_t close_clone(uint8_t *record,size_t body,size_t pos){
    uint8_t *p=record+2;
    for(unsigned k=0;k<4;k++) put(p,10+8*k,8,(unsigned)(body>>(8*k)));
    while(pos%8) emit(p,&pos,1,1);
    size_t n=pos/8;
    if(n>=32768) return 0;
    record[0]=(uint8_t)n;
    record[1]=(uint8_t)(n>>8);
    write_crc(record,n+2,0);
    return n+4;
}

static int extend_table(uint8_t *record,Dwg_Object *o,unsigned seed){
    if(o->fixedtype!=DWG_TYPE_BLOCK_CONTROL || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || o->bitsize!=o->common_size+20) return 0;
    const Dwg_Object_BLOCK_CONTROL *b=o->tio.object->tio.BLOCK_CONTROL;
    if(!b || !b->num_entries || b->num_entries>=255 || !b->entries ||
       !b->model_space || !b->paper_space) return 0;
    uint8_t *p=record+2;
    size_t pos=o->bitsize;
    if(bits(p,pos-10,10)!=256+b->num_entries ||
       !match_handle(p,&pos,o->size*8,4,0) || !match_handle(p,&pos,o->size*8,3,0)) return 0;
    for(unsigned j=0;j<b->num_entries;j++)
        if(!b->entries[j] || !match_handle(p,&pos,o->size*8,2,b->entries[j]->absolute_ref)) return 0;
    size_t tail=pos;
    if(!match_handle(p,&tail,o->size*8,3,b->model_space->absolute_ref) ||
       !match_handle(p,&tail,o->size*8,3,b->paper_space->absolute_ref) || o->size*8-tail>=8) return 0;
    put(p,o->bitsize-8,8,b->num_entries+1);
    emit_handle(p,&pos,2,seed);
    emit_handle(p,&pos,3,(unsigned)b->model_space->absolute_ref);
    emit_handle(p,&pos,3,(unsigned)b->paper_space->absolute_ref);
    size_t size=close_clone(record,o->bitsize,pos);
    if(!size) return 0;
    o->size=(unsigned)(size-4);
    return 1;
}

static int redirect_insert(uint8_t *record,Dwg_Object *o,unsigned from,unsigned to){
    if(o->fixedtype!=DWG_TYPE_INSERT || o->bitsize>o->size*8 || o->bitsize!=o->hdlpos) return 0;
    size_t end=o->size*8,pos=o->bitsize;
    uint8_t *p=record+2;
    while(pos+8<=end){
        size_t next=pos+8+8*bits(p,pos+4,4);
        if(next>end) return 0;
        if(end-next<8) break;
        pos=next;
    }
    size_t tail=pos;
    if(!match_handle(p,&tail,end,5,from) || end-tail>=8) return 0;
    emit_handle(p,&pos,5,to);
    size_t size=close_clone(record,o->bitsize,pos);
    if(!size) return 0;
    o->size=(unsigned)(size-4);
    return 1;
}

static size_t clone_record(uint8_t *record,const uint8_t *bytes,const ClonePlan *c,size_t i,unsigned seed){
    const Dwg_Object *o=c->objects[i];
    const uint8_t *old=bytes+o->address;
    uint8_t *p=record+2;
    size_t at=42,pos=42;
    if(!match_handle(old,&at,o->bitsize,0,o->handle.value)) return 0;
    put(p,0,10,bits(old,0,10));
    emit_handle(p,&pos,0,seed+(unsigned)i);
    size_t data=10+o->common_size;
    if(data<at || data-at!=(i?26:4)) return 0;
    for(;at<data;at++) emit(p,&pos,1,bits(old,at,1));
    if(i) put(p,pos-19,1,0); // emit explicit prev and next handles
    if(i<=1){
        const Dwg_Object_BLOCK_HEADER *b=c->objects[0]->tio.object->tio.BLOCK_HEADER;
        size_t len=strlen(b->name);
        if(at+10+8*len>o->bitsize || bits(old,at,10)!=256+len) return 0;
        at+=10;
        for(size_t j=0;j<len;j++,at+=8) if(bits(old,at,8)!=(unsigned char)b->name[j]) return 0;
        emit(p,&pos,10,256+(unsigned)strlen(c->name));
        for(const char *s=c->name;*s;s++) emit(p,&pos,8,(unsigned char)*s);
        if(i==1 && at!=o->bitsize) return 0;
        if(!i){
            if(b->num_inserts>10000 || at+12+8*b->num_inserts>o->bitsize ||
               bits(old,o->bitsize-12,12)!=10) return 0;
            size_t marker=o->bitsize-12-8*b->num_inserts;
            for(;at<marker;at++) emit(p,&pos,1,bits(old,at,1));
            emit(p,&pos,8,1);
            emit(p,&pos,12,10);
        }
    } else for(;at<o->bitsize;at++) emit(p,&pos,1,bits(old,at,1));
    size_t body=pos;
    if(!i){
        emit_handle(p,&pos,4,c->control);
        emit_handle(p,&pos,3,0);
        emit_handle(p,&pos,5,0);
        emit_handle(p,&pos,3,seed+1);
        emit_handle(p,&pos,4,seed+3);
        emit_handle(p,&pos,4,seed+(unsigned)c->count-1);
        emit_handle(p,&pos,3,seed+2);
        emit_handle(p,&pos,4,c->reference);
        emit_handle(p,&pos,5,0);
    } else {
        const Dwg_Object_Entity *e=o->tio.entity;
        if(e->ltype_flags==3 || e->plotstyle_flags==3) return 0;
        emit_handle(p,&pos,4,seed);
        emit_handle(p,&pos,3,0);
        emit_handle(p,&pos,4,i>3?seed+(unsigned)i-1:0);
        emit_handle(p,&pos,4,i>=3 && i+1<c->count?seed+(unsigned)i+1:0);
        emit_handle(p,&pos,5,(unsigned)e->layer->absolute_ref);
        if(o->fixedtype==DWG_TYPE_INSERT)
            emit_handle(p,&pos,5,(unsigned)e->tio.INSERT->block_header->absolute_ref);
        if(i>=3) c->parts[i-3]=(OCBlockPart){o->handle.value,seed+(unsigned)i};
    }
    return close_clone(record,body,pos);
}

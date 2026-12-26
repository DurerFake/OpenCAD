// R2000 stores model-space order as a doubly linked list. Interior links
// may be implicit (handle +/- 1). Only the two surviving neighbours of
// each deleted run need to become explicit. Never recycle a handle.
typedef struct {
    const OCRemoval *items;
    size_t count;
    const Dwg_Object_Ref **allowed;
} ErasePlan;

static int compare_removal(const void *a,const void *b){
    uint64_t x=((const OCRemoval*)a)->handle,y=((const OCRemoval*)b)->handle;
    return (x>y)-(x<y);
}
static const OCRemoval *removal(const ErasePlan *plan,uint64_t handle){
    OCRemoval key={.handle=handle};
    return bsearch(&key,plan->items,plan->count,sizeof key,compare_removal);
}
static int allow_link(ErasePlan *plan,const Dwg_Object_Ref *ref){
    if(!ref || !ref->absolute_ref) return 1;
    const OCRemoval *item=removal(plan,ref->absolute_ref);
    if(!item) return 1;
    size_t i=2*(size_t)(item-plan->items);
    if(plan->allowed[i]) i++;
    if(plan->allowed[i]) return 0;
    plan->allowed[i]=ref;
    return 1;
}
static int plan_erase(ErasePlan *plan,Dwg_Data *d,Dwg_Object *model,Record *records){
    const Dwg_Object_BLOCK_HEADER *b=model->tio.object->tio.BLOCK_HEADER;
    if(!b || !b->first_entity || !b->last_entity || model->index>=d->num_objects ||
       d->num_object_refs>20000000 || !d->object_ref) return 0;
    for(size_t i=0;i<plan->count;i++){
        if(!plan->items[i].handle || plan->items[i].handle>UINT32_MAX ||
           (i && plan->items[i-1].handle>=plan->items[i].handle)) return 0;
    }
    plan->allowed=calloc(2*plan->count,sizeof *plan->allowed);
    if(!plan->allowed || !allow_link(plan,b->first_entity) || !allow_link(plan,b->last_entity)) return 0;
    size_t found=0;
    for(unsigned i=0;i<d->num_objects;i++){
        Dwg_Object *o=&d->object[i];
        if(!o->name || o->index!=i || o->num_unknown_bits || o->num_unknown_rest ||
           o->fixedtype==DWG_TYPE_XRECORD || o->fixedtype==DWG_TYPE_UNKNOWN_ENT ||
           o->fixedtype==DWG_TYPE_UNKNOWN_OBJ || o->fixedtype==DWG_TYPE_ARC_DIMENSION ||
           strstr(o->name,"PROXY")) return 0;
        if(o->supertype==DWG_SUPERTYPE_ENTITY){
            if(!o->tio.entity || o->tio.entity->num_eed) return 0;
        } else if(o->supertype!=DWG_SUPERTYPE_OBJECT || !o->tio.object || o->tio.object->num_eed) return 0;
        const OCRemoval *item=removal(plan,o->handle.value);
        if(!item) continue;
        if(!records[i].model || o->supertype!=DWG_SUPERTYPE_ENTITY) return 0;
        const Dwg_Object_Entity *e=o->tio.entity;
        const unsigned types[]={DWG_TYPE_LINE,DWG_TYPE_CIRCLE,DWG_TYPE_ARC,DWG_TYPE_LWPOLYLINE,DWG_TYPE_SPLINE};
        if(item->kind>=5 || o->fixedtype!=types[item->kind] || e->num_reactors ||
           e->invisible || (e->xdicobjhandle && e->xdicobjhandle->absolute_ref)) return 0;
        records[i].erase=1;
        found++;
    }
    if(found!=plan->count) return 0;
    Record *prior=NULL,*kept=NULL,*header=records+model->index;
    size_t seen=0;
    for(Dwg_Object *o=get_first_owned_entity(model);o;o=get_next_owned_entity(model,o)){
        if(++seen>d->num_objects || o->index>=d->num_objects || !o->handle.value ||
           o->handle.value>UINT32_MAX || o->supertype!=DWG_SUPERTYPE_ENTITY) return 0;
        Record *r=records+o->index;
        const Dwg_Object_Entity *e=o->tio.entity;
        if(!r->model || e->entmode!=2 || (prior && prior->handle>=r->handle)) return 0;
        if(!e->nolinks && (!e->prev_entity || !e->next_entity ||
           !allow_link(plan,e->prev_entity) || !allow_link(plan,e->next_entity))) return 0;
        uint64_t prev=e->nolinks?r->handle-1:e->prev_entity->absolute_ref;
        if(!prior){
            if(e->nolinks || prev || b->first_entity->absolute_ref!=r->handle) return 0;
        } else {
            const Dwg_Object_Entity *p=prior->object->tio.entity;
            uint64_t next=p->nolinks?prior->handle+1:p->next_entity->absolute_ref;
            if(prev!=prior->handle || next!=r->handle) return 0;
        }
        if(!r->erase){
            if(kept) kept->next=(unsigned)r->handle;
            else header->previous=(unsigned)r->handle;
            r->previous=kept?(unsigned)kept->handle:0;
            if(prior!=kept){
                if(kept) kept->repair=1;
                r->repair=1;
            }
            kept=r;
        }
        prior=r;
    }
    if(!kept || !prior || prior->handle!=b->last_entity->absolute_ref ||
       prior->object->tio.entity->nolinks || prior->object->tio.entity->next_entity->absolute_ref) return 0;
    if(prior!=kept) kept->repair=1;
    header->next=(unsigned)kept->handle;
    header->repair=header->previous!=b->first_entity->absolute_ref || header->next!=b->last_entity->absolute_ref;
    // Only exact references captured from the validated chain are structural.
    // A dictionary, group or other object referring to a target vetoes the edit.
    for(unsigned i=0;i<d->num_object_refs;i++){
        const Dwg_Object_Ref *ref=d->object_ref[i];
        if(!ref) return 0;
        const OCRemoval *item=removal(plan,ref->absolute_ref);
        if(!item) continue;
        size_t j=2*(size_t)(item-plan->items);
        if(plan->allowed[j]!=ref && plan->allowed[j+1]!=ref) return 0;
    }
    return 1;
}

static int match_link(const uint8_t *p,size_t *at,size_t end,uint64_t self,uint64_t to){
    if(*at+8>end) return 0;
    unsigned code=bits(p,*at,4);
    if(code==6 && self+1==to) return match_handle(p,at,end,6,0);
    if(code==8 && self==to+1) return match_handle(p,at,end,8,0);
    if(code==10 && self<to) return match_handle(p,at,end,10,to-self);
    if(code==12 && self>to) return match_handle(p,at,end,12,self-to);
    return match_handle(p,at,end,4,to);
}
static int repair_links(uint8_t *record,const uint8_t *old,const Record *r,int header,size_t *size){
    const Dwg_Object *o=r->object;
    uint8_t *p=record+2;
    size_t start=0,stop=0,end=o->size*8;
    if(o->bitsize>end || o->hdlpos!=o->bitsize) return 0;
    if(header){
        const Dwg_Object_BLOCK_HEADER *b=o->tio.object->tio.BLOCK_HEADER;
        if(!b->endblk_entity) return 0;
        for(size_t i=o->bitsize;i+24<=end;i+=8){
            size_t at=i;
            if(!match_handle(old,&at,end,4,b->first_entity->absolute_ref) ||
               !match_handle(old,&at,end,4,b->last_entity->absolute_ref)) continue;
            size_t after=at;
            if(!match_handle(old,&after,end,3,b->endblk_entity->absolute_ref)) continue;
            if(start) return 0;
            start=i;
            stop=at;
        }
        if(!start) return 0;
    } else {
        const Dwg_Object_Entity *e=o->tio.entity;
        size_t flags=50+8*handle_bytes((unsigned)o->handle.value);
        size_t at=o->bitsize;
        if(flags+8>at || o->common_size!=flags+16 || bits(old,flags,7)!=0x4a ||
           bits(old,flags+7,1)!=e->nolinks || e->num_reactors || !e->layer ||
           !match_handle(old,&at,end,3,0)) return 0;
        start=at;
        if(!e->nolinks && (!match_link(old,&at,end,o->handle.value,e->prev_entity->absolute_ref) ||
                           !match_link(old,&at,end,o->handle.value,e->next_entity->absolute_ref))) return 0;
        stop=at;
        if(!match_handle(old,&at,end,5,e->layer->absolute_ref)) return 0;
        put(p,flags+7,1,0);
    }
    size_t at=start;
    emit_handle(p,&at,4,r->previous);
    emit_handle(p,&at,4,r->next);
    if(at+end-stop>=32768*8) return 0;
    // Preserve every remaining handle and padding bit, including unaligned tails.
    for(size_t j=stop;j<end;j++) put(p,at++,1,bits(old,j,1));
    if(at%8) return 0;
    *size=at/8;
    record[0]=(uint8_t)*size;
    record[1]=(uint8_t)(*size>>8);
    write_crc(record,*size+2,0);
    return 1;
}

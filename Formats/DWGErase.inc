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
// A material may carry an R2000 scalar EED group. Match the entire raw
// stream against the decoder. Never accept binary, handles or nonempty text.
static int scalar_material(Dwg_Data *d,const Dwg_Object *o){
    const Dwg_Object_Object *obj=o->tio.object;
    if(o->fixedtype!=DWG_TYPE_MATERIAL || !obj->eed || obj->num_eed>1024)return 0;
    const Dwg_Eed *first=obj->eed;
    const uint8_t *p=first->raw;
    size_t n=first->size;
    if(!p || !n || !first->handle.value)return 0;
    const Dwg_Object *app=dwg_resolve_handle(d,first->handle.value);
    if(!app || app->fixedtype!=DWG_TYPE_APPID)return 0;
    for(unsigned j=0;j<obj->num_eed;j++){
        const Dwg_Eed *entry=obj->eed+j;
        const Dwg_Eed_Data *v=entry->data;
        if((j && entry->size) || !v || !n || v->code!=*p)return 0;
        size_t width;
        switch(v->code){
            case 0:
                if(n<4 || p[1] || p[2] || p[3] || v->u.eed_0.length || v->u.eed_0.codepage)return 0;
                width=4;
                break;
            case 70:
                if(n<3 || (uint16_t)v->u.eed_70.rs!=(p[1]+256u*p[2]))return 0;
                width=3;
                break;
            case 71:
                if(n<5 || (uint32_t)v->u.eed_71.rl!=read32(p+1))return 0;
                width=5;
                break;
            default:return 0;
        }
        n-=width;
        p+=width;
    }
    return !n;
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
        } else if(o->supertype!=DWG_SUPERTYPE_OBJECT || !o->tio.object ||
                  (o->tio.object->num_eed && !scalar_material(d,o))) return 0;
        // Audit forward links even if the boundary is missing its reactor
        // or LibreDWG did not include the handle in the global ref table.
        if(o->fixedtype==DWG_TYPE_HATCH){
            if(o->supertype!=DWG_SUPERTYPE_ENTITY)return 0;
            const Dwg_Entity_HATCH *h=o->tio.entity->tio.HATCH;
            if(!h || !h->num_paths || h->num_paths>512 || !h->paths)return 0;
            for(unsigned j=0;j<h->num_paths;j++){
                const Dwg_HATCH_Path *loop=h->paths+j;
                if((h->is_associative && !loop->num_boundary_handles) ||
                   loop->num_boundary_handles>10000 ||
                   (loop->num_boundary_handles && !loop->boundary_handles))return 0;
                for(unsigned k=0;k<loop->num_boundary_handles;k++){
                    const Dwg_Object_Ref *ref=loop->boundary_handles[k];
                    if(!ref || !ref->absolute_ref || removal(plan,ref->absolute_ref))return 0;
                }
            }
        }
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
    for(unsigned i=0;i<d->num_objects;i++){
        const Dwg_Object *o=records[i].object;
        if(records[i].repair && o->tio.entity->num_reactors && !boundary_template(d,o))return 0;
    }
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
        // The link flag precedes the variable-width color field. A single
        // HATCH reactor adds one byte to the count and a handle before xdic.
        int linked=e->num_reactors!=0;
        size_t link=flags+(linked?15:7);
        if(link>=at || o->common_size<link+9 || o->common_size+10>at ||
           bits(old,flags,linked?15:7)!=(linked?0x4901:0x4a) ||
           bits(old,link,1)!=e->nolinks || !e->layer)return 0;
        if(linked && (e->num_reactors!=1 || !e->reactors || !e->reactors[0] ||
           !e->reactors[0]->absolute_ref || !match_handle(old,&at,end,4,e->reactors[0]->absolute_ref)))return 0;
        if(!match_handle(old,&at,end,3,0))return 0;
        start=at;
        if(!e->nolinks && (!match_link(old,&at,end,o->handle.value,e->prev_entity->absolute_ref) ||
                           !match_link(old,&at,end,o->handle.value,e->next_entity->absolute_ref))) return 0;
        stop=at;
        if(!match_handle(old,&at,end,5,e->layer->absolute_ref)) return 0;
        put(p,link,1,0);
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

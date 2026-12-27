// Append LAYER records outside the model entity chain. Use layer 0's
// plot style and linetype references, without cloning its extension data.
typedef struct {
    const OCStyleUpdate *items;
    unsigned count,control,plot,ltype;
} NewLayers;

static int compare_layer_name(const void *a,const void *b){
    return strcasecmp(((const LayerEntry*)a)->name,((const LayerEntry*)b)->name);
}

static int plan_layers(NewLayers *plan,Dwg_Data *d,LayerEntry *layers,size_t count){
    if(!count || count+plan->count>65535)return 0;
    const Dwg_Object *control=NULL;
    const Dwg_Object_LAYER *base=NULL;
    for(size_t i=0;i<d->num_objects;i++){
        const Dwg_Object *o=d->object+i;
        if(o->fixedtype==DWG_TYPE_LAYER_CONTROL){
            if(control || !o->tio.object || !o->handle.value || o->handle.value>UINT32_MAX)return 0;
            control=o;
        }
        if(o->fixedtype==DWG_TYPE_LAYER && !strcmp(o->tio.object->tio.LAYER->name,"0"))
            base=o->tio.object->tio.LAYER;
    }
    if(!control || !base || base->is_xref_dep || !base->ltype || !base->plotstyle ||
       !base->ltype->absolute_ref || base->ltype->absolute_ref>UINT32_MAX ||
       base->plotstyle->absolute_ref>UINT32_MAX)return 0;
    const Dwg_Object_LAYER_CONTROL *tab=control->tio.object->tio.LAYER_CONTROL;
    if(!tab || tab->num_entries!=count || !tab->entries)return 0;
    plan->control=(unsigned)control->handle.value;
    plan->plot=(unsigned)base->plotstyle->absolute_ref;
    plan->ltype=(unsigned)base->ltype->absolute_ref;
    for(unsigned i=0;i<count;i++){
        if(!tab->entries[i])return 0;
        Dwg_Object *obj=dwg_resolve_handle(d,tab->entries[i]->absolute_ref);
        if(!obj || obj->fixedtype!=DWG_TYPE_LAYER || !obj->tio.object->ownerhandle ||
           obj->tio.object->ownerhandle->absolute_ref!=plan->control)return 0;
        layers[i].name=obj->tio.object->tio.LAYER->name;
    }
    for(unsigned i=0;i<plan->count;i++){
        const OCStyleUpdate *item=plan->items+i;
        if(item->handle || !item->color || item->color>255 || item->locked>1 ||
           !item->layer || !*item->layer || strlen(item->layer)>255)return 0;
        layers[count+i].name=item->layer;
    }
    count+=plan->count;
    qsort(layers,count,sizeof *layers,compare_layer_name);
    for(size_t i=1;i<count;i++)if(!compare_layer_name(layers+i-1,layers+i))return 0;
    return 1;
}

static int extend_layers(uint8_t *record,const uint8_t *old,Dwg_Object *o,unsigned seed,unsigned count){
    if(o->fixedtype!=DWG_TYPE_LAYER_CONTROL || o->bitsize>o->size*8 || o->bitsize!=o->hdlpos)return 0;
    const Dwg_Object_LAYER_CONTROL *tab=o->tio.object->tio.LAYER_CONTROL;
    unsigned n=tab->num_entries;
    size_t start=10+o->common_size,at=o->bitsize,end=o->size*8;
    if(start+(n<256?10:34)!=at || bits(old,start,2)!=(n<256?1:0))return 0;
    for(unsigned j=0;j<(n<256?1u:4u);j++)if(bits(old,start+2+8*j,8)!=((n>>(8*j))&255))return 0;
    if(!match_handle(old,&at,end,4,0) || !match_handle(old,&at,end,3,0))return 0;
    for(unsigned j=0;j<n;j++)
        if(!match_handle(old,&at,end,2,tab->entries[j]->absolute_ref))return 0;
    if(end-at>=8 || o->size+3+5*count>=32768)return 0;
    uint8_t *p=record+2;
    size_t pos=start;
    emit_count(p,&pos,n+count);
    size_t body=pos;
    for(size_t j=o->bitsize;j<at;j++)emit(p,&pos,1,bits(old,j,1));
    for(unsigned j=0;j<count;j++)emit_handle(p,&pos,2,seed+j);
    size_t size=close_clone(record,body,pos);
    if(!size)return 0;
    o->size=(unsigned)(size-4);
    return 1;
}

static size_t new_layer_record(uint8_t *record,const NewLayers *plan,unsigned i,unsigned id){
    const OCStyleUpdate *item=plan->items+i;
    uint8_t *p=record+2;
    size_t pos=0;
    memset(record,0,320);
    emit(p,&pos,10,0x133);
    pos+=32;
    emit_handle(p,&pos,0,id);
    emit(p,&pos,4,10); // no EED or reactors
    hatch_bs(p,&pos,(unsigned)strlen(item->layer));
    for(const char *s=item->layer;*s;s++)emit(p,&pos,8,(unsigned char)*s);
    emit(p,&pos,4,12); // local table entry
    emit(p,&pos,2,0);
    emit(p,&pos,8,0xf0|(item->locked<<3)); // plotted, default lineweight
    emit(p,&pos,8,3);
    hatch_bs(p,&pos,item->color);
    size_t body=pos;
    emit_handle(p,&pos,4,plan->control);
    emit_handle(p,&pos,3,0);
    emit_handle(p,&pos,5,0);
    emit_handle(p,&pos,5,plan->plot);
    emit_handle(p,&pos,5,plan->ltype);
    return close_clone(record,body,pos);
}

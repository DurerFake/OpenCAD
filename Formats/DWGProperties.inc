// Independent pass over a verified R2000 snapshot. Never change object IDs.
typedef struct {
    uint64_t handle;
    unsigned layer, color, locked, table;
} StyleRecord;

static int compare_style(const void *a,const void *b){
    uint64_t x=((const StyleRecord*)a)->handle,y=((const StyleRecord*)b)->handle;
    return (x>y)-(x<y);
}

static int plan_styles(StyleRecord *styles,const OCStyleUpdate *updates,size_t n,
                       LayerEntry *layers,size_t count){
    if(!count)return 0;
    for(size_t i=0;i<n;i++){
        const OCStyleUpdate *u=updates+i;
        if(!u->layer || !*u->layer || !u->color || u->color>257 ||
           (!u->handle && u->color==256) || u->locked>1 || (u->handle && u->locked))return 0;
        LayerEntry key={.name=u->layer};
        LayerEntry *layer=bsearch(&key,layers,count,sizeof *layers,compare_layer);
        if(!layer)return 0;
        styles[i]=(StyleRecord){u->handle?u->handle:layer->handle,layer->handle,u->color,u->locked,!u->handle};
    }
    qsort(styles,n,sizeof *styles,compare_style);
    for(size_t i=1;i<n;i++)if(styles[i].handle==styles[i-1].handle)return 0;
    return 1;
}

static int patch_layer_style(uint8_t *record,const uint8_t *old,Dwg_Object *o,const StyleRecord *style){
    if(o->fixedtype!=DWG_TYPE_LAYER || !o->tio.object || !o->tio.object->tio.LAYER ||
       o->bitsize>o->size*8 || o->bitsize!=o->hdlpos || o->bitsize<64)return 0;
    const Dwg_Object_LAYER *l=o->tio.object->tio.LAYER;
    if(l->is_xref_dep || !l->name || l->color.index<1 || l->color.index>255)return 0;
    // Walk the stored name and xref fields. The final two bit-shorts are
    // plotting/locking flags and the ACI index, before the handle stream.
    size_t at=10+o->common_size,end=o->bitsize;
    unsigned length,xref,flags,color;
    if(!read_bs(old,&at,end,&length) || length!=strlen(l->name) || at+8*length+4>end)return 0;
    for(unsigned j=0;j<length;j++,at+=8)if(bits(old,at,8)!=(unsigned char)l->name[j])return 0;
    at++;
    if(!read_bs(old,&at,end,&xref) || at>=end || bits(old,at++,1))return 0;
    size_t start=at;
    if(!read_bs(old,&at,end,&flags) || flags!=l->flag0 || flags>1023 ||
       !read_bs(old,&at,end,&color) || color!=l->color.index || at!=end)return 0;
    size_t pos=start;
    unsigned value=(flags&~8u)|(style->locked<<3);
    uint8_t *p=record+2;
    if(value==256)emit(p,&pos,2,3);
    else if(value<256)hatch_bs(p,&pos,value);
    else {emit(p,&pos,2,0);emit(p,&pos,8,value&255);emit(p,&pos,8,value>>8);}
    hatch_bs(p,&pos,style->color==257?color:style->color);
    return finish_entity(record,old,o,pos);
}

static int patch_object_style(Dwg_Data *d,uint8_t *record,const uint8_t *old,Dwg_Object *o,const StyleRecord *style){
    if(o->fixedtype!=DWG_TYPE_LINE && o->fixedtype!=DWG_TYPE_ARC &&
       o->fixedtype!=DWG_TYPE_CIRCLE && o->fixedtype!=DWG_TYPE_LWPOLYLINE)return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    size_t end=o->size*8,at=o->bitsize;
    if(!e || at>end || at!=o->hdlpos || o->common_size+10>=at || e->entmode!=2 ||
       e->num_eed || e->invisible || !e->layer || !e->layer->absolute_ref)return 0;
    // Keep the soft pointer to the original fill in the copied handle prefix.
    if(e->num_reactors && (!boundary_template(d,o) ||
       !match_handle(old,&at,end,4,e->reactors[0]->absolute_ref)))return 0;
    if(!match_handle(old,&at,end,3,0))return 0;
    if(!e->nolinks && (!e->prev_entity || !e->next_entity ||
       !match_link(old,&at,end,o->handle.value,e->prev_entity->absolute_ref) ||
       !match_link(old,&at,end,o->handle.value,e->next_entity->absolute_ref)))return 0;
    size_t layer=at;
    if(!match_handle(old,&at,end,5,e->layer->absolute_ref))return 0;
    uint8_t *p=record+2;
    size_t pos=o->bitsize;
    if(style->color!=257 && !hatch_color(p,old,o,style->color,&pos))return 0;
    for(unsigned j=0;j<4;j++)put(p,10+8*j,8,(unsigned)(pos>>(8*j)));
    for(size_t j=o->bitsize;j<layer;j++)emit(p,&pos,1,bits(old,j,1));
    emit_handle(p,&pos,5,style->layer);
    for(size_t j=at;j<end;j++)emit(p,&pos,1,bits(old,j,1));
    if(pos%8 || pos/8>=32768)return 0;
    o->size=(unsigned)(pos/8);
    record[0]=(uint8_t)o->size;
    record[1]=(uint8_t)(o->size>>8);
    write_crc(record,o->size+2,0);
    return 1;
}

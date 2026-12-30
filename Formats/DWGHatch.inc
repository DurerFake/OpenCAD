// R2000 updates to existing fills. Do not create, remove or redirect a handle.
// Verify the complete old pattern suffix before touching any bits.
static int hatch_budget(const OCAddition *a,size_t *total){
    if(a->hatch_mode>3 || (a->hatch_mode && !a->restyle))return 0;
    if(a->roles){
        if((!a->restyle && a->kind!=10) || !a->loop_count || a->loop_count>512)return 0;
        for(unsigned i=0;i<a->loop_count;i++)if(a->roles[i]&~17u)return 0;
    }
    if(a->hatch_color>256 || a->rows>128 || (a->rows && (!a->pattern || !a->restyle)))return 0;
    for(unsigned i=0;i<a->rows;i++){
        const OCHatchRow *r=a->pattern+i;
        if(!isfinite(r->angle)||!isfinite(r->x)||!isfinite(r->y)||!isfinite(r->dx)||!isfinite(r->dy)||
           r->count>64 || (r->count && !r->dashes) || (!r->dx && !r->dy))return 0;
        for(unsigned j=0;j<r->count;j++)if(!isfinite(r->dashes[j]))return 0;
        *total+=48+9*r->count;
    }
    return *total<=16000000;
}

static const OCCurveUpdate *hatch_update(const Dwg_HATCH_Path *path,const OCCurveUpdate *curves,size_t count){
    if(!count || path->num_boundary_handles!=1 || !path->boundary_handles || !path->boundary_handles[0])return NULL;
    OCCurveUpdate key={.handle=path->boundary_handles[0]->absolute_ref};
    return bsearch(&key,curves,count,sizeof *curves,compare_curve);
}

static const OCAddition *linked_path(const Dwg_HATCH_Path *path,const OCAddition *targets,size_t num){
    if(!num || path->num_boundary_handles!=1 || !path->boundary_handles || !path->boundary_handles[0])return NULL;
    OCAddition key={.target=path->boundary_handles[0]->absolute_ref};
    const OCAddition *a=bsearch(&key,targets,num,sizeof *targets,compare_path);
    return a && a->kind==3?a:NULL;
}

// Mark only proven bidirectional associations. Unmarked geometry must have
// zero reactors when its entity record is rewritten, even in a mixed batch.
static int check_hatch_links(Dwg_Data *d,Record *records,const OCCurveUpdate *curves,
                             size_t count,const OCAddition *targets,size_t num,
                             const OCLineUpdate *lines,size_t line_count){
    for(size_t i=0;i<d->num_objects;i++){
        const Dwg_Object *o=d->object+i;
        if(o->fixedtype!=DWG_TYPE_HATCH)continue;
        const Dwg_Entity_HATCH *h=o->tio.entity?o->tio.entity->tio.HATCH:NULL;
        if(!h || !h->paths || h->num_paths>512)return 0;
        for(unsigned j=0;j<h->num_paths;j++){
            const Dwg_HATCH_Path *path=h->paths+j;
            if(!path->num_boundary_handles)continue;
            if(path->num_boundary_handles!=1 || !path->boundary_handles ||
               !path->boundary_handles[0] || !path->boundary_handles[0]->absolute_ref)return 0;
            const uint64_t id=path->boundary_handles[0]->absolute_ref;
            OCLineUpdate line={.handle=id};
            if(line_count && bsearch(&line,lines,line_count,sizeof *lines,compare_update))return 0;
            OCAddition source={.target=id};
            const OCAddition *target=num?bsearch(&source,targets,num,sizeof *targets,compare_path):NULL;
            if(target && target->kind!=3)return 0;
            const OCCurveUpdate *u=hatch_update(path,curves,count);
            const OCAddition *edit=target;
            if(!u && !edit)continue;
            if(!num)return 0;
            OCAddition key={.target=o->handle.value};
            const OCAddition *fill=bsearch(&key,targets,num,sizeof *targets,compare_path);
            if(!fill || fill->kind!=10 || !h->is_associative || !records[i].model)return 0;
            if(edit){
                if(u || !edit->closed || !edit->vertices || !(path->flag&2) || !path->closed ||
                   !path->polyline_paths || edit->a.z!=h->elevation)return 0;
                Dwg_Object *obj=dwg_resolve_handle(d,edit->target);
                if(!obj || obj->index>=d->num_objects || !records[obj->index].model || records[obj->index].linked ||
                   obj->fixedtype!=DWG_TYPE_LWPOLYLINE || !obj->tio.entity)return 0;
                const Dwg_Object_Entity *e=obj->tio.entity;
                const Dwg_Entity_LWPOLYLINE *v=e->tio.LWPOLYLINE;
                if(e->num_reactors!=1 || !e->reactors || !e->reactors[0] ||
                   e->reactors[0]->absolute_ref!=o->handle.value || !v || !(v->flag&512) ||
                   !v->points || v->num_points!=path->num_segs_or_paths || v->elevation!=h->elevation ||
                   v->num_points>20000 || (v->num_bulges && !v->bulges))return 0;
                for(unsigned l=0;l<v->num_points;l++){
                    const Dwg_HATCH_PolylinePath *p=path->polyline_paths+l;
                    if(p->point.x!=v->points[l].x || p->point.y!=v->points[l].y ||
                       p->bulge!=(l<v->num_bulges?v->bulges[l]:0))return 0;
                }
                records[obj->index].linked=1;
                continue;
            }
            if(u->arc)return 0;
            const Dwg_Object *circle=dwg_resolve_handle(d,u->handle);
            if(!circle || circle->index>=d->num_objects || !records[circle->index].model || records[circle->index].linked ||
               circle->fixedtype!=DWG_TYPE_CIRCLE || !circle->tio.entity)return 0;
            const Dwg_Object_Entity *e=circle->tio.entity;
            if(e->num_reactors!=1 || !e->reactors || !e->reactors[0] ||
               e->reactors[0]->absolute_ref!=o->handle.value || !e->tio.CIRCLE)return 0;
            const Dwg_Entity_CIRCLE *c=e->tio.CIRCLE;
            const Dwg_HATCH_PathSeg *s=path->segs;
            if((path->flag&2) || path->num_segs_or_paths!=1 || !s || s->curve_type!=2 ||
               !s->is_ccw || s->start_angle!=0 || fabs(s->end_angle-2*acos(-1.))>1e-12 ||
               s->center.x!=c->center.x || s->center.y!=c->center.y ||
               c->center.z!=h->elevation || c->radius!=s->radius)return 0;
            records[circle->index].linked=1;
        }
    }
    return 1;
}

static void hatch_bs(uint8_t *p,size_t *pos,unsigned n){
    if(n)emit(p,pos,10,256+n);
    else emit(p,pos,2,2);
}
static void hatch_bl(uint8_t *p,size_t *pos,unsigned n){
    if(n)emit_count(p,pos,n);
    else emit(p,pos,2,2);
}
static void hatch_row(uint8_t *p,size_t *pos,const OCHatchRow *r){
    emit_bd(p,pos,r->angle);
    emit_bd(p,pos,r->x);
    emit_bd(p,pos,r->y);
    emit_bd(p,pos,r->dx);
    emit_bd(p,pos,r->dy);
    hatch_bs(p,pos,r->count);
    for(unsigned j=0;j<r->count;j++)emit_bd(p,pos,r->dashes[j]);
}
static int hatch_match(const uint8_t *old,size_t at,const uint8_t *buf,size_t n){
    for(size_t i=0;i<n;i++)if(bits(old,at+i,1)!=bits(buf,i,1))return 0;
    return 1;
}

static int hatch_suffix(const uint8_t *old,const Dwg_Entity_HATCH *h,size_t end,size_t *begin,size_t *tail){
    if(h->num_deflines>128 || (h->num_deflines && !h->deflines) || h->style>2 ||
       h->pattern_type>2 || h->num_seeds>2000 || (h->num_seeds && !h->seeds))return 0;
    uint8_t *buf=calloc(1,32768);
    if(!buf)return 0;
    size_t n=0;
    hatch_bs(buf,&n,h->style);
    hatch_bs(buf,&n,h->pattern_type);
    if(!h->is_solid_fill){
        emit_bd(buf,&n,h->angle);
        emit_bd(buf,&n,h->scale_spacing);
        emit(buf,&n,1,h->double_flag);
        hatch_bs(buf,&n,h->num_deflines);
        for(unsigned i=0;i<h->num_deflines;i++){
            const Dwg_HATCH_DefLine *r=h->deflines+i;
            if(r->num_dashes>64 || (r->num_dashes && !r->dashes) || n+4600>32768*8)goto fail;
            OCHatchRow row={r->angle,r->pt0.x,r->pt0.y,r->offset.x,r->offset.y,r->num_dashes,r->dashes};
            hatch_row(buf,&n,&row);
        }
    }
    size_t style=n;
    if(n+100+128*h->num_seeds>32768*8)goto fail;
    if(h->has_derived)emit_bd(buf,&n,h->pixel_size);
    hatch_bl(buf,&n,h->num_seeds);
    for(unsigned i=0;i<h->num_seeds;i++){
        emit_double(buf,&n,h->seeds[i].x);
        emit_double(buf,&n,h->seeds[i].y);
    }
    if(n>end || !hatch_match(old,end-n,buf,n))goto fail;
    *begin=end-n;
    *tail=*begin+style;
    free(buf);
    return 1;
fail:
    free(buf);
    return 0;
}

static int hatch_rings(uint8_t *out,size_t *pos,const Dwg_Entity_HATCH *h,const OCCurveUpdate *curves,size_t count,
                       const OCAddition *targets,size_t num,const uint8_t *roles){
    if(h->num_paths>512 || !h->paths)return 0;
    hatch_bl(out,pos,h->num_paths);
    for(unsigned i=0;i<h->num_paths;i++){
        const Dwg_HATCH_Path *path=h->paths+i;
        unsigned flags=roles?((path->flag&~17u)|roles[i]):path->flag;
        if(*pos+480>32768*8)return 0;
        if(path->flag&2){
            const OCAddition *edit=linked_path(path,targets,num);
            unsigned n=edit?edit->vertex_count:path->num_segs_or_paths;
            if(!path->closed || path->num_boundary_handles>1 || !path->polyline_paths ||
               n<2 || n>2000 || (edit && !edit->vertices))return 0;
            int bulges=path->bulges_present;
            if(edit)for(unsigned j=0;j<n;j++)if(edit->vertices[j].bulge)bulges=1;
            hatch_bl(out,pos,flags);
            emit(out,pos,1,bulges);
            emit(out,pos,1,1);
            hatch_bl(out,pos,n);
            for(unsigned j=0;j<n;j++){
                if(*pos+240>32768*8)return 0;
                double x=edit?edit->vertices[j].x:path->polyline_paths[j].point.x;
                double y=edit?edit->vertices[j].y:path->polyline_paths[j].point.y;
                double b=edit?edit->vertices[j].bulge:path->polyline_paths[j].bulge;
                emit_double(out,pos,x);emit_double(out,pos,y);
                if(bulges)emit_bd(out,pos,b);
            }
            hatch_bl(out,pos,path->num_boundary_handles);
            continue;
        }
        if(path->num_segs_or_paths!=1 || !path->segs ||
           path->segs->curve_type!=2 || path->num_boundary_handles>1)return 0;
        const Dwg_HATCH_PathSeg *s=path->segs;
        const OCCurveUpdate *u=hatch_update(path,curves,count);
        hatch_bl(out,pos,flags);
        hatch_bl(out,pos,1);
        emit(out,pos,8,2);
        emit_double(out,pos,u?u->center.x:s->center.x);
        emit_double(out,pos,u?u->center.y:s->center.y);
        emit_bd(out,pos,u?u->radius:s->radius);
        emit_bd(out,pos,s->start_angle);
        emit_bd(out,pos,s->end_angle);
        emit(out,pos,1,s->is_ccw);
        hatch_bl(out,pos,path->num_boundary_handles);
    }
    return 1;
}

// R2000 model entity with no EED, preview or reactors. BYLAYER occupies
// only two bits. Shift the remaining header without re-encoding its flags.
static int hatch_color(uint8_t *p,const uint8_t *old,const Dwg_Object *o,unsigned color,size_t *pos){
    const Dwg_Object_Entity *e=o->tio.entity;
    size_t flags=50+8*o->handle.size,end=10+o->common_size;
    // A single reactor uses BL(1) in place of BL(0), shifting the
    // link flag and color field by one byte. The caller verifies its owner.
    size_t link=flags+(e->num_reactors?15:7);
    if(e->num_reactors>1 || link>=end || end>*pos ||
       bits(old,flags,e->num_reactors?15:7)!=(e->num_reactors?0x4901:0x4a) ||
       bits(old,link,1)!=e->nolinks)return 0;
    size_t src=link+1,dst=src;
    unsigned index;
    if(!read_bs(old,&src,end,&index) || index>256 || index!=e->color.index)return 0;
    if(color==256)emit(p,&dst,2,3);
    else hatch_bs(p,&dst,color);
    while(src<*pos)emit(p,&dst,1,bits(old,src++,1));
    *pos=dst;
    return 1;
}

static int replace_hatch(uint8_t *record,const uint8_t *old,Dwg_Object *o,const OCAddition *a,
                         const OCCurveUpdate *curves,size_t count,const OCAddition *targets,size_t num){
    if(o->fixedtype!=DWG_TYPE_HATCH || !o->tio.entity || o->bitsize>o->size*8 ||
       o->bitsize!=o->hdlpos || o->common_size+10>=o->bitsize || bits(old,0,10)!=0x14e)return 0;
    const Dwg_Object_Entity *e=o->tio.entity;
    const Dwg_Entity_HATCH *h=e->tio.HATCH;
    if(!h || !h->name || !h->paths || !h->num_paths || h->num_paths>512 || e->entmode!=2 ||
       e->num_eed || e->num_reactors || (e->xdicobjhandle && e->xdicobjhandle->absolute_ref))return 0;
    size_t start=10+o->common_size,stop,tail;
    for(unsigned i=0;i<4;i++)if(!skip_bd(old,&start,o->bitsize))return 0;
    if(!hatch_suffix(old,h,o->bitsize,&stop,&tail))return 0;
    size_t at=start;
    unsigned length;
    if(!read_bs(old,&at,stop,&length) || length!=strlen(h->name) || length>255 || at+8*length+2>stop)return 0;
    for(unsigned i=0;i<length;i++,at+=8)if(bits(old,at,8)!=(unsigned char)h->name[i])return 0;
    if(bits(old,at++,1)!=h->is_solid_fill || bits(old,at++,1)!=h->is_associative)return 0;
    uint8_t *p=record+2;
    size_t pos=a->restyle?start:at;
    if(a->hatch_color && !hatch_color(p,old,o,a->hatch_color,&pos))return 0;
    if(a->restyle){
        const char *name=a->rows?"OPENCAD":"SOLID";
        hatch_bs(p,&pos,(unsigned)strlen(name));
        while(*name)emit(p,&pos,8,*name++);
        emit(p,&pos,1,!a->rows);
        emit(p,&pos,1,h->is_associative);
    }
    if(a->roles && a->loop_count!=h->num_paths)return 0;
    int changed=a->roles!=NULL;
    for(unsigned i=0;i<h->num_paths;i++)if(hatch_update(h->paths+i,curves,count) || linked_path(h->paths+i,targets,num))changed=1;
    if(changed){
        // Validate and stage both ring streams within the R2000 record limit.
        uint8_t *buf=calloc(1,32768);
        if(!buf)return 0;
        size_t n=0;
        int valid=hatch_rings(buf,&n,h,NULL,0,NULL,0,NULL) && n==stop-at && hatch_match(old,at,buf,n);
        n=0;
        valid=valid && hatch_rings(buf,&n,h,curves,count,targets,num,a->roles) && pos+n<32768*8;
        if(valid)for(size_t i=0;i<n;i++)emit(p,&pos,1,bits(buf,i,1));
        free(buf);
        if(!valid)return 0;
    }else{
        if(!a->restyle && !a->hatch_color)return 0;
        for(;at<stop;at++)emit(p,&pos,1,bits(old,at,1));
    }
    if(a->restyle){
        hatch_bs(p,&pos,a->hatch_mode?a->hatch_mode-1:h->style);
        hatch_bs(p,&pos,a->rows?2:1);
        if(a->rows){
            emit_bd(p,&pos,0);
            emit_bd(p,&pos,1);
            emit(p,&pos,1,0);
            hatch_bs(p,&pos,a->rows);
            for(unsigned i=0;i<a->rows;i++)hatch_row(p,&pos,a->pattern+i);
        }
    }else tail=stop;
    for(;tail<o->bitsize;tail++)emit(p,&pos,1,bits(old,tail,1));
    return finish_entity(record,old,o,pos);
}

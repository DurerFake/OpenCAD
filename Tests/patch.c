#include "OpenCAD.h"
#include <dwg.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

static uint8_t *load(const char *path,size_t *n){
    FILE *f=fopen(path,"rb");
    assert(f && !fseek(f,0,SEEK_END));
    long len=ftell(f);
    assert(len>0);
    *n=(size_t)len;
    rewind(f);
    uint8_t *data=malloc(*n);
    assert(data && fread(data,1,*n,f)==*n);
    fclose(f);
    return data;
}
int main(int argc,char **argv){
    if(argc>=5 && (!strcmp(argv[1],"--cut") || !strcmp(argv[1],"--deny-cut"))){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        OCRemoval *items=calloc(argc-4,sizeof *items);
        assert(items);
        for(int i=4;i<argc;i++) items[i-4].handle=strtoull(argv[i],NULL,16);
        int status=oc_erase_dwg(argv[2],input,n,items,argc-4,&output,&length);
        if(!strcmp(argv[1],"--deny-cut")) assert(status && !output && !length);
        else {
            assert(!status && output && length);
            FILE *f=fopen(argv[3],"wbx");
            assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        }
        free(items); free(input); free(output);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--fill-labels")){
        size_t n,size=0,length=0;
        uint8_t *input=load(argv[2],&n),*mid=NULL,*out=NULL;
        OCAddition circle={.layer="0",.kind=1,.a={230,25,0},.radius=6};
        unsigned seed=0;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&circle,1,&seed,&mid,&size));
        free(input);
        char temp[1024];
        assert(strlen(argv[3])<1000);
        snprintf(temp,sizeof temp,"%s.circle.dwg",argv[3]);
        FILE *f=fopen(temp,"wbx");
        assert(f && fwrite(mid,1,size,f)==size && !fclose(f));
        uint64_t boundary=seed;
        OCAddition fill={.kind=12,.layer="0",.hatch_color=5,.loop_count=1,.loops=&boundary};
        assert(!oc_append_dwg(temp,mid,size,NULL,0,NULL,0,&fill,1,&seed,&out,&length));
        free(mid);
        snprintf(temp,sizeof temp,"%s.base.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(out,1,length,f)==length && !fclose(f));
        OCAddition edits[]={{.kind=6,.target=0x40,.parent=0x3e,.value="PUMP-A-1001"},
                            {.kind=6,.target=0x48,.parent=0x46,.value="B2"},
                            {.kind=10,.target=seed,.hatch_color=3}};
        OCCurveUpdate hole={.handle=boundary,.center={232,25,0},.radius=8};
        unsigned first=0;
        edits[1].parent=0x42;
        assert(oc_append_dwg(temp,out,length,NULL,0,&hole,1,edits,3,&first,&mid,&size) && !mid);
        edits[1].parent=0x46;
        assert(!oc_append_dwg(temp,out,length,NULL,0,&hole,1,edits,3,&first,&mid,&size));
        free(out);
        f=fopen(argv[3],"wbx");
        assert(f && fwrite(mid,1,size,f)==size && !fclose(f));
        free(mid);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *owner=dwg_resolve_handle(&data,seed);
        assert(owner && owner->tio.entity->color.index==3);
        assert(owner->tio.entity->tio.HATCH->paths[0].boundary_handles[0]->absolute_ref==boundary);
        assert(dwg_resolve_handle(&data,boundary)->tio.entity->reactors[0]->absolute_ref==seed);
        dwg_free(&data);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--block-colors")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        OCStyleUpdate style[]={{0,"North",5,0},{0,"Trim",1,0},{0,"Parts",3,0}};
        assert(!oc_style_dwg(argv[2],input,n,style,3,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input);free(output);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--layers")){
        size_t n,length=0,size=0;
        uint8_t *input=load(argv[2],&n),*output=NULL,*edited=NULL;
        OCStyleUpdate a[252]={0};
        char names[252][32];
        for(int i=0;i<252;i++){
            snprintf(names[i],32,"Review-%03d",i);
            a[i]=(OCStyleUpdate){0,names[i],1+i%255,i%2};
        }
        OCStyleUpdate bad[]={{0,"walls",1,0},{0,"",1,0},{0,"X",256,0},{1,"ABC",7,0}};
        for(size_t i=0;i<4;i++)assert(oc_create_layers_dwg(argv[2],input,n,bad+i,1,&output,&length));
        OCStyleUpdate dup[]={{0,"New",1,0},{0,"NEW",7,1}};
        assert(oc_create_layers_dwg(argv[2],input,n,dup,2,&output,&length));
        assert(!oc_create_layers_dwg(argv[2],input,n,a,251,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        assert(!oc_create_layers_dwg(argv[3],output,length,a+251,1,&edited,&size));
        char temp[1024];
        assert(strlen(argv[3])<990);
        snprintf(temp,sizeof temp,"%s.next.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(edited,1,size,f)==size && !fclose(f));
        free(output);
        OCStyleUpdate move={0x33,names[250],256,0};
        assert(!oc_style_dwg(temp,edited,size,&move,1,&output,&length));
        snprintf(temp,sizeof temp,"%s.styled.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(edited);
        OCAddition line={.kind=0,.layer=names[250],.a={2,3,0},.b={8,7,0}};
        unsigned first=0;
        assert(!oc_append_dwg(temp,output,length,NULL,0,NULL,0,&line,1,&first,&edited,&size));
        snprintf(temp,sizeof temp,"%s.final.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(edited,1,size,f)==size && !fclose(f));
        Dwg_Data d={0};
        assert(!dwg_read_file(temp,&d));
        Dwg_Object *control=dwg_resolve_handle(&d,1);
        Dwg_Object_LAYER_CONTROL *tab=control->tio.object->tio.LAYER_CONTROL;
        assert(tab->num_entries==258);
        for(unsigned i=0;i<252;i++){
            Dwg_Object *obj=dwg_resolve_handle(&d,tab->entries[i+6]->absolute_ref);
            assert(obj && obj->fixedtype==DWG_TYPE_LAYER);
            Dwg_Object_LAYER *l=obj->tio.object->tio.LAYER;
            assert(!strcmp(l->name,names[i]) && l->locked==i%2 && l->color.index==i+1);
            assert(l->plotflag && !l->off && !l->frozen && l->linewt==31);
        }
        for(unsigned i=0;i<2;i++){
            Dwg_Object *obj=dwg_resolve_handle(&d,i?first:0x33);
            assert(obj && obj->fixedtype==DWG_TYPE_LINE);
            assert(obj->tio.entity->layer->absolute_ref==tab->entries[256]->absolute_ref);
        }
        puts("Verified two layer table extensions across 255 entries, handle widening, move and append");
        dwg_free(&d);free(input);free(output);free(edited);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--styles")){
        size_t n,length=0,size=0;
        uint8_t *input=load(argv[2],&n),*output=NULL,*edited=NULL;
        OCStyleUpdate a[]={{0,"Walls",3,1},{0x33,"Walls",30,0},{0x3a,"Grid",1,0},
                           {0x40,"Grid",256,0},{0x3f,"Grid",5,0}};
        OCStyleUpdate bad[]={{0x33,"Missing",30,0},{0,"Grid",256,0},{0x44,"Grid",1,0},
                             {0x33,"Walls",0,0},{0x33,"Walls",258,0}};
        for(size_t i=0;i<5;i++)assert(oc_style_dwg(argv[2],input,n,bad+i,1,&output,&length));
        OCStyleUpdate duplicate[]={{0x33,"Walls",1,0},{0x33,"Grid",2,0}};
        assert(oc_style_dwg(argv[2],input,n,duplicate,2,&output,&length));
        assert(!oc_style_dwg(argv[2],input,n,a,5,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        OCStyleUpdate b[]={{0,"Walls",7,0},{0x33,"Grid",256,0},{0x3a,"Walls",256,0},
                           {0x40,"Symbols",257,0},{0x3f,"Symbols",256,0}};
        OCStyleUpdate same[]={{0,"Walls",257,1},{0x33,"Walls",257,0}};
        assert(!oc_style_dwg(argv[3],output,length,same,2,&edited,&size));
        assert(size==length && !memcmp(output,edited,size));
        free(edited);edited=NULL;
        assert(!oc_style_dwg(argv[3],output,length,b,5,&edited,&size));
        assert(n==size && !memcmp(input,edited,n));
        puts("Restoring R2000 layer and object properties reproduced the original bytes");
        free(input);free(output);free(edited);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--loops")){
        size_t n,length=0,size=0;
        unsigned seed=0,next=0;
        uint8_t *input=load(argv[2],&n),*output=NULL,*edited=NULL;
        OCPoint ring[]={{0,0,0},{20,0,0},{20,10,0},{0,10,0},{0,0,0}};
        OCPoint loop[]={{0,0,0},{20,0,0},{20,10,0},{0,10,0},{0,0,0},{20,0,0},{20,10,0}};
        double k[]={0,0,0,1,2,3,3,3},u[]={0,1,2,3,4,5,6,7,8,9,10},w[]={1,2,1,1,1,2,1};
        OCAddition a[]={{.kind=11,.layer="Walls",.vertex_count=5,.spline={2,5,ring,k,NULL,1}},
                        {.kind=11,.layer="Walls",.vertex_count=7,.spline={3,7,loop,u,w,3}}};
        w[5]=1;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        w[5]=2;
        u[10]=11;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        u[10]=10;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        ring[0].x=ring[4].x=-2;
        loop[1].y=loop[5].y=-5;
        a[0].target=seed;a[1].target=seed+1;
        assert(!oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,a,2,&next,&edited,&size));
        char temp[1024];
        assert(strlen(argv[3])<1000);
        snprintf(temp,sizeof temp,"%s.revised.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(edited,1,size,f)==size && !fclose(f));
        Dwg_Data d={0};
        assert(!dwg_read_file(temp,&d));
        for(unsigned i=0;i<2;i++){
            Dwg_Object *obj=dwg_resolve_handle(&d,seed+i);
            assert(obj && obj->fixedtype==DWG_TYPE_SPLINE);
            Dwg_Entity_SPLINE *s=obj->tio.entity->tio.SPLINE;
            assert(s && s->closed_b && s->periodic==i && s->rational==i);
            assert(s->num_ctrl_pts==a[i].spline.count);
            for(unsigned j=0;j<s->num_ctrl_pts;j++){
                assert(s->ctrl_pts[j].x==a[i].spline.controls[j].x && s->ctrl_pts[j].y==a[i].spline.controls[j].y);
                if(i)assert(s->ctrl_pts[j].w==w[j]);
            }
        }
        dwg_free(&d);
        free(input);free(output);free(edited);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--spline")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCPoint arc[]={{10,0,0},{10,10,0},{0,10,0}},wave[]={{0,0,0},{10,20,0},{20,0,0},{30,10,0},{40,5,0}};
        double ak[]={0,0,0,1,1,1},w[]={1,sqrt(.5),1},wk[]={0,0,0,0,1,2,2,2,2};
        OCAddition a[]={{.kind=11,.layer="Walls",.vertex_count=3,.spline={2,3,arc,ak,w}},
                        {.kind=11,.layer="Walls",.vertex_count=5,.spline={3,5,wave,wk,NULL}}};
        w[1]=0;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        w[1]=sqrt(.5);
        wk[4]=2;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        wk[4]=1;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,2,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input);
        uint8_t *edited=NULL;
        size_t edited_size=0;
        unsigned next=0;
        OCAddition op[]={a[0],a[1],a[0]};
        op[0].target=seed;
        op[1].target=seed+1;
        op[2].parent=seed;
        arc[1].x=13;
        double extra[]={1,2,1,1,1};
        op[1].spline.weights=extra;
        wk[4]=1.5;
        assert(oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,op,3,&next,&edited,&edited_size));
        wk[4]=1;
        int rc=oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,op,3,&next,&edited,&edited_size);
        fprintf(stderr,"Spline edit status %d, %zu bytes, next %u\n",rc,edited_size,next);
        assert(!rc && edited && next==seed+2);
        char temp[1024];
        assert(strlen(argv[3])<1000);
        snprintf(temp,sizeof temp,"%s.revised.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(edited,1,edited_size,f)==edited_size && !fclose(f));
        Dwg_Data d={0};
        assert(!dwg_read_file(temp,&d));
        for(unsigned i=0;i<3;i++){
            Dwg_Object *obj=dwg_resolve_handle(&d,seed+i);
            assert(obj && obj->fixedtype==DWG_TYPE_SPLINE);
            Dwg_Entity_SPLINE *s=obj->tio.entity->tio.SPLINE;
            assert(s && s->weighted && s->rational);
            if(i==1)assert(s->ctrl_pts[1].w==2);
            else assert(s->ctrl_pts[1].x==13 && s->ctrl_pts[1].w==sqrt(.5));
        }
        dwg_free(&d);
        OCRemoval rm={seed+1,4};
        uint8_t *cut=NULL;
        size_t cut_size=0;
        assert(!oc_erase_dwg(temp,edited,edited_size,&rm,1,&cut,&cut_size));
        free(cut);free(edited);free(output);
        arc[1].x=10;
        memset(&d,0,sizeof d);
        assert(!dwg_read_file(argv[3],&d));
        for(unsigned i=0;i<2;i++){
            Dwg_Object *obj=dwg_resolve_handle(&d,seed+i);
            assert(obj && obj->fixedtype==DWG_TYPE_SPLINE);
            Dwg_Entity_SPLINE *s=obj->tio.entity->tio.SPLINE;
            OCSplineData v=a[i].spline;
            assert(s && s->degree==v.degree && s->scenario==1 && s->weighted==!i && s->rational==!i);
            assert(s->num_ctrl_pts==v.count && s->num_knots==v.count+v.degree+1);
            for(unsigned j=0;j<s->num_knots;j++)assert(s->knots[j]==v.knots[j]);
            for(unsigned j=0;j<v.count;j++){
                assert(s->ctrl_pts[j].x==v.controls[j].x && s->ctrl_pts[j].y==v.controls[j].y);
                if(!i)assert(s->ctrl_pts[j].w==w[j]);
            }
        }
        dwg_free(&d);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--new-fill")){
        size_t n,length=0,m=0;
        uint8_t *input=load(argv[2],&n),*out=NULL,*mid=NULL;
        unsigned seed=0;
        OCVertexData rect[]={{200,0,.25},{260,0},{260,50},{200,50}};
        OCAddition shapes[]={{.layer="Walls",.kind=3,.vertices=rect,.vertex_count=4,.closed=1},
                             {.layer="Walls",.kind=1,.a={230,25,0},.radius=6}};
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,shapes,2,&seed,&mid,&m) && seed==0x4a);
        char temp[1024];
        assert(strlen(argv[3])<1000);
        snprintf(temp,sizeof temp,"%s.boundaries.dwg",argv[3]);
        FILE *f=fopen(temp,"wbx");
        assert(f && fwrite(mid,1,m,f)==m && !fclose(f));
        uint64_t loops[]={0x4a,0x4b,0x40};
        double dash[]={3,-2};
        OCHatchRow row={0,0,0,0,6,2,dash};
        OCAddition a[]={{.kind=12,.layer="Walls",.hatch_color=30,.loop_count=2,.loops=loops,
                         .restyle=1,.rows=1,.pattern=&row},
                        {.kind=12,.layer="Symbols",.hatch_color=256,.loop_count=1,.loops=loops+2}};
        loops[2]=0x4b;
        assert(oc_append_dwg(temp,mid,m,NULL,0,NULL,0,a,2,&seed,&out,&length) && !out);
        loops[2]=0x3f;
        assert(oc_append_dwg(temp,mid,m,NULL,0,NULL,0,a,2,&seed,&out,&length) && !out);
        loops[2]=0x40;
        int rc=oc_append_dwg(temp,mid,m,NULL,0,NULL,0,a,2,&seed,&out,&length);
        fprintf(stderr,"New fill status=%d, seed=%x, bytes=%zu\n",rc,seed,length);
        assert(!rc && seed==0x4c);
        f=fopen(argv[3],"wbx");
        assert(f && fwrite(out,1,length,f)==length && !fclose(f));
        Dwg_Data d={0};
        rc=dwg_read_file(argv[3],&d);
        fprintf(stderr,"New fill reread status=%d\n",rc);
        assert(!rc);
        for(unsigned i=0;i<2;i++){
            Dwg_Object *o=dwg_resolve_handle(&d,seed+i);
            assert(o && o->fixedtype==DWG_TYPE_HATCH && o->tio.entity->color.index==a[i].hatch_color);
            Dwg_Entity_HATCH *h=o->tio.entity->tio.HATCH;
            assert(h && h->is_associative && h->num_paths==a[i].loop_count && h->is_solid_fill==i);
            for(unsigned j=0;j<h->num_paths;j++){
                Dwg_HATCH_Path *path=h->paths+j;
                assert(path->num_boundary_handles==1 && path->boundary_handles[0]->absolute_ref==a[i].loops[j]);
                Dwg_Object *b=dwg_resolve_handle(&d,a[i].loops[j]);
                assert(b && b->tio.entity->num_reactors==1 && b->tio.entity->reactors[0]->absolute_ref==seed+i);
                if(!i && !j)assert(path->closed && path->num_segs_or_paths==4 && path->polyline_paths[0].bulge==.25);
                else assert(path->segs[0].curve_type==2 && path->segs[0].radius==b->tio.entity->tio.CIRCLE->radius);
            }
        }
        dwg_free(&d);
        OCAddition changes[]={shapes[0],{.target=seed,.kind=10}};
        changes[0].target=0x4a;
        rect[1].x=265;
        rect[0].bulge=-.1;
        OCCurveUpdate hole={.handle=0x4b,.center={231,25,0},.radius=7};
        uint8_t *res=NULL;
        size_t size=0;
        OCStyleUpdate colors[]={{0x4a,"Grid",1,0},{0x4b,"Grid",5,0},{0,"Symbols",2,1}};
        assert(!oc_style_dwg(argv[3],out,length,colors,3,&res,&size));
        char *painted=malloc(strlen(argv[3])+16);
        assert(painted);
        sprintf(painted,"%s.paint.dwg",argv[3]);
        FILE *fp=fopen(painted,"wbx");
        assert(fp && fwrite(res,1,size,fp)==size && !fclose(fp));
        free(res);
        Dwg_Data styled={0};
        assert(!dwg_read_file(painted,&styled));
        Dwg_Object *frame=dwg_resolve_handle(&styled,0x4a);
        assert(frame && frame->tio.entity->color.index==1 && frame->tio.entity->num_reactors==1);
        assert(frame->tio.entity->reactors[0]->absolute_ref==0x4c);
        assert(frame->tio.entity->tio.LWPOLYLINE->bulges[0]==.25);
        assert(dwg_resolve_handle(&styled,0x4c)->tio.entity->tio.HATCH->paths[0].boundary_handles[0]->absolute_ref==0x4a);
        dwg_free(&styled);
        free(painted);
        OCAddition offset=shapes[0];
        offset.parent=0x4a;
        unsigned detached=0;
        assert(!oc_append_dwg(argv[3],out,length,NULL,0,NULL,0,&offset,1,&detached,&res,&size));
        free(res);
        changes[0].closed=0;
        assert(oc_append_dwg(argv[3],out,length,NULL,0,&hole,1,changes,2,&seed,&res,&size));
        changes[0].closed=1;
        rc=oc_append_dwg(argv[3],out,length,NULL,0,&hole,1,changes,2,&seed,&res,&size);
        fprintf(stderr,"Mixed linked outline and hole status=%d\n",rc);
        assert(!rc && res);
        snprintf(temp,sizeof temp,"%s.revised.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(res,1,size,f)==size && !fclose(f));
        memset(&d,0,sizeof d);
        assert(!dwg_read_file(temp,&d));
        Dwg_Entity_HATCH *revised=dwg_resolve_handle(&d,0x4c)->tio.entity->tio.HATCH;
        assert(revised->paths[0].polyline_paths[1].point.x==265 &&
               revised->paths[0].polyline_paths[0].bulge==-.1 &&
               revised->paths[1].segs->radius==7 && revised->paths[1].segs->center.x==231);
        dwg_free(&d);
        OCAddition more={.kind=1,.layer="Walls",.a={310,25,0},.radius=5};
        uint8_t *third=NULL,*fourth=NULL;
        size_t tsize=0,fsize=0;
        assert(!oc_append_dwg(temp,res,size,NULL,0,NULL,0,&more,1,&seed,&third,&tsize) && seed==0x4e);
        snprintf(temp,sizeof temp,"%s.circle.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(third,1,tsize,f)==tsize && !fclose(f));
        uint64_t key=seed;
        OCAddition fresh={.kind=12,.layer="Walls",.loop_count=1,.loops=&key,.hatch_color=5};
        assert(!oc_append_dwg(temp,third,tsize,NULL,0,NULL,0,&fresh,1,&seed,&fourth,&fsize) && seed==0x4f);
        snprintf(temp,sizeof temp,"%s.more.dwg",argv[3]);
        f=fopen(temp,"wbx");
        assert(f && fwrite(fourth,1,fsize,f)==fsize && !fclose(f));
        memset(&d,0,sizeof d);
        assert(!dwg_read_file(temp,&d));
        assert(dwg_resolve_handle(&d,0x4e)->tio.entity->reactors[0]->absolute_ref==0x4f);
        assert(dwg_resolve_handle(&d,0x4f)->tio.entity->tio.HATCH->paths[0].boundary_handles[0]->absolute_ref==0x4e);
        assert(dwg_resolve_handle(&d,0x4b)->tio.entity->reactors[0]->absolute_ref==0x4c);
        assert(dwg_resolve_handle(&d,0x40)->tio.entity->reactors[0]->absolute_ref==0x4d);
        assert(dwg_resolve_handle(&d,0x4c)->tio.entity->tio.HATCH->paths[1].segs[0].radius==7);
        dwg_free(&d);
        fprintf(stderr,"Third fill appended with original links intact\n");
        free(third);free(fourth);free(res);
        free(input);free(mid);free(out);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--profiles")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCHatchRow row={0,0,0,0,6,0,NULL};
        OCAddition a[4];
        for(unsigned i=0;i<4;i++)
            a[i]=(OCAddition){.target=0x31+i*2,.kind=10,.restyle=1,.rows=1,.pattern=&row};
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,a,4,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        Dwg_Data before={0},after={0};
        assert(!dwg_read_file(argv[2],&before) && !dwg_read_file(argv[3],&after));
        for(unsigned i=0;i<4;i++){
            Dwg_Object *x=dwg_resolve_handle(&before,a[i].target), *y=dwg_resolve_handle(&after,a[i].target);
            assert(x && y && y->fixedtype==DWG_TYPE_HATCH);
            Dwg_Entity_HATCH *p=x->tio.entity->tio.HATCH,*q=y->tio.entity->tio.HATCH;
            assert(p->num_paths==q->num_paths && q->num_deflines==1 && q->deflines[0].offset.y==6);
            for(unsigned j=0;j<p->num_paths;j++){
                assert(p->paths[j].num_segs_or_paths==q->paths[j].num_segs_or_paths);
                for(unsigned k=0;k<p->paths[j].num_segs_or_paths;k++)
                    assert(p->paths[j].segs[k].curve_type==q->paths[j].segs[k].curve_type);
            }
        }
        dwg_free(&before);dwg_free(&after);
        free(input);free(output);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--hatch-color")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition a={.target=0x31,.kind=10,.hatch_color=257};
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&a,1,&seed,&output,&length));
        a.hatch_color=256;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&a,1,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input);free(output);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *obj=dwg_resolve_handle(&data,0x31);
        assert(obj && obj->fixedtype==DWG_TYPE_HATCH && obj->tio.entity->color.index==256);
        Dwg_Entity_HATCH *h=obj->tio.entity->tio.HATCH;
        assert(h->is_associative && h->is_solid_fill && h->num_paths==2);
        for(unsigned j=0;j<2;j++)assert(h->paths[j].boundary_handles[0]->absolute_ref==0x2f+j);
        dwg_free(&data);
        return 0;
    }
    if(argc==4 && (!strcmp(argv[1],"--mixed-fill") || !strcmp(argv[1],"--hatch") || !strcmp(argv[1],"--hatch-fixed"))){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        double dashes[]={3.,-2.};
        OCHatchRow rows[]={{0,0,0,0,6,0,NULL},{acos(-1.)/2,0,0,-4,0,2,dashes}};
        OCAddition a={.target=0x31,.kind=10,.restyle=1,.rows=2,.pattern=rows};
        int recolor=argc==4 && !strcmp(argv[1],"--hatch-fixed");
        uint8_t roles[]={1,16};
        if(recolor){
            a.hatch_color=30;
            a.roles=roles;
            a.loop_count=2;
            a.hatch_mode=2;
        }
        OCCurveUpdate curve={.handle=0x30,.center={3,0,0},.radius=7};
        int mixed=!strcmp(argv[1],"--mixed-fill");
        OCAddition batch[]={a,{.layer="0",.a={40,2,0},.b={48,7,0}},
            {.layer="0",.kind=2,.a={60,8,0},.radius=3,.start=0,.end=1.5}};
        if(mixed){
            batch[1].parent=0x2f;
            assert(oc_append_dwg(argv[2],input,n,NULL,0,&curve,1,batch,3,&seed,&output,&length));
            batch[1].parent=0;
        }
        int status=oc_append_dwg(argv[2],input,n,NULL,0,&curve,1,batch,mixed?3:1,&seed,&output,&length);
        printf("DWG hatch status %d length %zu\n",status,length);
        if(status)return status;
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input);free(output);
        input=load(argv[3],&n);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *obj=dwg_resolve_handle(&data,0x31);
        assert(obj && obj->fixedtype==DWG_TYPE_HATCH);
        Dwg_Entity_HATCH *h=obj->tio.entity->tio.HATCH;
        if(mixed){
            Dwg_Object *line=dwg_resolve_handle(&data,seed),*arc=dwg_resolve_handle(&data,seed+1);
            assert(line && line->fixedtype==DWG_TYPE_LINE && line->tio.entity->tio.LINE->end.y==7);
            assert(arc && arc->fixedtype==DWG_TYPE_ARC && arc->tio.entity->tio.ARC->radius==3);
        }
        assert(obj->tio.entity->color.index==(recolor?30:4));
        if(recolor)assert(h->style==1 && h->paths[1].flag==16);
        assert(h->is_associative && h->num_paths==2 && h->num_deflines==2);
        for(unsigned j=0;j<2;j++){
            Dwg_HATCH_Path *p=h->paths+j;
            assert(p->num_boundary_handles==1 && p->boundary_handles[0]->absolute_ref==0x2f+j);
            Dwg_Object *src=dwg_resolve_handle(&data,0x2f+j);
            assert(src && src->fixedtype==DWG_TYPE_CIRCLE && src->tio.entity->num_reactors==1);
            assert(src->tio.entity->reactors[0]->absolute_ref==0x31);
            assert(p->segs[0].radius==(j?7:25) && p->segs[0].center.x==(j?3:0));
        }
        dwg_free(&data);
        if(mixed){
            OCStyleUpdate layer={0,"Outline",3,0};
            assert(!oc_create_layers_dwg(argv[3],input,n,&layer,1,&output,&length));
            char *styled=malloc(strlen(argv[3])+20);
            assert(styled);
            sprintf(styled,"%s.layer.dwg",argv[3]);
            FILE *flayer=fopen(styled,"wbx");
            assert(flayer && fwrite(output,1,length,flayer)==length && !fclose(flayer));
            OCStyleUpdate styles[]={{0x30,"Outline",5,0},{0x34,"Outline",1,0},{0,"Outline",3,1},{0,"0",2,0}};
            uint8_t *paint=NULL;
            size_t paintSize=0;
            assert(!oc_style_dwg(styled,output,length,styles,4,&paint,&paintSize));
            free(output);
            sprintf(styled,"%s.paint.dwg",argv[3]);
            flayer=fopen(styled,"wbx");
            assert(flayer && fwrite(paint,1,paintSize,flayer)==paintSize && !fclose(flayer));
            Dwg_Data colored={0};
            assert(!dwg_read_file(styled,&colored));
            Dwg_Object *hole=dwg_resolve_handle(&colored,0x30);
            assert(hole && hole->tio.entity->color.index==5 && hole->tio.entity->num_reactors==1);
            assert(hole->tio.entity->reactors[0]->absolute_ref==0x31);
            assert(dwg_resolve_handle(&colored,0x31)->tio.entity->tio.HATCH->paths[1].boundary_handles[0]->absolute_ref==0x30);
            dwg_free(&colored);
            OCStyleUpdate restore[]={{0x30,"0",256,0},{0x34,"0",256,0},{0,"Outline",3,0},{0,"0",7,0}};
            assert(!oc_style_dwg(styled,paint,paintSize,restore,4,&output,&length));
            size_t beforeSize=0;
            sprintf(styled,"%s.layer.dwg",argv[3]);
            uint8_t *before=load(styled,&beforeSize);
            assert(length==beforeSize && !memcmp(output,before,length));
            free(before);free(output);free(paint);free(styled);
            OCRemoval denied[]={{0x30,1},{0x32,1}};
            assert(oc_erase_dwg(argv[3],input,n,denied,2,&output,&length) && !output && !length);
            OCRemoval erase[]={{0x32,1},{0x33,1},{0x34,3},{seed,0},{seed+1,2}};
            assert(!oc_erase_dwg(argv[3],input,n,erase,5,&output,&length));
            char *shorter=malloc(strlen(argv[3])+16);
            assert(shorter);
            sprintf(shorter,"%s.cut.dwg",argv[3]);
            FILE *fcut=fopen(shorter,"wbx");
            assert(fcut && fwrite(output,1,length,fcut)==length && !fclose(fcut));
            free(output);
            Dwg_Data cut={0};
            assert(!dwg_read_file(shorter,&cut));
            Dwg_Object *kept=dwg_resolve_handle(&cut,0x31);
            assert(kept && kept->tio.entity->tio.HATCH->paths[1].boundary_handles[0]->absolute_ref==0x30);
            assert(!kept->tio.entity->next_entity->absolute_ref);
            assert(dwg_resolve_handle(&cut,0x30)->tio.entity->reactors[0]->absolute_ref==0x31);
            assert(dwg_model_space_object(&cut)->tio.object->tio.BLOCK_HEADER->last_entity->absolute_ref==0x31);
            dwg_free(&cut);
            uint64_t boundary=0x33;
            OCAddition addedFill={.kind=12,.layer="0",.hatch_color=30,.loop_count=1,.loops=&boundary};
            unsigned newId=0;
            assert(!oc_append_dwg(argv[3],input,n,NULL,0,NULL,0,&addedFill,1,&newId,&output,&length));
            sprintf(shorter,"%s.adj.dwg",argv[3]);
            fcut=fopen(shorter,"wbx");
            assert(fcut && fwrite(output,1,length,fcut)==length && !fclose(fcut));
            uint8_t *result=NULL;
            size_t resultSize=0;
            assert(oc_erase_dwg(shorter,output,length,erase,2,&result,&resultSize) && !result);
            assert(!oc_erase_dwg(shorter,output,length,erase,1,&result,&resultSize));
            free(output);
            sprintf(shorter,"%s.gap.dwg",argv[3]);
            fcut=fopen(shorter,"wbx");
            assert(fcut && fwrite(result,1,resultSize,fcut)==resultSize && !fclose(fcut));
            free(result);
            Dwg_Data gap={0};
            assert(!dwg_read_file(shorter,&gap));
            Dwg_Object *neighbor=dwg_resolve_handle(&gap,0x33);
            assert(neighbor && neighbor->tio.entity->prev_entity->absolute_ref==0x31);
            assert(neighbor->tio.entity->num_reactors==1 && neighbor->tio.entity->reactors[0]->absolute_ref==newId);
            assert(dwg_resolve_handle(&gap,newId)->tio.entity->tio.HATCH->paths[0].boundary_handles[0]->absolute_ref==0x33);
            dwg_free(&gap);
            free(shorter);
            OCAddition copies[]={
                {.layer="0",.parent=seed,.a={140,2,0},.b={148,7,0}},
                {.layer="0",.parent=0x30,.kind=1,.a={103,0,0},.radius=7}};
            unsigned first=0;
            assert(!oc_append_dwg(argv[3],input,n,NULL,0,NULL,0,copies,2,&first,&output,&length));
            char *duplicate=malloc(strlen(argv[3])+16);
            assert(duplicate);
            sprintf(duplicate,"%s.copies.dwg",argv[3]);
            FILE *fcopy=fopen(duplicate,"wbx");
            assert(fcopy && fwrite(output,1,length,fcopy)==length && !fclose(fcopy));
            free(output);
            Dwg_Data copied={0};
            assert(!dwg_read_file(duplicate,&copied));
            Dwg_Object *round=dwg_resolve_handle(&copied,first+1);
            assert(round && round->fixedtype==DWG_TYPE_CIRCLE && !round->tio.entity->num_reactors);
            assert(dwg_resolve_handle(&copied,0x31)->tio.entity->tio.HATCH->paths[1].boundary_handles[0]->absolute_ref==0x30);
            dwg_free(&copied);
            free(duplicate);
            OCLineUpdate move={.handle=seed,.a={43,6,0},.b={51,11,0}};
            OCCurveUpdate edits[]={{.handle=0x30,.center={3,0,0},.radius=7},
                {.handle=0x32,.center={81,9,0},.radius=11},
                {.handle=seed+1,.arc=1,.center={65,9,0},.radius=4,.start=0,.end=1.5}};
            assert(oc_patch_geometry(argv[3],input,n,&move,1,NULL,0)==4);
            assert(!oc_append_dwg(argv[3],input,n,&move,1,NULL,0,NULL,0,&seed,&output,&length));
            free(output);
            assert(oc_append_dwg(argv[3],input,n,&move,1,edits,3,NULL,0,&seed,&output,&length));
            assert(!oc_append_dwg(argv[3],input,n,&move,1,edits,3,&a,1,&seed,&output,&length));
            char *path=malloc(strlen(argv[3])+16);
            assert(path);
            sprintf(path,"%s.moved.dwg",argv[3]);
            FILE *moved=fopen(path,"wbx");
            assert(moved && fwrite(output,1,length,moved)==length && !fclose(moved));
            free(output);
            Dwg_Data check={0};
            assert(!dwg_read_file(path,&check));
            Dwg_Object *fill=dwg_resolve_handle(&check,0x31);
            assert(fill && fill->tio.entity->tio.HATCH->paths[1].boundary_handles[0]->absolute_ref==0x30);
            dwg_free(&check);
            free(path);
        }
        a.rows=0;
        a.pattern=NULL;
        assert(!oc_append_dwg(argv[3],input,n,NULL,0,NULL,0,&a,1,&seed,&output,&length));
        free(output);
        a.restyle=0;
        a.roles=NULL;
        a.hatch_mode=0;
        curve.radius=1;
        assert(!oc_append_dwg(argv[3],input,n,NULL,0,&curve,1,&a,1,&seed,&output,&length));
        free(output);
        a.restyle=1;
        curve.handle=0x31;
        assert(oc_append_dwg(argv[3],input,n,NULL,0,&curve,1,&a,1,&seed,&output,&length));
        a.rows=2;
        assert(oc_append_dwg(argv[3],input,n,NULL,0,NULL,0,&a,1,&seed,&output,&length));
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--mtext")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        char text[16386];
        OCAddition edit={.kind=9,.target=0x45,.value=text};
        int sizes[]={16385,1,255,256,257,16384,600};
        for(unsigned i=0;i<sizeof sizes/sizeof sizes[0];i++){
            int len=sizes[i];
            memset(text,'A',len);
            if(len>10)memcpy(text,"NOTES\\P",7);
            text[len]=0;
            int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length);
            if(len>16384){assert(status && !output);continue;}
            assert(!status && output);
            FILE *f=fopen(argv[3],i==1?"wbx":"wb");
            assert(f && fwrite(output,1,length,f)==length && !fclose(f));
            Dwg_Data data={0};
            assert(!dwg_read_file(argv[3],&data));
            Dwg_Object *o=dwg_resolve_handle(&data,0x45);
            assert(o && o->fixedtype==DWG_TYPE_MTEXT);
            Dwg_Entity_MTEXT *m=o->tio.entity->tio.MTEXT;
            assert(!strcmp(m->text,text) && m->rect_width==90 && m->text_height==4 && m->attachment==1);
            dwg_free(&data);
            free(output);
        }
        free(input);
        puts("Verified native MTEXT length boundaries");
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--text")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition edit={.kind=8,.target=0x40,.value="Label-2026"};
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        edit.target=0x45;
        edit.value="Invalid\nLabel";
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        char longText[257];
        memset(longText,'W',256);
        longText[256]=0;
        edit.value=longText;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length) && !output);
        longText[255]=0;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        free(output);
        edit.value="Label-2026";
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input); free(output);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--circle-cut")){
        size_t n,length=0;
        uint32_t seed=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        OCAddition edit={.kind=7,.target=0x40,.a={75,70,0},.radius=6};
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        edit.end=acos(-1.);
        edit.target=0x3f;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        edit.target=0x40;
        assert(!oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length));
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input); free(output);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--erase")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        OCRemoval removed[]={{0x33,0},{0x3a,3},{0x3b,0},{0x3f,2},{0x40,1},{0x43,1}};
        OCRemoval bad[]={{0x33,1},{0x33,0},{0x33,0},{0x45,0},{0xffff,0}};
        for(int i=0;i<5;i++){
            if(i==2) continue;
            assert(oc_erase_dwg(argv[2],input,n,bad+i,i==1?2:1,&output,&length));
            assert(!output && !length);
        }
        input[5091]^=1;
        assert(oc_erase_dwg(argv[2],input,n,removed,6,&output,&length) && !output);
        input[5091]^=1;
        int status=oc_erase_dwg(argv[2],input,n,removed,6,&output,&length);
        printf("erase status %d length %zu\n",status,length);
        if(status) return status;
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length && !fclose(f));
        free(input); free(output);
        return 0;
    }
    if(argc==4 && (!strcmp(argv[1],"--attributes") || !strcmp(argv[1],"--unicode"))){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition changes[]={
            {.kind=6,.target=0x40,.parent=0x42,.value="PUMP-A-1001"},
            {.kind=6,.target=0x48,.parent=0x46,.value="B2"}
        };
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,changes,2,&seed,&output,&length));
        assert(!output && !length);
        changes[0].parent=0x3e;
        if(!strcmp(argv[1],"--unicode")){
            changes[0].value="\\U+6CF5\\U+7EC4-A1";
            changes[1].value="\\U+9600-2";
            if(input[19]==39){
                changes[0].value="\xb1\xc3\xd7\xe9-A1";
                changes[1].value="\xb7\xa7-2";
            }
        }
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,changes,2,&seed,&output,&length);
        printf("Attribute status %d, %zu bytes\n",status,length);
        fflush(stdout);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        for(unsigned i=0;i<2;i++){
            Dwg_Object *o=dwg_resolve_handle(&data,changes[i].target);
            assert(o && o->fixedtype==DWG_TYPE_ATTRIB);
            Dwg_Entity_ATTRIB *attr=o->tio.entity->tio.ATTRIB;
            assert(!strcmp(attr->tag,"ID") && !strcmp(attr->text_value,changes[i].value));
        }
        dwg_free(&data);
        free(output);
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--private-line")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition edit={.kind=5,.parent=0x45,.a={1,0},.b={1,0},.target=0x48};
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,&edit,1,&seed,&output,&length);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        free(output);
        free(input);
        return 0;
    }
    if(argc==6 && !strcmp(argv[1],"--clone")){
        size_t n,length=0,used=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCBlockPart parts[100];
        unsigned ref=strtoul(argv[4],NULL,16),def=strtoul(argv[5],NULL,16);
        int status=oc_clone_dwg(argv[2],input,n,ref,def,parts,100,&used,&seed,&output,&length);
        printf("Clone status %d, %zu bytes, definition %x, members %zu\n",status,length,seed,used);
        fflush(stdout);
        assert(!status && output && used>0);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *o=dwg_resolve_handle(&data,ref);
        assert(o && o->tio.entity->tio.INSERT->block_header->absolute_ref==seed);
        for(size_t i=0;i<used;i++){
            Dwg_Object *m=dwg_resolve_handle(&data,parts[i].new_id);
            assert(m && m->tio.entity->ownerhandle->absolute_ref==seed);
        }
        dwg_free(&data);
        free(output);
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--member")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition changes[]={
            {.kind=5,.parent=0x34,.a={1,2},.b={1,1},.target=0x33},
            {.kind=4,.parent=0x34,.a={3,4},.b={0,2},.target=0x39},
            {.kind=4,.parent=0x3b,.layer="Doors",.a={50,5},.b={0,1},.start=-1}
        };
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,changes,3,&seed,&output,&length));
        assert(!output && !length);
        changes[0].parent=0x30;
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,changes,3,&seed,&output,&length);
        printf("Shared LINE status %d, %zu bytes\n",status,length);
        fflush(stdout);
        assert(!status && output && seed==0x41);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *o=dwg_resolve_handle(&data,0x33);
        assert(o && o->fixedtype==DWG_TYPE_LINE && o->tio.entity->ownerhandle->absolute_ref==0x30);
        Dwg_Entity_LINE *l=o->tio.entity->tio.LINE;
        assert(l->start.x==3 && l->start.y==3 && l->end.x==6 && l->end.y==6);
        dwg_free(&data);
        free(output);
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--block-array")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition edits[]={
            {.kind=4,.parent=0x39,.layer="Doors",.a={50,5},.b={0,1},.start=-1},
            {.kind=4,.parent=0x3b,.layer="Doors",.a={70,5},.b={-1,0},.end=-1}
        };
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,edits,2,&seed,&output,&length);
        printf("INSERT array status %d, %zu bytes, first %x\n",status,length,seed);
        fflush(stdout);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        Dwg_Data data={0};
        assert(!dwg_read_file(argv[3],&data));
        Dwg_Object *o=dwg_resolve_handle(&data,0x34);
        assert(o && o->fixedtype==DWG_TYPE_BLOCK_HEADER);
        Dwg_Object_BLOCK_HEADER *b=o->tio.object->tio.BLOCK_HEADER;
        assert((seed==0x41 || seed==0x43) && b && b->num_inserts==seed-0x41+4);
        for(unsigned i=0;i<b->num_inserts;i++){
            unsigned expected=i<2?0x39+2*i:0x41+i-2;
            assert(b->inserts[i]->absolute_ref==expected);
        }
        dwg_free(&data);
        free(output);
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--inserts")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCAddition edits[]={
            {.kind=4,.parent=0x30,.a={1,2},.b={1,0},.target=0x37},
            {.kind=4,.parent=0x34,.a={3,4},.b={0,2},.target=0x39}
        };
        edits[0].b.y=1;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,edits,2,&seed,&output,&length));
        assert(!output && !length);
        edits[0].b.y=0;
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,edits,2,&seed,&output,&length);
        printf("INSERT status %d, %zu bytes\n",status,length);
        fflush(stdout);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        free(output);
        free(input);
        return 0;
    }
    if(argc==4 && !strcmp(argv[1],"--paths")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0;
        OCVertexData vertices[]={{10,20,0.5,1,2},{30,20,-0.25,2,0},{30,40},{10,40}};
        OCAddition shapes[]={
            {.kind=3,.vertices=vertices,.vertex_count=4,.closed=1,.target=0x3a},
            {.kind=3,.vertices=vertices,.vertex_count=3,.a={0,0,5},.layer="Walls"}
        };
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,shapes,2,&seed,&output,&length);
        printf("Path status %d, %zu bytes\n",status,length);
        fflush(stdout);
        assert(!status && seed==0x4a);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        // Shorten the last path and link a new entity after its shifted handle stream.
        OCAddition again[]={
            {.kind=3,.vertices=vertices+2,.vertex_count=2,.a={0,0,5},.target=0x4a},
            {.layer="Walls",.a={0,0,0},.b={3,4,0}}
        };
        uint8_t *second=NULL;
        size_t updated=0;
        assert(!oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,again,1,&seed,&second,&updated));
        assert(updated<length);
        free(second);
        assert(!oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,again,2,&seed,&second,&updated));
        assert(seed==0x4b);
        free(second);
        again[0].a.z=0;
        assert(oc_append_dwg(argv[3],output,length,NULL,0,NULL,0,again,1,&seed,&second,&updated));
        assert(!second && !updated);
        shapes[0].target=0x3b;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,shapes,1,&seed,&second,&updated));
        shapes[0].target=0x3a;
        vertices[0].end=-1;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,shapes,1,&seed,&second,&updated));
        vertices[0].end=NAN;
        assert(oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,shapes,1,&seed,&second,&updated));
        assert(!second && !updated);
        free(input);
        free(output);
        return 0;
    }
    if(argc==6 && !strcmp(argv[1],"--batch")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        unsigned seed=0,count=atoi(argv[4]);
        assert(count && count<=10000);
        OCAddition *batch=calloc(count,sizeof *batch);
        assert(batch);
        for(unsigned i=0;i<count;i++)
            batch[i]=(OCAddition){.layer=argv[5],.a={i,-10,0},.b={i,-20,0}};
        int status=oc_append_dwg(argv[2],input,n,NULL,0,NULL,0,batch,count,&seed,&output,&length);
        printf("Batch status %d, %u lines from %x\n",status,count,seed);
        fflush(stdout);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        free(batch);
        free(input);
        free(output);
        return 0;
    }
    if(argc>=5 && !strcmp(argv[1],"--pages")){
        size_t n,length=0;
        uint8_t *input=load(argv[2],&n),*output=NULL;
        OCLineUpdate lines[2];
        assert(argc<=6);
        for(int i=4;i<argc;i++){
            uint64_t handle=strtoull(argv[i],NULL,16);
            const int x=argc==5?2299:(i==4?12:1200);
            lines[i-4]=(OCLineUpdate){handle,{x,0,0},{-30,15,0}};
        }
        int status=oc_repack_dwg(argv[2],input,n,lines,argc-4,NULL,0,&output,&length);
        if(status) fprintf(stderr,"Multi-page relocation failed: %d\n",status);
        assert(!status && output);
        FILE *f=fopen(argv[3],"wbx");
        assert(f && fwrite(output,1,length,f)==length);
        fclose(f);
        free(input);
        free(output);
        return 0;
    }
    assert(argc==6);
    size_t n;
    uint8_t *original=load(argv[1],&n),*copy=malloc(n);
    assert(copy && n>5222);
    OCLineUpdate updates[]={{0x3b,{150,0,0},{150,60,0}},{0x3e,{120,30,0},{120,90,0}}};
    memcpy(copy,original,n);
    int result=oc_patch_dwg(argv[1],copy,n,updates,2);
    printf("AC1015 patch result %d\n",result);
    assert(!result);
    size_t changed=0;
    for(size_t j=0;j<n;j++) if(original[j]!=copy[j]){
        // Only the coordinate bits and two CRC bytes of the two fixture lines.
        assert((j>=5052+10 && j<=5052+35) || (j>=5052+39 && j<=5052+40) ||
               (j>=5181+10 && j<=5181+35) || (j>=5181+39 && j<=5181+40));
        changed++;
    }
    assert(changed>0);
    printf("%zu changed bytes of %zu\n",changed,n);
    OCCurveUpdate curves[]={{0x3f,{32,62,0},20,0,acos(-1.)/3,1},{0x40,{76,72,0},8,0,0,0}};
    result=oc_patch_geometry(argv[1],copy,n,NULL,0,curves,2);
    printf("AC1015 curve result %d\n",result);
    assert(!result);
    size_t curve_bytes=0;
    for(size_t j=5222;j<n;j++) if(original[j]!=copy[j]){
        assert((j>=5233 && j<=5268) || (j>=5272 && j<=5273) ||
               (j>=5286 && j<=5311) || (j>=5315 && j<=5316));
        curve_bytes++;
    }
    assert(curve_bytes==22);
    printf("%zu changed bytes including two lines, circle and arc\n",changed+curve_bytes);
    FILE *out=fopen(argv[2],"wbx");
    assert(out && fwrite(copy,1,n,out)==n);
    fclose(out);
    memcpy(copy,original,n);
    curves[0].start=0.5; // Would grow a compressed bit-double.
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    uint8_t *grown=NULL;
    size_t length=0;
    OCLineUpdate diagonal={0x3b,{30,0,0},{36,60,0}};
    int status=oc_repack_dwg(argv[1],original,n,&diagonal,1,curves,1,&grown,&length);
    printf("Relocation result %d, %zu bytes\n",status,length);
    fflush(stdout);
    assert(!status && grown && length==n+16);
    // Match every untouched record by physical order even as addresses move.
    size_t before=1502,after=1502;
    unsigned untouched=0;
    while(before<5712){
        size_t old_size=original[before]+256*original[before+1]+4;
        size_t new_size=grown[after]+256*grown[after+1]+4;
        assert(before+old_size<=5712 && after+new_size<=5728);
        if(before==5050 || before==5222) assert(new_size==old_size+8);
        else {
            assert(new_size==old_size && !memcmp(original+before,grown+after,old_size));
            untouched++;
        }
        before+=old_size;
        after+=new_size;
    }
    assert(untouched==71 && before==5712 && after==5728);
    assert(!memcmp(original+97,grown+97,1502-97));
    assert(!memcmp(original+5883,grown+5899,n-5883));
    out=fopen(argv[4],"wbx");
    assert(out && fwrite(grown,1,length,out)==length);
    fclose(out);
    free(grown);
    unsigned seed=0;
    OCAddition added[]={
        {.layer="Walls",.parent=0x3b,.a={31,2,0},.b={31,62,0}},
        {.layer="Walls",.kind=1,.a={10,20,0},.radius=5},
        {.layer="Walls",.kind=2,.a={10,20,0},.radius=9,.start=0.25,.end=2}
    };
    status=oc_append_dwg(argv[1],original,n,&diagonal,1,curves,1,added,3,&seed,&grown,&length);
    printf("Append result %d, %zu bytes, first %x\n",status,length,seed);
    fflush(stdout);
    assert(!status && grown && seed==0x4a);
    out=fopen(argv[5],"wbx");
    assert(out && fwrite(grown,1,length,out)==length);
    fclose(out);
    size_t updated_length=0;
    uint8_t *updated=NULL;
    assert(!oc_append_dwg(argv[5],grown,length,NULL,0,NULL,0,added,1,&seed,&updated,&updated_length));
    assert(seed==0x4d && updated_length>length);
    free(updated);
    free(grown);
    OCVertexData rect[]={{10,20},{190,20},{190,120},{10,120}};
    OCAddition mixed[]={
        {.layer="Symbols",.parent=0x40,.kind=1,.a={85,90,0},.radius=6},
        {.layer="Symbols",.parent=0x3f,.kind=2,.a={40,80,0},.radius=18,.end=acos(-1.)/2},
        {.layer="Walls",.parent=0x3a,.kind=3,.vertices=rect,.vertex_count=4,.closed=1}
    };
    assert(!oc_append_dwg(argv[1],original,n,NULL,0,NULL,0,mixed,3,&seed,&grown,&length));
    assert(seed==0x4a);
    free(grown);
    for(int i=0;i<3;i++){
        uint64_t parent=mixed[i].parent;
        mixed[i].parent=0x3b;
        assert(oc_append_dwg(argv[1],original,n,NULL,0,NULL,0,mixed,3,&seed,&grown,&length));
        assert(!grown && !length);
        mixed[i].parent=parent;
    }
    const size_t invalid_header[]={113,208,633,5887+79,5887+83};
    memcpy(copy,original,n);
    for(size_t j=0;j<sizeof invalid_header/sizeof invalid_header[0];j++){
        copy[invalid_header[j]]^=1;
        assert(oc_append_dwg(argv[1],copy,n,NULL,0,NULL,0,added,3,&seed,&grown,&length));
        assert(!grown && !length);
        copy[invalid_header[j]]^=1;
    }
    assert(oc_append_dwg(argv[1],original,n,NULL,0,NULL,0,added,10001,&seed,&grown,&length));
    assert(!grown && !length);
    added[1].layer="Missing";
    assert(oc_append_dwg(argv[1],original,n,NULL,0,NULL,0,added,3,&seed,&grown,&length));
    assert(!grown && !length);
    const size_t damaged[]={44,79,2542,5712,5730,5881};
    for(size_t j=0;j<sizeof damaged/sizeof damaged[0];j++){
        copy[damaged[j]]^=1;
        assert(oc_repack_dwg(argv[1],copy,n,&diagonal,1,curves,1,&grown,&length)!=0);
        assert(!grown && !length);
        copy[damaged[j]]^=1;
    }
    assert(oc_repack_dwg(argv[1],original,n-1,&diagonal,1,curves,1,&grown,&length)!=0);
    assert(!grown && !length);
    curves[0].start=0;
    curves[0].radius=NAN;
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    curves[0].radius=20;
    assert(oc_patch_geometry(argv[1],copy,5272,NULL,0,curves,1)==4);
    assert(!memcmp(original,copy,n));
    copy[5272]^=1;
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    memcpy(copy,original,n);
    copy[5052+39]^=1;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    memcpy(copy,original,n);
    assert(oc_patch_dwg(argv[1],copy,5052+39,updates,1)!=0);
    assert(oc_patch_dwg(argv[1],copy,n,updates,0)!=0);
    updates[0].b.x=155;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    updates[0].b.x=NAN;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    updates[0].handle=0xdead;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    assert(!memcmp(original,copy,n));
    free(original);
    free(copy);
    copy=load(argv[3],&n);
    updates[0]=(OCLineUpdate){0x30,{1,0,0},{121,0,0}};
    assert(oc_patch_dwg(argv[3],copy,n,updates,1)==3);
    free(copy);
    return 0;
}

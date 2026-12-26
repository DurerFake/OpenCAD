#include "OpenCAD.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
typedef struct {
    uint64_t plan,details;
    int layouts,lines,titles,windows,missing,multiple;
    int fills;
    double height,y;
} Check;
static void sheet(void *ctx,uint64_t id,const void *name,int wide,unsigned order){
    Check *c=ctx;
    assert(!wide && name && order);
    if(!strcmp(name,"Clips")) c->plan=id;
    else if(!strcmp(name,"Plan")) c->plan=id;
    else if(!strcmp(name,"Details")) c->details=id;
    else assert(0);
    c->layouts++;
}
static void edge(void *ctx,uint64_t id,const char *kind,const char *layer,const OCPoint *a,const OCPoint *b){
    Check *c=ctx;
    if(!a || !b){ c->missing++; return; }
    if(!strcmp(kind,"LINE")){ c->lines++; c->y=a->y; }
}
static void title(void *ctx,uint64_t id,const char *layer,const void *bytes,int wide,
                  OCPoint p,double h,double angle,unsigned anchor,const void *tag,int codepage,int independentText,double boxWidth,OCTextFrame frame){
    Check *c=ctx;
    assert(!wide);
    if(c->multiple==2){ c->titles++; return; }
    if(c->height==0) assert(!strcmp(bytes,"A") || !strcmp(bytes,"B"));
    else assert(!strcmp(bytes,c->height==40?"Plan":"Details"));
    c->titles++;
}
static void viewport(void *ctx,const OCSheetWindow *w,const char *const *names,unsigned count){
    Check *c=ctx;
    if(c->multiple==2){
        assert(!count && w->boundary==0x3d+2*c->windows);
        assert(w->center.x==35+60*c->windows && w->width==40 && w->height==40);
        c->windows++;
        return;
    }
    assert(!w->boundary);
    if(c->multiple){
        assert(count==1 && names);
        assert(w->width==50 && w->height==40 && w->view_height==20);
        assert(w->target.x==2 && w->target.y==2 && w->view_x==1 && w->view_y==2);
        assert(w->center.x==30+60*c->windows);
        assert(!strcmp(names[0],c->windows?"Pipe":"Notes"));
        if(c->height==40) assert(w->direction.z==1 && fabs(w->twist-acos(-1.)/2)<1e-12);
        else assert(w->direction.y==-1 && !w->twist);
        c->windows++;
        return;
    }
    assert(!count);
    assert(w->width==80 && w->height==40 && w->view_height==c->height);
    assert(w->center.x==60 && w->center.y==40 && !w->twist);
    c->windows++;
}
static void fill(void *ctx,uint64_t id,const char *layer,const OCHatch *h) {
    Check *c=ctx;
    if(!strcmp(layer,"Wash")) assert(h->vertices==8 && h->points[4].loop==1);
    else assert(!strcmp(layer,"Stripes") && h->rows==1);
    c->fills++;
}
static int load(const char *path,Check *c,uint64_t layout){
    return oc_read_space(path,strstr(path,".dxf")!=NULL,c,edge,title,NULL,NULL,NULL,fill,NULL,
                         NULL,NULL,NULL,layout,sheet,viewport,NULL);
}
int main(int argc,char **argv){
    assert(argc==3 || argc==6 || argc==8 || argc==10);
    for(int i=1;i<argc;i++){
        if(i>=6){
            Check model={.multiple=2},paper={.multiple=2};
            assert(!load(argv[i],&model,0) && model.plan && model.layouts==1);
            if(i>=8) assert(model.lines==1 && model.fills==2 && !model.missing);
            else assert(model.lines==7 && model.titles==4 && !model.missing);
            assert(!load(argv[i],&paper,model.plan));
            assert(paper.windows==3 && paper.titles==3 && !paper.missing);
            printf("Verified three viewport clip references in %s\n",argv[i]);
            continue;
        }
        int multi=i>=3;
        Check model={.multiple=multi};
        assert(!load(argv[i],&model,0));
        assert(model.lines==(multi?5:2) && model.layouts==2 && model.plan && model.details &&
               model.titles==(multi?2:0) && !model.windows && !model.missing);
        for(int j=0;j<2;j++){
            Check c={.height=j?20:40,.multiple=multi};
            assert(!load(argv[i],&c,j?model.details:model.plan));
            assert(c.lines==1 && c.y==j && c.titles==1 && c.windows==(multi?2:1) && !c.missing);
        }
        assert(load(argv[i],&model,0xffffffff)<0);
        printf("Verified model and both layouts in %s\n",argv[i]);
    }
}

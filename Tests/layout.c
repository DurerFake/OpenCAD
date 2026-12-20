#include "OpenCAD.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
typedef struct {
    uint64_t plan,details;
    int layouts,lines,titles,windows,missing;
    double height,y;
} Check;
static void sheet(void *ctx,uint64_t id,const void *name,int wide,unsigned order){
    Check *c=ctx;
    assert(!wide && name && order);
    if(!strcmp(name,"Plan")) c->plan=id;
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
                  OCPoint p,double h,double angle,unsigned anchor){
    Check *c=ctx;
    assert(!wide && !strcmp(bytes,c->height==40?"Plan":"Details"));
    c->titles++;
}
static void viewport(void *ctx,const OCSheetWindow *w){
    Check *c=ctx;
    assert(w->width==80 && w->height==40 && w->view_height==c->height);
    assert(w->center.x==60 && w->center.y==40 && !w->twist);
    c->windows++;
}
static int load(const char *path,Check *c,uint64_t layout){
    return oc_read_space(path,strstr(path,".dxf")!=NULL,c,edge,title,NULL,NULL,NULL,NULL,NULL,
                         NULL,NULL,NULL,layout,sheet,viewport);
}
int main(int argc,char **argv){
    assert(argc==3);
    for(int i=1;i<argc;i++){
        Check model={0};
        assert(!load(argv[i],&model,0));
        assert(model.lines==2 && model.layouts==2 && model.plan && model.details &&
               !model.titles && !model.windows && !model.missing);
        for(int j=0;j<2;j++){
            Check c={.height=j?20:40};
            assert(!load(argv[i],&c,j?model.details:model.plan));
            assert(c.lines==1 && c.y==j && c.titles==1 && c.windows==1 && !c.missing);
        }
        assert(load(argv[i],&model,0xffffffff)<0);
        printf("Verified model and both layouts in %s\n",argv[i]);
    }
}

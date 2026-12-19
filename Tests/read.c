#include "OpenCAD.h"
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <assert.h>
static int segments,unsupported,labels,studio;
static void label(void *ctx,uint64_t id,const char *layer,const void *text,int wide,OCPoint point,double height,double angle) {
    ++labels;
    if(!wide && strcmp(text,"OpenCAD")==0 && strcmp(layer,"Symbols")==0) studio++;
}
static void emit(void *ctx,uint64_t id,const char *kind,const char *layer,const OCPoint *a,const OCPoint *b) {
    if(a && b) {
        if(!segments) printf("%s %s %g,%g -> %g,%g ",kind,layer,a->x,a->y,b->x,b->y);
        ++segments;
    } else ++unsupported;
}
int main(int argc,char **argv){
    OCPoint a={0,0,0},b={3,0,4},c={0,2,0},rect[]={{0,0,0},{3,0,0},{3,4,0},{0,4,0}};
    assert(oc_distance(a,b)==5 && fabs(oc_angle(b,a,c)-90)<1e-9);
    assert(isnan(oc_angle(a,a,b)) && oc_area(rect,4)==12);
    assert(!oc_move_line(&a,&b,120,0));
    assert(!oc_move_line(rect,rect+1,NAN,0) && rect[0].x==0);
    assert(oc_move_line(rect,rect+1,120,0) && rect[0].x==120 && rect[1].x==123);
    assert(oc_move_line(rect,rect+1,-120,0) && rect[0].x==0 && rect[1].x==3);
    int failed=0;
    for(int i=1;i<argc;i++){
        segments=unsupported=labels=studio=0;
        int code=oc_read(argv[i],strstr(argv[i],".dxf")!=NULL,NULL,emit,label);
        printf("%s status=%d segments=%d unsupported=%d\n",argv[i],code,segments,unsupported);
        if(code<0 || !segments) failed++;
        if(strstr(argv[i],"Studio.") && (code!=0 || segments!=661 || unsupported!=0 || studio!=1)) failed++;
    }
    return failed;
}

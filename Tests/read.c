#include "OpenCAD.h"
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <assert.h>
static int segments,unsupported,labels,studio;
static int nested,dimensionEdges,dimensionLabels;
static unsigned styles,unusedLayer,inherited;
static void style(void *ctx,const char *name,uint32_t layer,uint32_t rgb,unsigned flags,const char *source){
    if((strstr((const char*)ctx,"BlockColors.") || strstr((const char*)ctx,"BlockPaint.")) && source){
        assert(!(flags&16));
        assert((!strcmp(source,"North") && rgb==0xff0000) ||
               (!strcmp(source,"South") && rgb==0x00ff00) ||
               (!strcmp(source,"Trim") && rgb==0xff00ff));
        inherited++;
    }
    if(!strstr((const char*)ctx,"Layers.")) return;
    if(flags&32) {
        if(!strcmp(name,"Defpoints")) unusedLayer=1;
        return;
    }
    const unsigned expected[]={0,1,2,4,0,0,0,8,1,1,0};
    assert(styles<11 && (flags&15)==expected[styles]);
    if(styles==0) assert((flags&16) && layer==0xff0000 && rgb==layer);
    if(styles==5) assert(!(flags&16) && rgb==0x00ffff);
    if(styles==6 && strstr((const char*)ctx,".dxf")) assert(rgb==0x3377aa);
    if(styles==9) assert(!strcmp(name,"Services") && rgb==0xffff00);
    if(styles==10) assert(!strcmp(name,"Details") && rgb==0xff00ff);
    ++styles;
}
static unsigned fills;
static void fill(void *ctx,uint64_t id,const char *layer,const OCHatch *h){
    ++fills;
    if(strstr((const char*)ctx,"Islands.")){
        assert(h->islandMode==fills-1 && h->vertices==12 && h->roles);
        assert(h->roles[0]==1 && h->roles[1]==16 && !h->roles[2]);
    }
    if(strstr((const char*)ctx,"Gradients.dxf")){
        const char *names[]={"LINEAR","CYLINDER","INVCYLINDER","SPHERICAL","HEMISPHERICAL",
                             "CURVED","INVSPHERICAL","INVHEMISPHERICAL","INVCURVED"};
        assert(fills<=9 && h->gradient && h->gradientName && !strcmp(h->gradientName,names[fills-1]));
        assert(h->hasColors && !h->singleColor && h->firstRGB==0x1e3d82 && h->lastRGB==0x4becc3);
        assert(h->gradientShift==.25 && fabs(h->angle-acos(-1)/12)<1e-10);
    }
    if(strstr((const char*)ctx,"assoc-")){
        assert(h->verifiedReactors && (h->colorIndex==30 || h->colorIndex==256 || h->colorIndex==5));
    }
    if(strstr((const char*)ctx,"Gasket.")){
        assert(h->vertices==4 && id==0x31);
        double xs[]={25,-25,9,-9};
        for(unsigned j=0;j<4;j++){
            const OCHatchVertex *v=h->points+j;
            assert(v->loop==j/2 && v->boundary==0x2f+j/2 && v->bulge==1 && v->x==xs[j] && v->y==0);
        }
    }
    if(strstr((const char*)ctx,"Splines.")){
        assert(h->vertices==98);
        for(unsigned i=0;i<=96;i++)
            assert(fabs(hypot(h->points[i].x,h->points[i].y)-8)<1e-8);
    }
    if(strstr((const char*)ctx,"Tiles.")){
        double det=h->axisX.x*h->axisY.y-h->axisX.y*h->axisY.x;
        double x=h->origin.x+2*h->axisX.x+3*h->axisY.x;
        double y=h->origin.y+2*h->axisX.y+3*h->axisY.y;
        assert(fills<=6 && fabs(det-(fills<=2?1.5:fills<=4?-0.75:1.0))<1e-9);
        assert(fabs(h->origin.z-(fills<=4?0:4))<1e-9);
        if(fills<=2) assert(fabs(x-20)<1e-9 && fabs(y-9)<1e-9);
        if(fills%2) {
            assert(!strcmp(layer,fills<=4?"Detail":"Assembly") && h->vertices==8);
            if(strstr((const char*)ctx,".dxf")) assert(h->gradient && h->hasColors);
        } else assert(!strcmp(layer,"Paint") && h->rows==1);
        printf("fill %u %s %g,%g z%g det%g grad%u rows%u\n",fills,layer,x,y,h->origin.z,det,h->gradient,h->rows);
    }
    if(strstr((const char*)ctx,"Profiles.")){
        double area=0, pi=acos(-1);
        unsigned first=0;
        for(unsigned i=0;i<h->vertices;i++){
            const OCHatchVertex *a=h->points+i;
            unsigned next=i+1;
            if(next==h->vertices || h->points[next].loop!=a->loop){
                next=first;
                first=i+1;
            }
            const OCHatchVertex *b=h->points+next;
            area+=0.5*(a->x*b->y-b->x*a->y);
        }
        printf("%s signed area %.8g\n",layer,area);
        if(!strcmp(layer,"Rotor")) assert(fabs(area-pi*(900-112.5))<0.15);
        else if(!strcmp(layer,"Slot")) assert(fabs(area+720+225*pi)<0.05);
        else if(!strcmp(layer,"Sector")) assert(fabs(area-75*(pi-atan2(4,3)))<0.02);
        else {
            assert(!strcmp(layer,"Spline"));
            assert(fabs(area+40*26.0/3)<0.05);
        }
    }
    if(strstr((const char*)ctx,"Hatch.dxf")){
        if(!strcmp(layer,"Ring")) assert(h->vertices==8 && h->points[4].loop==1 && !h->rows);
        else if(!strcmp(layer,"Pattern")) assert(h->rows==1 && fabs(h->pattern->angle-acos(-1)/4)<1e-8);
        else {
            assert(!strcmp(layer,"Gradient") && h->gradient && fabs(h->angle-25*acos(-1)/180)<1e-8);
            assert(h->gradientName && !strcmp(h->gradientName,"LINEAR") && !h->singleColor && !h->gradientShift);
            assert(h->hasColors && h->firstRGB==0x143c82 && h->lastRGB==0x32d2a0);
        }
    }
}
static unsigned vertices,closedVertices;
static void vertex(void *ctx,uint64_t id,const char *layer,unsigned index,int closed,OCPoint point,double bulge,double start,double end){
    ++vertices;
    if(strstr((const char *)ctx,"Surfaces.")){
        assert(!closed && point.z==2 && !strcmp(layer,"Band"));
        if(!index) assert(start==1 && end==8);
    }
    if(closed) ++closedVertices;
    if(strstr((const char *)ctx,"Studio.") || strstr((const char *)ctx,"Plan.dxf"))
        assert(index+1==vertices && closed && bulge==0 && start==0 && end==0);
}
static unsigned depth,leaves;
static uint64_t refs[24],defs[24];
static void block(void *ctx,int enter,uint64_t ref,uint64_t def,OCPoint p,OCPoint x,OCPoint y){
    if(enter){
        assert(depth<24);
        refs[depth]=ref; defs[depth]=def; depth++;
        if(strstr((const char *)ctx,"Nested.") && depth==2){
            assert(ref==0x37 && refs[0]==0x39+2*leaves);
            assert(def!=0 && def!=defs[0]);
            assert(fabs(x.x+2)<1e-8 && fabs(y.y+1)<1e-8);
            ++leaves;
        }
    } else {
        assert(depth && ref==refs[depth-1] && def==defs[depth-1]);
        --depth;
    }
}
static int faces,chinese;
static double bracket,wall,fold;
static unsigned polygons,next_triangle;
static void face(void *ctx,const char *layer,OCPoint a,OCPoint b,OCPoint c,uint16_t index,uint16_t count) {
    assert(index==next_triangle && index<count && count<=2046);
    if(!index)++polygons;
    next_triangle=(index+1)%count;
    ++faces;
    if(strstr((const char*)ctx,"Facets.")){
        OCPoint points[]={a,b,c};
        double area=oc_planar_area(points,3);
        if(!strcmp(layer,"Bracket")) bracket+=area;
        if(!strcmp(layer,"Wall")) wall+=area;
        if(!strcmp(layer,"Fold")) fold+=area;
    }
}
static void label(void *ctx,uint64_t id,const char *layer,const void *text,int wide,OCPoint point,double height,double angle,unsigned attachment,const void *tag,int codepage,int independentText,double boxWidth,OCTextFrame frame) {
    if(strstr((const char*)ctx,"Vertical.")){
        assert(frame.style && frame.vertical==(labels<2));
        assert(frame.flow==(labels==2?3:0));
        assert(attachment==(labels==1?5:labels==2?3:7));
    }
    if(strstr((const char*)ctx,"MixedHan.")){
        assert(!wide && frame.style && frame.fontFile && frame.bigFont && !frame.vertical);
        assert(!strcmp(frame.fontFile,"OpenStroke.shx") && !strcmp(frame.bigFont,"OpenHan.shx"));
        if(!labels)assert(!strcmp(text,codepage?"\\U+5DE5\\U+7A0B\\U+56FE CAD 01":"工程图 CAD 01"));
    }
    if(strstr((const char*)ctx,"Paragraph.")){
        assert(labels<3 && !wide && independentText==2 && frame.style && !strcmp(frame.fontFile,"OpenStroke.shx"));
        assert(attachment==1+labels*4 && boxWidth==(labels?48:22));
        if(labels==1)assert(fabs(frame.across.y-3.6)<1e-8);
        if(labels==2)assert(!strcmp(text,"{\\C1;\\H1.5x;CAD}\\P{\\L01\\l}"));
        assert(height==6 && frame.spacing==1.5 && frame.spacingStyle==2);
        assert(fabs(hypot(frame.across.x,frame.across.y)-6)<1e-8);
        assert(fabs(hypot(frame.up.x,frame.up.y)-6)<1e-8);
    }
    if(strstr((const char*)ctx,"Stroke.")){
        assert(!wide && frame.style && frame.styleName && frame.fontFile && frame.bigFont);
        assert(!strcmp(frame.styleName,"OpenStroke") && !strcmp(frame.fontFile,"OpenStroke.shx"));
        assert(!strcmp(frame.bigFont,"gbcbig.shx") && !frame.vertical);
    }
    if(strstr((const char*)ctx,"Alignment.")){
        unsigned anchors[]={5,3,7,7,5,7};
        assert(labels<6 && independentText==1 && height==5 && attachment==anchors[labels]);
        int fit=labels==2 || labels==3;
        assert(point.x==(fit || labels==5?18:60) && point.y==105-18*labels-(point.x==18?3:0));
        assert(frame.baseline==(fit || labels==5) && frame.proportional==(labels==2));
        assert(fabs(frame.length-(fit?hypot(60,8):0))<1e-8);
        if(fit)assert(fabs(angle-atan2(8,60))<1e-8);
        if(!labels)assert(fabs(frame.across.x-7)<1e-8 && fabs(frame.up.x-5*tan(acos(-1)/12))<1e-8);
        if(labels==1)assert(fabs(angle-acos(-1)/6)<1e-8);
        if(labels==4)assert(frame.across.x==-5 && frame.up.y==5);
    }
    if(strstr((const char*)ctx,"Notes.")) {
        assert(independentText==2 && id==0x45 && attachment==1 && boxWidth==90);
        assert(!wide && !strcmp(text,"LEVEL 01\\PScale 1:100"));
    }
    if(strstr((const char*)ctx,"Studio.")) assert(independentText && id==0x45);
    if(strstr((const char*)ctx,"Attributes.") || strstr((const char*)ctx,"Dimensions.")) assert(!independentText);
    if(strstr((const char*)ctx,"Attributes.")){
        const char *values[]={"P-101","Pump","P-102","Pump","P-201","Pump"};
        double xs[]={12,12,42,42,68,76},ys[]={11,7,11,7,14,14};
        assert(labels<6 && !wide && tag && !strcmp(values[labels],text));
        assert(!strcmp(tag,labels%2?"TYPE":"ID") && !strcmp(layer,labels%2?"Equipment":"Tags"));
        assert(fabs(point.x-xs[labels])<1e-8 && fabs(point.y-ys[labels])<1e-8);
        assert(depth==(labels<4?1:2) && fabs(height-(labels<4?2:4))<1e-8);
        assert(fabs(angle-(labels<4?0:acos(-1)/2))<1e-8 && attachment==7);
    }
    if(strstr((const char*)ctx,"Dimensions.")){
        assert(!wide && attachment==5 && !strcmp(layer,"Dimensions"));
        if(!strcmp(text,"120")) dimensionLabels|=1;
        if(!strcmp(text,"60")) dimensionLabels|=2;
        if(!strcmp(text,"R15")) dimensionLabels|=4;
    }
    ++labels;
    if(!wide && !strcmp(text,"构件 甲")) ++chinese;
    if(!wide && strcmp(text,"OpenCAD")==0 && strcmp(layer,"Symbols")==0) studio++;
}
static void emit(void *ctx,uint64_t id,const char *kind,const char *layer,const OCPoint *a,const OCPoint *b) {
    if(a && b) {
        if(!strcmp(layer,"ArcNurbs")){
            assert(fabs(hypot(a->x,a->y)-10)<1e-8);
            assert(fabs(hypot(b->x,b->y)-10)<1e-8);
        }
        if(!strcmp(kind,"DIMENSION")) ++dimensionEdges;
        if(!strcmp(kind,"BLOCK_LINE") && !strcmp(layer,"Doors") &&
           fabs(a->x-(10+20*segments))<1e-8 && fabs(a->y-8)<1e-8 &&
           fabs(b->x-(4+20*segments))<1e-8 && fabs(b->y-8)<1e-8) ++nested;
        if(!segments) printf("%s %s %g,%g -> %g,%g ",kind,layer,a->x,a->y,b->x,b->y);
        ++segments;
    } else ++unsupported;
}
static unsigned conics;
static void conic(void *ctx,uint64_t id,OCPoint center,OCPoint u,OCPoint v,double start,double sweep,unsigned edges){
    if(!strstr((const char*)ctx,"Bearings.")) return;
    unsigned group=conics/3, part=conics%3;
    if(group<3){
        assert(depth==2 && id);
        if(part<2) {
            double r=part ? 5 : 3;
            assert(fabs(hypot(u.x,u.y)-r*(group==1?1:2))<1e-9);
            assert(fabs(hypot(v.x,v.y)-r*(group==0?2:1))<1e-9);
            assert((u.x*v.y-u.y*v.x<0)==(group==1));
            assert(fabs(center.x-40*group)<1e-9 && fabs(center.y)<1e-9);
            assert(fabs(center.z-(group==0))<1e-9);
            assert(edges==(part?38:151));
        } else assert(edges==76 && fabs(sweep-acos(-1))<1e-9);
    } else assert(!depth && edges==151 && fabs(hypot(u.x,u.y)-10)<1e-9);
    ++conics;
}
static void curve(void *ctx,uint64_t id,OCPoint center,double radius,double start,double end){
    if(strstr((const char*)ctx,"Arc.dwg")) assert(id && radius>0 && isfinite(center.x+center.y+start+end));
}
static void circle(void *ctx,uint64_t id,OCPoint center,double radius){
    assert(radius>0 && isfinite(radius));
    if(strstr((const char*)ctx,"Studio.")) assert(id && isfinite(center.x+center.y+center.z));
}
static unsigned bends;
static void spline_controls(void *ctx,uint64_t id,const char *layer,const OCSplineData *s){
    if(!strstr((const char*)ctx,"Bends.")) return;
    const OCPoint *p=s->controls;
    printf("bend %u depth %u %s %g,%g,%g %g,%g %g,%g w%g\n",bends,depth,layer,
           p[0].x,p[0].y,p[0].z,p[1].x,p[1].y,p[2].x,p[2].y,s->weights?s->weights[1]:0);
    assert(id && depth==2 && !strcmp(layer,"Guide") && s->degree==2 && s->count==3);
    assert(s->weights && s->weights[1]==2 && s->knots[2]==0 && s->knots[3]==1);
    double x[]={2,58,87},y[]={3,3,2},mx[]={12,48,82},my[]={8,8,12};
    assert(bends<3 && fabs(p[0].x-x[bends])<1e-9 && fabs(p[0].y-y[bends])<1e-9);
    assert(fabs(p[1].x-mx[bends])<1e-9 && fabs(p[1].y-my[bends])<1e-9);
    assert(p[2].z==(bends==2?4:0));
    ++bends;
}
int main(int argc,char **argv){
    OCPoint a={0,0,0},b={3,0,4},c={0,2,0},rect[]={{0,0,0},{3,0,0},{3,4,0},{0,4,0}};
    assert(oc_distance(a,b)==5 && fabs(oc_angle(b,a,c)-90)<1e-9);
    assert(isnan(oc_angle(a,a,b)) && oc_area(rect,4)==12);
    OCPoint slope[]={{1e8,0,0},{1e8+3,0,4},{1e8+3,2,4},{1e8,2,0}};
    assert(oc_area(slope,4)==6 && oc_planar_area(slope,4)==10);
    slope[3].z=1;
    assert(isnan(oc_planar_area(slope,4)));
    assert(!oc_move_line(&a,&b,120,0));
    assert(!oc_move_line(rect,rect+1,NAN,0) && rect[0].x==0);
    assert(oc_move_line(rect,rect+1,120,0) && rect[0].x==120 && rect[1].x==123);
    assert(oc_move_line(rect,rect+1,-120,0) && rect[0].x==0 && rect[1].x==3);
    double t,u;
    OCPoint hit;
    assert(oc_intersection(rect[0],rect[2],rect[1],rect[3],&hit,&t,&u));
    assert(t==0.5 && u==0.5 && hit.x==1.5 && hit.y==2);
    assert(!oc_intersection(rect[0],rect[1],rect[2],rect[3],&hit,&t,&u));
    int failed=0;
    for(int i=1;i<argc;i++){
        segments=unsupported=labels=studio=nested=0;
        faces=chinese=polygons=next_triangle=0;
        bracket=wall=fold=0;
        depth=leaves=0;
        vertices=closedVertices=0;
        fills=0;
        dimensionEdges=dimensionLabels=0;
        conics=0;
        styles=unusedLayer=inherited=0;
        bends=0;
        int code=oc_read_space(argv[i],strstr(argv[i],".dxf")!=NULL,argv[i],emit,label,face,block,vertex,fill,style,circle,curve,conic,0,NULL,NULL,spline_controls);
        if(strstr(argv[i],"Bends."))assert(!code && bends==3 && segments==288 && !unsupported);
        assert(!next_triangle);
        if(strstr(argv[i],"BlockColors."))assert(!code && inherited==22 && faces==6 && labels==6 && !unsupported);
        if(strstr(argv[i],"BlockPaint."))assert(!code && inherited==27 && fills==6 && !unsupported);
        if(strstr(argv[i],"Vertical."))assert(!code && labels==4 && !unsupported);
        if(strstr(argv[i],"MixedHan."))assert(!code && labels==6 && !unsupported);
        if(strstr(argv[i],"Gradients.dxf"))assert(!code && fills==9 && labels==9 && !unsupported);
        if(strstr(argv[i],"Islands."))assert(!code && fills==3 && !unsupported);
        if(strstr(argv[i],"Shell."))assert(!code && polygons==11 && faces==22 && !unsupported);
        if(strstr(argv[i],"Mesh.")) assert(polygons==1 && faces==2);
        if(strstr(argv[i],"Paragraph.")) assert(!code && labels==3 && !unsupported);
        if(strstr(argv[i],"Stroke.")) assert(!code && labels==3 && !unsupported);
        if(strstr(argv[i],"Alignment.")) assert(!code && labels==6 && !unsupported);
        if(strstr(argv[i],"Attributes.")) assert(labels==6 && segments==13 && !unsupported);
        if(strstr(argv[i],"Bearings.")) assert(conics==10 && !unsupported && segments==949);
        assert(!depth && (!strstr(argv[i],"Nested.") || leaves==2));
        if(strstr(argv[i],"Facets.")){
            printf("Mesh areas %g %g %g\n",bracket,wall,fold);
            assert(polygons==3 && faces==11 && segments==17 && !unsupported && code==0);
            assert(fabs(bracket-120)<1e-8 && fabs(wall-100)<1e-8 && fabs(fold-42)<1e-8);
        }
        if(strstr(argv[i],"Splines.")) assert(fills==1 && segments==1056 && !unsupported && code==0);
        if(strstr(argv[i],"Classic.")) assert(polygons==8 && faces==15 && segments==23 && !unsupported && code==0);
        if(strstr(argv[i],"Surfaces.")) assert(faces==4 && vertices==2 && !unsupported && code==0);
        if(strstr(argv[i],"Tiles.")) assert(fills==6 && segments==3 && !unsupported && code==0);
        if(strstr(argv[i],"Profiles.")) assert(fills==4 && !unsupported && code==0);
        if(strstr(argv[i],"assoc-")) assert(fills==(strstr(argv[i],".more.dwg")?3:2) && !unsupported && code==0);
        if(strstr(argv[i],"Gasket.")) assert(fills==1 && !unsupported && code==0);
        if(strstr(argv[i],"Hatch.dxf")) assert(fills==3 && !unsupported && vertices==10);
        if(strstr(argv[i],"Dimensions.")) assert(dimensionEdges==28 && dimensionLabels==7 && faces==5 && !unsupported);
        if(strstr(argv[i],"Layers.")) assert(unusedLayer && styles==11 && segments==9 && !unsupported);
        if(strstr(argv[i],"Studio.")) assert(vertices==4 && closedVertices==4);
        if(strstr(argv[i],"Plan.dxf")) assert(vertices==3 && closedVertices==3);
        printf("%s status=%d segments=%d faces=%d unsupported=%d fills=%u labels=%d\n",argv[i],code,segments,faces,unsupported,fills,labels);
        if(code<0 || (!segments && !faces && !fills && !labels)) failed++;
        if(strstr(argv[i],"Studio.") && (code!=0 || segments!=661 || unsupported!=0 || studio!=1 || faces!=1)) failed++;
        if(strstr(argv[i],"Nested.") && (code!=0 || segments!=2 || unsupported!=0 || nested!=2)) failed++;
        if(strstr(argv[i],"Mesh.dxf") && (code!=0 || segments!=4 || unsupported!=0 || faces!=2)) failed++;
        if(strstr(argv[i],"Plan.dxf") && (code!=0 || segments!=158 || unsupported!=0 || faces!=2 || chinese!=1)) failed++;
    }
    return failed;
}

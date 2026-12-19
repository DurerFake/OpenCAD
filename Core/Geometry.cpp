#include "OpenCAD.h"
#include <math.h>

int oc_move_line(OCPoint *a, OCPoint *b, double dx, double dy) {
    if (!a || !b || a==b || a->z!=b->z || !isfinite(dx) || !isfinite(dy)) return 0;
    OCPoint p={a->x+dx,a->y+dy,a->z},q={b->x+dx,b->y+dy,b->z};
    if (!isfinite(p.x) || !isfinite(q.x) || !isfinite(p.y) || !isfinite(q.y)) return 0;
    double length=oc_distance(*a,*b);
    if (!isfinite(length) || length==0 || fabs(oc_distance(p,q)-length)>length*1e-9) return 0;
    *a=p;
    *b=q;
    return 1;
}

double oc_distance(OCPoint a, OCPoint b) {
    return hypot(hypot(a.x-b.x,a.y-b.y),a.z-b.z);
}
double oc_angle(OCPoint a, OCPoint v, OCPoint b) {
    double u=oc_distance(a,v),w=oc_distance(b,v);
    if (!(u>0 && w>0)) return NAN;
    double dot=(a.x-v.x)/u*((b.x-v.x)/w)+(a.y-v.y)/u*((b.y-v.y)/w)+(a.z-v.z)/u*((b.z-v.z)/w);
    return acos(fmin(1,fmax(-1,dot)))*180/acos(-1.);
}
double oc_area(const OCPoint *p,int n) {
    if(!p || n<3) return NAN;
    double twice=0;
    for(int i=1;i<n-1;i++)
        twice+=(p[i].x-p[0].x)*(p[i+1].y-p[0].y)-(p[i].y-p[0].y)*(p[i+1].x-p[0].x);
    return fabs(twice)*0.5;
}

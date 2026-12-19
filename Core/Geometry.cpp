#include "OpenCAD.h"
#include <math.h>

int oc_intersection(OCPoint p, OCPoint q, OCPoint r, OCPoint s,
                    OCPoint *hit, double *t, double *u) {
    if(!hit || !t || !u || p.z!=q.z || p.z!=r.z || p.z!=s.z) return 0;
    const double ax=q.x-p.x, ay=q.y-p.y, bx=s.x-r.x, by=s.y-r.y;
    const double det=ax*by-ay*bx;
    if(!isfinite(det) || fabs(det)<=1e-12*hypot(ax,ay)*hypot(bx,by)) return 0;
    const double dx=r.x-p.x, dy=r.y-p.y;
    const double a=(dx*by-dy*bx)/det, b=(dx*ay-dy*ax)/det;
    OCPoint point={p.x+ax*a,p.y+ay*a,p.z};
    if(!isfinite(a) || !isfinite(b) || !isfinite(point.x+point.y+point.z)) return 0;
    *hit=point;
    *t=a;
    *u=b;
    return 1;
}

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

double oc_planar_area(const OCPoint *p,int n) {
    if(!p || n<3) return NAN;
    OCPoint normal={0,0,0};
    double span=0;
    for(int i=1;i<n;i++){
        const OCPoint a={p[i].x-p[0].x,p[i].y-p[0].y,p[i].z-p[0].z};
        span=fmax(span,oc_distance(p[i],p[0]));
        if(i+1==n) break;
        const OCPoint b={p[i+1].x-p[0].x,p[i+1].y-p[0].y,p[i+1].z-p[0].z};
        normal.x+=a.y*b.z-a.z*b.y;
        normal.y+=a.z*b.x-a.x*b.z;
        normal.z+=a.x*b.y-a.y*b.x;
    }
    const double magnitude=hypot(hypot(normal.x,normal.y),normal.z);
    if(!isfinite(magnitude) || magnitude<=span*span*1e-14) return NAN;
    for(int i=1;i<n;i++){
        const double residual=(p[i].x-p[0].x)*(normal.x/magnitude)
                             +(p[i].y-p[0].y)*(normal.y/magnitude)
                             +(p[i].z-p[0].z)*(normal.z/magnitude);
        if(!isfinite(residual) || fabs(residual)>span*1e-9) return NAN;
    }
    return magnitude*0.5;
}

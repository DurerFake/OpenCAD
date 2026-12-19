#include "OpenCAD.h"
#include <float.h>
#include <math.h>

namespace {
struct XY { double x, y; };
double dot(XY a,XY b) { return a.x*b.x+a.y*b.y; }
double cross(XY a,XY b) { return a.x*b.y-a.y*b.x; }
XY xy(OCPoint p) { return {p.x,p.y}; }
XY difference(OCPoint a,OCPoint b) { return {a.x-b.x,a.y-b.y}; }
bool valid(OCEllipse e) {
    const double scale = hypot(e.u.x,e.u.y)*hypot(e.v.x,e.v.y);
    const double det = cross(xy(e.u),xy(e.v));
    return isfinite(e.center.x) && isfinite(e.center.y) && isfinite(e.center.z)
        && isfinite(det) && fabs(det)>scale*1e-14 && e.u.z==0 && e.v.z==0;
}
XY inverse(OCEllipse e, XY p) {
    const double det = cross(xy(e.u),xy(e.v));
    return {cross(p,xy(e.v))/det,cross(xy(e.u),p)/det};
}
OCPoint model(OCEllipse e,double x,double y) {
    return {e.center.x+(x*e.u.x+y*e.v.x),e.center.y+(x*e.u.y+y*e.v.y),e.center.z};
}
double evaluate(const double *c,int degree,double t) {
    double result=c[degree];
    while(degree>0) result=result*t+c[--degree];
    return result;
}

// Isolate real roots on [-1,1]. The derivative partitions this interval into
// monotone spans. Testing the partition boundaries also catches tangencies.
int isolate(const double *c,int degree,double *out) {
    while(degree && c[degree]==0) --degree;
    if(!degree) return 0;
    if(degree==1) {
        double t=-c[0]/c[1];
        if(!(fabs(t)<=1)) return 0;
        out[0]=t;
        return 1;
    }
    double derivative[4], bounds[5]={-1};
    double norm=fabs(c[0]);
    for(int i=1;i<=degree;i++) {
        derivative[i-1]=i*c[i];
        norm+=fabs(c[i]);
    }
    const double tolerance=32*DBL_EPSILON*norm;
    int n=isolate(derivative,degree-1,bounds+1)+1;
    bounds[n]=1;
    int count=0;
    double prior=0;
    for(int i=0;i<=n && count<degree;i++) {
        const double f=evaluate(c,degree,bounds[i]);
        if(fabs(f)<=tolerance) {
            if(!count || bounds[i]-out[count-1]>1e-13) out[count++]=bounds[i];
        } else if(i && fabs(prior)>tolerance && (prior<0)!=(f<0)) {
            double l=bounds[i-1],r=bounds[i];
            for(int k=0;k<60;k++) {
                double m=(l+r)*0.5;
                if(m==l || m==r) break;
                double fm=evaluate(c,degree,m);
                if(fm==0) { l=r=m; break; }
                if((fm<0)==(prior<0)) l=m; else r=m;
            }
            out[count++]=(l+r)*0.5;
        }
        prior=f;
    }
    return count;
}
}

int oc_segment_ellipse(OCPoint a,OCPoint b,OCEllipse e,OCPoint *out) {
    if(!out || !valid(e) || a.z!=b.z || a.z!=e.center.z) return 0;
    const XY offset=inverse(e,difference(a,e.center));
    const XY edge=inverse(e,difference(b,a));
    const double length=hypot(edge.x,edge.y);
    if(!(length>0) || !isfinite(length)) return 0;
    const XY dir={edge.x/length,edge.y/length};
    const double distance=cross(dir,offset);
    if(!(fabs(distance)<=1+32*DBL_EPSILON)) return 0;
    const double gap=fabs(distance)>=1-32*DBL_EPSILON ? 0 : sqrt((1-distance)*(1+distance));
    const double along=-dot(dir,offset);
    int count=0;
    for(int side=-1;side<=1;side+=2) {
        const double t=(along+side*gap)/length;
        if(t>=-32*DBL_EPSILON && t<=1+32*DBL_EPSILON) {
            const OCPoint p=model(e,side*gap*dir.x-distance*dir.y,side*gap*dir.y+distance*dir.x);
            if(isfinite(p.x) && isfinite(p.y)) out[count++]=p;
        }
        if(!gap) break;
    }
    return count;
}

int oc_ellipse_intersections(OCEllipse a,OCEllipse b,OCPoint *out) {
    if(!out || a.center.z!=b.center.z || !valid(a) || !valid(b)) return 0;
    if(fabs(a.center.x-b.center.x)>hypot(a.u.x,a.v.x)+hypot(b.u.x,b.v.x) ||
       fabs(a.center.y-b.center.y)>hypot(a.u.y,a.v.y)+hypot(b.u.y,b.v.y)) return 0;
    // Map A into the unit disk of B. Two bounded half-angle charts avoid
    // the pole at pi. Each chart gives a quartic from |p(t)|^2 = 1.
    const XY d=inverse(b,difference(a.center,b.center));
    const XY u=inverse(b,xy(a.u)),v=inverse(b,xy(a.v));
    int count=0;
    XY accepted[4];
    for(int side=1;side>=-1;side-=2) {
        XY p={d.x+side*u.x,d.y+side*u.y};
        XY q={2*v.x,2*v.y};
        XY r={d.x-side*u.x,d.y-side*u.y};
        double c[5]={dot(p,p)-1,2*dot(p,q),2*dot(p,r)+dot(q,q)-2,2*dot(q,r),dot(r,r)-1};
        double norm=0;
        for(double value:c) norm+=fabs(value);
        if(!isfinite(norm) || norm<128*DBL_EPSILON) return 0; // coincident
        double roots[4];
        int n=isolate(c,4,roots);
        for(int i=0;i<n && count<4;i++) {
            double t=roots[i],w=1+t*t;
            double x=side*(1-t*t)/w,y=2*t/w;
            const XY z={d.x+u.x*x+v.x*y,d.y+u.y*x+v.y*y};
            if(!(fabs(dot(z,z)-1)<2e-11)) continue;
            bool duplicate=false;
            for(int k=0;k<count;k++)
                if(hypot(accepted[k].x-x,accepted[k].y-y)<1e-11) duplicate=true;
            if(duplicate) continue;
            OCPoint hit=model(a,x,y);
            if(!isfinite(hit.x) || !isfinite(hit.y)) continue;
            accepted[count]={x,y};
            out[count++]=hit;
        }
    }
    return count;
}

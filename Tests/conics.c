#include "OpenCAD.h"
#include <math.h>
#include <assert.h>
#include <stdio.h>

static OCPoint transform(OCPoint p,double t) {
    // Apply the same affine shear, reflection, rotation and translation.
    double x=-2*p.x+0.45*p.y, y=1.3*p.y;
    return (OCPoint){cos(t)*x-sin(t)*y,sin(t)*x+cos(t)*y,p.z};
}

int main(void) {
    OCEllipse e={{0,0,1},{5,0,0},{0,3,0}};
    OCPoint hit[4];
    assert(oc_segment_ellipse((OCPoint){-6,3,1},(OCPoint){6,3,1},e,hit)==1);
    assert(fabs(hit[0].x)<1e-10 && fabs(hit[0].y-3)<1e-10);
    assert(!oc_segment_ellipse((OCPoint){-6,3.0001,1},(OCPoint){6,3.0001,1},e,hit));
    assert(!oc_segment_ellipse((OCPoint){-6,0,2},(OCPoint){6,0,2},e,hit));
    assert(!oc_segment_ellipse((OCPoint){1,0,1},(OCPoint){3,0,1},e,hit));
    assert(oc_segment_ellipse((OCPoint){0,0,1},(OCPoint){5,0,1},e,hit)==1);
    assert(!oc_ellipse_intersections(e,e,hit));
    OCEllipse other=e;
    other.center.x=-10;
    assert(oc_ellipse_intersections(e,other,hit)==1 && fabs(hit[0].x+5)<1e-10);
    other.center.x=0; other.center.y=6;
    assert(oc_ellipse_intersections(e,other,hit)==1 && fabs(hit[0].y-3)<1e-10);
    other.center.y=5.999999;
    assert(oc_ellipse_intersections(e,other,hit)==2);
    other.center.y=6.000001;
    assert(!oc_ellipse_intersections(e,other,hit));
    other.center.y=0; other.u.x=3;
    assert(oc_ellipse_intersections(e,other,hit)==2);
    other.center.x=2;
    assert(oc_ellipse_intersections(e,other,hit)==3);
    assert(oc_ellipse_intersections(other,e,hit)==3);
    other.center.z=0;
    assert(!oc_ellipse_intersections(e,other,hit));
    for(int i=0;i<360;i++){
        double angle=i*acos(-1.0)/180;
        OCEllipse a={{1e7,-2e7,1},transform(e.u,angle),transform(e.v,angle)};
        OCEllipse b={a.center,transform((OCPoint){3,0,0},angle),transform((OCPoint){0,5,0},angle)};
        assert(oc_ellipse_intersections(a,b,hit)==4);
        const double x=15/sqrt(34.0);
        for(int j=0;j<4;j++){
            OCPoint p=transform((OCPoint){j&1?x:-x,j&2?x:-x,1},angle);
            int found=0;
            for(int k=0;k<4;k++)
                if(hypot(hit[k].x-a.center.x-p.x,hit[k].y-a.center.y-p.y)<1e-8) ++found;
            assert(found==1);
        }
    }
    puts("Verified conic crossings, tangencies and 360 transformed four-hit cases");
    return 0;
}

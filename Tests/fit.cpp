#include "OpenCAD.h"
#undef NDEBUG
#include <cassert>
#include <cmath>
#include <cstdio>
#include <algorithm>
#include <initializer_list>

static bool near(double x,double y){return std::abs(x-y)<1e-8;}
static void smooth(const OCVertexData *v,size_t count,bool closed){
    for(size_t i=closed?0:1;i<(closed?count:count-1);i++){
        auto a=v[(i+count-1)%count],b=v[i],c=v[(i+1)%count];
        double left=std::atan2(b.y-a.y,b.x-a.x)+2*std::atan(a.bulge);
        double right=std::atan2(c.y-b.y,c.x-b.x)-2*std::atan(b.bulge);
        assert(near(std::cos(left-right),1) && near(std::sin(left-right),0));
    }
}
static double distance(const OCVertexData *v,size_t count,double x,double y){
    double best=1e30;
    for(size_t i=1;i<count;i++){
        auto a=v[i-1],b=v[i];
        double dx=b.x-a.x,dy=b.y-a.y;
        double t=std::clamp(((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy),0.,1.);
        best=std::min(best,std::hypot(x-a.x-t*dx,y-a.y-t*dy));
    }
    return best;
}
int main(){
    OCVertexData out[8192]={};
    OCVertexData box[]={{0,0,0,1,3},{180,0},{180,100},{0,100}};
    assert(oc_fit_polyline(box,4,1,0,out,8192)==4);
    smooth(out,4,true);
    for(int i=0;i<4;i++)assert(near(out[i].bulge,std::sqrt(2.)-1));
    assert(out[0].start==1 && out[0].end==3);
    assert(oc_fit_polyline(box,4,1,.01,out,8192)>4);
    OCVertexData wave[]={{0,0},{10,10,0,2,5},{20,0},{30,0},{40,10}};
    size_t n=oc_fit_polyline(wave,5,0,0,out,8192);
    assert(n>5 && n<=9);
    smooth(out,n,false);
    assert(out[1].start==2 && out[1].end>2 && out[1].end<5 && near(out[1].end,out[2].start) && out[2].end==5);
    assert(!oc_fit_polyline(wave,5,0,0,out,n-1));
    OCVertexData arc[]={{0,0,0,0,2},{5,0,.4142135623730951,2,4},{10,5},{13,12}};
    n=oc_fit_polyline(arc,4,0,0,out,8192);
    assert(n>=4);
    smooth(out,n,false);
    assert(out[1].bulge==arc[1].bulge && out[1].start==2 && out[1].end==4);
    OCVertexData bend[]={{0,0,0,2,3},{10,10,0,3,5},{20,0}};
    // Natural cubic through three evenly spaced x stations: the first
    // span is (10t,15t-5t^3), followed by its mirror.
    for(double e:{1.,.1,.01,.001}){
        n=oc_fit_polyline(bend,3,0,e,out,8192);
        assert(n>3 && out[n-1].x==20 && out[n-1].y==0);
        for(size_t i=0;i<n-1;i++){
            assert(!out[i].bulge && out[i].end>out[i].start);
            if(i+2<n)assert(out[i].end==out[i+1].start);
        }
        for(int i=0;i<=2000;i++){
            double t=i/2000.;
            assert(distance(out,n,10*t,15*t-5*t*t*t)<=e+1e-11);
            assert(distance(out,n,20-10*t,15*t-5*t*t*t)<=e+1e-11);
        }
    }
    OCVertexData cross[]={{0,0},{10,10},{0,10},{10,0}};
    OCVertexData back[]={{0,0},{10,0},{3,0}};
    for(double e:{0.,.01}){
        assert(!oc_fit_polyline(cross,4,0,e,out,8192));
        assert(!oc_fit_polyline(back,3,0,e,out,8192));
        assert(!oc_fit_polyline(wave,5,0,e,out,4));
    }
    assert(!oc_fit_polyline(bend,3,0,-1,out,8192));
    assert(!oc_fit_polyline(bend,3,0,NAN,out,8192));
    for(auto &p:bend){ p.x+=1e9; p.y-=1e9; }
    assert(!oc_fit_polyline(bend,3,0,1e-10,out,8192));
    assert(oc_fit_polyline(bend,3,0,.01,out,8192)>3);
    std::puts("Verified tangent arcs, periodic seams, preserved arcs, width continuity and cubic error bounds");
}

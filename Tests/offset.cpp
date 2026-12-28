#include "OpenCAD.h"
#undef NDEBUG
#include <cassert>
#include <initializer_list>
#include <cmath>
#include <cstdio>

static bool near(double x,double y){return std::abs(x-y)<1e-9;}
int main(){
    OCVertexData out[24]={};
    OCVertexData box[]={{0,0,0,3,4},{20,0,0,2,1},{20,10,0,0,0},{0,10,0,0,0}};
    assert(oc_offset_polyline(box,4,1,2,0,out,24)==4);
    assert(near(out[0].x,2)&&near(out[0].y,2)&&near(out[2].x,18)&&near(out[2].y,8));
    assert(out[0].start==3 && out[0].end==4 && box[0].x==0);
    assert(oc_offset_polyline(box,4,1,-2,1,out,24)==8);
    assert(out[1].start==4 && out[1].end==2 && near(out[1].bulge,std::sqrt(2.)-1));
    assert(near(out[1].x,20)&&near(out[1].y,-2)&&near(out[2].x,22)&&near(out[2].y,0));
    for(double d:{0.,5.,6.,20.,double(NAN),double(INFINITY)})
        assert(!oc_offset_polyline(box,4,1,d,0,out,24));
    assert(!oc_offset_polyline(box,4,1,-2,1,out,7));
    OCVertexData circle[]={{-10,0,1,0,0},{10,0,1,0,0}};
    assert(oc_offset_polyline(circle,2,1,2,0,out,24)==2);
    assert(near(out[0].x,-8)&&near(out[1].x,8)&&out[0].bulge==1&&out[1].bulge==1);
    assert(!oc_offset_polyline(circle,2,1,10,0,out,24));
    circle[0].bulge=circle[1].bulge=-1;
    assert(oc_offset_polyline(circle,2,1,2,0,out,24)==2 && near(out[0].x,-12));
    OCVertexData cap[]={{0,0,0,0,0},{20,0,1,0,0},{20,10,0,0,0},{0,10,1,0,0}};
    assert(oc_offset_polyline(cap,4,1,2,1,out,24)==4);
    assert(near(out[1].y,2)&&near(out[2].y,8)&&out[1].bulge==1);
    OCVertexData half[]={{-10,0,1,1,2},{10,0,0,2,1}};
    assert(oc_offset_polyline(half,2,1,2,0,out,24)==2);
    assert(near(out[0].x,-std::sqrt(60.))&&near(out[0].y,-2)&&out[0].bulge<1);
    assert(oc_offset_polyline(half,2,1,-2,1,out,24)==4);
    OCVertexData pair[]={{0,0,.5,0,0},{10,0,.5,0,0},{20,0,0,0,0}};
    assert(oc_offset_polyline(pair,3,0,-1,0,out,24)==3);
    assert(near(out[1].x,10)&&near(out[1].y,3.75-std::sqrt(7.25*7.25-25)));
    OCVertexData bow[]={{0,0,0,0,0},{10,10,0,0,0},{0,10,0,0,0},{10,0,0,0,0}};
    OCVertexData rings[]={{-10,0,1,0,0},{10,0,1,0,0},{1,0,-1,0,0},{-1,0,-1,0,0},
                          {-4,0,1,0,0},{4,0,1,0,0}};
    size_t sizes[]={2,2,2};
    uint16_t depth[3]={};
    assert(oc_audit_rings(rings,6,sizes,3,depth).status==1);
    assert(depth[0]==0 && depth[1]==2 && depth[2]==1);
    rings[2].x=8; rings[3].x=6;
    assert(oc_audit_rings(rings,6,sizes,3,depth).status==1 && depth[1]==1);
    rings[2].x=10;
    assert(oc_audit_rings(rings,6,sizes,3,depth).status==0);
    rings[2].x=15; rings[3].x=13;
    assert(oc_audit_rings(rings,6,sizes,3,depth).status==-3);
    assert(oc_audit_rings(rings,5,sizes,3,depth).status==-1);
    OCVertexData major[]={{1,0,2.414213562373095,0,0},{0,-1,0,0,0},{-.2,0,1,0,0},{.2,0,1,0,0}};
    assert(oc_audit_rings(major,4,sizes,2,depth).status==1 && depth[1]==1);
    assert(oc_ring_location(major,2,0,0)==1);
    assert(oc_ring_location(major,2,0.75,-0.5)==0);
    assert(oc_ring_location(major,2,0.5,-0.5)==2);
    assert(oc_ring_location(major,2,-1,0)==2);
    assert(oc_ring_location(major,2,0,0.999999)==1);
    assert(oc_ring_location(major,2,0,1.000001)==0);
    assert(oc_ring_location(rings,2,0,0)==1);
    assert(oc_ring_location(rings+2,2,14,0)==1);
    assert(oc_ring_location(nullptr,2,0,0)==-1);
    assert(oc_ring_location(box,4,NAN,0)==-1);
    auto audit=oc_audit_polyline(bow,4,0);
    assert(audit.status==0 && audit.first==0 && audit.second==2);
    assert(oc_audit_polyline(nullptr,3,1).status==-1);
    assert(oc_audit_polyline(circle,2,1).status==1);
    circle[0].bulge=1;
    assert(oc_audit_polyline(circle,2,1).status==0);
    assert(oc_audit_polyline(half,2,1).status==1);
    assert(oc_audit_polyline(box,4,1).status==1);
    OCVertexData arcCross[]={{0,0,1,0,0},{10,0,0,0,0},{11,-5,0,0,0},{-1,-5,0,0,0}};
    assert(oc_audit_polyline(arcCross,4,0).status==0); // tangency
    arcCross[2].y=arcCross[3].y=-5.001;
    assert(oc_audit_polyline(arcCross,4,0).status==1);
    OCVertexData secondHit[]={{-10,0,0,0,0},{10,0,-2,0,0},{0,10,0,0,0}};
    assert(oc_audit_polyline(secondHit,3,0).status==0);
    OCVertexData overlap[]={{0,0,0,0,0},{10,0,0,0,0},{5,0,0,0,0}};
    assert(oc_audit_polyline(overlap,3,0).status==0);
    overlap[2].x=10;
    assert(oc_audit_polyline(overlap,3,0).status==-1);
    static OCVertexData vertical[100000];
    for(int i=0;i<100000;i++)vertical[i].y=i;
    assert(oc_audit_polyline(vertical,100000,0).status==1);
    assert(!oc_offset_polyline(bow,4,0,.1,0,out,24));
    for(int i=0;i<360;i++){
        double a=i*std::acos(-1.)/180;
        OCVertexData rotated[4];
        for(int j=0;j<4;j++){
            auto v=box[j];
            rotated[j]={v.x*std::cos(a)-v.y*std::sin(a),v.x*std::sin(a)+v.y*std::cos(a),0,0,0};
        }
        assert(oc_offset_polyline(rotated,4,1,-2,1,out,24)==8);
        assert(oc_audit_polyline(out,8,1).status==1);
        assert(oc_offset_polyline(rotated,4,1,2,0,out,24)==4);
    }
    for(auto &p:box){p.x+=1e10;p.y-=1e10;}
    assert(oc_offset_polyline(box,4,1,-1,0,out,24)==4);
    assert(!oc_offset_polyline(box,4,1,-0.000001,0,out,24));
    assert(out[0].x==1e10-1 && out[0].y==-1e10-1);
    puts("Polyline offsets verified including signed arcs, miters, round joins and invalid contours");
}

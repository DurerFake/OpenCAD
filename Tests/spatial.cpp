#include "OpenCAD.h"
#undef NDEBUG
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <ctime>

static double dot(OCPoint p,OCPoint a,OCPoint center){
    return (p.x-center.x)*a.x+(p.y-center.y)*a.y+(p.z-center.z)*a.z;
}

int main(){
    constexpr int count=250000;
    auto *boxes=static_cast<OCBox*>(std::malloc(count*sizeof(OCBox)));
    auto *hits=static_cast<int*>(std::malloc(count*sizeof(int)));
    assert(boxes && hits);
    OCPoint center={1.e10,-1.e11,7};
    for(int i=0;i<count;i++){
        int j=(i*7919)%count;
        OCPoint p={center.x+j%500-250,center.y+j/500-250,center.z+j%17};
        boxes[i]={p,{p.x+0.7,p.y+0.2,p.z+0.3}};
    }
    boxes[0]={{center.x-500,center.y-500,0},{center.x+500,center.y+500,30}};
    const auto begin=clock();
    OCSpatial *index=oc_index_build(boxes,count);
    assert(index);
    double build=1000.*(clock()-begin)/CLOCKS_PER_SEC;
    long long total=0,queries=0;
    double query=0;
    for(int i=0;i<100;i++){
        double yaw=0.37*i,pitch=i%5==0?-acos(-1.)/2:0.11*i;
        OCPoint right={cos(yaw),-sin(yaw),0};
        OCPoint up={sin(yaw)*cos(pitch),cos(yaw)*cos(pitch),-sin(pitch)};
        double scale=i%2?20:1200;
        auto p=boxes[1+i*1973].low;
        OCPickWindow w={center,right,up,500,scale*500,dot(p,right,center)*scale+24,
                        dot(p,up,center)*scale,24};
        auto start=clock();
        int n=oc_index_query(index,w,hits,count);
        query+=1000.*(clock()-start)/CLOCKS_PER_SEC;
        assert(n>0);
        for(int k=1;k<n;k++) assert(hits[k-1]<hits[k]);
        int k=0;
        for(int j=0;j<count;j++){
            auto a=boxes[j].low,b=boxes[j].high;
            // Full reference scan using all eight projected corners.
            double l=INFINITY,r=-INFINITY,bottom=INFINITY,top=-INFINITY;
            for(int c=0;c<8;c++){
                OCPoint u={c&1?a.x:b.x,c&2?a.y:b.y,c&4?a.z:b.z};
                double x=dot(u,right,center)*scale-w.x,y=dot(u,up,center)*scale-w.y;
                if(x<l) l=x;
                if(x>r) r=x;
                if(y<bottom) bottom=y;
                if(y>top) top=y;
            }
            if(l<=24 && r>=-24 && bottom<=24 && top>=-24){
                while(k<n && hits[k]<j) k++;
                assert(k<n && hits[k]==j);
            }
        }
        total+=n;
        queries++;
    }
    assert(total<queries*count/20);
    OCPickWindow all={center,{1,0,0},{0,1,0},500,1,0,0,24};
    assert(oc_index_query(index,all,hits,100)==-1);
    assert(oc_index_query(index,all,hits,count)==count);
    oc_index_free(index);
    boxes[count-1].high.x=NAN;
    assert(!oc_index_build(boxes,count));
    printf("Spatial index: %d boxes, %.1f ms build, %.1f ms for 100 queries, %.1f candidates/query; no missed boxes\n",
           count,build,query,double(total)/queries);
    std::free(hits);
    std::free(boxes);
}

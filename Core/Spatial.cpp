#include "OpenCAD.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <limits>

namespace {
struct Node {
    OCBox bounds;
    int start, end, skip;
};
constexpr int leaf = 16;
double component(OCPoint p,int axis){ return axis==0?p.x:axis==1?p.y:p.z; }
double middle(const OCBox &b,int axis){
    return component(b.low,axis)*0.5+component(b.high,axis)*0.5;
}
void extend(OCBox &b,const OCBox &r){
    b.low.x=std::min(b.low.x,r.low.x);
    b.low.y=std::min(b.low.y,r.low.y);
    b.low.z=std::min(b.low.z,r.low.z);
    b.high.x=std::max(b.high.x,r.high.x);
    b.high.y=std::max(b.high.y,r.high.y);
    b.high.z=std::max(b.high.z,r.high.z);
}
}
struct OCSpatial {
    Node *nodes;
    int *order;
    int used;

    void build(const OCBox *boxes,int begin,int end){
        Node &node=nodes[used++];
        node.start=begin;
        node.end=end;
        node.bounds=boxes[order[begin]];
        for(int j=begin+1;j<end;j++) extend(node.bounds,boxes[order[j]]);
        if(end-begin>leaf){
            int axis=0,mid=begin+(end-begin)/2;
            double longest=-1;
            for(int k=0;k<3;k++){
                double span=component(node.bounds.high,k)-component(node.bounds.low,k);
                if(span>longest){ axis=k; longest=span; }
            }
            std::nth_element(order+begin,order+mid,order+end,[&](int a,int b){
                return middle(boxes[a],axis)<middle(boxes[b],axis);
            });
            build(boxes,begin,mid);
            build(boxes,mid,end);
        }
        node.skip=used;
    }
};

void oc_index_free(OCSpatial *index){
    if(index){
        std::free(index->nodes);
        std::free(index->order);
        std::free(index);
    }
}

OCSpatial *oc_index_build(const OCBox *bounds,int count){
    if(!bounds || count<=0 || count>4000000) return nullptr;
    for(int i=0;i<count;i++) for(int k=0;k<3;k++){
        double a=component(bounds[i].low,k),b=component(bounds[i].high,k);
        if(!std::isfinite(a) || !std::isfinite(b) || a>b) return nullptr;
    }
    auto *index=static_cast<OCSpatial*>(std::calloc(1,sizeof(OCSpatial)));
    if(!index) return nullptr;
    // The balanced split gives every non-root leaf at least leaf/2 entries.
    index->nodes=static_cast<Node*>(std::malloc((1+4*count/leaf)*sizeof(Node)));
    index->order=static_cast<int*>(std::malloc(count*sizeof(int)));
    if(!index->nodes || !index->order){ oc_index_free(index); return nullptr; }
    for(int i=0;i<count;i++) index->order[i]=i;
    index->build(bounds,0,count);
    return index;
}

static bool outside(const OCBox &b,const OCPickWindow &w,OCPoint axis,double tap){
    double lo=0,hi=0,error=std::abs(tap)+1;
    for(int k=0;k<3;k++){
        double a=(component(b.low,k)-component(w.center,k))/w.extent;
        double z=(component(b.high,k)-component(w.center,k))/w.extent;
        double c=component(axis,k);
        lo+=(c<0?z:a)*c;
        hi+=(c<0?a:z)*c;
        error+=std::max(std::abs(a),std::abs(z))*w.scale;
    }
    // Conservative for cancellation at high zoom and different projection
    // evaluation orders. Ambiguous bounds always survive to exact picking.
    double r=w.reach+1e-6+64*std::numeric_limits<double>::epsilon()*error;
    return lo*w.scale>tap+r || hi*w.scale<tap-r;
}

int oc_index_query(const OCSpatial *index,OCPickWindow w,int *output,int capacity){
    if(!index || !output || capacity<1 || !(w.extent>0) || !(w.scale>0) || !(w.reach>=0)) return -1;
    int hits=0;
    for(int i=0;i<index->used;){
        const Node &n=index->nodes[i];
        if(outside(n.bounds,w,w.right,w.x) || outside(n.bounds,w,w.up,w.y)){
            i=n.skip;
            continue;
        }
        if(n.end-n.start<=leaf){
            if(n.end-n.start>capacity-hits) return -1;
            std::copy(index->order+n.start,index->order+n.end,output+hits);
            hits+=n.end-n.start;
        }
        i++;
    }
    std::sort(output,output+hits);
    return hits;
}

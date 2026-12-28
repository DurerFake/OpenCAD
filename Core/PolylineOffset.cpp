#include "OpenCAD.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
constexpr double pi=3.14159265358979323846;
struct P {
    double x=0,y=0;
    P operator+(P b)const{return {x+b.x,y+b.y};}
    P operator-(P b)const{return {x-b.x,y-b.y};}
    P operator*(double t)const{return {x*t,y*t};}
    P left()const{return {-y,x};}
    double length()const{return std::hypot(x,y);}
    bool valid()const{return std::isfinite(x)&&std::isfinite(y);}
};
double dot(P a,P b){return a.x*b.x+a.y*b.y;}
double cross(P a,P b){return a.x*b.y-a.y*b.x;}
double angle(P a,P b){return std::atan2(cross(a,b),dot(a,b));}
struct Edge {
    P a,b,c,dir;
    double sweep=0,r=0;
    P tangent(P p)const{return r ? (p-c).left()*((sweep>0?1:-1)/r) : dir;}
    bool contains(P p,double tol)const{
        if((a-p).length()<=tol || (b-p).length()<=tol) return true;
        if(!r) return std::abs(cross(dir,p-a))<=tol && dot(dir,p-a)>=0 && dot(dir,p-b)<=0;
        if(std::abs((p-c).length()-r)>tol) return false;
        double t=angle(a-c,p-c)*(sweep>0?1:-1);
        if(t<0)t+=2*pi;
        return t<=std::abs(sweep);
    }
};

bool makeEdge(P a,P b,double bulge,double offset,double tol,Edge &e){
    P v=b-a;
    double length=v.length();
    if(!(length>tol) || !std::isfinite(length))return false;
    e.dir=v*(1/length);
    if(bulge==0){
        P shift=e.dir.left()*offset;
        e.a=a+shift;
        e.b=b+shift;
    }else{
        e.sweep=4*std::atan(bulge);
        e.c=a+v*0.5+v.left()*((1/bulge-bulge)*0.25);
        double base=(a-e.c).length();
        e.r=base-(bulge>0?offset:-offset);
        if(!(e.r>tol) || !std::isfinite(e.r) || base*1e-15>tol ||
           std::abs(e.sweep)>=2*pi-1e-10)return false;
        e.a=a+(a-e.c)*((e.r-base)/base);
        e.b=b+(b-e.c)*((e.r-base)/base);
    }
    return e.a.valid() && e.b.valid();
}

// Intersect infinite support lines and circles. Endpoint membership is
// checked separately for collisions, but not when extending a miter.
int intersections(const Edge &u,const Edge &v,P *out,double tol){
    if(!u.r && !v.r){
        double det=cross(u.dir,v.dir);
        if(std::abs(det)<1e-14)return 0;
        out[0]=u.a+u.dir*(cross(v.a-u.a,v.dir)/det);
        return 1;
    }
    P base,normal;
    double distance,radius;
    if(!u.r || !v.r){
        auto &line=u.r?v:u;
        auto &arc=u.r?u:v;
        base=line.a+line.dir*dot(arc.c-line.a,line.dir);
        normal=line.dir;
        distance=(base-arc.c).length();
        radius=arc.r;
    }else{
        P diff=v.c-u.c;
        double d=diff.length();
        if(d<=tol || d>u.r+v.r+tol || d<std::abs(u.r-v.r)-tol)return 0;
        double t=(d+(u.r-v.r)*(u.r+v.r)/d)*0.5;
        base=u.c+diff*(t/d);
        normal=diff.left()*(1/d);
        distance=std::abs(t);
        radius=u.r;
    }
    if(distance>radius+tol)return 0;
    double h=std::sqrt(std::max(0.,radius-distance))*std::sqrt(radius+distance);
    out[0]=base+normal*h;
    out[1]=base-normal*h;
    return h>tol?2:1;
}

struct Box { double x,y,X,Y; size_t i; };
// Sweep bounding boxes and test true arcs, including overlaps on the same
// support circle or line. Adjacent edges may share only their joint.
bool simple(const std::vector<Edge> &edges,size_t split,bool closed,double tol,OCPathAudit *audit=nullptr,
            const size_t *roots=nullptr){
    std::vector<Box> boxes;
    for(size_t i=0;i<edges.size();i++){
        auto &s=edges[i];
        Box b{std::min(s.a.x,s.b.x),std::min(s.a.y,s.b.y),std::max(s.a.x,s.b.x),std::max(s.a.y,s.b.y),i};
        if(s.r){
            for(P axis:{P{1,0},P{-1,0},P{0,1},P{0,-1}}){
                P q=s.c+axis*s.r;
                if(!s.contains(q,tol))continue;
                b.x=std::min(b.x,q.x); b.X=std::max(b.X,q.x);
                b.y=std::min(b.y,q.y); b.Y=std::max(b.Y,q.y);
            }
        }
        boxes.push_back(b);
    }
    // Sweep along the more selective axis, e.g. Y for long vertical paths.
    double sx=0,sy=0;
    if(boxes.empty())return false;
    Box bounds=boxes.front();
    for(auto b:boxes){
        sx+=b.X-b.x; sy+=b.Y-b.y;
        bounds.x=std::min(bounds.x,b.x); bounds.X=std::max(bounds.X,b.X);
        bounds.y=std::min(bounds.y,b.y); bounds.Y=std::max(bounds.Y,b.Y);
    }
    if(sx*(bounds.Y-bounds.y)>sy*(bounds.X-bounds.x) || bounds.x==bounds.X){
        for(auto &b:boxes){std::swap(b.x,b.y);std::swap(b.X,b.Y);}
    }
    std::sort(boxes.begin(),boxes.end(),[](Box a,Box b){return a.x==b.x?a.i<b.i:a.x<b.x;});
    size_t budget=4000000;
    for(size_t i=0;i<boxes.size();i++){
        auto a=boxes[i];
        for(size_t j=i+1;j<boxes.size() && boxes[j].x<=a.X+tol;j++){
            if(!budget--){if(audit)audit->status=-2;return false;}
            auto b=boxes[j];
            if(b.y>a.Y+tol || a.y>b.Y+tol)continue;
            size_t l=std::min(a.i,b.i),h=std::max(a.i,b.i);
            auto &u=edges[l], &v=edges[h];
            bool same=roots?roots[l]==roots[h]:(l<split)==(h<split);
            bool next=same && l+1==h;
            bool wrap=same && closed && (roots ?
                (l==roots[l] && (h+1==edges.size() || roots[h+1]!=l)) :
                ((l==0 || l==split) && (h+1==split || h+1==edges.size())));
            auto conflict=[&](P p){
                if(next && (p-u.b).length()<=tol)return false;
                if(wrap && (p-u.a).length()<=tol)return false;
                return u.contains(p,tol) && v.contains(p,tol);
            };
            if(audit)*audit={0,l,h};
            if(conflict(u.a)||conflict(u.b)||conflict(v.a)||conflict(v.b))return false;
            if(next && wrap && ((!u.r && !v.r) || (u.r && v.r && (u.c-v.c).length()<=tol && u.sweep*v.sweep<0)))return false;
            if(next || wrap){
                // One root is the known shared joint. Reflect it across the
                // common normal to get the other root without subtracting
                // nearly equal squared radii at tangent fillet endpoints.
                if(!u.r && !v.r)continue;
                P joint=next?u.b:u.a,foot;
                if(u.r && v.r){
                    P diff=v.c-u.c;
                    double d=diff.length();
                    if(d<=tol)continue; // coincident spans checked via endpoints
                    P axis=diff*(1/d);
                    foot=u.c+axis*dot(joint-u.c,axis);
                }else{
                    auto &line=u.r?v:u;
                    auto &arc=u.r?u:v;
                    foot=line.a+line.dir*dot(arc.c-line.a,line.dir);
                }
                if(conflict(foot+(foot-joint)))return false;
                continue;
            }
            P hits[2];
            int n=intersections(u,v,hits,tol);
            for(int k=0;k<n;k++)if(conflict(hits[k]))return false;
        }
    }
    return true;
}
}

extern "C" OCPathAudit oc_audit_polyline(const OCVertexData *input,size_t count,int closed){
    OCPathAudit result{-1,0,0};
    if(!input || count<2 || count>100000)return result;
    const size_t n=closed?count:count-1;
    P origin{input[0].x,input[0].y};
    std::vector<P> points(count);
    double scale=0;
    for(size_t i=0;i<count;i++){
        points[i]=P{input[i].x,input[i].y}-origin;
        if(!points[i].valid() || !std::isfinite(input[i].bulge))return result;
        scale=std::max(scale,points[i].length());
    }
    const double tol=scale*1e-11;
    if(!(tol>0) || !std::isfinite(tol))return result;
    std::vector<Edge> edges(n);
    for(size_t i=0;i<n;i++){
        const double k=input[i].bulge;
        if(!makeEdge(points[i],points[(i+1)%count],std::abs(k)<1e-12?0:k,0,tol,edges[i]))return result;
    }
    if(simple(edges,n,closed,tol,&result))return {1,0,0};
    return result;
}

// A point in the supporting disk sees the signed angle advance in
// the arc direction. Outside the disk it stays within a half turn.
static int location(const std::vector<Edge> &edges,size_t start,size_t end,P p,double tol){
    double winding=0;
    for(size_t i=start;i<end;i++){
        const auto &e=edges[i];
        if(e.contains(p,tol))return 2;
        double delta=angle(e.a-p,e.b-p);
        if(e.r && (p-e.c).length()<e.r && delta*e.sweep<0)
            delta+=e.sweep>0?2*pi:-2*pi;
        winding+=delta;
    }
    double turns=std::abs(winding)/(2*pi);
    if(!std::isfinite(turns) || std::min(turns,std::abs(turns-1))>1e-7)return -1;
    return turns>0.5?1:0;
}

extern "C" int oc_ring_location(const OCVertexData *input,size_t count,double x,double y){
    if(!input || count<2 || count>100000 || !std::isfinite(x) || !std::isfinite(y))return -1;
    P origin{input[0].x,input[0].y};
    std::vector<P> points(count);
    double scale=0;
    for(size_t i=0;i<count;i++){
        points[i]=P{input[i].x,input[i].y}-origin;
        if(!points[i].valid() || !std::isfinite(input[i].bulge))return -1;
        scale=std::max(scale,points[i].length());
    }
    double tol=scale*1e-11;
    if(!(tol>0) || !std::isfinite(tol))return -1;
    std::vector<Edge> edges(count);
    for(size_t i=0;i<count;i++){
        double k=input[i].bulge;
        if(!makeEdge(points[i],points[(i+1)%count],std::abs(k)<1e-12?0:k,0,tol,edges[i]))return -1;
    }
    return location(edges,0,count,P{x,y}-origin,tol);
}

extern "C" OCPathAudit oc_audit_rings(const OCVertexData *input,size_t count,const size_t *sizes,
                                       size_t loops,uint16_t *depths){
    OCPathAudit result{-1,0,0};
    if(!input || !sizes || !depths || !loops || loops>512 || count<2 || count>20000)return result;
    P origin{input[0].x,input[0].y};
    double scale=0;
    std::vector<P> points(count);
    for(size_t i=0;i<count;i++){
        points[i]=P{input[i].x,input[i].y}-origin;
        if(!points[i].valid() || !std::isfinite(input[i].bulge))return result;
        scale=std::max(scale,points[i].length());
    }
    const double tol=scale*1e-11;
    if(!(tol>0) || !std::isfinite(tol))return result;
    std::vector<size_t> starts(loops+1),roots(count);
    std::vector<Edge> edges(count);
    for(size_t k=0;k<loops;k++){
        size_t a=starts[k];
        if(sizes[k]<2 || sizes[k]>count-a)return result;
        size_t b=starts[k+1]=a+sizes[k];
        for(size_t i=a;i<b;i++){
            roots[i]=a;
            double bulge=input[i].bulge;
            if(!makeEdge(points[i],points[i+1<b?i+1:a],std::abs(bulge)<1e-12?0:bulge,0,tol,edges[i]))return result;
        }
    }
    if(starts.back()!=count)return result;
    if(!simple(edges,count,true,tol,&result,roots.data()))return result;
    // Disjoint simple rings need only one sample per pair. Outside a
    // supporting disk the ray angle stays within a half-turn. Inside it
    // the angle changes monotonically with the signed arc, even for major arcs.
    for(size_t k=0;k<loops;k++){
        P p=points[starts[k]];
        depths[k]=0;
        for(size_t j=0;j<loops;j++){
            if(k==j)continue;
            int result=location(edges,starts[j],starts[j+1],p,tol);
            if(result<0 || result==2)return {-1,0,0};
            if(result==1)depths[k]++;
            else if(j==0)return {-3,starts[k],0};
        }
    }
    return {1,0,0};
}

extern "C" size_t oc_offset_polyline(const OCVertexData *input,size_t count,int closed,double distance,
                                      int round_join,OCVertexData *output,size_t capacity){
    if(!input || !output || count<2 || count>100000 || !std::isfinite(distance) || !distance)return 0;
    size_t n=closed?count:count-1;
    P origin{input[0].x,input[0].y};
    std::vector<P> points;
    double scale=std::abs(distance);
    for(size_t i=0;i<count;i++){
        auto v=input[i];
        P p=P{v.x,v.y}-origin;
        if(!p.valid() || !std::isfinite(v.bulge) || !std::isfinite(v.start) || !std::isfinite(v.end) ||
           v.start<0 || v.end<0)return 0;
        scale=std::max(scale,p.length());
        points.push_back(p);
    }
    double tol=scale*1e-11;
    if(!(std::abs(distance)>tol))return 0;
    std::vector<Edge> shifted(n),all(n);
    std::vector<P> start(n),end(n);
    std::vector<double> join(n);
    for(size_t i=0;i<n;i++){
        P a=points[i],b=points[(i+1)%count];
        if(!makeEdge(a,b,input[i].bulge,0,tol,all[i]) ||
           !makeEdge(a,b,input[i].bulge,distance,tol,shifted[i]))return 0;
        start[i]=shifted[i].a;
        end[i]=shifted[i].b;
    }
    for(size_t i=0;i<(closed?n:n-1);i++){
        size_t j=(i+1)%n;
        auto &u=shifted[i],&v=shifted[j];
        double turn=angle(u.tangent(u.b),v.tangent(v.a));
        if(std::abs(turn)>=pi-1e-10)return 0;
        if((u.b-v.a).length()<=tol){
            start[j]=end[i]=(u.b+v.a)*0.5;
        }else if(round_join && turn*distance<0){
            join[i]=std::tan(turn/4);
        }else{
            P hits[2];
            int k=intersections(u,v,hits,tol);
            if(!k)return 0;
            auto cost=[&](P p){return (p-u.b).length()+(p-v.a).length();};
            P q=k==2 && cost(hits[1])<cost(hits[0])?hits[1]:hits[0];
            if(!q.valid() || cost(q)>2000*std::abs(distance))return 0;
            end[i]=start[j]=q;
        }
    }
    std::vector<OCVertexData> result;
    for(size_t i=0;i<n;i++){
        auto &e=shifted[i];
        double bulge=input[i].bulge;
        if(e.r){
            double sweep=e.sweep+angle(e.b-e.c,end[i]-e.c)-angle(e.a-e.c,start[i]-e.c);
            if(sweep*e.sweep<=0 || std::abs(sweep)>=2*pi-1e-10)return 0;
            if(std::abs(sweep-e.sweep)>1e-14)bulge=std::tan(sweep/4);
        }else if(dot(end[i]-start[i],e.dir)<=tol)return 0;
        P a=start[i]+origin;
        result.push_back({a.x,a.y,bulge,input[i].start,input[i].end});
        if(join[i]){
            P b=end[i]+origin;
            result.push_back({b.x,b.y,join[i],input[i].end,input[(i+1)%count].start});
        }
    }
    if(!closed){
        auto last=input[count-1];
        P p=end.back()+origin;
        last.x=p.x; last.y=p.y;
        result.push_back(last);
    }
    if(result.size()>capacity || result.size()>100000)return 0;
    for(size_t i=0;i<result.size()-(closed?0:1);i++){
        auto a=result[i],b=result[(i+1)%result.size()];
        Edge edge;
        if(!makeEdge(P{a.x,a.y}-origin,P{b.x,b.y}-origin,a.bulge,0,tol,edge))return 0;
        all.push_back(edge);
    }
    // At large world coordinates a small offset can round away or change
    // direction when translated back. Validate the actual stored coordinates.
    size_t k=n;
    double accuracy=std::max(tol*10,std::abs(distance)*1e-7);
    for(size_t i=0;i<n;i++){
        auto &expected=shifted[i];
        auto &actual=all[k++];
        if(expected.r){
            if(std::abs(expected.r-actual.r)>accuracy || (actual.c-expected.c).length()>accuracy)return 0;
        }else if(std::abs(cross(expected.dir,actual.a-expected.a))>accuracy ||
                 std::abs(cross(expected.dir,actual.b-expected.a))>accuracy)return 0;
        if(join[i]){
            auto &corner=all[k++];
            if(std::abs(corner.r-std::abs(distance))>accuracy ||
               (corner.c-points[(i+1)%count]).length()>accuracy)return 0;
        }
    }
    if(!simple(all,n,closed,tol))return 0;
    std::copy(result.begin(),result.end(),output);
    return result.size();
}

#include "PolylineFit.inc"

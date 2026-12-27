#include "OpenCAD.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <numeric>
#include <vector>

namespace {
using P = OCPoint;
using Key = std::array<double,3>;
P sub(P a,P b){return {a.x-b.x,a.y-b.y,a.z-b.z};}
double dot(P a,P b){return a.x*b.x+a.y*b.y+a.z*b.z;}
P cross(P a,P b){return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}
double norm(P a){return std::sqrt(dot(a,a));}
struct Triangle {
    P p[3],e[3],n;
    int id[3];
    Key low,high;
};

// Only permit contact at a shared vertex or along a shared edge. For
// ambiguous near-contact decline the volume, leaving area available.
bool separate(const Triangle &a,const Triangle &b,double eps){
    int common=0,ia=0,ib=0;
    for(int i=0;i<3;++i)for(int j=0;j<3;++j)if(a.id[i]==b.id[j]){
        ++common; ia=i; ib=j;
    }
    if(common==3)return false;
    if(common==2){
        int u=(ia+1)%3,v=(ib+1)%3;
        if(a.id[u]!=b.id[v] && a.id[u]!=b.id[(ib+2)%3])u=(ia+2)%3;
        if(a.id[u]==b.id[v])v=(ib+2)%3;
        P edge=sub(a.p[u],a.p[ia]);
        P x=cross(edge,sub(a.p[3-u-ia],a.p[ia]));
        P y=cross(edge,sub(b.p[v],a.p[ia]));
        return dot(x,y)<0 || norm(cross(x,y))>1e-10*norm(x)*norm(y);
    }
    P base=a.p[ia];
    auto test=[&](P axis){
        double size=norm(axis);
        if(!(size>0) || !std::isfinite(size))return false;
        double tol=eps*size;
        double lo=INFINITY,hi=-INFINITY,minB=INFINITY,maxB=-INFINITY;
        for(int i=0;i<3;++i){
            if(!common || i!=ia){
                double q=dot(axis,sub(a.p[i],base));
                lo=std::min(lo,q); hi=std::max(hi,q);
            }
            if(!common || i!=ib){
                double q=dot(axis,sub(b.p[i],base));
                minB=std::min(minB,q); maxB=std::max(maxB,q);
            }
        }
        if(!common)return hi+tol<minB || maxB+tol<lo;
        // The two rays of at least one wedge must lie strictly on one side.
        return (hi<=0 && minB>tol) || (hi < -tol && minB>=0) ||
               (lo>=0 && maxB < -tol) || (lo>tol && maxB<=0);
    };
    if(test(a.n)||test(b.n))return true;
    for(P u:a.e){
        if(test(cross(a.n,u)))return true;
        for(P v:b.e)if(test(cross(u,v)))return true;
    }
    for(P v:b.e)if(test(cross(b.n,v)))return true;
    // An axis between supporting planes can strictly separate two wedges.
    if(common){
        P x=sub(a.p[(ia+1)%3],base),y=sub(a.p[(ia+2)%3],base);
        P u=sub(base,b.p[(ib+1)%3]),v=sub(base,b.p[(ib+2)%3]);
        P rays[]={x,y,u,v};
        P axis{};
        for(int i=0;i<4;i++)for(int j=i+1;j<4;j++){
            P w=cross(rays[i],rays[j]);
            double len=norm(w);
            if(!(len>0))continue;
            double s=0;
            for(int k=0;k<4;k++)if(k!=i && k!=j && std::abs(dot(w,rays[k]))>std::abs(s))s=dot(w,rays[k]);
            if(s<0)len=-len;
            bool valid=true;
            for(P r:rays)if(dot(w,r)/len < -eps)valid=false;
            if(valid)axis=sub(axis,{w.x/len,w.y/len,w.z/len});
        }
        if(test(axis))return true;
    }
    return false;
}

struct Corners {
    std::vector<int> parent;
    explicit Corners(int n):parent(n){std::iota(parent.begin(),parent.end(),0);}
    int find(int i){
        while(i!=parent[i]){ parent[i]=parent[parent[i]]; i=parent[i]; }
        return i;
    }
    void join(int a,int b){parent[find(a)]=find(b);}
};
}

double oc_shell_volume(const P *points,size_t count){
    if(!points || count<4 || count>20000)return 0;
    int n=int(count);
    std::vector<Triangle> faces(n);
    std::map<Key,int> vertex;
    std::map<std::pair<int,int>,int> first;
    std::vector<std::vector<std::pair<int,int>>> graph(n);
    Corners corners(3*n);
    double span=0;
    for(int i=0;i<n;++i){
        Triangle &f=faces[i];
        f.low.fill(INFINITY); f.high.fill(-INFINITY);
        for(int j=0;j<3;++j){
            P p=points[3*i+j];
            Key k={p.x,p.y,p.z};
            for(int c=0;c<3;c++){
                if(!std::isfinite(k[c]))return 0;
                f.low[c]=std::min(f.low[c],k[c]);
                f.high[c]=std::max(f.high[c],k[c]);
            }
            f.id[j]=vertex.emplace(k,3*i+j).first->second;
            f.p[j]=sub(p,points[0]);
            span=std::max(span,norm(f.p[j]));
        }
        for(int j=0;j<3;j++){
            int next=(j+1)%3;
            f.e[j]=sub(f.p[next],f.p[j]);
            int x=f.id[j],y=f.id[next];
            if(x==y)return 0;
            auto result=first.emplace(std::minmax(x,y),3*i+j);
            if(result.second)continue;
            int &prev=result.first->second;
            if(prev<0)return 0;
            int t=prev/3,k=prev%3,l=(k+1)%3;
            bool same=faces[t].id[k]==x;
            graph[i].push_back({t,same?-1:1});
            graph[t].push_back({i,same?-1:1});
            corners.join(3*i+j,3*t+(same?k:l));
            corners.join(3*i+next,3*t+(same?l:k));
            prev=-1;
        }
        f.n=cross(f.e[0],f.e[1]);
    }
    if(!(span>0) || !std::isfinite(span))return 0;
    double eps=span*1e-12;
    std::vector<int> sign(n),queue{0};
    sign[0]=1;
    for(size_t i=0;i<queue.size();i++){
        int s=queue[i];
        if(graph[s].size()!=3)return 0;
        for(auto pair:graph[s]){
            int t=pair.first,expected=sign[s]*pair.second;
            if(!sign[t]){sign[t]=expected;queue.push_back(t);}
            else if(sign[t]!=expected)return 0;
        }
    }
    if(queue.size()!=count)return 0;
    double sum=0,correction=0;
    for(int i=0;i<n;i++){
        const Triangle &f=faces[i];
        for(int j=0;j<3;++j){
            if(corners.find(3*i+j)!=corners.find(f.id[j]))return 0;
            if(!(norm(f.n)>eps*norm(f.e[j])))return 0;
        }
        double term=sign[i]*dot(f.p[0],f.n)-correction;
        double next=sum+term;
        correction=(next-sum)-term;
        sum=next;
    }
    if(!std::isfinite(sum) || std::abs(sum)<=eps*span*span)return 0;
    std::sort(faces.begin(),faces.end(),[](const Triangle &a,const Triangle &b){return a.low[0]<b.low[0];});
    int budget=4000000;
    for(int i=0;i<n;i++)for(int j=i+1;j<n;j++){
        const auto &a=faces[i],&b=faces[j];
        if(b.low[0]>a.high[0]+eps)break;
        if(--budget<0)return 0;
        if(b.low[1]>a.high[1]+eps || a.low[1]>b.high[1]+eps ||
           b.low[2]>a.high[2]+eps || a.low[2]>b.high[2]+eps)continue;
        budget-=12;
        if(!separate(a,b,eps))return 0;
    }
    return std::abs(sum)/6;
}

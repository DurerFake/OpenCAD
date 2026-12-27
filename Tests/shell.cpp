#include "OpenCAD.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

using P=OCPoint;
using Mesh=std::vector<P>;
static void quad(Mesh &m,P a,P b,P c,P d){
    m.insert(m.end(),{a,b,c,a,c,d});
}
static Mesh box(double x){
    P a{x,0,0},b{x+3,0,0},c{x+3,4,0},d{x,4,0};
    P e{x,0,5},f{x+3,0,5},g{x+3,4,5},h{x,4,5};
    Mesh m;
    quad(m,a,b,c,d);quad(m,e,f,g,h);quad(m,a,b,f,e);
    quad(m,c,b,f,g);quad(m,c,d,h,g);quad(m,a,d,h,e);
    return m;
}
static double volume(const Mesh &m){return oc_shell_volume(m.data(),m.size()/3);}
int main(){
    Mesh m=box(0);
    assert(volume(m)==60 && volume(box(1e12))==60);
    for(int i=0;i<36;i+=3){
        std::swap(m[i],m[i+1]);
        assert(volume(m)==60);
    }
    for(auto &p:m){p.x+=0.23*p.y+0.13*p.z;p.y+=0.37*p.z;}
    assert(std::abs(volume(m)-60)<1e-10);
    m.resize(33);
    assert(!volume(m));
    m=box(0);
    Mesh other=box(10);
    m.insert(m.end(),other.begin(),other.end());
    assert(!volume(m));
    m=box(0);
    for(auto &p:m)if(p.x==3 && p.y==4 && p.z==5)p={1,1,-2};
    assert(!volume(m));
    m=box(0);
    m.insert(m.end(),{{0,0,0},{3,0,0},{3,4,0}});
    assert(!volume(m));
    m=box(0);m[2].x=NAN;
    assert(!volume(m));
    m=box(0);
    for(auto &p:m)if(p.x==3 && p.y==4 && p.z==5)p={0,0,0};
    assert(!volume(m));
    P a{0,0,0},b{2,0,0},c{0,3,0},d{0,0,4};
    assert(volume({a,b,c,a,b,d,a,c,d,b,c,d})==4);
    assert(!oc_shell_volume(nullptr,4) && !oc_shell_volume(&a,20001));
    puts("Verified shell orientation, large coordinates, open, pinched and intersecting meshes");
}

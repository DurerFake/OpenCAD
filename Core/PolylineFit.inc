// Shared with offset: P, Edge and the bounded analytic intersection sweep.
namespace {
P turn(P d,double t){ return d*std::cos(t)+d.left()*std::sin(t); }
P coord(OCVertexData v){ return {v.x,v.y}; }
double arcLength(double chord,double bulge){
    if(!bulge)return chord;
    return chord*(1+bulge*bulge)*std::atan(bulge)/bulge;
}

// Use equal tangent distances for the two circles. Work at unit chord
// scale to keep the quadratic stable for nearly straight sections.
bool biarc(OCVertexData a,P end,P startDir,P endDir,std::vector<OCVertexData>& out){
    P chord=end-coord(a);
    double length=chord.length();
    P axis=chord*(1/length);
    double alpha=angle(startDir,axis),beta=angle(axis,endDir);
    if(std::abs(alpha-beta)<1e-12 && std::abs(alpha)<pi/2+1e-12){
        a.bulge=std::abs(alpha)<2e-12?0:std::tan(alpha/2);
        out.push_back(a);
        return true;
    }
    double b=dot(axis,startDir+endDir);
    double c=std::max(0.,2*(1-dot(startDir,endDir)));
    double denom=b+std::sqrt(b*b+c);
    if(!(denom>1e-8))return false;
    P mid=coord(a)+(axis+(startDir-endDir)*(1/denom))*(length/2);
    P x=mid-coord(a), y=end-mid;
    if(!(x.length()>0 && y.length()>0))return false;
    double first=angle(startDir,x),second=angle(y,endDir);
    if(std::max(std::abs(first),std::abs(second))>pi/2+1e-10)return false;
    if((turn(startDir,2*first)-turn(endDir,-2*second)).length()>1e-8)return false;
    double u=std::abs(first)<2e-12?0:std::tan(first/2);
    double v=std::abs(second)<2e-12?0:std::tan(second/2);
    double l=arcLength(x.length(),u),r=arcLength(y.length(),v);
    double width=a.start+(a.end-a.start)*(l/(l+r));
    out.push_back({a.x,a.y,u,a.start,width});
    out.push_back({mid.x,mid.y,v,width,a.end});
    return true;
}

double chordDistance(P p,P a,P b){
    P d=b-a;
    double length=d.length();
    if(!length)return (p-a).length();
    P axis=d*(1/length);
    return ((p-a)-axis*std::clamp(dot(p-a,axis),0.,length)).length();
}

// The finite chord's tolerance tube is convex. If it contains all four
// Bezier controls, it contains the entire span. Subdivide in local coordinates.
bool flatten(P a,P b,P c,P d,P origin,double tolerance,int depth,size_t capacity,
             std::vector<OCVertexData>& out){
    if(out.size()>=capacity)return false;
    if(std::max(chordDistance(b,a,d),chordDistance(c,a,d))<=tolerance){
        P p=a+origin;
        out.push_back({p.x,p.y,0,0,0});
        return true;
    }
    if(depth==24)return false;
    P ab=(a+b)*.5,bc=(b+c)*.5,cd=(c+d)*.5;
    P left=(ab+bc)*.5,right=(bc+cd)*.5,middle=(left+right)*.5;
    return flatten(a,ab,left,middle,origin,tolerance,depth+1,capacity,out) &&
           flatten(middle,right,cd,d,origin,tolerance,depth+1,capacity,out);
}

bool cubic(OCVertexData a,P end,P startDir,P endDir,double tolerance,size_t capacity,
           std::vector<OCVertexData>& out){
    size_t begin=out.size();
    P origin=coord(a),chord=end-origin;
    double h=chord.length()/3;
    if(!flatten({},startDir*h,chord-endDir*h,chord,origin,tolerance,0,capacity,out))return false;
    out[begin]=a;
    double total=0;
    for(size_t j=begin;j<out.size();j++)
        total+=((j+1<out.size()?coord(out[j+1]):end)-coord(out[j])).length();
    if(!std::isfinite(total) || !total)return false;
    double current=0,previous=a.start;
    for(size_t j=begin;j<out.size();j++){
        current+=((j+1<out.size()?coord(out[j+1]):end)-coord(out[j])).length();
        out[j].start=previous;
        previous=out[j].end=j+1==out.size()?a.end:a.start+(a.end-a.start)*(current/total);
    }
    return true;
}
}

extern "C" size_t oc_fit_polyline(const OCVertexData *input,size_t count,int closed,double tolerance,
                                  OCVertexData *output,size_t capacity){
    if(!input || !output || count<3 || count>100000 || capacity<count ||
       !std::isfinite(tolerance) || tolerance<0)return 0;
    capacity=std::min(capacity,size_t(100000));
    size_t n=closed?count:count-1;
    std::vector<P> direction(n),tangent(count);
    std::vector<double> lengths(n);
    std::vector<bool> fixed(count);
    P origin=coord(input[0]);
    double span=0,world=0;
    for(size_t i=0;i<count;i++){
        auto v=input[i];
        P p=coord(v);
        if(!p.valid() || !std::isfinite(v.bulge) || !std::isfinite(v.start) ||
           !std::isfinite(v.end) || v.start<0 || v.end<0)return 0;
        span=std::max(span,(p-origin).length());
        world=std::max(world,std::max(std::abs(p.x),std::abs(p.y)));
    }
    double precision=world*2e-15,eps=std::max(precision,span*1e-11);
    if(!std::isfinite(eps) || (tolerance && tolerance<=precision))return 0;
    for(size_t i=0;i<n;i++){
        size_t j=(i+1)%count;
        P d=coord(input[j])-coord(input[i]);
        lengths[i]=d.length();
        if(!(lengths[i]>eps) || !std::isfinite(lengths[i]))return 0;
        direction[i]=d*(1/lengths[i]);
        if(double bulge=input[i].bulge){
            // Preserve authored arcs exactly and constrain either adjacent span.
            double a=2*std::atan(bulge);
            auto constrain=[&](size_t k,P t){
                if(fixed[k] && (tangent[k]-t).length()>1e-8)return false;
                tangent[k]=t;
                fixed[k]=true;
                return true;
            };
            if(!constrain(i,turn(direction[i],-a)) || !constrain(j,turn(direction[i],a)))return 0;
        }
    }
    for(size_t i=closed?0:1;i<(closed?count:count-1);i++){
        if(fixed[i])continue;
        P sum=direction[(i+n-1)%n]+direction[i];
        if(sum.length()<1e-7)return 0;
        tangent[i]=sum*(1/sum.length());
    }
    if(!closed){
        auto reflect=[](P axis,P t){return axis*(2*dot(axis,t))-t;};
        if(!fixed.front())tangent.front()=reflect(direction.front(),tangent[1]);
        if(!fixed.back())tangent.back()=reflect(direction.back(),tangent[count-2]);
    }
    if(tolerance){
        // Chord-length C2 cubic, natural ends or a periodic seam. Each
        // Jacobi row contracts by 1/2, including the natural end rows.
        std::vector<P> next(count);
        for(int pass=0;pass<56;pass++){
            for(size_t i=0;i<count;i++){
                if(fixed[i])next[i]=tangent[i];
                else if(!closed && !i)next[i]=(direction.front()*3-tangent[1])*.5;
                else if(!closed && i==count-1)next[i]=(direction.back()*3-tangent[i-1])*.5;
                else{
                    size_t prev=(i+count-1)%count;
                    double w=lengths[i]/(lengths[prev]+lengths[i]);
                    P left=direction[prev]*3-tangent[prev];
                    P right=direction[i]*3-tangent[(i+1)%count];
                    next[i]=(left*w+right*(1-w))*.5;
                }
            }
            tangent.swap(next);
        }
    }
    std::vector<OCVertexData> out;
    for(size_t i=0;i<n;i++){
        size_t j=(i+1)%count;
        if(input[i].bulge)out.push_back(input[i]);
        else if(tolerance){
            if(!cubic(input[i],coord(input[j]),tangent[i],tangent[j],tolerance-precision,capacity,out))return 0;
        }else if(!biarc(input[i],coord(input[j]),tangent[i],tangent[j],out))return 0;
        if(out.size()>capacity)return 0;
    }
    if(!closed)out.push_back(input[count-1]);
    if(out.size()>capacity)return 0;
    size_t edges=out.size()-(closed?0:1);
    std::vector<Edge> check(edges);
    for(size_t i=0;i<edges;i++){
        P a=coord(out[i])-origin,b=coord(out[(i+1)%out.size()])-origin;
        if(!a.valid() || !b.valid() || !std::isfinite(out[i].start+out[i].end) ||
           !makeEdge(a,b,out[i].bulge,0,eps,check[i]))return 0;
    }
    if(!simple(check,edges,closed,eps))return 0;
    std::copy(out.begin(),out.end(),output);
    return out.size();
}

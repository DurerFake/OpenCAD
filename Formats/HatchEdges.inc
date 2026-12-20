// Flatten only the display copy. Keep analytic edges in the original file.
typedef struct {
    OCHatchVertex *v;
    unsigned count, capacity, loop;
    uint64_t link;
    double x,y;
    int connected;
} HatchContour;

static int hatch_vertex(HatchContour *c,double x,double y,double bulge) {
    if(!isfinite(x) || !isfinite(y) || !isfinite(bulge) || c->count>=20000) return 0;
    if(c->count==c->capacity) {
        unsigned cap=c->capacity?c->capacity*2:16;
        if(cap>20000) cap=20000;
        OCHatchVertex *v=realloc(c->v,cap*sizeof *v);
        if(!v) return 0;
        c->capacity=cap;
        c->v=v;
    }
    c->v[c->count++]=(OCHatchVertex){x,y,bulge,c->loop,c->link};
    return 1;
}

static int hatch_start(HatchContour *c,double x,double y) {
    if(c->connected && !(hypot(x-c->x,y-c->y)<=1e-8)) return 0;
    c->connected=1;
    return hatch_vertex(c,x,y,0);
}

static int hatch_conic(HatchContour *c,const Dwg_HATCH_PathSeg *a) {
    int circle=a->curve_type==2;
    double ux=circle?a->radius:a->endpoint.x, uy=circle?0:a->endpoint.y;
    double r=circle?1:a->minor_major_ratio;
    double from=a->start_angle, to=a->end_angle;
    if(!(r>0 && r<=1) || (circle && !(ux>0)) || !(hypot(ux,uy)>0) ||
       !isfinite(from) || !isfinite(to) || from==to || fabs(to-from)>tau+1e-9) return 0;

    // Polar angles on the ellipse are not its parametric angles. Clockwise
    // HATCH angles are measured clockwise from the positive major axis.
    double t=atan2(sin(from),r*cos(from));
    double end=atan2(sin(to),r*cos(to));
    double sweep=end-t;
    if(fabs(fabs(to-from)-tau)<1e-12) sweep=tau;
    else if(sweep<=0) sweep+=tau;
    if(!(sweep>0 && sweep<=tau)) return 0;
    unsigned n=(unsigned)ceil(sweep*(360.0/tau));
    if(!n || n>20000-c->count) return 0;
    for(unsigned j=0;j<=n;j++) {
        double angle=(a->is_ccw?1:-1)*(j==n?end:t+sweep*j/n);
        double x=a->center.x+ux*cos(angle)-uy*r*sin(angle);
        double y=a->center.y+uy*cos(angle)+ux*r*sin(angle);
        if(!j) { if(!hatch_start(c,x,y)) return 0; }
        else if(j==n) { c->x=x; c->y=y; }
        else if(!hatch_vertex(c,x,y,0)) return 0;
    }
    return 1;
}

// Evaluate a knot span in homogeneous coordinates with de Boor's algorithm.
static int hatch_spline(HatchContour *c,const Dwg_HATCH_PathSeg *a) {
    unsigned p=a->degree,n=a->num_control_points;
    const double *u=a->knots;
    if(!p || p>10 || n<=p || n>20000 || a->num_knots!=n+p+1 ||
       !u || !a->control_points || a->is_periodic) return 0;
    for(unsigned i=0;i<a->num_knots;i++)
        if(!isfinite(u[i]) || (i && u[i]<u[i-1])) return 0;
    if(!(u[n]>u[p])) return 0;
    for(unsigned i=p;i<n;i++) {
        if(u[i]==u[i+1]) continue;
        unsigned steps=p==1?1:96;
        if(steps>20000-c->count) return 0;
        for(unsigned k=0;k<=steps;k++) {
            double t=k==steps?u[i+1]:u[i]+(u[i+1]-u[i])*k/steps;
            double d[11][3];
            for(unsigned j=0;j<=p;j++) {
                const Dwg_HATCH_ControlPoint *v=a->control_points+i-p+j;
                double w=a->is_rational?v->weight:1;
                if(!isfinite(w) || w<=0) return 0;
                d[j][0]=v->point.x*w;
                d[j][1]=v->point.y*w;
                d[j][2]=w;
            }
            for(unsigned level=1;level<=p;level++) {
                for(unsigned j=p;j>=level;j--) {
                    double lo=u[i-p+j],hi=u[i+1+j-level];
                    if(!(hi>lo)) return 0;
                    double alpha=(t-lo)/(hi-lo);
                    for(unsigned m=0;m<3;m++)
                        d[j][m]=(1-alpha)*d[j-1][m]+alpha*d[j][m];
                }
            }
            double x=d[p][0]/d[p][2],y=d[p][1]/d[p][2];
            if(!k) { if(!hatch_start(c,x,y)) return 0; }
            else if(k==steps) { c->x=x; c->y=y; }
            else if(!hatch_vertex(c,x,y,0)) return 0;
        }
    }
    return 1;
}

static int hatch_contours(HatchContour *c,const Dwg_Entity_HATCH *p) {
    for(unsigned i=0;i<p->num_paths;i++) {
        const Dwg_HATCH_Path *path=p->paths+i;
        unsigned n=path->num_segs_or_paths,first=c->count;
        if(!n || n>20000-first || (path->flag&32)) return 0;
        c->loop=i;
        c->link=0;
        c->connected=0;
        if(p->is_associative && path->num_boundary_handles==1 &&
           path->boundary_handles && path->boundary_handles[0])
            c->link=path->boundary_handles[0]->absolute_ref;
        if(path->flag&2) {
            if(n<2 || !path->closed || !path->polyline_paths) return 0;
            for(unsigned j=0;j<n;j++) {
                const Dwg_HATCH_PolylinePath *v=path->polyline_paths+j;
                if(!hatch_vertex(c,v->point.x,v->point.y,v->bulge)) return 0;
            }
            continue;
        }
        if(!path->segs) return 0;
        for(unsigned j=0;j<n;j++) {
            const Dwg_HATCH_PathSeg *a=path->segs+j;
            switch(a->curve_type) {
            case 1:
                if(!hatch_start(c,a->first_endpoint.x,a->first_endpoint.y)) return 0;
                c->x=a->second_endpoint.x;
                c->y=a->second_endpoint.y;
                break;
            case 2: case 3:
                if(!hatch_conic(c,a)) return 0;
                break;
            case 4:
                if(!hatch_spline(c,a)) return 0;
                break;
            default: return 0;
            }
        }
        if(c->count-first<3 || !(hypot(c->v[first].x-c->x,c->v[first].y-c->y)<=1e-8)) return 0;
    }
    return 1;
}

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

static int hatch_spline(HatchContour *c,const Dwg_HATCH_PathSeg *a) {
    unsigned n=a->num_control_points;
    if(!n || n>20000 || !a->control_points || a->is_periodic) return 0;
    Homogeneous *v=malloc(n*sizeof *v);
    if(!v) return 0;
    for(unsigned i=0;i<n;i++) {
        const Dwg_HATCH_ControlPoint *p=a->control_points+i;
        v[i]=(Homogeneous){p->point.x,p->point.y,0,a->is_rational?p->weight:1};
    }
    OCPoint *points=NULL;
    int count=nurbs(a->degree,n,a->knots,a->num_knots,v,&points,20000-c->count);
    free(v);
    int ok=count && hatch_start(c,points[0].x,points[0].y);
    for(int i=1;ok && i<count;i++) ok=hatch_vertex(c,points[i].x,points[i].y,0);
    if(ok) { c->x=points[count].x; c->y=points[count].y; }
    free(points);
    return ok;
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
        // A linked, complete circle has a unique canonical two-semicircle
        // representation. Retain the original source handle for later edits.
        const Dwg_HATCH_PathSeg *arc=path->segs;
        if(c->link && n==1 && arc->curve_type==2 && arc->radius>0 &&
           fabs(fabs(arc->end_angle-arc->start_angle)-tau)<1e-12){
            if(!hatch_vertex(c,arc->center.x+arc->radius,arc->center.y,1) ||
               !hatch_vertex(c,arc->center.x-arc->radius,arc->center.y,1))return 0;
            continue;
        }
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

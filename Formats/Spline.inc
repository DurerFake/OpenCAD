// Sample only for display. Keep the source's knots and weights intact.
typedef struct { double x,y,z,w; } Homogeneous;
static double spline_gap(OCPoint a, OCPoint b) {
    return hypot(hypot(a.x-b.x,a.y-b.y),a.z-b.z);
}
static int nurbs(unsigned p,unsigned n,const double *u,unsigned knots,
                 const Homogeneous *v,OCPoint **out,unsigned limit) {
    if(!p || p>10 || n<=p || !u || knots!=n+p+1) return 0;
    unsigned steps=p==1?1:96, count=0;
    for(unsigned i=0;i<knots;i++) {
        if(!isfinite(u[i]) || (i && u[i]<u[i-1])) return 0;
        if(i>=p && i<n && u[i]<u[i+1]) count+=steps;
    }
    if(!count || count>limit) return 0;
    OCPoint *points=*out=malloc((count+1)*sizeof *points);
    if(!points) return 0;
    unsigned pos=0;
    for(unsigned i=p;i<n;i++) {
        if(u[i]==u[i+1]) continue;
        for(unsigned k=0;k<=steps;k++) {
            double t=k==steps?u[i+1]:u[i]+(u[i+1]-u[i])*k/steps;
            Homogeneous d[11];
            for(unsigned j=0;j<=p;j++) {
                Homogeneous a=v[i-p+j];
                if(!isfinite(a.w) || a.w<=0) return 0;
                d[j]=(Homogeneous){a.x*a.w,a.y*a.w,a.z*a.w,a.w};
            }
            // de Boor recursion in projective coordinates.
            for(unsigned level=1;level<=p;level++) {
                for(unsigned j=p;j>=level;j--) {
                    double lo=u[i-p+j],hi=u[i+1+j-level];
                    if(!(hi>lo)) return 0;
                    double b=(t-lo)/(hi-lo),a=1-b;
                    Homogeneous l=d[j-1],r=d[j];
                    d[j]=(Homogeneous){a*l.x+b*r.x,a*l.y+b*r.y,a*l.z+b*r.z,a*l.w+b*r.w};
                }
            }
            OCPoint q={d[p].x/d[p].w,d[p].y/d[p].w,d[p].z/d[p].w};
            if(!isfinite(q.x+q.y+q.z)) return 0;
            if(!k && pos) {
                if(spline_gap(points[pos-1],q)>1e-7) return 0;
            } else points[pos++]=q;
        }
    }
    return count;
}

size_t oc_spline_points(OCSplineData s,OCPoint *output,size_t capacity){
    if(!output || capacity<2 || s.count>1024 || s.count<=s.degree || s.degree<2 ||
       s.degree>10 || !s.controls || !s.knots)return 0;
    Homogeneous *v=malloc(s.count*sizeof *v);
    if(!v)return 0;
    for(unsigned i=0;i<s.count;i++){
        OCPoint p=s.controls[i];
        v[i]=(Homogeneous){p.x,p.y,p.z,s.weights?s.weights[i]:1};
    }
    OCPoint *points=NULL;
    int n=nurbs(s.degree,s.count,s.knots,s.count+s.degree+1,v,&points,
                capacity>100001?100000:(unsigned)capacity-1);
    if(n)memcpy(output,points,(n+1)*sizeof *points);
    free(points);
    free(v);
    return n?(size_t)n+1:0;
}

static OCPoint spline_sum(OCPoint a,double x,OCPoint b,double y) {
    return (OCPoint){a.x*x+b.x*y,a.y*x+b.y*y,a.z*x+b.z*y};
}
// Natural cubic interpolation through fit points with no supplied tangents.
static int fit_curve(const Dwg_Entity_SPLINE *a,OCPoint **out,unsigned limit) {
    unsigned n=a->num_fit_pts;
    if(a->degree!=3 || a->closed_b || a->periodic || !a->fit_pts || n<2 ||
       (n-1)*96>limit || a->knotparam>2 ||
       spline_gap(POINT(a->beg_tan_vec),(OCPoint){0})!=0 ||
       spline_gap(POINT(a->end_tan_vec),(OCPoint){0})!=0) return 0;
    typedef struct { OCPoint p,m; double h,upper; } Row;
    Row *r=calloc(n,sizeof *r);
    if(!r) return 0;
    int count=0;
    for(unsigned i=0;i<n;i++) {
        r[i].p=POINT(a->fit_pts[i]);
        if(i) {
            double h=spline_gap(r[i].p,r[i-1].p);
            if(!isfinite(h) || h<=0) goto done;
            r[i-1].h=a->knotparam==2?1:a->knotparam==1?sqrt(h):h;
        }
    }
    // Solve the tridiagonal system for second derivatives in all three axes.
    for(unsigned i=1;i+1<n;i++) {
        double l=r[i-1].h,h=r[i].h,diag=2*(l+h)-l*r[i-1].upper;
        OCPoint left=spline_sum(r[i].p,1/l,r[i-1].p,-1/l);
        OCPoint right=spline_sum(r[i+1].p,1/h,r[i].p,-1/h);
        r[i].upper=h/diag;
        r[i].m=spline_sum(spline_sum(right,6,left,-6),1/diag,r[i-1].m,-l/diag);
    }
    for(unsigned i=n-2;i;i--) r[i].m=spline_sum(r[i].m,1,r[i+1].m,-r[i].upper);
    *out=malloc(((n-1)*96+1)*sizeof **out);
    if(!*out) goto done;
    (*out)[0]=r[0].p;
    for(unsigned i=0;i+1<n;i++) for(unsigned j=1;j<=96;j++) {
        double y=j/96.,x=1-y,h=r[i].h;
        OCPoint correction=spline_sum(r[i].m,x*x*x-x,r[i+1].m,y*y*y-y);
        OCPoint q=spline_sum(spline_sum(r[i].p,x,r[i+1].p,y),1,correction,h*h/6);
        if(!isfinite(q.x+q.y+q.z)) { count=0; goto done; }
        (*out)[++count]=q;
    }
done:
    free(r);
    return count;
}

static int spline(Sink *s,const Dwg_Entity_SPLINE *a) {
    OCPoint *points=NULL;
    unsigned n=a->num_ctrl_pts,limit=s->remaining<100000?s->remaining:100000;
    int count;
    if(!n) count=fit_curve(a,&points,limit);
    else {
        if(!a->ctrl_pts || n>20000) return 0;
        Homogeneous *v=malloc(n*sizeof *v);
        if(!v) return 0;
        for(unsigned i=0;i<n;i++) {
            const Dwg_SPLINE_control_point *c=a->ctrl_pts+i;
            v[i]=(Homogeneous){c->x,c->y,c->z,(a->weighted || a->rational)?c->w:1};
        }
        count=nurbs(a->degree,n,a->knots,a->num_knots,v,&points,limit);
        if(count && s->spline && (!s->depth || s->instance) && !s->dimension &&
           (!(a->closed_b || a->periodic) || spline_gap(points[0],points[count])<=1e-7) &&
           !a->num_fit_pts && n<=1024 && a->degree>=2){
            OCPoint *controls=malloc(n*sizeof *controls);
            double *weights=malloc(n*sizeof *weights);
            if(!controls || !weights)count=0;
            else{
                for(unsigned i=0;i<n;i++){
                    controls[i]=world(s,(OCPoint){v[i].x,v[i].y,v[i].z});
                    weights[i]=v[i].w;
                }
                OCSplineData value={a->degree,n,controls,a->knots,(a->weighted||a->rational)?weights:NULL,
                                    (unsigned)a->closed_b | ((unsigned)a->periodic<<1)};
                s->spline(s->context,s->id,s->layer,&value);
            }
            free(controls);free(weights);
        }
        free(v);
    }
    const char *kind=s->kind;
    if(count && (a->closed_b || a->periodic)) {
        if(spline_gap(points[0],points[count])>1e-7) count=0;
        else {
            points[count]=points[0];
            s->kind="CLOSED_SPLINE";
        }
    }
    for(int i=0;i<count;i++) line(s,points[i],points[i+1]);
    s->kind=kind;
    free(points);
    return count>0;
}

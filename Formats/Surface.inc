// Triangulate in the dominant plane while preserving the original 3D vertices.
// Do not add diagonals to the wireframe or emit an incomplete triangle fan.
typedef struct { double x,y; } MeshXY;
static double mesh_side(MeshXY a,MeshXY b,MeshXY c){
    return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);
}
static int mesh_cross(MeshXY a,MeshXY b,MeshXY c,MeshXY d){
    if(fmax(a.x,b.x)<fmin(c.x,d.x) || fmax(c.x,d.x)<fmin(a.x,b.x) ||
       fmax(a.y,b.y)<fmin(c.y,d.y) || fmax(c.y,d.y)<fmin(a.y,b.y)) return 0;
    return mesh_side(a,b,c)*mesh_side(a,b,d)<=0 && mesh_side(c,d,a)*mesh_side(c,d,b)<=0;
}
static int mesh_face(Sink *s,const OCPoint *v,unsigned n){
    if(n<3 || n>2048) return 0;
    if(n==3){ triangle(s,v[0],v[1],v[2],0,1); return 1; }
    double size=0;
    for(unsigned i=0;i<n;i++){
        double m=fmax(fabs(v[i].x-v[0].x),fmax(fabs(v[i].y-v[0].y),fabs(v[i].z-v[0].z)));
        if(!isfinite(v[i].x) || !isfinite(v[i].y) || !isfinite(v[i].z)) return 0;
        size=fmax(size,m);
    }
    if(!(size>0 && isfinite(size))) return 0;
    OCPoint normal={0};
    for(unsigned i=1;i+1<n;i++){
        OCPoint a={(v[i].x-v[0].x)/size,(v[i].y-v[0].y)/size,(v[i].z-v[0].z)/size};
        OCPoint b={(v[i+1].x-v[0].x)/size,(v[i+1].y-v[0].y)/size,(v[i+1].z-v[0].z)/size};
        normal.x+=a.y*b.z-a.z*b.y;
        normal.y+=a.z*b.x-a.x*b.z;
        normal.z+=a.x*b.y-a.y*b.x;
    }
    double x=fabs(normal.x),y=fabs(normal.y),z=fabs(normal.z);
    int axis=x>z && x>=y?0:(y>z?1:2);
    double area=axis==0?normal.x:axis==1?normal.y:normal.z;
    if(fabs(area)<1e-14) return 0;
    double sign=area>0?1:-1;
    MeshXY local[4],*p=n==4?local:malloc(sizeof *p*n);
    if(!p) return 0;
    for(unsigned i=0;i<n;i++){
        double a=(v[i].x-v[0].x)/size,b=(v[i].y-v[0].y)/size,c=(v[i].z-v[0].z)/size;
        p[i]=axis==0?(MeshXY){b,c}:axis==1?(MeshXY){c,a}:(MeshXY){a,b};
    }
    if(n==4){
        if(mesh_cross(p[0],p[1],p[2],p[3]) || mesh_cross(p[1],p[2],p[3],p[0])) return 0;
        unsigned k=(sign*mesh_side(p[0],p[1],p[2])<=0 || sign*mesh_side(p[0],p[2],p[3])<=0);
        triangle(s,v[k],v[k+1],v[k+2],0,2);
        triangle(s,v[k],v[k+2],v[(k+3)%4],1,2);
        return 1;
    }
    unsigned *ring=malloc(4*n*sizeof *ring);
    if(!ring){ free(p); return 0; }
    unsigned *tri=ring+n,count=0,left=n;
    int ok=0;
    for(unsigned i=0;i<n;i++){
        ring[i]=i;
        for(unsigned j=i+2;j<n;j++){
            if(!i && j==n-1) continue;
            if(!s->mesh_budget) goto done;
            --s->mesh_budget;
            if(mesh_cross(p[i],p[(i+1)%n],p[j],p[(j+1)%n])) goto done;
        }
    }
    while(left>=3){
        int found=0;
        for(unsigned i=0;i<left;i++){
            unsigned a=ring[(i+left-1)%left],b=ring[i],c=ring[(i+1)%left];
            if(sign*mesh_side(p[a],p[b],p[c])<=0) continue;
            int inside=0;
            for(unsigned j=0;j<left;j++){
                unsigned q=ring[j];
                if(q==a || q==b || q==c) continue;
                if(!s->mesh_budget) goto done;
                --s->mesh_budget;
                if(sign*mesh_side(p[a],p[b],p[q])>=0 && sign*mesh_side(p[b],p[c],p[q])>=0 &&
                   sign*mesh_side(p[c],p[a],p[q])>=0){ inside=1; break; }
            }
            if(inside) continue;
            tri[count++]=a; tri[count++]=b; tri[count++]=c;
            memmove(ring+i,ring+i+1,(left-i-1)*sizeof *ring);
            --left;
            found=1;
            break;
        }
        if(!found) goto done;
    }
    for(unsigned i=0;i<count;i+=3) triangle(s,v[tri[i]],v[tri[i+1]],v[tri[i+2]],i/3,count/3);
    ok=1;
done:
    free(ring);
    free(p);
    return ok;
}

static int legacy_mesh(Sink *s,Dwg_Object *o){
    Dwg_Object_Entity *e=o->tio.entity;
    int indexed=o->fixedtype==DWG_TYPE_POLYLINE_PFACE;
    Dwg_Entity_POLYLINE_PFACE *p=indexed?e->tio.POLYLINE_PFACE:NULL;
    Dwg_Entity_POLYLINE_MESH *g=indexed?NULL:e->tio.POLYLINE_MESH;
    if(!p && !g) return 0;
    unsigned m=g?g->num_m_verts:0,n=g?g->num_n_verts:0;
    if(g && (m<2 || n<2 || g->curve_type || (g->flag&6))) return 0;
    unsigned total=p?p->numverts:m*n;
    if(!total || total>1000000 || total>o->parent->num_objects) return 0;
    OCPoint *points=calloc(total,sizeof *points);
    Dwg_Entity_VERTEX_PFACE_FACE **faces=p && p->numfaces?calloc(p->numfaces,sizeof *faces):NULL;
    unsigned nv=0,nf=0;
    int ok=0;
    if(!points || (p && !faces)) goto done;
    for(Dwg_Object *child=get_first_owned_subentity(o);child;child=get_next_owned_subentity(o,child)){
        if(child->supertype!=DWG_SUPERTYPE_ENTITY || !child->tio.entity) goto done;
        Dwg_Object_Entity *v=child->tio.entity;
        if(p && child->fixedtype==DWG_TYPE_VERTEX_PFACE_FACE){
            if(nf>=p->numfaces || !v->tio.VERTEX_PFACE_FACE) goto done;
            faces[nf++]=v->tio.VERTEX_PFACE_FACE;
        } else {
            Dwg_Entity_VERTEX_3D *node=child->fixedtype==DWG_TYPE_VERTEX_MESH?v->tio.VERTEX_MESH:
                child->fixedtype==DWG_TYPE_VERTEX_PFACE?v->tio.VERTEX_PFACE:NULL;
            if(!node || nv>=total) goto done;
            points[nv++]=(OCPoint)POINT(node->point);
        }
    }
    if(nv!=total || (p && nf!=p->numfaces)) goto done;
    ok=1;
    if(p){
        for(unsigned i=0;i<nf && s->remaining;i++){
            OCPoint face[4];
            int count=faces[i]->vertind[3]?4:3,valid=1;
            for(int j=0;j<count;j++){
                int index=abs((int)faces[i]->vertind[j]);
                if(!index || (unsigned)index>nv){valid=0;break;}
                face[j]=points[index-1];
            }
            if(!valid){ok=0;continue;}
            for(int j=0;j<count;j++)
                if(faces[i]->vertind[j]>0) line(s,face[j],face[(j+1)%count]);
            if(!mesh_face(s,face,count)) ok=0;
        }
    } else {
        for(unsigned i=0;i<m && s->remaining;i++) for(unsigned j=0;j<n && s->remaining;j++){
            unsigned nextM=(i+1)%m,nextN=(j+1)%n;
            int alongM=i+1<m || (g->flag&1),alongN=j+1<n || (g->flag&32);
            OCPoint cell[]={points[i*n+j],points[nextM*n+j],points[nextM*n+nextN],points[i*n+nextN]};
            if(alongM) line(s,cell[0],cell[1]);
            if(alongN) line(s,cell[0],cell[3]);
            if(alongM && alongN && !mesh_face(s,cell,4)) ok=0;
        }
    }
done:
    free(points);
    free(faces);
    return ok;
}

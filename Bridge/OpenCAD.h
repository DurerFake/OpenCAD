#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { double x,y,z; } OCPoint;
// Three consecutive points per triangle. Returns zero for an unverified shell.
double oc_shell_volume(const OCPoint *points,size_t triangleCount);
typedef struct { uint64_t handle; OCPoint a,b; } OCLineUpdate;
typedef struct { uint64_t handle; OCPoint center; double radius, start, end; int arc; } OCCurveUpdate;
int oc_patch_geometry(const char *path, uint8_t *bytes, size_t size, const OCLineUpdate *lines,
                      size_t count, const OCCurveUpdate *curves, size_t curve_count);
typedef struct { double x,y,bulge,start,end; } OCVertexData;
// Centerline audit. status 1 simple, 0 collision (zero-based edge indices),
// -1 invalid or numerically unresolved, -2 comparison limit reached.
typedef struct { int status; size_t first,second; } OCPathAudit;
OCPathAudit oc_audit_polyline(const OCVertexData *input,size_t count,int closed);
// -1 unresolved, 0 outside, 1 inside, 2 on boundary. Uses signed arc spans.
int oc_ring_location(const OCVertexData *input,size_t count,double x,double y);
// Closed loops packed consecutively. Depths are valid only for status 1.
// Status -3 identifies a loop outside the first boundary.
OCPathAudit oc_audit_rings(const OCVertexData *input,size_t count,const size_t *sizes,
                           size_t loops,uint16_t *depths);
// Signed left offset. Returns vertex count or zero, never edits the input.
size_t oc_offset_polyline(const OCVertexData *input,size_t count,int closed,double distance,
                          int round_join,OCVertexData *output,size_t capacity);
// Zero tolerance selects analytic tangent arcs. Positive tolerance bounds
// the chord error of a cubic interpolant, in drawing units.
size_t oc_fit_polyline(const OCVertexData *input,size_t count,int closed,double tolerance,
                       OCVertexData *output,size_t capacity);
typedef struct {
    double angle,x,y,dx,dy;
    unsigned count;
    const double *dashes;
} OCHatchRow;
typedef struct {
    unsigned degree,count;
    const OCPoint *controls;
    const double *knots; // count + degree + 1
    const double *weights; // NULL for a polynomial B-spline
    unsigned topology; // DXF bits 0 and 1: closed and periodic
} OCSplineData;
// World-space controls. Inside a block callback, id belongs to that instance only.
typedef void (*OCSplineVisitor)(void *,uint64_t,const char *,const OCSplineData *);
size_t oc_spline_points(OCSplineData spline,OCPoint *output,size_t capacity);
typedef struct {
    const char *layer;
    uint64_t parent;
    unsigned kind; // 0 LINE, 1 CIRCLE, 2 ARC, 3 LWPOLYLINE, 4 INSERT, 5 shared block LINE, 6 ATTRIB, 7 CIRCLE to ARC, 8 TEXT, 9 MTEXT, 10 HATCH, 11 SPLINE, 12 new associative HATCH
    // New INSERT uses parent for the source reference, a.xy for insertion,
    // b.xy and start/end for X and Y basis vectors.
    // Shared LINE and existing INSERT use parent for the referenced definition, a.xy for local
    // translation and b.xy for the rotated/scaled local X unit vector.
    OCPoint a,b;
    double radius,start,end;
    const OCVertexData *vertices;
    unsigned vertex_count,closed;
    uint64_t target; // Nonzero for existing paths, inserts and block lines, sorted before all new objects.
    const char *value; // ATTRIB replacement, parent identifies the owning INSERT.
    unsigned hatch_color; // R2000 HATCH, 0 preserves original, 1..255 ACI, 256 BYLAYER
    unsigned restyle,rows; // kind 10 only. Zero rows with restyle means SOLID.
    const OCHatchRow *pattern;
    OCSplineData spline;
    unsigned loop_count;
    const uint64_t *loops; // kind 12, outer boundary handle followed by islands
    unsigned hatch_mode; // zero preserves style, otherwise 1 + group 75
    const uint8_t *roles; // loop_count masks: external (1), outermost (16), default (0)
} OCAddition;
typedef struct { uint64_t old_id,new_id; } OCBlockPart;
typedef struct { uint64_t handle; unsigned kind; } OCRemoval; // LINE, CIRCLE, ARC, LWPOLYLINE, SPLINE
typedef struct {
    uint64_t handle; // 0 edits the existing layer itself.
    const char *layer;
    unsigned color,locked; // 1..255 ACI, 256 BYLAYER for model entities, 257 preserves existing color.
} OCStyleUpdate;
int oc_create_layers_dwg(const char *path,const uint8_t *bytes,size_t size,
                         const OCStyleUpdate *items,size_t count,uint8_t **output,size_t *length);
int oc_style_dwg(const char *path,const uint8_t *bytes,size_t size,
                 const OCStyleUpdate *items,size_t count,uint8_t **output,size_t *length);
int oc_erase_dwg(const char *path,const uint8_t *bytes,size_t size,
                 const OCRemoval *items,size_t count,uint8_t **output,size_t *length);
int oc_clone_dwg(const char *path,const uint8_t *bytes,size_t size,unsigned reference,
                 unsigned definition,OCBlockPart *parts,size_t capacity,size_t *used,
                 unsigned *first,uint8_t **output,size_t *length);
// Both append and repack return storage owned by the caller. Release with free().
int oc_append_dwg(const char *path,const uint8_t *bytes,size_t size,const OCLineUpdate *updates,
                  size_t count,const OCCurveUpdate *curves,size_t curve_count,
                  const OCAddition *added,size_t num,unsigned *first,uint8_t **output,size_t *length);
int oc_repack_dwg(const char *path, const uint8_t *bytes, size_t size,
                  const OCLineUpdate *lines, size_t count, const OCCurveUpdate *curves,
                  size_t curve_count, uint8_t **output, size_t *length);
// Work on an in-memory copy only. Nonzero means discard the candidate.
int oc_patch_dwg(const char *path, uint8_t *bytes, size_t size, const OCLineUpdate *updates, size_t count);
// Strings are borrowed for the duration of the call. A null vertex pointer
// denotes an unsupported object. Repeated segments share one source handle.
typedef void (*OCVisitor)(void*, uint64_t, const char*, const char*,
                          const OCPoint*, const OCPoint*);
// World-space vectors for one nominal character height. A fitted line
// also has a prescribed baseline length. MTEXT uses the existing box.
typedef struct {
    OCPoint across,up;
    double length;
    int proportional,baseline;
    uint64_t style;
    const void *styleName,*fontFile,*bigFont;
    int vertical;
    double spacing;
    unsigned spacingStyle,flow;
} OCTextFrame;
typedef void (*OCTextVisitor)(void*, uint64_t, const char*, const void*, int,
                              OCPoint, double, double, unsigned attachment, const void *attributeTag, int codepage, int independentText, double boxWidth,OCTextFrame frame);
// The last fields describe a contiguous run within one source polygon.
// Never infer the original perimeter from a display triangle alone.
typedef void (*OCFaceVisitor)(void*, const char*, OCPoint, OCPoint, OCPoint, uint16_t index, uint16_t count);
// Balanced events around the contents of each resolved INSERT. Axes include
// ancestor transforms and scale. Handles are local to the source document.
typedef void (*OCBlockVisitor)(void*, int entering, uint64_t reference, uint64_t definition,
                               OCPoint origin, OCPoint xAxis, OCPoint yAxis);
typedef void (*OCVertexVisitor)(void *, uint64_t, const char *layer, unsigned index,
                                int closed, OCPoint point, double bulge, double startWidth, double endWidth);
typedef struct { double x,y,bulge; unsigned loop; uint64_t boundary; } OCHatchVertex;
typedef struct {
    double z,angle;
    unsigned gradient,vertices,rows;
    const OCHatchVertex *points;
    const OCHatchRow *pattern;
    uint32_t hasColors, firstRGB, lastRGB;
    OCPoint origin, axisX, axisY;
    unsigned colorIndex,verifiedReactors;
    const char *gradientName; // UTF-8, valid only during the callback
    double gradientShift,gradientTint;
    unsigned singleColor;
    unsigned islandMode;
    const uint8_t *roles;
} OCHatch;
uint32_t oc_aci_rgb(unsigned index);
typedef void (*OCHatchVisitor)(void *, uint64_t, const char *, const OCHatch *);
// Layer flags: off=1, frozen=2, locked=4. Bit 8 is per-entity invisibility, bit 16 means BYLAYER color.
// Bit 32 identifies a table entry, including unused layers.
// The final argument names the layer controlling a BYBLOCK color through
// its INSERT chain. It is null for fixed colors and ordinary BYLAYER.
typedef void (*OCStyleVisitor)(void *, const char *, uint32_t, uint32_t, unsigned, const char *);
typedef void (*OCCircleVisitor)(void *, uint64_t, OCPoint center, double radius);
typedef void (*OCArcVisitor)(void *, uint64_t, OCPoint center, double radius, double start, double end);
// Sent immediately before the first edge of a transformed arc or ellipse.
// P(t) = center + u*cos(t) + v*sin(t), with a signed parameter sweep.
typedef void (*OCConicVisitor)(void *, uint64_t, OCPoint center, OCPoint u, OCPoint v,
                               double start, double sweep, unsigned edges);
int oc_read_blocks(const char *, int, void *, OCVisitor, OCTextVisitor, OCFaceVisitor, OCBlockVisitor, OCVertexVisitor, OCHatchVisitor, OCStyleVisitor, OCCircleVisitor, OCArcVisitor, OCConicVisitor);
typedef void (*OCLayoutVisitor)(void *,uint64_t,const void *,int,unsigned);
typedef struct {
    OCPoint center,target,direction;
    double width,height,view_x,view_y,view_height,twist;
    uint64_t boundary;
} OCSheetWindow;
// Frozen layer names and the window are borrowed for the callback only.
typedef void (*OCWindowVisitor)(void *,const OCSheetWindow *,const char *const *,unsigned);
int oc_read_space(const char *, int, void *, OCVisitor, OCTextVisitor, OCFaceVisitor, OCBlockVisitor, OCVertexVisitor, OCHatchVisitor, OCStyleVisitor, OCCircleVisitor, OCArcVisitor, OCConicVisitor, uint64_t, OCLayoutVisitor, OCWindowVisitor, OCSplineVisitor);
int oc_read(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label, OCFaceVisitor face);
// XY ellipses are center + u*cos(t) + v*sin(t), including reflected bases.
// Output capacity must be 2 for a segment and 4 for two ellipses.
typedef struct { OCPoint center, u, v; } OCEllipse;
int oc_segment_ellipse(OCPoint a, OCPoint b, OCEllipse ellipse, OCPoint *out);
int oc_ellipse_intersections(OCEllipse first, OCEllipse second, OCPoint *out);
// Orthographic picking. Bounds are consumed only during construction.
// Results are source indices in display-list order. A negative count
// requests a full scan, including when the output buffer is too small.
typedef struct { OCPoint low,high; } OCBox;
typedef struct { OCPoint center,right,up; double extent,scale,x,y,reach; } OCPickWindow;
typedef struct OCSpatial OCSpatial;
OCSpatial *oc_index_build(const OCBox *bounds,int count);
void oc_index_free(OCSpatial *index);
int oc_index_query(const OCSpatial *index,OCPickWindow window,int *output,int capacity);
double oc_distance(OCPoint a, OCPoint b);
double oc_angle(OCPoint a, OCPoint vertex, OCPoint b);
double oc_area(const OCPoint *points, int count);
double oc_planar_area(const OCPoint *points, int count);
int oc_move_line(OCPoint *a, OCPoint *b, double dx, double dy);
// p->q and r->s. Return their XY intersection and signed line parameters.
int oc_intersection(OCPoint p, OCPoint q, OCPoint r, OCPoint s,
                    OCPoint *hit, double *t, double *u);
#ifdef __cplusplus
}
#endif

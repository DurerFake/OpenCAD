#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { double x,y,z; } OCPoint;
// Strings are borrowed for the duration of the call. A null vertex pointer
// denotes an unsupported object. Repeated segments share one source handle.
typedef void (*OCVisitor)(void*, uint64_t, const char*, const char*,
                          const OCPoint*, const OCPoint*);
typedef void (*OCTextVisitor)(void*, uint64_t, const char*, const void*, int,
                              OCPoint, double, double);
typedef void (*OCFaceVisitor)(void*, const char*, OCPoint, OCPoint, OCPoint);
int oc_read(const char *path, int isDXF, void *context, OCVisitor visit, OCTextVisitor label, OCFaceVisitor face);
double oc_distance(OCPoint a, OCPoint b);
double oc_angle(OCPoint a, OCPoint vertex, OCPoint b);
double oc_area(const OCPoint *points, int count);
int oc_move_line(OCPoint *a, OCPoint *b, double dx, double dy);
#ifdef __cplusplus
}
#endif

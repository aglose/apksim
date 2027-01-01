// Triangles in memory, and what makes more of them (Smooth.c).
#ifndef APX_MESH_H
#define APX_MESH_H
#include "Raster.h"
typedef struct { V3 low, high; } ApxBox;
typedef struct { uint8_t kind; uint32_t *index, count; float size, least, most; } ApxPart;  // indexes of triangles, lines or points
typedef struct {
  V3 *position, *normal;
  V2 *uv[2];
  V4 *color;
  uint32_t count;
  ApxPart *part;
  int parts;
  uint32_t **face;  // for each triangle, the primitive it is from, where polygons were cut; else NULL
  ApxBox box;
} ApxMesh;
void apx_mesh_free(ApxMesh *mesh);  // its arrays, not itself

typedef struct { uint32_t a, b; float sharp; } ApxCrease;  // between two points of the mesh; from 0, smooth, to 10, as sharp as it was
// All of these make a new mesh, whose arrays are the caller's, and give 0 if there is no memory. Indexes that name no point are left out.
// The surface of Catmull and Clark: every polygon becomes four-sided ones, `levels` times over. corner: how sharp each point is, or NULL.
int apx_subdivide(const ApxMesh *from, int levels, const ApxCrease *edges, uint32_t edge_count, const float *corner, ApxMesh *to);
enum { APX_FLAT, APX_PHONG_TESSELLATION, APX_PN_TRIANGLES };
int apx_tessellate(const ApxMesh *from, int pieces, int smoothing, ApxMesh *to);  // every side in as many pieces
// Moves the points along their normals by what the map of their part says (NULL: it stays), and turns the normals.
int apx_displace(ApxMesh *mesh, const ApxMap *const *maps);
#endif

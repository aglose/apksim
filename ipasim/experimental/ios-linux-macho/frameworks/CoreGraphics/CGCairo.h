// The part of cairo 1.18's C API that the frameworks call. The host resolves cairo_* from libcairo. Written from the
// library's documentation; constants and structs are its public ABI.
#ifndef CGCAIRO_H
#define CGCAIRO_H
#include <stdint.h>
typedef struct _cairo cairo_t;
typedef struct _cairo_surface cairo_surface_t;
typedef struct _cairo_pattern cairo_pattern_t;
typedef struct { double xx, yx, xy, yy, x0, y0; } cairo_matrix_t;
typedef struct { int x, y, width, height; } cairo_rectangle_int_t;
typedef struct { double x, y, width, height; } cairo_rectangle_t;
typedef struct { int status; cairo_rectangle_t *rectangles; int num_rectangles; } cairo_rectangle_list_t;
typedef union { struct { int type, length; } header; struct { double x, y; } point; } cairo_path_data_t;
typedef struct { int status; cairo_path_data_t *data; int num_data; } cairo_path_t;
typedef struct { int unused; } cairo_user_data_key_t;
enum { CAIRO_PATH_MOVE_TO, CAIRO_PATH_LINE_TO, CAIRO_PATH_CURVE_TO, CAIRO_PATH_CLOSE_PATH };
enum { CAIRO_FORMAT_ARGB32, CAIRO_FORMAT_RGB24, CAIRO_FORMAT_A8 };
enum { CAIRO_CONTENT_COLOR = 0x1000, CAIRO_CONTENT_ALPHA = 0x2000, CAIRO_CONTENT_COLOR_ALPHA = 0x3000 };
enum { CAIRO_FILL_RULE_WINDING, CAIRO_FILL_RULE_EVEN_ODD };
enum {
  CAIRO_ANTIALIAS_DEFAULT,
  CAIRO_ANTIALIAS_NONE,
  CAIRO_ANTIALIAS_GRAY,
  CAIRO_ANTIALIAS_SUBPIXEL,
  CAIRO_ANTIALIAS_FAST,
  CAIRO_ANTIALIAS_GOOD,
  CAIRO_ANTIALIAS_BEST
};
enum { CAIRO_EXTEND_NONE, CAIRO_EXTEND_REPEAT, CAIRO_EXTEND_REFLECT, CAIRO_EXTEND_PAD };
enum { CAIRO_FILTER_FAST, CAIRO_FILTER_GOOD, CAIRO_FILTER_BEST, CAIRO_FILTER_NEAREST, CAIRO_FILTER_BILINEAR };
enum {
  CAIRO_OPERATOR_CLEAR, CAIRO_OPERATOR_SOURCE, CAIRO_OPERATOR_OVER, CAIRO_OPERATOR_IN, CAIRO_OPERATOR_OUT,
  CAIRO_OPERATOR_ATOP, CAIRO_OPERATOR_DEST, CAIRO_OPERATOR_DEST_OVER, CAIRO_OPERATOR_DEST_IN, CAIRO_OPERATOR_DEST_OUT,
  CAIRO_OPERATOR_DEST_ATOP, CAIRO_OPERATOR_XOR, CAIRO_OPERATOR_ADD, CAIRO_OPERATOR_SATURATE, CAIRO_OPERATOR_MULTIPLY,
  CAIRO_OPERATOR_SCREEN, CAIRO_OPERATOR_OVERLAY, CAIRO_OPERATOR_DARKEN, CAIRO_OPERATOR_LIGHTEN,
  CAIRO_OPERATOR_COLOR_DODGE, CAIRO_OPERATOR_COLOR_BURN, CAIRO_OPERATOR_HARD_LIGHT, CAIRO_OPERATOR_SOFT_LIGHT,
  CAIRO_OPERATOR_DIFFERENCE, CAIRO_OPERATOR_EXCLUSION, CAIRO_OPERATOR_HSL_HUE, CAIRO_OPERATOR_HSL_SATURATION,
  CAIRO_OPERATOR_HSL_COLOR, CAIRO_OPERATOR_HSL_LUMINOSITY
};
extern cairo_t *cairo_create(cairo_surface_t *);
extern cairo_t *cairo_reference(cairo_t *);
extern void cairo_destroy(cairo_t *);
extern int cairo_status(cairo_t *);
extern void cairo_save(cairo_t *), cairo_restore(cairo_t *);
extern cairo_surface_t *cairo_get_target(cairo_t *), *cairo_get_group_target(cairo_t *);
extern void cairo_push_group(cairo_t *), cairo_push_group_with_content(cairo_t *, int),
    cairo_pop_group_to_source(cairo_t *);
extern cairo_pattern_t *cairo_pop_group(cairo_t *);
extern void cairo_set_operator(cairo_t *, int), cairo_set_antialias(cairo_t *, int),
    cairo_set_fill_rule(cairo_t *, int);
extern int cairo_get_operator(cairo_t *);
extern void cairo_set_source(cairo_t *, cairo_pattern_t *);
extern cairo_pattern_t *cairo_get_source(cairo_t *);
extern void cairo_set_source_rgb(cairo_t *, double, double, double);
extern void cairo_set_source_rgba(cairo_t *, double, double, double, double);
extern void cairo_set_source_surface(cairo_t *, cairo_surface_t *, double, double);
extern void cairo_set_tolerance(cairo_t *, double), cairo_set_line_width(cairo_t *, double);
extern void cairo_set_line_cap(cairo_t *, int), cairo_set_line_join(cairo_t *, int);
extern void cairo_set_dash(cairo_t *, const double *, int, double), cairo_set_miter_limit(cairo_t *, double);
extern void cairo_translate(cairo_t *, double, double), cairo_scale(cairo_t *, double, double),
    cairo_rotate(cairo_t *, double);
extern void cairo_transform(cairo_t *, const cairo_matrix_t *), cairo_set_matrix(cairo_t *, const cairo_matrix_t *);
extern void cairo_get_matrix(cairo_t *, cairo_matrix_t *), cairo_identity_matrix(cairo_t *);
extern void cairo_new_path(cairo_t *), cairo_new_sub_path(cairo_t *), cairo_close_path(cairo_t *);
extern void cairo_move_to(cairo_t *, double, double), cairo_line_to(cairo_t *, double, double);
extern void cairo_curve_to(cairo_t *, double, double, double, double, double, double);
extern void cairo_arc(cairo_t *, double, double, double, double, double);
extern void cairo_arc_negative(cairo_t *, double, double, double, double, double);
extern void cairo_rectangle(cairo_t *, double, double, double, double);
extern void cairo_path_extents(cairo_t *, double *, double *, double *, double *);
extern int cairo_has_current_point(cairo_t *);
extern void cairo_paint(cairo_t *), cairo_paint_with_alpha(cairo_t *, double);
extern void cairo_mask(cairo_t *, cairo_pattern_t *), cairo_mask_surface(cairo_t *, cairo_surface_t *, double, double);
extern void cairo_stroke(cairo_t *), cairo_stroke_preserve(cairo_t *), cairo_fill(cairo_t *),
    cairo_fill_preserve(cairo_t *);
extern int cairo_in_fill(cairo_t *, double, double), cairo_in_stroke(cairo_t *, double, double);
extern void cairo_stroke_extents(cairo_t *, double *, double *, double *, double *);
extern void cairo_fill_extents(cairo_t *, double *, double *, double *, double *);
extern void cairo_clip(cairo_t *), cairo_clip_preserve(cairo_t *), cairo_reset_clip(cairo_t *);
extern void cairo_clip_extents(cairo_t *, double *, double *, double *, double *);
extern cairo_path_t *cairo_copy_path(cairo_t *), *cairo_copy_path_flat(cairo_t *);
extern void cairo_append_path(cairo_t *, const cairo_path_t *), cairo_path_destroy(cairo_path_t *);
extern cairo_surface_t *cairo_image_surface_create(int, int, int);
extern cairo_surface_t *cairo_image_surface_create_for_data(unsigned char *, int, int, int, int);
extern unsigned char *cairo_image_surface_get_data(cairo_surface_t *);
extern int cairo_image_surface_get_format(cairo_surface_t *), cairo_image_surface_get_width(cairo_surface_t *);
extern int cairo_image_surface_get_height(cairo_surface_t *), cairo_image_surface_get_stride(cairo_surface_t *);
extern int cairo_format_stride_for_width(int, int);
extern cairo_surface_t *cairo_surface_create_similar_image(cairo_surface_t *, int, int, int);
extern cairo_surface_t *cairo_surface_create_for_rectangle(cairo_surface_t *, double, double, double, double);
extern cairo_surface_t *cairo_recording_surface_create(int, const cairo_rectangle_t *);
extern void cairo_recording_surface_ink_extents(cairo_surface_t *, double *, double *, double *, double *);
extern cairo_surface_t *cairo_surface_reference(cairo_surface_t *);
extern void cairo_surface_destroy(cairo_surface_t *), cairo_surface_flush(cairo_surface_t *),
    cairo_surface_finish(cairo_surface_t *);
extern void cairo_surface_mark_dirty(cairo_surface_t *),
    cairo_surface_mark_dirty_rectangle(cairo_surface_t *, int, int, int, int);
enum { CAIRO_STATUS_SUCCESS };
enum { CAIRO_SURFACE_TYPE_IMAGE };
extern int cairo_pattern_get_surface(cairo_pattern_t *, cairo_surface_t **);
extern int cairo_surface_status(cairo_surface_t *), cairo_surface_get_type(cairo_surface_t *);
extern void cairo_surface_set_device_offset(cairo_surface_t *, double, double);
extern void cairo_surface_get_device_offset(cairo_surface_t *, double *, double *);
extern cairo_pattern_t *cairo_pattern_create_rgba(double, double, double, double);
extern cairo_pattern_t *cairo_pattern_create_for_surface(cairo_surface_t *);
extern cairo_pattern_t *cairo_pattern_create_linear(double, double, double, double);
extern cairo_pattern_t *cairo_pattern_create_radial(double, double, double, double, double, double);
typedef int (*cairo_write_func_t)(void *closure, const unsigned char *data, unsigned length);
extern cairo_surface_t *cairo_pdf_surface_create_for_stream(cairo_write_func_t, void *closure, double, double);
extern void cairo_pdf_surface_restrict_to_version(cairo_surface_t *, int version);
extern void cairo_pdf_surface_set_size(cairo_surface_t *, double, double);
extern int cairo_surface_set_user_data(cairo_surface_t *, const cairo_user_data_key_t *, void *, void (*)(void *));
extern void cairo_pdf_surface_set_metadata(cairo_surface_t *, int what, const char *);
extern void cairo_show_page(cairo_t *), cairo_surface_finish(cairo_surface_t *);
extern cairo_pattern_t *cairo_pattern_create_mesh(void);
extern void cairo_mesh_pattern_begin_patch(cairo_pattern_t *), cairo_mesh_pattern_end_patch(cairo_pattern_t *);
extern void cairo_mesh_pattern_move_to(cairo_pattern_t *, double, double),
    cairo_mesh_pattern_line_to(cairo_pattern_t *, double, double);
extern void cairo_mesh_pattern_curve_to(cairo_pattern_t *, double, double, double, double, double, double);
extern void cairo_mesh_pattern_set_corner_color_rgba(cairo_pattern_t *, unsigned, double, double, double, double);
extern cairo_pattern_t *cairo_pattern_reference(cairo_pattern_t *);
extern void cairo_pattern_destroy(cairo_pattern_t *),
    cairo_pattern_set_matrix(cairo_pattern_t *, const cairo_matrix_t *);
extern void cairo_pattern_set_extend(cairo_pattern_t *, int), cairo_pattern_set_filter(cairo_pattern_t *, int);
extern void cairo_pattern_add_color_stop_rgba(cairo_pattern_t *, double, double, double, double, double);
extern void cairo_matrix_init(cairo_matrix_t *, double, double, double, double, double, double);
extern void cairo_matrix_init_translate(cairo_matrix_t *, double, double),
    cairo_matrix_init_scale(cairo_matrix_t *, double, double);
extern void cairo_matrix_multiply(cairo_matrix_t *, const cairo_matrix_t *, const cairo_matrix_t *);
extern int cairo_matrix_invert(cairo_matrix_t *);
extern void cairo_matrix_transform_point(const cairo_matrix_t *, double *, double *);
extern void cairo_user_to_device(cairo_t *, double *, double *),
    cairo_user_to_device_distance(cairo_t *, double *, double *);
extern void cairo_device_to_user(cairo_t *, double *, double *);
#endif

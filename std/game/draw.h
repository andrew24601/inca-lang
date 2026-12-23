#include "inca.h"
// Draws with this package's own shaders. Uniforms are arrays of exactly the
// numbers that those shaders read, in their order. Without a texture, it is 0.
//
// A mesh is a buffer of vertices and another of indices, 3 for each triangle. A
// vertex has 14 floats: position (4), color (4), uv (2) and normal (4). Matrices
// have 16 numbers, lighting 20 and material 16.
void inca_game_draw_mesh(
    int64_t pass, int64_t vertices, int64_t indices, int32_t index_count, int64_t texture, const inca_array *view_projection,
    const inca_array *model, const inca_array *normal, const inca_array *lighting, const inca_array *material);
// The same mesh many times. An instance has 44 floats: its matrix (16), the rows
// of its normal matrix (12) and its material (16).
void inca_game_draw_models(
    int64_t pass, int64_t vertices, int64_t indices, int32_t index_count, int64_t instances, int32_t instance_count, int64_t texture,
    const inca_array *view_projection, const inca_array *lighting);
// Writes one. Each number is an argument, as an array for every instance would
// take far longer than the rest.
void inca_game_instance_write(
    int64_t instances, int32_t slot,
    double m00, double m01, double m02, double m03, double m10, double m11, double m12, double m13, double m20, double m21,
    double m22, double m23, double m30, double m31, double m32, double m33, double n00, double n01, double n02, double n10,
    double n11, double n12, double n20, double n21, double n22, double red, double green, double blue, double alpha,
    double white_blend, double specular, double shininess, double fresnel, double uv_offset_x, double uv_offset_y,
    double uv_scale_x, double uv_scale_y, double fresnel_power, double alpha_cutoff);
void inca_game_draw_sky(int64_t pass, int64_t texture, const inca_array *uniforms);
// A particle has 4 floats: position (3) and brightness.
void inca_game_draw_dust(int64_t pass, int64_t particles, int32_t count, const inca_array *uniforms);

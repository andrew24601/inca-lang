#include "inca.h"
// Pipelines of a program's own shaders. shader.inca checks what it passes, so
// this does not again.

// Attributes come as groups of 4: index, buffer, offset and format. Layouts are
// groups of 4 too: buffer, stride, step function and step rate. Uniforms and
// textures are groups of 2: index and stages, where 1 is the vertex shader, 2
// the fragment shader and 3 both.
int64_t inca_game_shader_new(
    int64_t device, const char *vertex_source, const char *fragment_source, const char *vertex_function, const char *fragment_function,
    const inca_array *attributes, const inca_array *layouts, const inca_array *uniforms, const inca_array *textures);

// Vertex buffers are groups of 3: index, buffer and offset. Uniforms are groups
// of 4: which one of the pipeline's, buffer, offset and length. Without a
// buffer, the offset is one into `bytes`. Textures are groups of 2: which one
// and the texture. Without an index buffer, it draws `count` vertices.
bool inca_game_shader_draw(
    int64_t pass, int64_t shader, const inca_array *vertex_buffers, const inca_array *uniforms, const inca_array *bytes,
    const inca_array *textures, int64_t index_buffer, int32_t count, int32_t instance_count);

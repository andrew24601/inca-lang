#include "draw.h"
#include "metal.h"
#include "render.h"

static NSString *const MESH =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"struct VertexIn { packed_float4 position; packed_float4 color; packed_float2 uv; packed_float4 normal; };\n"
    @"struct Matrix { float4 row0; float4 row1; float4 row2; float4 row3; };\n"
    @"struct NormalUniforms { float4 row0; float4 row1; float4 row2; float4 row3; };\n"
    @"struct Lighting { float4 direction; float4 levels; float4 eye; float4 lightColor; float4 ambientColor; };\n"
    @"struct Material { float4 tint; float4 effects; float4 uv; float4 material; };\n"
    @"struct VertexOut { float4 position [[position]]; float4 color; float2 uv; float3 normal; float3 world; };\n"
    @"float4 doof_game_mul_matrix(constant Matrix& matrix, float4 value) {\n"
    @"  return float4(dot(matrix.row0, value), dot(matrix.row1, value), dot(matrix.row2, value), dot(matrix.row3, value));\n"
    @"}\n"
    @"vertex VertexOut doof_game_simple_mesh_vertex(const device VertexIn* vertices [[buffer(0)]], constant Matrix& viewProjection [[buffer(1)]], const device uint* indices [[buffer(2)]], constant NormalUniforms& normalUniforms [[buffer(3)]], constant Matrix& model [[buffer(4)]], uint vertexId [[vertex_id]]) {\n"
    @"  VertexIn meshVertex = vertices[indices[vertexId]];\n"
    @"  float4 p = meshVertex.position;\n"
    @"  float3 n = meshVertex.normal.xyz;\n"
    @"  float4 world = doof_game_mul_matrix(model, p);\n"
    @"  VertexOut out;\n"
    @"  out.position = doof_game_mul_matrix(viewProjection, world);\n"
    @"  out.color = meshVertex.color;\n"
    @"  out.uv = meshVertex.uv;\n"
    @"  out.normal = float3(dot(normalUniforms.row0.xyz, n), dot(normalUniforms.row1.xyz, n), dot(normalUniforms.row2.xyz, n));\n"
    @"  out.world = world.xyz;\n"
    @"  return out;\n"
    @"}\n"
    @"float3 doof_game_simple_mesh_light_direction(constant Lighting& lighting) {\n"
    @"  float len = length(lighting.direction.xyz);\n"
    @"  if (len < 0.0001) { return normalize(float3(0.35, 0.60, 0.72)); }\n"
    @"  return lighting.direction.xyz / len;\n"
    @"}\n"
    @"float4 doof_game_apply_simple_mesh_material(float4 base, constant Material& material) {\n"
    @"  float4 tinted = base * material.tint;\n"
    @"  tinted.rgb = mix(tinted.rgb, float3(1.0), clamp(material.effects.x, 0.0, 1.0));\n"
    @"  return tinted;\n"
    @"}\n"
    @"float4 doof_game_apply_simple_mesh_light(float4 base, float3 normal, float3 world, constant Lighting& lighting, constant Material& material) {\n"
    @"  float len = max(length(normal), 0.0001);\n"
    @"  float3 n = normal / len;\n"
    @"  float3 lightDir = doof_game_simple_mesh_light_direction(lighting);\n"
    @"  float ambient = max(lighting.levels.x, 0.0);\n"
    @"  float directional = max(lighting.levels.y, 0.0);\n"
    @"  float diffuse = max(dot(n, lightDir), 0.0);\n"
    @"  float3 amount = lighting.ambientColor.rgb * ambient + lighting.lightColor.rgb * (directional * diffuse);\n"
    @"  float3 viewDir = normalize(lighting.eye.xyz - world);\n"
    @"  float3 halfDir = normalize(lightDir + viewDir);\n"
    @"  float shininess = max(material.effects.z, 0.0001);\n"
    @"  float specular = diffuse > 0.0 ? directional * max(material.effects.y, 0.0) * pow(max(dot(n, halfDir), 0.0), shininess) : 0.0;\n"
    @"  float fresnelPower = max(material.material.x, 0.0001);\n"
    @"  float fresnel = max(material.effects.w, 0.0) * pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), fresnelPower);\n"
    @"  return float4(base.rgb * amount + lighting.lightColor.rgb * specular + float3(fresnel), base.a);\n"
    @"}\n"
    @"void doof_game_discard_simple_mesh_alpha(float alpha, float cutoff) {\n"
    @"  if (alpha < cutoff) { discard_fragment(); }\n"
    @"}\n"
    @"fragment float4 doof_game_simple_mesh_fragment(VertexOut in [[stage_in]], constant Lighting& lighting [[buffer(0)]], constant Material& material [[buffer(1)]]) {\n"
    @"  float4 base = doof_game_apply_simple_mesh_material(in.color, material);\n"
    @"  doof_game_discard_simple_mesh_alpha(base.a, material.material.y);\n"
    @"  return doof_game_apply_simple_mesh_light(base, in.normal, in.world, lighting, material);\n"
    @"}\n"
    @"fragment float4 doof_game_textured_simple_mesh_fragment(VertexOut in [[stage_in]], constant Lighting& lighting [[buffer(0)]], constant Material& material [[buffer(1)]], texture2d<float> tex [[texture(0)]], sampler textureSampler [[sampler(0)]]) {\n"
    @"  float2 uv = in.uv * material.uv.zw + material.uv.xy;\n"
    @"  float4 sampled = doof_game_apply_simple_mesh_material(tex.sample(textureSampler, uv) * in.color, material);\n"
    @"  doof_game_discard_simple_mesh_alpha(sampled.a, material.material.y);\n"
    @"  return doof_game_apply_simple_mesh_light(sampled, in.normal, in.world, lighting, material);\n"
    @"}\n";

static NSString *const MODELS =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"struct VertexIn { packed_float4 position; packed_float4 color; packed_float2 uv; packed_float4 normal; };\n"
    @"struct Instance { float4 row0; float4 row1; float4 row2; float4 row3; float4 normal0; float4 normal1; float4 normal2; float4 tint; float4 effects; float4 uv; float4 material; };\n"
    @"struct Uniforms { float4 row0; float4 row1; float4 row2; float4 row3; };\n"
    @"struct Lighting { float4 direction; float4 levels; float4 eye; float4 lightColor; float4 ambientColor; };\n"
    @"struct VertexOut { float4 position [[position]]; float4 color; float2 uv; float3 normal; float3 world; float4 effects; float4 material; };\n"
    @"vertex VertexOut doof_game_simple_model_batch_vertex(const device VertexIn* vertices [[buffer(0)]], constant Uniforms& uniforms [[buffer(1)]], const device uint* indices [[buffer(2)]], const device Instance* instances [[buffer(3)]], uint vertexId [[vertex_id]], uint instanceId [[instance_id]]) {\n"
    @"  VertexIn meshVertex = vertices[indices[vertexId]];\n"
    @"  Instance inst = instances[instanceId];\n"
    @"  float4 local = meshVertex.position;\n"
    @"  float3 normal = meshVertex.normal.xyz;\n"
    @"  float4 world = float4(dot(inst.row0, local), dot(inst.row1, local), dot(inst.row2, local), dot(inst.row3, local));\n"
    @"  VertexOut out;\n"
    @"  out.position = float4(dot(uniforms.row0, world), dot(uniforms.row1, world), dot(uniforms.row2, world), dot(uniforms.row3, world));\n"
    @"  out.color = meshVertex.color * inst.tint;\n"
    @"  out.uv = meshVertex.uv * inst.uv.zw + inst.uv.xy;\n"
    @"  out.normal = float3(dot(inst.normal0.xyz, normal), dot(inst.normal1.xyz, normal), dot(inst.normal2.xyz, normal));\n"
    @"  out.world = world.xyz;\n"
    @"  out.effects = inst.effects;\n"
    @"  out.material = inst.material;\n"
    @"  return out;\n"
    @"}\n"
    @"float3 doof_game_simple_model_batch_light_direction(constant Lighting& lighting) {\n"
    @"  float len = length(lighting.direction.xyz);\n"
    @"  if (len < 0.0001) { return normalize(float3(0.35, 0.60, 0.72)); }\n"
    @"  return lighting.direction.xyz / len;\n"
    @"}\n"
    @"float4 doof_game_apply_simple_model_batch_material(float4 base, float whiteBlend) {\n"
    @"  base.rgb = mix(base.rgb, float3(1.0), clamp(whiteBlend, 0.0, 1.0));\n"
    @"  return base;\n"
    @"}\n"
    @"float4 doof_game_apply_simple_model_batch_light(float4 base, float3 normal, float3 world, float4 effects, float4 material, constant Lighting& lighting) {\n"
    @"  float len = max(length(normal), 0.0001);\n"
    @"  float3 n = normal / len;\n"
    @"  float3 lightDir = doof_game_simple_model_batch_light_direction(lighting);\n"
    @"  float ambient = max(lighting.levels.x, 0.0);\n"
    @"  float directional = max(lighting.levels.y, 0.0);\n"
    @"  float diffuse = max(dot(n, lightDir), 0.0);\n"
    @"  float3 amount = lighting.ambientColor.rgb * ambient + lighting.lightColor.rgb * (directional * diffuse);\n"
    @"  float3 viewDir = normalize(lighting.eye.xyz - world);\n"
    @"  float3 halfDir = normalize(lightDir + viewDir);\n"
    @"  float shininess = max(effects.z, 0.0001);\n"
    @"  float specular = diffuse > 0.0 ? directional * max(effects.y, 0.0) * pow(max(dot(n, halfDir), 0.0), shininess) : 0.0;\n"
    @"  float fresnelPower = max(material.x, 0.0001);\n"
    @"  float fresnel = max(effects.w, 0.0) * pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), fresnelPower);\n"
    @"  return float4(base.rgb * amount + lighting.lightColor.rgb * specular + float3(fresnel), base.a);\n"
    @"}\n"
    @"void doof_game_discard_simple_model_batch_alpha(float alpha, float cutoff) {\n"
    @"  if (alpha < cutoff) { discard_fragment(); }\n"
    @"}\n"
    @"fragment float4 doof_game_simple_model_batch_fragment(VertexOut in [[stage_in]], constant Lighting& lighting [[buffer(0)]]) {\n"
    @"  float4 base = doof_game_apply_simple_model_batch_material(in.color, in.effects.x);\n"
    @"  doof_game_discard_simple_model_batch_alpha(base.a, in.material.y);\n"
    @"  return doof_game_apply_simple_model_batch_light(base, in.normal, in.world, in.effects, in.material, lighting);\n"
    @"}\n"
    @"fragment float4 doof_game_textured_simple_model_batch_fragment(VertexOut in [[stage_in]], constant Lighting& lighting [[buffer(0)]], texture2d<float> tex [[texture(0)]], sampler textureSampler [[sampler(0)]]) {\n"
    @"  float4 sampled = tex.sample(textureSampler, in.uv) * in.color;\n"
    @"  doof_game_discard_simple_model_batch_alpha(sampled.a, in.material.y);\n"
    @"  sampled = doof_game_apply_simple_model_batch_material(sampled, in.effects.x);\n"
    @"  return doof_game_apply_simple_model_batch_light(sampled, in.normal, in.world, in.effects, in.material, lighting);\n"
    @"}\n";

static NSString *const SKY =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"constant float DOOF_GAME_PI = 3.14159265358979323846;\n"
    @"struct Uniforms { float pixelWidth; float pixelHeight; float tanHalfFovY; float exposure; float rotationM00; float rotationM01; float rotationM02; float rotationM10; float rotationM11; float rotationM12; float rotationM20; float rotationM21; float rotationM22; float pad0; float pad1; float pad2; };\n"
    @"struct VertexOut { float4 position [[position]]; float2 ndc; };\n"
    @"vertex VertexOut doof_game_sky_map_vertex(uint vertexId [[vertex_id]]) {\n"
    @"  float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
    @"  VertexOut out;\n"
    @"  out.position = float4(positions[vertexId], 1.0, 1.0);\n"
    @"  out.ndc = positions[vertexId];\n"
    @"  return out;\n"
    @"}\n"
    @"fragment float4 doof_game_sky_map_fragment(VertexOut in [[stage_in]], constant Uniforms& uniforms [[buffer(0)]], texture2d<float> tex [[texture(0)]], sampler textureSampler [[sampler(0)]]) {\n"
    @"  float aspect = max(uniforms.pixelWidth, 1.0) / max(uniforms.pixelHeight, 1.0);\n"
    @"  float3 localDir = normalize(float3(in.ndc.x * aspect * uniforms.tanHalfFovY, in.ndc.y * uniforms.tanHalfFovY, -1.0));\n"
    @"  float3 dir = normalize(float3(\n"
    @"    uniforms.rotationM00 * localDir.x + uniforms.rotationM01 * localDir.y + uniforms.rotationM02 * localDir.z,\n"
    @"    uniforms.rotationM10 * localDir.x + uniforms.rotationM11 * localDir.y + uniforms.rotationM12 * localDir.z,\n"
    @"    uniforms.rotationM20 * localDir.x + uniforms.rotationM21 * localDir.y + uniforms.rotationM22 * localDir.z));\n"
    @"  float u = atan2(dir.x, -dir.z) / (2.0 * DOOF_GAME_PI) + 0.5;\n"
    @"  float v = 0.5 - asin(clamp(dir.y, -1.0, 1.0)) / DOOF_GAME_PI;\n"
    @"  float4 color = tex.sample(textureSampler, float2(fract(u), clamp(v, 0.0, 1.0)));\n"
    @"  return float4(color.rgb * uniforms.exposure, color.a);\n"
    @"}\n";

static NSString *const DUST =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"struct Particle { packed_float3 position; float brightness; };\n"
    @"struct Uniforms { float4 row0; float4 row1; float4 row2; float4 row3; float4 camera; float4 color; float fieldSize; float particleSize; float fadeStart; float fadeEnd; float opacity; float pixelScale; float pad0; float pad1; };\n"
    @"struct VertexOut { float4 position [[position]]; float4 color; float pointSize [[point_size]]; };\n"
    @"float doof_game_wrap_axis(float value, float camera, float fieldSize) {\n"
    @"  float relative = value - camera;\n"
    @"  return (fract(relative / fieldSize + 0.5) - 0.5) * fieldSize + camera;\n"
    @"}\n"
    @"vertex VertexOut doof_game_space_dust_vertex(const device Particle* particles [[buffer(0)]], constant Uniforms& uniforms [[buffer(1)]], uint vertexId [[vertex_id]]) {\n"
    @"  Particle particle = particles[vertexId];\n"
    @"  float fieldSize = max(uniforms.fieldSize, 0.001);\n"
    @"  float3 world = float3(\n"
    @"    doof_game_wrap_axis(particle.position.x, uniforms.camera.x, fieldSize),\n"
    @"    doof_game_wrap_axis(particle.position.y, uniforms.camera.y, fieldSize),\n"
    @"    doof_game_wrap_axis(particle.position.z, uniforms.camera.z, fieldSize));\n"
    @"  float distanceToCamera = length(world - uniforms.camera.xyz);\n"
    @"  float fadeSpan = max(uniforms.fadeEnd - uniforms.fadeStart, 0.001);\n"
    @"  float alpha = uniforms.opacity * particle.brightness * clamp((uniforms.fadeEnd - distanceToCamera) / fadeSpan, 0.0, 1.0);\n"
    @"  float4 p = float4(world, 1.0);\n"
    @"  VertexOut out;\n"
    @"  out.position = float4(dot(uniforms.row0, p), dot(uniforms.row1, p), dot(uniforms.row2, p), dot(uniforms.row3, p));\n"
    @"  out.color = float4(uniforms.color.rgb, alpha);\n"
    @"  out.pointSize = max(uniforms.particleSize * uniforms.pixelScale * particle.brightness, 1.0);\n"
    @"  return out;\n"
    @"}\n"
    @"fragment float4 doof_game_space_dust_fragment(VertexOut in [[stage_in]], float2 pointCoord [[point_coord]]) {\n"
    @"  float2 delta = pointCoord - float2(0.5, 0.5);\n"
    @"  float core = 1.0 - smoothstep(0.12, 0.5, length(delta));\n"
    @"  return float4(in.color.rgb, in.color.a * core);\n"
    @"}\n";

// Without a pipeline, nothing is drawn.
static id<MTLRenderPipelineState> pipeline_for(
    inca_game_builtin builtins[16], IncaGamePass *pass, bool textured, NSString *source, NSString *vertex, NSString *fragment) {
  int slot = (textured ? 8 : 0) + (pass->blend ? 4 : 0) + (pass->color ? 2 : 0) + (pass->depth ? 1 : 0);
  return inca_game_pipeline(&builtins[slot], pass->device, source, vertex, fragment, pass->color, pass->blend, pass->depth);
}

// `stage` is the shader's, 'v' or 'f'.
static void set_uniforms(IncaGamePass *pass, char stage, NSUInteger index, int32_t count, const inca_array *uniforms) {
  enum { MOST = 32 };
  if (uniforms->length != count || count > MOST) inca_panic("std/game", 0, "Wrong number of uniforms");
  float values[MOST];
  const double *from = uniforms->data;
  for (int32_t i = 0; i < count; i++) values[i] = (float)from[i];
  NSUInteger length = (NSUInteger)count * sizeof *values;
  if (stage == 'v') [pass->encoder setVertexBytes:values length:length atIndex:index];
  else [pass->encoder setFragmentBytes:values length:length atIndex:index];
}

static bool set_texture(IncaGamePass *pass, int64_t texture, MTLSamplerAddressMode mode) {
  id<MTLSamplerState> sampler = inca_game_sampler(pass->device, mode);
  if (!sampler) return false;
  [pass->encoder setFragmentTexture:inca_game_object(texture) atIndex:0];
  [pass->encoder setFragmentSamplerState:sampler atIndex:0];
  return true;
}

void inca_game_draw_mesh(
    int64_t handle, int64_t vertices, int64_t indices, int32_t index_count, int64_t texture, const inca_array *view_projection,
    const inca_array *model, const inca_array *normal, const inca_array *lighting, const inca_array *material) {
  static inca_game_builtin builtins[16];
  IncaGamePass *pass = inca_game_object(handle);
  if (!pass->encoder || index_count <= 0) return;
  id<MTLRenderPipelineState> pipeline = pipeline_for(
      builtins, pass, texture, MESH, @"doof_game_simple_mesh_vertex",
      texture ? @"doof_game_textured_simple_mesh_fragment" : @"doof_game_simple_mesh_fragment");
  if (!pipeline || (texture && !set_texture(pass, texture, MTLSamplerAddressModeRepeat))) return;
  [pass->encoder setRenderPipelineState:pipeline];
  [pass->encoder setVertexBuffer:inca_game_object(vertices) offset:0 atIndex:0];
  set_uniforms(pass, 'v', 1, 16, view_projection);
  [pass->encoder setVertexBuffer:inca_game_object(indices) offset:0 atIndex:2];
  set_uniforms(pass, 'v', 3, 16, normal);
  set_uniforms(pass, 'v', 4, 16, model);
  set_uniforms(pass, 'f', 0, 20, lighting);
  set_uniforms(pass, 'f', 1, 16, material);
  [pass->encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(NSUInteger)index_count];
}

void inca_game_draw_models(
    int64_t handle, int64_t vertices, int64_t indices, int32_t index_count, int64_t instances, int32_t instance_count, int64_t texture,
    const inca_array *view_projection, const inca_array *lighting) {
  static inca_game_builtin builtins[16];
  IncaGamePass *pass = inca_game_object(handle);
  if (!pass->encoder || index_count <= 0 || instance_count <= 0) return;
  id<MTLRenderPipelineState> pipeline = pipeline_for(
      builtins, pass, texture, MODELS, @"doof_game_simple_model_batch_vertex",
      texture ? @"doof_game_textured_simple_model_batch_fragment" : @"doof_game_simple_model_batch_fragment");
  if (!pipeline || (texture && !set_texture(pass, texture, MTLSamplerAddressModeRepeat))) return;
  [pass->encoder setRenderPipelineState:pipeline];
  [pass->encoder setVertexBuffer:inca_game_object(vertices) offset:0 atIndex:0];
  set_uniforms(pass, 'v', 1, 16, view_projection);
  [pass->encoder setVertexBuffer:inca_game_object(indices) offset:0 atIndex:2];
  [pass->encoder setVertexBuffer:inca_game_object(instances) offset:0 atIndex:3];
  set_uniforms(pass, 'f', 0, 20, lighting);
  [pass->encoder drawPrimitives:MTLPrimitiveTypeTriangle
                    vertexStart:0
                    vertexCount:(NSUInteger)index_count
                  instanceCount:(NSUInteger)instance_count];
}

void inca_game_instance_write(
    int64_t instances, int32_t slot,
    double m00, double m01, double m02, double m03, double m10, double m11, double m12, double m13, double m20, double m21,
    double m22, double m23, double m30, double m31, double m32, double m33, double n00, double n01, double n02, double n10,
    double n11, double n12, double n20, double n21, double n22, double red, double green, double blue, double alpha,
    double white_blend, double specular, double shininess, double fresnel, double uv_offset_x, double uv_offset_y,
    double uv_scale_x, double uv_scale_y, double fresnel_power, double alpha_cutoff) {
  const float values[] = {
    (float)m00, (float)m01, (float)m02, (float)m03,
    (float)m10, (float)m11, (float)m12, (float)m13,
    (float)m20, (float)m21, (float)m22, (float)m23,
    (float)m30, (float)m31, (float)m32, (float)m33,
    (float)n00, (float)n01, (float)n02, 0,
    (float)n10, (float)n11, (float)n12, 0,
    (float)n20, (float)n21, (float)n22, 0,
    (float)red, (float)green, (float)blue, (float)alpha,
    (float)white_blend, (float)specular, (float)shininess, (float)fresnel,
    (float)uv_offset_x, (float)uv_offset_y, (float)uv_scale_x, (float)uv_scale_y,
    (float)fresnel_power, (float)alpha_cutoff, 0, 0,
  };
  memcpy((float *)[(id<MTLBuffer>)inca_game_object(instances) contents] + (size_t)slot * 44, values, sizeof values);
}

void inca_game_draw_sky(int64_t handle, int64_t texture, const inca_array *uniforms) {
  static inca_game_builtin builtins[2];
  IncaGamePass *pass = inca_game_object(handle);
  if (!pass->encoder || !texture) return;
  id<MTLRenderPipelineState> pipeline = inca_game_pipeline(
      &builtins[pass->depth], pass->device, SKY, @"doof_game_sky_map_vertex", @"doof_game_sky_map_fragment", true, false, pass->depth);
  if (!pipeline || !set_texture(pass, texture, MTLSamplerAddressModeRepeat)) return;
  [pass->encoder setRenderPipelineState:pipeline];
  set_uniforms(pass, 'f', 0, 16, uniforms);
  [pass->encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
}

void inca_game_draw_dust(int64_t handle, int64_t particles, int32_t count, const inca_array *uniforms) {
  static inca_game_builtin builtins[2];
  IncaGamePass *pass = inca_game_object(handle);
  if (!pass->encoder || count <= 0) return;
  id<MTLRenderPipelineState> pipeline = inca_game_pipeline(
      &builtins[pass->depth], pass->device, DUST, @"doof_game_space_dust_vertex", @"doof_game_space_dust_fragment", true, true, pass->depth);
  if (!pipeline) return;
  [pass->encoder setRenderPipelineState:pipeline];
  [pass->encoder setVertexBuffer:inca_game_object(particles) offset:0 atIndex:0];
  set_uniforms(pass, 'v', 1, 32, uniforms);
  [pass->encoder drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:(NSUInteger)count];
}

#include "shader.h"
#include "metal.h"
#include "problem.h"
#include "render.h"

// What the command stream has room for.
enum { INLINE_LIMIT = 4096 };

@interface IncaGameShader : NSObject {
 @public
  id<MTLDevice> device;
  id<MTLFunction> vertex;
  id<MTLFunction> fragment;
  MTLVertexDescriptor *descriptor;
  // Indices and stages, by turns.
  inca_array *uniforms;
  inca_array *textures;
  // One for each kind of pass, made when it is first needed. If that failed,
  // this says why.
  id<MTLRenderPipelineState> pipelines[8];
  NSString *problems[8];
}
@end

@implementation IncaGameShader
- (void)dealloc {
  for (int i = 0; i < 8; i++) {
    [pipelines[i] release];
    [problems[i] release];
  }
  INCA_RELEASE(uniforms);
  INCA_RELEASE(textures);
  [descriptor release];
  [fragment release];
  [vertex release];
  [device release];
  [super dealloc];
}
@end

static id<MTLLibrary> compile(id<MTLDevice> device, const char *source, const char *stage) {
  NSError *error = nil;
  NSString *text = [NSString stringWithUTF8String:source];
  id<MTLLibrary> library = text ? [[device newLibraryWithSource:text options:nil error:&error] autorelease] : nil;
  if (!library) {
    const char *message = error.localizedDescription.UTF8String;
    if (message) inca_game_failed("%s", message);
    else inca_game_failed("Failed to compile shader %s source", stage);
  }
  return library;
}

// The caller releases it.
static id<MTLFunction> find(id<MTLLibrary> library, const char *name, const char *stage) {
  NSString *text = [NSString stringWithUTF8String:name];
  id<MTLFunction> function = text ? [library newFunctionWithName:text] : nil;
  if (!function) inca_game_failed("Shader %s function was not found: %s", stage, name);
  return function;
}

static MTLVertexDescriptor *describe(const inca_array *attributes, const inca_array *layouts) {
  static const MTLVertexFormat formats[] = {
    MTLVertexFormatInvalid, MTLVertexFormatFloat, MTLVertexFormatFloat2,          MTLVertexFormatFloat3,
    MTLVertexFormatFloat4,  MTLVertexFormatUInt,  MTLVertexFormatUChar4Normalized,
  };
  MTLVertexDescriptor *descriptor = [[MTLVertexDescriptor alloc] init];
  const int32_t *layout = layouts->data;
  for (int32_t i = 0; i < layouts->length; i += 4, layout += 4) {
    MTLVertexBufferLayoutDescriptor *to = descriptor.layouts[(NSUInteger)layout[0]];
    to.stride = (NSUInteger)layout[1];
    to.stepFunction = layout[2] == 2 ? MTLVertexStepFunctionPerInstance : MTLVertexStepFunctionPerVertex;
    to.stepRate = (NSUInteger)layout[3];
  }
  const int32_t *attribute = attributes->data;
  for (int32_t i = 0; i < attributes->length; i += 4, attribute += 4) {
    MTLVertexAttributeDescriptor *to = descriptor.attributes[(NSUInteger)attribute[0]];
    to.bufferIndex = (NSUInteger)attribute[1];
    to.offset = (NSUInteger)attribute[2];
    to.format = formats[attribute[3]];
  }
  return descriptor;
}

int64_t inca_game_shader_new(
    int64_t device_handle, const char *vertex_source, const char *fragment_source, const char *vertex_function,
    const char *fragment_function, const inca_array *attributes, const inca_array *layouts, const inca_array *uniforms,
    const inca_array *textures) {
  id<MTLDevice> device = inca_game_object(device_handle);
  if (!device) return inca_game_failed("Metal device handle is invalid");
  @autoreleasepool {
    id<MTLLibrary> first = compile(device, vertex_source, "vertex");
    if (!first) return 0;
    id<MTLLibrary> second = strcmp(vertex_source, fragment_source) ? compile(device, fragment_source, "fragment") : first;
    if (!second) return 0;
    IncaGameShader *shader = [[[IncaGameShader alloc] init] autorelease];
    shader->device = [device retain];
    if (!(shader->vertex = find(first, vertex_function, "vertex"))) return 0;
    if (!(shader->fragment = find(second, fragment_function, "fragment"))) return 0;
    shader->descriptor = describe(attributes, layouts);
    shader->uniforms = inca_array_of(&inca_element_int, uniforms->data, uniforms->length);
    shader->textures = inca_array_of(&inca_element_int, textures->data, textures->length);
    return inca_game_handle([shader retain]);
  }
}

static id<MTLRenderPipelineState> pipeline_for(IncaGameShader *shader, IncaGamePass *pass) {
  int slot = (pass->blend ? 4 : 0) + (pass->color ? 2 : 0) + (pass->depth ? 1 : 0);
  if (!shader->pipelines[slot] && !shader->problems[slot]) {
    MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
    descriptor.vertexFunction = shader->vertex;
    if (pass->color) descriptor.fragmentFunction = shader->fragment;
    descriptor.vertexDescriptor = shader->descriptor;
    inca_game_attachments(descriptor, pass->color, pass->blend, pass->depth);
    NSError *error = nil;
    shader->pipelines[slot] = [shader->device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    [descriptor release];
    if (!shader->pipelines[slot]) {
      NSString *problem = error.localizedDescription;
      shader->problems[slot] = [(problem ? problem : @"Failed to create shader render pipeline") copy];
    }
  }
  if (!shader->pipelines[slot]) inca_game_failed("%s", shader->problems[slot].UTF8String);
  return shader->pipelines[slot];
}

static bool set_uniform(IncaGamePass *pass, const int32_t *slot, const int64_t *uniform, const inca_array *bytes) {
  id<MTLRenderCommandEncoder> encoder = pass->encoder;
  NSUInteger index = (NSUInteger)slot[0], offset = (NSUInteger)uniform[2], length = (NSUInteger)uniform[3];
  bool vertex = slot[1] & 1, fragment = slot[1] & 2;
  id<MTLBuffer> buffer = inca_game_object(uniform[1]);
  const char *data = (const char *)bytes->data + offset;
  if (!buffer && length <= INLINE_LIMIT) {
    if (vertex) [encoder setVertexBytes:data length:length atIndex:index];
    if (fragment) [encoder setFragmentBytes:data length:length atIndex:index];
    return true;
  }
  if (!buffer) {
    // The commands keep it until the GPU is done with it.
    buffer = [[pass->device newBufferWithBytes:data length:length options:MTLResourceStorageModeShared] autorelease];
    if (!buffer) return inca_game_failed("Failed to create transient shader uniform buffer");
    offset = 0;
  }
  if (vertex) [encoder setVertexBuffer:buffer offset:offset atIndex:index];
  if (fragment) [encoder setFragmentBuffer:buffer offset:offset atIndex:index];
  return true;
}

static bool set_textures(IncaGamePass *pass, IncaGameShader *shader, const inca_array *textures) {
  if (!textures->length) return true;
  id<MTLSamplerState> sampler = inca_game_sampler(pass->device, MTLSamplerAddressModeClampToEdge);
  if (!sampler) return inca_game_failed("Failed to create shader texture sampler");
  const int64_t *values = textures->data;
  for (int32_t i = 0; i < textures->length; i += 2) {
    const int32_t *slot = (const int32_t *)shader->textures->data + values[i] * 2;
    id<MTLTexture> texture = inca_game_object(values[i + 1]);
    NSUInteger index = (NSUInteger)slot[0];
    if (slot[1] & 1) {
      [pass->encoder setVertexTexture:texture atIndex:index];
      [pass->encoder setVertexSamplerState:sampler atIndex:index];
    }
    if (slot[1] & 2) {
      [pass->encoder setFragmentTexture:texture atIndex:index];
      [pass->encoder setFragmentSamplerState:sampler atIndex:index];
    }
  }
  return true;
}

bool inca_game_shader_draw(
    int64_t pass_handle, int64_t shader_handle, const inca_array *vertex_buffers, const inca_array *uniforms, const inca_array *bytes,
    const inca_array *textures, int64_t index_buffer, int32_t count, int32_t instance_count) {
  IncaGamePass *pass = inca_game_object(pass_handle);
  IncaGameShader *shader = inca_game_object(shader_handle);
  id<MTLRenderCommandEncoder> encoder = pass->encoder;
  if (!encoder) return inca_game_failed("Metal render command encoder handle is invalid");
  @autoreleasepool {
    id<MTLRenderPipelineState> pipeline = pipeline_for(shader, pass);
    if (!pipeline) return false;
    const int64_t *vertex = vertex_buffers->data;
    for (int32_t i = 0; i < vertex_buffers->length; i += 3, vertex += 3) {
      [encoder setVertexBuffer:inca_game_object(vertex[1]) offset:(NSUInteger)vertex[2] atIndex:(NSUInteger)vertex[0]];
    }
    const int64_t *uniform = uniforms->data;
    for (int32_t i = 0; i < uniforms->length; i += 4, uniform += 4) {
      if (!set_uniform(pass, (const int32_t *)shader->uniforms->data + uniform[0] * 2, uniform, bytes)) return false;
    }
    if (!set_textures(pass, shader, textures)) return false;
    [encoder setRenderPipelineState:pipeline];
    if (index_buffer) {
      [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                          indexCount:(NSUInteger)count
                           indexType:MTLIndexTypeUInt32
                         indexBuffer:inca_game_object(index_buffer)
                   indexBufferOffset:0
                       instanceCount:(NSUInteger)instance_count];
    } else {
      [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(NSUInteger)count instanceCount:(NSUInteger)instance_count];
    }
    return true;
  }
}

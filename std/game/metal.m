#ifndef __APPLE__
#error "std/game needs macOS or iOS"
#endif
#include "metal.h"

void inca_game_release(int64_t object) {
  @autoreleasepool {
    [inca_game_object(object) release];
  }
}

int64_t inca_game_buffer_new(int64_t device, int64_t length) {
  return inca_game_handle([(id<MTLDevice>)inca_game_object(device) newBufferWithLength:(NSUInteger)length options:MTLResourceStorageModeShared]);
}

int64_t inca_game_buffer_of(int64_t device, const inca_array *data) {
  return inca_game_handle([(id<MTLDevice>)inca_game_object(device) newBufferWithBytes:data->data
                                                                               length:(NSUInteger)data->length * data->element->size
                                                                              options:MTLResourceStorageModeShared]);
}

static char *contents(int64_t buffer) { return [(id<MTLBuffer>)inca_game_object(buffer) contents]; }

void inca_game_buffer_write(int64_t buffer, int64_t at, const inca_array *data) {
  memcpy(contents(buffer) + at, data->data, (size_t)data->length * data->element->size);
}

id<MTLSamplerState> inca_game_sampler(id<MTLDevice> device, MTLSamplerAddressMode mode) {
  static id<MTLSamplerState> clamping, repeating;
  id<MTLSamplerState> *sampler = mode == MTLSamplerAddressModeRepeat ? &repeating : &clamping;
  if (!*sampler && device) {
    MTLSamplerDescriptor *descriptor = [[MTLSamplerDescriptor alloc] init];
    descriptor.minFilter = MTLSamplerMinMagFilterLinear;
    descriptor.magFilter = MTLSamplerMinMagFilterLinear;
    descriptor.sAddressMode = mode;
    descriptor.tAddressMode = mode;
    *sampler = [device newSamplerStateWithDescriptor:descriptor];
    [descriptor release];
  }
  return *sampler;
}

void inca_game_attachments(MTLRenderPipelineDescriptor *descriptor, bool color, bool blend, bool depth) {
  if (depth) descriptor.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
  if (!color) return;
  MTLRenderPipelineColorAttachmentDescriptor *attachment = descriptor.colorAttachments[0];
  attachment.pixelFormat = MTLPixelFormatBGRA8Unorm;
  if (!blend) return;
  attachment.blendingEnabled = YES;
  attachment.rgbBlendOperation = MTLBlendOperationAdd;
  attachment.alphaBlendOperation = MTLBlendOperationAdd;
  attachment.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
  attachment.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
  attachment.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  attachment.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
}

id<MTLRenderPipelineState> inca_game_pipeline(
    inca_game_builtin *builtin, id<MTLDevice> device, NSString *source, NSString *vertex, NSString *fragment, bool color, bool blend, bool depth) {
  if (builtin->attempted || !device) return builtin->pipeline;
  builtin->attempted = true;
  @autoreleasepool {
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:NULL];
    if (!library) return nil;
    MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
    id<MTLFunction> first = [library newFunctionWithName:vertex], second = color ? [library newFunctionWithName:fragment] : nil;
    descriptor.vertexFunction = first;
    descriptor.fragmentFunction = second;
    inca_game_attachments(descriptor, color, blend, depth);
    builtin->pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:NULL];
    [first release];
    [second release];
    [descriptor release];
    [library release];
  }
  return builtin->pipeline;
}

#include "render.h"
#include "metal.h"
#include "problem.h"
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <ImageIO/ImageIO.h>
#else
#import <AppKit/AppKit.h>
#endif
#import <MetalKit/MetalKit.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

enum { LARGEST = 16384 };

static id<MTLTexture> new_texture(id<MTLDevice> device, MTLPixelFormat format, NSUInteger width, NSUInteger height, MTLTextureUsage usage) {
  MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
  descriptor.usage = usage;
  if (usage & MTLTextureUsageRenderTarget) descriptor.storageMode = MTLStorageModePrivate;
  return [device newTextureWithDescriptor:descriptor];
}

@implementation IncaGameTexture
- (void)dealloc {
  [depth release];
  [texture release];
  [super dealloc];
}
@end

@implementation IncaGameSurface
- (instancetype)initWithDevice:(id<MTLDevice>)givenDevice queue:(id<MTLCommandQueue>)givenQueue layer:(CAMetalLayer *)givenLayer {
  if ((self = [super init])) {
    device = [givenDevice retain];
    queue = [givenQueue retain];
    layer = [givenLayer retain];
  }
  return self;
}
- (void)dealloc {
  [depth release];
  [target release];
  [layer release];
  [queue release];
  [device release];
  [super dealloc];
}
@end

// ---- Surfaces --------------------------------------------------------------

// Takes over the texture.
static IncaGameTexture *hold(id<MTLTexture> texture) {
  IncaGameTexture *result = [[IncaGameTexture alloc] init];
  result->texture = texture;
  return result;
}

int64_t inca_game_surface_new(int32_t width, int32_t height, double scale) {
  @autoreleasepool {
    id<MTLDevice> device = [MTLCreateSystemDefaultDevice() autorelease];
    if (!device) return inca_game_failed("Metal device initialization failed");
    id<MTLCommandQueue> queue = [[device newCommandQueue] autorelease];
    if (!queue) return inca_game_failed("Metal command queue initialization failed");
    int64_t target = inca_game_texture_target(width, height, inca_game_handle(device));
    if (!target) return 0;
    IncaGameSurface *surface = [[IncaGameSurface alloc] initWithDevice:device queue:queue layer:nil];
    surface->target = inca_game_object(target);
    surface->targetScale = scale > 0 ? scale : 1;
    return inca_game_handle(surface);
  }
}

static IncaGameSurface *surface_of(int64_t handle) { return inca_game_object(handle); }
int32_t inca_game_surface_width(int64_t handle) {
  IncaGameSurface *surface = surface_of(handle);
  return surface->target ? (int32_t)surface->target->texture.width : (int32_t)surface->layer.drawableSize.width;
}
int32_t inca_game_surface_height(int64_t handle) {
  IncaGameSurface *surface = surface_of(handle);
  return surface->target ? (int32_t)surface->target->texture.height : (int32_t)surface->layer.drawableSize.height;
}
double inca_game_surface_scale(int64_t handle) {
  IncaGameSurface *surface = surface_of(handle);
  return surface->target ? surface->targetScale : surface->layer.contentsScale;
}
int64_t inca_game_surface_device(int64_t surface) { return inca_game_handle(surface_of(surface)->device); }
int64_t inca_game_surface_queue(int64_t surface) { return inca_game_handle(surface_of(surface)->queue); }
int64_t inca_game_surface_layer(int64_t surface) { return inca_game_handle(surface_of(surface)->layer); }
bool inca_game_surface_is_offscreen(int64_t surface) { return surface_of(surface)->target != nil; }
int64_t inca_game_surface_texture(int64_t surface) { return inca_game_handle([surface_of(surface)->target retain]); }

// ---- Files -----------------------------------------------------------------

static float from_rgbe(uint8_t value, uint8_t exponent) {
  return exponent ? (float)((value + 0.5) * ldexp(1.0, exponent - 136)) : 0;
}

// Reads the header of a Radiance image up to its size, and returns where the
// pixels begin.
static size_t read_hdr_size(const uint8_t *bytes, size_t size, int32_t *width, int32_t *height) {
  size_t at = 0;
  while (at < size) {
    char line[256];
    size_t length = 0;
    for (; at < size && bytes[at] != '\n'; at++) {
      if (length < sizeof line - 1) line[length++] = (char)bytes[at];
    }
    at++;
    line[length] = 0;
    char y_sign, y, x_sign, x;
    int rows, columns;
    if (sscanf(line, " %c%c %d %c%c %d", &y_sign, &y, &rows, &x_sign, &x, &columns) != 6) continue;
    if ((y != 'Y' && y != 'y') || (x != 'X' && x != 'x') || rows <= 0 || columns <= 0) continue;
    *width = columns;
    *height = rows;
    break;
  }
  return at;
}

// Reads the pixels as red, green, blue and an exponent. NULL, or what is wrong
// with them.
static const char *read_hdr_pixels(const uint8_t *bytes, size_t size, size_t at, size_t width, size_t height, uint8_t *pixels) {
  for (size_t y = 0; y < height; y++) {
    uint8_t *row = pixels + y * width * 4;
    if (at + 4 > size) return "HDR image ended early";
    const uint8_t *start = bytes + at;
    if (start[0] != 2 || start[1] != 2 || start[2] & 0x80) {
      if (at + width * 4 > size) return "HDR image ended early";
      memcpy(row, start, width * 4);
      at += width * 4;
      continue;
    }
    // Each channel on its own, in runs of one value and in others.
    if (((size_t)start[2] << 8 | start[3]) != width) return "HDR scanline width mismatch";
    at += 4;
    for (size_t channel = 0; channel < 4; channel++) {
      for (size_t x = 0; x < width;) {
        if (at >= size) return "HDR RLE data ended early";
        size_t count = bytes[at++];
        if (count > 128) {
          count -= 128;
          if (x + count > width || at >= size) return "HDR RLE run is invalid";
          uint8_t value = bytes[at++];
          while (count--) row[x++ * 4 + channel] = value;
        } else {
          if (count == 0 || x + count > width || at + count > size) return "HDR RLE literal is invalid";
          while (count--) row[x++ * 4 + channel] = bytes[at++];
        }
      }
    }
  }
  return NULL;
}

static id<MTLTexture> load_hdr(const char *path, NSString *name, id<MTLDevice> device) {
  NSData *data = [NSData dataWithContentsOfFile:name];
  if (!data) return inca_game_failed("Failed to load HDR image: %s", path), nil;
  int32_t width = 0, height = 0;
  size_t start = read_hdr_size(data.bytes, data.length, &width, &height);
  if (!width) return inca_game_failed("Failed to parse HDR image resolution: %s", path), nil;

  size_t count = (size_t)width * (size_t)height;
  uint8_t *encoded = count > SIZE_MAX / 16 ? NULL : malloc(count * 4);
  if (!encoded) return inca_game_failed("HDR image is too large: %s", path), nil;
  const char *problem = read_hdr_pixels(data.bytes, data.length, start, (size_t)width, (size_t)height, encoded);
  float *pixels = problem ? NULL : malloc(count * 4 * sizeof *pixels);
  if (!pixels) {
    free(encoded);
    return inca_game_failed("%s: %s", problem ? problem : "HDR image is too large", path), nil;
  }
  for (size_t i = 0; i < count * 4; i += 4) {
    for (size_t channel = 0; channel < 3; channel++) pixels[i + channel] = from_rgbe(encoded[i + channel], encoded[i + 3]);
    pixels[i + 3] = 1;
  }
  free(encoded);
  id<MTLTexture> texture = new_texture(device, MTLPixelFormatRGBA32Float, (NSUInteger)width, (NSUInteger)height, MTLTextureUsageShaderRead);
  [texture replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)width, (NSUInteger)height)
             mipmapLevel:0
               withBytes:pixels
             bytesPerRow:(NSUInteger)width * 4 * sizeof *pixels];
  free(pixels);
  if (!texture) inca_game_failed("Failed to create HDR texture: %s", path);
  return texture;
}

static id<MTLTexture> load_ktx(const char *path, NSString *name, id<MTLDevice> device) {
  MTKTextureLoader *loader = [[[MTKTextureLoader alloc] initWithDevice:device] autorelease];
  NSError *error = nil;
  id<MTLTexture> texture = [loader newTextureWithContentsOfURL:[NSURL fileURLWithPath:name]
                                                       options:@{
                                                         // Other images keep their values for display too.
                                                         MTKTextureLoaderOptionSRGB : @NO,
                                                         MTKTextureLoaderOptionGenerateMipmaps : @NO,
                                                         MTKTextureLoaderOptionTextureUsage : @(MTLTextureUsageShaderRead),
                                                       }
                                                         error:&error];
  if (!texture) inca_game_failed("Failed to load KTX texture %s: %s", path, error ? error.localizedDescription.UTF8String : "unknown MetalKit error");
  return texture;
}

static id<MTLTexture> with_pixels(id<MTLDevice> device, size_t width, size_t height, const void *pixels) {
  id<MTLTexture> texture = new_texture(device, MTLPixelFormatRGBA8Unorm, width, height, MTLTextureUsageShaderRead);
  [texture replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0 withBytes:pixels bytesPerRow:width * 4];
  return texture;
}

static id<MTLTexture> load_image(const char *path, NSString *name, id<MTLDevice> device) {
#if TARGET_OS_IPHONE
  CGImageSourceRef image = CGImageSourceCreateWithURL((CFURLRef)[NSURL fileURLWithPath:name], NULL);
  if (!image) return inca_game_failed("Failed to load image: %s", path), nil;
  CGImageRef decoded = (CGImageRef)[(id)CGImageSourceCreateImageAtIndex(image, 0, NULL) autorelease];
  CFRelease(image);
#else
  NSImage *image = [[[NSImage alloc] initWithContentsOfFile:name] autorelease];
  if (!image) return inca_game_failed("Failed to load image: %s", path), nil;
  CGImageRef decoded = [image CGImageForProposedRect:NULL context:nil hints:nil];
#endif
  if (!decoded) return inca_game_failed("Failed to decode image: %s", path), nil;
  size_t width = CGImageGetWidth(decoded), height = CGImageGetHeight(decoded);
  if (!width || !height) return inca_game_failed("Image is empty: %s", path), nil;

  uint8_t *pixels = calloc(width * height, 4);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = pixels
      ? CGBitmapContextCreate(pixels, width, height, 8, width * 4, space, (uint32_t)kCGImageAlphaPremultipliedLast | (uint32_t)kCGBitmapByteOrder32Big)
      : NULL;
  CGColorSpaceRelease(space);
  if (!context) {
    free(pixels);
    return inca_game_failed("Failed to create image decode context: %s", path), nil;
  }
  CGContextDrawImage(context, CGRectMake(0, 0, width, height), decoded);
  CGContextRelease(context);
  id<MTLTexture> texture = with_pixels(device, width, height, pixels);
  free(pixels);
  if (!texture) inca_game_failed("Failed to create texture: %s", path);
  return texture;
}

// ---- Textures --------------------------------------------------------------

static IncaGameTexture *texture_of(int64_t handle) { return inca_game_object(handle); }

int64_t inca_game_texture_load(const char *path, int64_t handle) {
  // Textures by device and path, for as long as something else holds them.
  static NSMapTable *loaded;
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  id<MTLDevice> device = inca_game_object(handle);
  if (!device) return inca_game_failed("Metal device handle is invalid");
  @autoreleasepool {
    NSString *name = [NSString stringWithUTF8String:path];
    if (!name) return inca_game_failed("Failed to load image: %s", path);
    NSString *key = [NSString stringWithFormat:@"%lld|%@", (long long)handle, name];
    pthread_mutex_lock(&lock);
    if (!loaded) loaded = [[NSMapTable strongToWeakObjectsMapTable] retain];
    IncaGameTexture *known = [[loaded objectForKey:key] retain];
    pthread_mutex_unlock(&lock);
    if (known) return inca_game_handle(known);

    size_t length = strlen(path);
    const char *extension = length < 4 ? "" : path + length - 4;
    id<MTLTexture> texture = !strcasecmp(extension, ".hdr") ? load_hdr(path, name, device)
        : !strcasecmp(extension, ".ktx")                    ? load_ktx(path, name, device)
                                                            : load_image(path, name, device);
    if (!texture) return 0;
    IncaGameTexture *result = hold(texture);
    pthread_mutex_lock(&lock);
    [loaded setObject:result forKey:key];
    pthread_mutex_unlock(&lock);
    return inca_game_handle(result);
  }
}

int64_t inca_game_texture_rgba(const inca_array *data, int32_t width, int32_t height, int32_t alpha, int64_t handle) {
  id<MTLDevice> device = inca_game_object(handle);
  if (!device) return inca_game_failed("Metal device handle is invalid");
  if (width <= 0 || height <= 0) return inca_game_failed("RGBA texture dimensions must be positive");
  uint64_t expected = (uint64_t)width * (uint64_t)height * 4;
  if ((uint64_t)data->length != expected) return inca_game_failed("RGBA buffer has %d bytes; expected %llu", data->length, (unsigned long long)expected);
  if (alpha < 0 || alpha > 1) return inca_game_failed("RGBA texture alpha mode is invalid");

  // Shaders expect straight colors, so undo the multiplication by alpha.
  uint8_t *straight = NULL;
  if (alpha == 0) {
    straight = malloc((size_t)expected);
    if (!straight) return inca_game_failed("Not enough memory to convert RGBA texture pixels");
    memcpy(straight, data->data, (size_t)expected);
    for (size_t i = 0; i < expected; i += 4) {
      uint32_t by = straight[i + 3];
      for (size_t channel = 0; channel < 3; channel++) {
        uint32_t value = by ? (straight[i + channel] * 255u + by / 2) / by : 0;
        straight[i + channel] = value > 255 ? 255 : (uint8_t)value;
      }
    }
  }
  @autoreleasepool {
    id<MTLTexture> texture = with_pixels(device, (size_t)width, (size_t)height, straight ? straight : data->data);
    free(straight);
    if (!texture) return inca_game_failed("Failed to create RGBA texture");
    return inca_game_handle(hold(texture));
  }
}

int64_t inca_game_texture_alpha4(const inca_array *data, int32_t width, int32_t height, int64_t handle) {
  id<MTLDevice> device = inca_game_object(handle);
  if (!device) return inca_game_failed("Metal device handle is invalid");
  if (width <= 0 || height <= 0) return inca_game_failed("Alpha texture dimensions must be positive");
  size_t count = (size_t)width * (size_t)height, expected = (count + 1) / 2;
  if ((size_t)data->length != expected) return inca_game_failed("Alpha4 buffer has %d bytes; expected %zu", data->length, expected);

  uint8_t *pixels = malloc(count * 4);
  if (!pixels) return inca_game_failed("Failed to create Alpha4 texture");
  const uint8_t *packed = data->data;
  for (size_t i = 0; i < count; i++) {
    uint8_t alpha = i % 2 ? packed[i / 2] & 15 : packed[i / 2] >> 4;
    pixels[i * 4] = pixels[i * 4 + 1] = pixels[i * 4 + 2] = 255;
    pixels[i * 4 + 3] = (uint8_t)(alpha * 17);
  }
  @autoreleasepool {
    id<MTLTexture> texture = with_pixels(device, (size_t)width, (size_t)height, pixels);
    free(pixels);
    if (!texture) return inca_game_failed("Failed to create Alpha4 texture");
    return inca_game_handle(hold(texture));
  }
}

// `what` begins messages.
static id<MTLTexture> new_target(const char *what, MTLPixelFormat format, int32_t width, int32_t height, int64_t handle) {
  if (width <= 0 || height <= 0) return inca_game_failed("%s texture dimensions must be positive", what), nil;
  if (width > LARGEST || height > LARGEST) return inca_game_failed("%s texture dimensions are too large", what), nil;
  id<MTLDevice> device = inca_game_object(handle);
  if (!device) return inca_game_failed("Metal device handle is invalid"), nil;
  @autoreleasepool {
    return new_texture(device, format, (NSUInteger)width, (NSUInteger)height, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
  }
}

int64_t inca_game_texture_target(int32_t width, int32_t height, int64_t device) {
  inca_game_failed("Failed to create render texture");
  id<MTLTexture> texture = new_target("Render", MTLPixelFormatBGRA8Unorm, width, height, device);
  return texture ? inca_game_handle(hold(texture)) : 0;
}

int64_t inca_game_depth_new(int32_t width, int32_t height, int64_t device) {
  inca_game_failed("Failed to create depth texture");
  return inca_game_handle(new_target("Depth", MTLPixelFormatDepth32Float, width, height, device));
}

int32_t inca_game_texture_width(int64_t texture) { return (int32_t)texture_of(texture)->texture.width; }
int32_t inca_game_texture_height(int64_t texture) { return (int32_t)texture_of(texture)->texture.height; }
int64_t inca_game_texture_metal(int64_t texture) { return inca_game_handle(texture_of(texture)->texture); }

static bool is_target(IncaGameTexture *texture) { return (texture->texture.usage & MTLTextureUsageRenderTarget) != 0; }
bool inca_game_texture_is_target(int64_t texture) { return is_target(texture_of(texture)); }

inca_array *inca_game_texture_read(int64_t handle, int64_t queue_handle) {
  id<MTLTexture> texture = texture_of(handle)->texture;
  id<MTLCommandQueue> queue = inca_game_object(queue_handle);
  if (!queue) return inca_game_failed("Metal command queue handle is invalid"), NULL;
  MTLPixelFormat format = texture.pixelFormat;
  bool bgra = format == MTLPixelFormatBGRA8Unorm || format == MTLPixelFormatBGRA8Unorm_sRGB;
  if (!bgra && format != MTLPixelFormatRGBA8Unorm && format != MTLPixelFormatRGBA8Unorm_sRGB) {
    return inca_game_failed("Only 8-bit RGBA and BGRA textures can be read back"), NULL;
  }
  @autoreleasepool {
    NSUInteger width = texture.width, height = texture.height, length = width * height * 4;
    id<MTLBuffer> buffer = length > INT32_MAX ? nil : [[queue.device newBufferWithLength:length options:MTLResourceStorageModeShared] autorelease];
    if (!buffer) return inca_game_failed("Failed to allocate readback buffer"), NULL;
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    if (!blit) return inca_game_failed("Failed to encode texture readback"), NULL;
    [blit copyFromTexture:texture
                     sourceSlice:0
                     sourceLevel:0
                    sourceOrigin:MTLOriginMake(0, 0, 0)
                      sourceSize:MTLSizeMake(width, height, 1)
                        toBuffer:buffer
               destinationOffset:0
          destinationBytesPerRow:width * 4
        destinationBytesPerImage:length];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    if (commands.status == MTLCommandBufferStatusError) return inca_game_failed("Texture readback failed on the GPU"), NULL;

    inca_array *pixels = inca_array_of(&inca_element_byte, buffer.contents, (int32_t)length);
    uint8_t *data = pixels->data;
    for (NSUInteger i = 0; bgra && i < length; i += 4) {
      uint8_t blue = data[i];
      data[i] = data[i + 2];
      data[i + 2] = blue;
    }
    return pixels;
  }
}

// ---- Frames ----------------------------------------------------------------

@interface IncaGameFrame : NSObject {
 @public
  IncaGameSurface *surface;
  // Without one, the frame cannot be drawn.
  id<MTLCommandBuffer> commands;
  id<CAMetalDrawable> drawable;
  bool offscreen;
  bool committed;
}
@end

@implementation IncaGameFrame
- (void)dealloc {
  if (!committed) [commands commit];
  [drawable release];
  [commands release];
  [surface release];
  [super dealloc];
}
@end

@implementation IncaGamePass
- (void)dealloc {
  if (!ended) [encoder endEncoding];
  [encoder release];
  [commands release];
  [device release];
  [super dealloc];
}
@end

static IncaGameFrame *frame_of(int64_t handle) { return inca_game_object(handle); }
static IncaGamePass *pass_of(int64_t handle) { return inca_game_object(handle); }

int64_t inca_game_frame_new(int64_t handle, bool offscreen) {
  IncaGameSurface *surface = surface_of(handle);
  IncaGameFrame *frame = [[IncaGameFrame alloc] init];
  frame->surface = [surface retain];
  frame->offscreen = offscreen || surface->target;
  @autoreleasepool {
    id<MTLCommandBuffer> commands = [surface->queue commandBuffer];
    if (!frame->offscreen) {
      frame->drawable = [[surface->layer nextDrawable] retain];
      if (!frame->drawable) commands = nil;
    }
    frame->commands = [commands retain];
  }
  return inca_game_handle(frame);
}

void inca_game_frame_commit(int64_t handle) {
  IncaGameFrame *frame = frame_of(handle);
  if (frame->committed) return;
  frame->committed = true;
  @autoreleasepool {
    if (frame->drawable) [frame->commands presentDrawable:frame->drawable];
    [frame->commands commit];
    // Nothing paces an offscreen frame, so finish it before the next one.
    if (frame->offscreen) [frame->commands waitUntilCompleted];
  }
}

static id<MTLTexture> depth_for(id<MTLTexture> *depth, id<MTLTexture> texture, id<MTLDevice> device) {
  if ((*depth).width != texture.width || (*depth).height != texture.height) {
    [*depth release];
    *depth = new_texture(device, MTLPixelFormatDepth32Float, texture.width, texture.height, MTLTextureUsageRenderTarget);
  }
  return *depth;
}

// Without a descriptor, the pass cannot draw.
static int64_t begin(IncaGameFrame *frame, MTLRenderPassDescriptor *descriptor, bool color, bool with_depth, int32_t depth, int32_t blend, int32_t winding, int32_t cull) {
  id<MTLDevice> device = frame->surface->device;
  IncaGamePass *pass = [[IncaGamePass alloc] init];
  pass->commands = [frame->commands retain];
  pass->device = [device retain];
  pass->color = color;
  pass->depth = with_depth;
  pass->blend = blend == 1;
  id<MTLRenderCommandEncoder> encoder = descriptor ? [frame->commands renderCommandEncoderWithDescriptor:descriptor] : nil;
  if (!encoder) return inca_game_handle(pass);
  pass->encoder = [encoder retain];

  if (with_depth) {
    MTLDepthStencilDescriptor *stencil = [[MTLDepthStencilDescriptor alloc] init];
    stencil.depthCompareFunction = depth == 0 ? MTLCompareFunctionAlways : MTLCompareFunctionLessEqual;
    stencil.depthWriteEnabled = depth == 2;
    id<MTLDepthStencilState> state = [device newDepthStencilStateWithDescriptor:stencil];
    if (state) [encoder setDepthStencilState:state];
    [state release];
    [stencil release];
  }
  [encoder setFrontFacingWinding:winding == 0 ? MTLWindingClockwise : MTLWindingCounterClockwise];
  [encoder setCullMode:cull == 1 ? MTLCullModeFront : cull == 2 ? MTLCullModeBack : MTLCullModeNone];
  return inca_game_handle(pass);
}

int64_t inca_game_pass_new(
    int64_t frame_handle, int64_t target_handle, int32_t clear, double red, double green, double blue, double alpha, double clear_depth,
    int32_t depth, int32_t blend, int32_t winding, int32_t cull) {
  IncaGameFrame *frame = frame_of(frame_handle);
  IncaGameSurface *surface = frame->surface;
  IncaGameTexture *target = target_handle ? texture_of(target_handle) : surface->target;
  // 1 clears the color, 2 the depth, and 3 both.
  bool clears_color = clear & 1, clears_depth = clear & 2, with_depth = depth != 0 || clears_depth;
  @autoreleasepool {
    id<MTLTexture> texture = target ? (is_target(target) ? target->texture : nil) : frame->drawable.texture;
    if (!frame->commands || !texture) return begin(frame, nil, true, with_depth, depth, blend, winding, cull);

    MTLRenderPassDescriptor *descriptor = [MTLRenderPassDescriptor renderPassDescriptor];
    descriptor.colorAttachments[0].texture = texture;
    descriptor.colorAttachments[0].storeAction = MTLStoreActionStore;
    descriptor.colorAttachments[0].clearColor = MTLClearColorMake(red, green, blue, alpha);
    descriptor.colorAttachments[0].loadAction = clears_color ? MTLLoadActionClear : MTLLoadActionLoad;
    if (with_depth) {
      descriptor.depthAttachment.texture = depth_for(target ? &target->depth : &surface->depth, texture, surface->device);
      descriptor.depthAttachment.storeAction = MTLStoreActionStore;
      descriptor.depthAttachment.clearDepth = clear_depth;
      descriptor.depthAttachment.loadAction = clears_depth ? MTLLoadActionClear : MTLLoadActionLoad;
    }
    return begin(frame, descriptor, true, with_depth, depth, blend, winding, cull);
  }
}

int64_t inca_game_pass_depth(int64_t frame, int64_t texture, double clear_depth, int32_t depth, int32_t blend, int32_t winding, int32_t cull) {
  @autoreleasepool {
    if (!frame_of(frame)->commands) return begin(frame_of(frame), nil, false, false, depth, blend, winding, cull);
    MTLRenderPassDescriptor *descriptor = [MTLRenderPassDescriptor renderPassDescriptor];
    descriptor.depthAttachment.texture = inca_game_object(texture);
    descriptor.depthAttachment.storeAction = MTLStoreActionStore;
    descriptor.depthAttachment.clearDepth = clear_depth;
    descriptor.depthAttachment.loadAction = MTLLoadActionClear;
    return begin(frame_of(frame), descriptor, false, true, depth, blend, winding, cull);
  }
}

void inca_game_pass_end(int64_t handle) {
  IncaGamePass *pass = pass_of(handle);
  if (pass->ended) return;
  pass->ended = true;
  [pass->encoder endEncoding];
}

int64_t inca_game_pass_encoder(int64_t pass) { return inca_game_handle(pass_of(pass)->encoder); }
int64_t inca_game_pass_commands(int64_t pass) { return inca_game_handle(pass_of(pass)->commands); }
int64_t inca_game_pass_device(int64_t pass) { return inca_game_handle(pass_of(pass)->device); }
bool inca_game_pass_has_color(int64_t pass) { return pass_of(pass)->color; }
bool inca_game_pass_has_depth(int64_t pass) { return pass_of(pass)->depth; }

#include "inca.h"
// Surfaces, textures, and the frames and passes that draw into them. A
// `device`, `queue`, `layer` or `metal` texture is Metal's own object, which
// stays with whatever it came from.

// A surface without a window, which draws into a texture.
int64_t inca_game_surface_new(int32_t width, int32_t height, double scale);
int32_t inca_game_surface_width(int64_t surface);
int32_t inca_game_surface_height(int64_t surface);
double inca_game_surface_scale(int64_t surface);
int64_t inca_game_surface_device(int64_t surface);
int64_t inca_game_surface_queue(int64_t surface);
int64_t inca_game_surface_layer(int64_t surface);
bool inca_game_surface_is_offscreen(int64_t surface);
// The texture it draws into, to release, or 0.
int64_t inca_game_surface_texture(int64_t surface);

// Files that are loaded twice give the same texture, while it is in use.
int64_t inca_game_texture_load(const char *path, int64_t device);
// Rows of 4 bytes from the top. `alpha` is the value of a PixelAlphaMode.
int64_t inca_game_texture_rgba(const inca_array *data, int32_t width, int32_t height, int32_t alpha, int64_t device);
// White, with half a byte of alpha for each pixel.
int64_t inca_game_texture_alpha4(const inca_array *data, int32_t width, int32_t height, int64_t device);
// One that passes can draw into. It has the format of windows, so every
// pipeline here fits it.
int64_t inca_game_texture_target(int32_t width, int32_t height, int64_t device);
int32_t inca_game_texture_width(int64_t texture);
int32_t inca_game_texture_height(int64_t texture);
int64_t inca_game_texture_metal(int64_t texture);
bool inca_game_texture_is_target(int64_t texture);
// Its pixels as premultiplied RGBA, once the queue's earlier work is done.
inca_array *inca_game_texture_read(int64_t texture, int64_t queue);

// Metal's own texture.
int64_t inca_game_depth_new(int32_t width, int32_t height, int64_t device);

// An offscreen frame never touches a window, and committing it waits for the
// GPU.
int64_t inca_game_frame_new(int64_t surface, bool offscreen);
void inca_game_frame_commit(int64_t frame);
// Draws into a texture, or with 0 into the frame's surface. A pass that cannot
// draw has no encoder. The numbers are those in render.inca.
int64_t inca_game_pass_new(
    int64_t frame, int64_t target, int32_t clear, double red, double green, double blue, double alpha, double clear_depth,
    int32_t depth, int32_t blend, int32_t winding, int32_t cull);
int64_t inca_game_pass_depth(int64_t frame, int64_t texture, double clear_depth, int32_t depth, int32_t blend, int32_t winding, int32_t cull);
void inca_game_pass_end(int64_t pass);
int64_t inca_game_pass_encoder(int64_t pass);
int64_t inca_game_pass_commands(int64_t pass);
int64_t inca_game_pass_device(int64_t pass);
bool inca_game_pass_has_color(int64_t pass);
bool inca_game_pass_has_depth(int64_t pass);

#ifdef __OBJC__
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

@interface IncaGameTexture : NSObject {
 @public
  id<MTLTexture> texture;
  // Shared by the passes that draw into this texture, and made for the first.
  id<MTLTexture> depth;
}
@end

@interface IncaGameSurface : NSObject {
 @public
  id<MTLDevice> device;
  id<MTLCommandQueue> queue;
  // A surface has either a layer or a texture.
  CAMetalLayer *layer;
  IncaGameTexture *target;
  double targetScale;
  // As large as the layer was when it was last drawn into with depth.
  id<MTLTexture> depth;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue layer:(CAMetalLayer *)layer;
@end

@interface IncaGamePass : NSObject {
 @public
  id<MTLRenderCommandEncoder> encoder;
  id<MTLCommandBuffer> commands;
  id<MTLDevice> device;
  // What it draws into, and whether it blends.
  bool color;
  bool depth;
  bool blend;
  bool ended;
}
@end
#endif

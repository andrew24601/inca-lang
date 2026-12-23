// What the rest of std/game's native code shares.
//
// Inca holds an Objective-C object as a number, its address. Whatever makes one
// for Inca returns 0 if it fails, and leaves a message in inca_game_problem.
// Inca releases what it was given.
#include "inca.h"

void inca_game_release(int64_t object);

// Memory that the GPU can read too, by its length in bytes or as a copy.
int64_t inca_game_buffer_new(int64_t device, int64_t length);
int64_t inca_game_buffer_of(int64_t device, const inca_array *data);
// Writes over part of it, from a byte.
void inca_game_buffer_write(int64_t buffer, int64_t at, const inca_array *data);

#ifdef __OBJC__
#import <Metal/Metal.h>

static inline id inca_game_object(int64_t handle) { return (id)(intptr_t)handle; }
static inline int64_t inca_game_handle(id object) { return (int64_t)(intptr_t)object; }

id<MTLSamplerState> inca_game_sampler(id<MTLDevice> device, MTLSamplerAddressMode mode);

// Sets the formats of what a pass draws into. Without color, only depth is
// drawn.
void inca_game_attachments(MTLRenderPipelineDescriptor *descriptor, bool color, bool blend, bool depth);

// A pipeline of this package's own shaders, which is made when it is first
// used. If that fails, it is not tried again.
typedef struct inca_game_builtin {
  id<MTLRenderPipelineState> pipeline;
  bool attempted;
} inca_game_builtin;
id<MTLRenderPipelineState> inca_game_pipeline(
    inca_game_builtin *builtin, id<MTLDevice> device, NSString *source, NSString *vertex, NSString *fragment, bool color, bool blend, bool depth);
#endif

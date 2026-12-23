#include "sound.h"
#include "metal.h"
#include "problem.h"
#import <AVFoundation/AVFoundation.h>
#include <math.h>
#include <os/lock.h>
#include <stdlib.h>

@interface IncaGameSound : NSObject {
 @public
  NSData *data;
  double duration;
  dispatch_queue_t queue;
  // Guards what follows.
  os_unfair_lock lock;
  NSMutableArray<AVAudioPlayer *> *playing;
  // One that is idle is kept, as making one takes a while.
  AVAudioPlayer *ready;
  // How often the sound was stopped, which also cancels what is queued.
  uint64_t stops;
}
@end

static void stop(IncaGameSound *sound) {
  os_unfair_lock_lock(&sound->lock);
  sound->stops++;
  for (AVAudioPlayer *player in sound->playing) [player stop];
  [sound->playing removeAllObjects];
  [sound->ready stop];
  [sound->ready release];
  sound->ready = nil;
  os_unfair_lock_unlock(&sound->lock);
}

@implementation IncaGameSound
- (void)dealloc {
  stop(self);
  [playing release];
  [data release];
  dispatch_release(queue);
  [super dealloc];
}
@end

static int64_t new_sound(NSData *data, double duration) {
  IncaGameSound *sound = [[IncaGameSound alloc] init];
  sound->data = [data retain];
  sound->duration = duration;
  sound->queue = dispatch_queue_create(
      "doof.game.sound", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  sound->lock = OS_UNFAIR_LOCK_INIT;
  sound->playing = [[NSMutableArray alloc] init];
  return inca_game_handle(sound);
}

static const char *describe(NSError *error, const char *otherwise) {
  const char *text = error.localizedDescription.UTF8String;
  return text ? text : otherwise;
}

int64_t inca_game_sound_load(const char *path) {
  @autoreleasepool {
    NSString *name = [NSString stringWithUTF8String:path];
    if (!name) return inca_game_failed("Sound path is not valid UTF-8");
    NSData *data = [NSData dataWithContentsOfFile:name];
    if (!data.length) return inca_game_failed("Failed to load sound: %s", path);
    NSError *error = nil;
    AVAudioPlayer *player = [[[AVAudioPlayer alloc] initWithData:data error:&error] autorelease];
    if (!player) return inca_game_failed("Failed to decode sound '%s': %s", path, describe(error, "unknown audio decode error"));
    return new_sound(data, player.duration);
  }
}

static void put(uint8_t **to, uint32_t value, int size) {
  for (int i = 0; i < size; i++) *(*to)++ = (uint8_t)(value >> i * 8);
}

static void put_text(uint8_t **to, const char *text) {
  while (*text) *(*to)++ = (uint8_t)*text++;
}

int64_t inca_game_sound_new(int32_t sample_rate, const inca_array *samples) {
  enum { HEADER = 44 };
  if (sample_rate <= 0) return inca_game_failed("Sound sample rate must be positive");
  if (!samples->length) return inca_game_failed("Sound samples must not be empty");
  uint32_t size = (uint32_t)samples->length * 2;
  if (size > UINT32_MAX - HEADER) return inca_game_failed("Sound sample buffer is too large");
  // A WAV file, with one channel of 16 bits.
  uint8_t *file = malloc((size_t)HEADER + size), *to = file;
  if (!file) return inca_game_failed("Failed to allocate sound data");
  put_text(&to, "RIFF");
  put(&to, HEADER - 8 + size, 4);
  put_text(&to, "WAVEfmt ");
  put(&to, 16, 4);
  put(&to, 1, 2);
  put(&to, 1, 2);
  put(&to, (uint32_t)sample_rate, 4);
  put(&to, (uint32_t)sample_rate * 2, 4);
  put(&to, 2, 2);
  put(&to, 16, 2);
  put_text(&to, "data");
  put(&to, size, 4);
  const double *values = samples->data;
  for (int32_t i = 0; i < samples->length; i++) {
    double value = isfinite(values[i]) ? fmax(-1, fmin(1, values[i])) : 0;
    put(&to, (uint32_t)(int32_t)round(value * 32767), 2);
  }
  @autoreleasepool {
    NSData *data = [NSData dataWithBytesNoCopy:file length:(NSUInteger)HEADER + size freeWhenDone:YES];
    return new_sound(data, (double)samples->length / sample_rate);
  }
}

static IncaGameSound *sound_of(int64_t handle) { return inca_game_object(handle); }
double inca_game_sound_duration(int64_t sound) { return sound_of(sound)->duration; }

// The rest is called with the lock.

static void drop_finished(IncaGameSound *sound) {
  for (NSUInteger i = sound->playing.count; i-- > 0;) {
    AVAudioPlayer *player = sound->playing[i];
    if (player.playing) continue;
    if (!sound->ready) {
      sound->ready = [player retain];
      player.currentTime = 0;
    }
    [sound->playing removeObjectAtIndex:i];
  }
}

// A player that is ready to start, which the caller releases.
static AVAudioPlayer *new_player(IncaGameSound *sound) {
  NSError *error = nil;
  AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:sound->data error:&error];
  if (!player) return inca_game_failed("Failed to create sound player: %s", describe(error, "unknown audio player error")), nil;
  if ([player prepareToPlay]) return player;
  [player release];
  return inca_game_failed("Failed to prepare sound playback"), nil;
}

static bool play(IncaGameSound *sound, double volume, double pan) {
  drop_finished(sound);
  AVAudioPlayer *player = sound->ready ? sound->ready : new_player(sound);
  sound->ready = nil;
  if (!player) return false;
  player.volume = (float)fmax(0, fmin(1, volume));
  player.pan = (float)fmax(-1, fmin(1, pan));
  bool started = [player play];
  if (started) [sound->playing addObject:player];
  [player release];
  return started || inca_game_failed("Failed to start sound playback");
}

bool inca_game_sound_prepare(int64_t handle) {
  IncaGameSound *sound = sound_of(handle);
  @autoreleasepool {
    os_unfair_lock_lock(&sound->lock);
    drop_finished(sound);
    if (!sound->ready) sound->ready = new_player(sound);
    bool ready = sound->ready;
    os_unfair_lock_unlock(&sound->lock);
    return ready;
  }
}

bool inca_game_sound_play(int64_t handle, double volume, double pan) {
  IncaGameSound *sound = sound_of(handle);
  @autoreleasepool {
    os_unfair_lock_lock(&sound->lock);
    bool started = play(sound, volume, pan);
    os_unfair_lock_unlock(&sound->lock);
    return started;
  }
}

void inca_game_sound_play_later(int64_t handle, double volume, double pan) {
  IncaGameSound *sound = sound_of(handle);
  os_unfair_lock_lock(&sound->lock);
  uint64_t stops = sound->stops;
  os_unfair_lock_unlock(&sound->lock);
  // The block retains the sound.
  dispatch_async(sound->queue, ^{
    @autoreleasepool {
      os_unfair_lock_lock(&sound->lock);
      bool failed = stops == sound->stops && !play(sound, volume, pan);
      os_unfair_lock_unlock(&sound->lock);
      if (failed) NSLog(@"Doof sound playback failed: %s", inca_game_problem());
    }
  });
}

void inca_game_sound_stop(int64_t sound) {
  @autoreleasepool {
    stop(sound_of(sound));
  }
}

bool inca_game_sound_playing(int64_t handle) {
  IncaGameSound *sound = sound_of(handle);
  @autoreleasepool {
    os_unfair_lock_lock(&sound->lock);
    drop_finished(sound);
    bool playing = sound->playing.count > 0;
    os_unfair_lock_unlock(&sound->lock);
    return playing;
  }
}

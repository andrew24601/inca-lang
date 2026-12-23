#include "window.h"
#include "input.h"
#include "metal.h"
#include "problem.h"
#include "render.h"
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#else
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CGDirectDisplayMetal.h>
#endif
#import <GameController/GameController.h>
#import <QuartzCore/CADisplayLink.h>
#include <math.h>
#include <os/lock.h>
#include <stdatomic.h>

// The numbers in event.inca.
enum {
  CLOSE_REQUESTED = 0, RESIZED = 1, KEY_DOWN = 2, KEY_UP = 3, MOUSE_DOWN = 4, MOUSE_UP = 5, MOUSE_MOVE = 6, SCROLL = 7, MAGNIFY = 9,
  DOUBLE_TAP = 8, PAN = 10, CONTROLLER_CONNECTED = 11, CONTROLLER_DISCONNECTED = 12,
};

// The numbers in keys.inca. 0 is for a key that has none.
#if !TARGET_OS_IPHONE
enum { ESCAPE = 41, SHIFT = 46, CONTROL = 47, OPTION = 48, COMMAND = 49 };
static const uint8_t key_numbers[INCA_GAME_KEYS] = {
  [kVK_ANSI_A] = 1, [kVK_ANSI_B] = 2, [kVK_ANSI_C] = 3, [kVK_ANSI_D] = 4, [kVK_ANSI_E] = 5, [kVK_ANSI_F] = 6, [kVK_ANSI_G] = 7,
  [kVK_ANSI_H] = 8, [kVK_ANSI_I] = 9, [kVK_ANSI_J] = 10, [kVK_ANSI_K] = 11, [kVK_ANSI_L] = 12, [kVK_ANSI_M] = 13, [kVK_ANSI_N] = 14,
  [kVK_ANSI_O] = 15, [kVK_ANSI_P] = 16, [kVK_ANSI_Q] = 17, [kVK_ANSI_R] = 18, [kVK_ANSI_S] = 19, [kVK_ANSI_T] = 20,
  [kVK_ANSI_U] = 21, [kVK_ANSI_V] = 22, [kVK_ANSI_W] = 23, [kVK_ANSI_X] = 24, [kVK_ANSI_Y] = 25, [kVK_ANSI_Z] = 26,
  [kVK_ANSI_0] = 27, [kVK_ANSI_1] = 28, [kVK_ANSI_2] = 29, [kVK_ANSI_3] = 30, [kVK_ANSI_4] = 31, [kVK_ANSI_5] = 32,
  [kVK_ANSI_6] = 33, [kVK_ANSI_7] = 34, [kVK_ANSI_8] = 35, [kVK_ANSI_9] = 36, [kVK_LeftArrow] = 37, [kVK_RightArrow] = 38,
  [kVK_UpArrow] = 39, [kVK_DownArrow] = 40, [kVK_Escape] = 41, [kVK_Return] = 42, [kVK_Space] = 43, [kVK_Delete] = 44,
  [kVK_Tab] = 45, [kVK_Shift] = 46, [kVK_RightShift] = 46, [kVK_Control] = 47, [kVK_RightControl] = 47, [kVK_Option] = 48,
  [kVK_RightOption] = 48, [kVK_Command] = 49, [kVK_F1] = 50, [kVK_F2] = 51, [kVK_F3] = 52, [kVK_F4] = 53, [kVK_F5] = 54,
  [kVK_F6] = 55, [kVK_F7] = 56, [kVK_F8] = 57, [kVK_F9] = 58, [kVK_F10] = 59, [kVK_F11] = 60, [kVK_F12] = 61,
  [kVK_ANSI_Keypad0] = 62, [kVK_ANSI_Keypad1] = 63, [kVK_ANSI_Keypad2] = 64, [kVK_ANSI_Keypad3] = 65, [kVK_ANSI_Keypad4] = 66,
  [kVK_ANSI_Keypad5] = 67, [kVK_ANSI_Keypad6] = 68, [kVK_ANSI_Keypad7] = 69, [kVK_ANSI_Keypad8] = 70, [kVK_ANSI_Keypad9] = 71,
  [kVK_ANSI_KeypadDecimal] = 72, [kVK_ANSI_KeypadEnter] = 73, [kVK_ANSI_KeypadPlus] = 74, [kVK_ANSI_KeypadMinus] = 75,
  [kVK_ANSI_KeypadMultiply] = 76, [kVK_ANSI_KeypadDivide] = 77, [kVK_ANSI_KeypadEquals] = 78, [kVK_ANSI_KeypadClear] = 79,
};

static int32_t key_number(NSEvent *event) { return event.keyCode < INCA_GAME_KEYS ? key_numbers[event.keyCode] : 0; }
#endif

// ---- Pans ------------------------------------------------------------------

// Points and seconds.
static const double SMOOTHING = 0.35, HALF_LIFE = 0.30, SLOWEST_START = 20, SLOWEST = 8, LONGEST_STEP = 0.05, LONGEST_SAMPLE = 0.10,
                    FASTEST = 5000, SHORTEST_GESTURE = 4;

typedef struct inca_game_pan {
  // Between begin and end.
  bool active;
  double x, y;
  double sampled_at;
  double speed_x, speed_y;
  double travel;
  // After it, while the pan goes on.
  bool inertial;
  double inertial_at;
  double inertial_x, inertial_y;
} inca_game_pan;

static void cancel_inertia(inca_game_pan *pan) {
  pan->inertial = false;
  pan->inertial_at = pan->inertial_x = pan->inertial_y = 0;
}

static void forget_speed(inca_game_pan *pan) { pan->sampled_at = pan->speed_x = pan->speed_y = pan->travel = 0; }

static void cancel_pan(inca_game_pan *pan) {
  pan->active = false;
  cancel_inertia(pan);
  forget_speed(pan);
}

static void sample_speed(inca_game_pan *pan, double delta_x, double delta_y, double now) {
  double elapsed = now - pan->sampled_at;
  if (pan->sampled_at > 0 && elapsed > 0 && elapsed <= LONGEST_SAMPLE) {
    double x = delta_x / elapsed, y = delta_y / elapsed;
    bool still = fabs(pan->speed_x) <= 0.000001 && fabs(pan->speed_y) <= 0.000001;
    // Smooth, unless it turned around.
    double weight = still || pan->speed_x * x + pan->speed_y * y <= 0 ? 1 : SMOOTHING;
    pan->speed_x = weight == 1 ? x : pan->speed_x * (1 - weight) + x * weight;
    pan->speed_y = weight == 1 ? y : pan->speed_y * (1 - weight) + y * weight;
    double speed = sqrt(pan->speed_x * pan->speed_x + pan->speed_y * pan->speed_y);
    if (speed > FASTEST) {
      pan->speed_x *= FASTEST / speed;
      pan->speed_y *= FASTEST / speed;
    }
  }
  pan->sampled_at = now;
}

// ---- A running app ---------------------------------------------------------

@interface IncaGameApp : NSObject {
 @public
  NSString *title;
  bool windowed;
  int32_t width, height;
  int64_t input;
#if !TARGET_OS_IPHONE
  NSScreen *screen;
#endif
  IncaGameSurface *surface;
  // Why it cannot run.
  const char *problem;
  _Atomic double fps;
}
@end

@implementation IncaGameApp
- (void)dealloc {
  [surface release];
#if !TARGET_OS_IPHONE
  [screen release];
#endif
  [title release];
  [super dealloc];
}
@end

// Blocks that wait for the main thread may keep it after the app has ended.
// It has no functions then.
@interface IncaGameRun : NSObject {
 @public
  IncaGameApp *app;
  inca_function *on_event, *on_render, *drain_events;
  bool continuous;
  CADisplayLink *link;
  // In the background, iOS does not let it draw.
  bool hidden;
  _Atomic bool running, render_requested, render_pending, link_running, drain_pending, pan_pending;
  double fps_since;
  int32_t frames;
  bool shift, control, option, command;
  inca_game_pan pan;
  GCController *controllers[INCA_GAME_CONTROLLERS];
  id connected, disconnected;
}
@end

static void emit(IncaGameRun *run, int32_t kind, int32_t code, double x, double y, double delta_x, double delta_y, const char *name) {
  if (!run->on_event) return;
  inca_string *text = inca_text_from(name);
  ((void (*)(inca_function *, int32_t, int32_t, double, double, double, double, inca_string *))run->on_event->call)(
      run->on_event, kind, code, x, y, delta_x, delta_y, text);
  INCA_RELEASE(text);
}

static void set_mouse(IncaGameRun *run, CGPoint at) {
  inca_game_input_set(run->app->input, INCA_GAME_MOUSE_X, at.x);
  inca_game_input_set(run->app->input, INCA_GAME_MOUSE_Y, at.y);
}

// `first` is the one of the two values for x.
static void add_deltas(IncaGameRun *run, int32_t first, double x, double y) {
  inca_game_input_add(run->app->input, first, x);
  inca_game_input_add(run->app->input, first + 1, y);
}

static void pause_link(IncaGameRun *run) {
  if (run->link && atomic_exchange(&run->link_running, false)) run->link.paused = YES;
}

static void request_render(IncaGameRun *run) {
  atomic_store(&run->render_requested, true);
  if (atomic_load(&run->link_running)) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!run->running || run->hidden || !run->link || !run->render_requested) return;
    if (!atomic_exchange(&run->link_running, true)) run->link.paused = NO;
  });
}

static void drain(IncaGameRun *run) { ((int32_t(*)(inca_function *))run->drain_events->call)(run->drain_events); }

static void request_drain(IncaGameRun *run) {
  if (atomic_exchange(&run->drain_pending, true)) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    atomic_store(&run->drain_pending, false);
    if (run->running) drain(run);
  });
}

// Makes the function that runs the app go on, once it can.
static void end_loop(void) {
#if TARGET_OS_IPHONE
  CFRunLoopStop(CFRunLoopGetMain());
#else
  [NSApp stop:nil];
  // It only looks at that after an event, so give it one.
  [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                      location:NSZeroPoint
                                 modifierFlags:0
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                       subtype:0
                                         data1:0
                                         data2:0]
           atStart:YES];
#endif
}

static void stop(IncaGameRun *run) {
  atomic_store(&run->running, false);
  void (^end)(void) = ^{
    cancel_pan(&run->pan);
    pause_link(run);
    end_loop();
  };
  if (NSThread.isMainThread) end();
  else dispatch_async(dispatch_get_main_queue(), end);
}

#if !TARGET_OS_IPHONE
static void close_requested(IncaGameRun *run) {
  emit(run, CLOSE_REQUESTED, 0, 0, 0, 0, 0, "");
  stop(run);
}
#endif

static void set_key(IncaGameRun *run, int32_t key, bool down) {
  if (!key) return;
  inca_game_input_set_key(run->app->input, key, down);
  emit(run, down ? KEY_DOWN : KEY_UP, key, 0, 0, 0, 0, "");
}

#if !TARGET_OS_IPHONE
static void set_modifier(IncaGameRun *run, int32_t key, bool *was, bool is) {
  if (*was == is) return;
  *was = is;
  set_key(run, key, is);
}
#endif

static void emit_pan(IncaGameRun *run, double x, double y, double delta_x, double delta_y) {
  set_mouse(run, CGPointMake(x, y));
  add_deltas(run, INCA_GAME_PAN_DELTA_X, delta_x, delta_y);
  emit(run, PAN, 0, x, y, delta_x, delta_y, "");
}

// Moves on a pan that has inertia. False once it has come to rest.
static bool step_pan(IncaGameRun *run, double now) {
  inca_game_pan *pan = &run->pan;
  if (!pan->inertial) return false;
  double elapsed = now - pan->inertial_at;
  bool first = pan->inertial_at <= 0;
  pan->inertial_at = now;
  if (first || elapsed <= 0) return true;
  elapsed = fmin(elapsed, LONGEST_STEP);
  if (sqrt(pan->inertial_x * pan->inertial_x + pan->inertial_y * pan->inertial_y) < SLOWEST) {
    cancel_inertia(pan);
    return false;
  }
  double delta_x = pan->inertial_x * elapsed, delta_y = pan->inertial_y * elapsed;
  pan->x += delta_x;
  pan->y += delta_y;
  emit_pan(run, pan->x, pan->y, delta_x, delta_y);
  double decay = pow(0.5, elapsed / HALF_LIFE);
  pan->inertial_x *= decay;
  pan->inertial_y *= decay;
  return true;
}

// ---- Controllers -----------------------------------------------------------

static const char *controller_name(GCController *controller) {
  if (controller.vendorName.length) return controller.vendorName.UTF8String;
  if (controller.productCategory.length) return controller.productCategory.UTF8String;
  return "Controller";
}

// Without a controller, the slot becomes empty.
static void read_controller(int64_t handle, int32_t slot, GCController *controller) {
  inca_game_input_set_controller(handle, slot, controller ? controller_name(controller) : "", controller);
  inca_game_controller *to = &((inca_game_input *)(intptr_t)handle)->controllers[slot];
  memset(to->buttons, 0, sizeof to->buttons);
  memset(to->axes, 0, sizeof to->axes);
  GCExtendedGamepad *pad = controller.extendedGamepad;
  GCMicroGamepad *micro = pad ? nil : controller.microGamepad;
  // The order in controller.inca. What a controller lacks is nil, and so NO.
  if (pad) {
    GCControllerButtonInput *buttons[INCA_GAME_BUTTONS] = {
      pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder, pad.leftTrigger, pad.rightTrigger,
      pad.buttonMenu, pad.buttonOptions, pad.leftThumbstickButton, pad.rightThumbstickButton, pad.dpad.up, pad.dpad.down, pad.dpad.left,
      pad.dpad.right,
    };
    for (int32_t i = 0; i < INCA_GAME_BUTTONS; i++) to->buttons[i] = buttons[i].pressed;
    to->axes[0] = pad.leftThumbstick.xAxis.value;
    to->axes[1] = pad.leftThumbstick.yAxis.value;
    to->axes[2] = pad.rightThumbstick.xAxis.value;
    to->axes[3] = pad.rightThumbstick.yAxis.value;
    to->axes[4] = pad.leftTrigger.value;
    to->axes[5] = pad.rightTrigger.value;
  } else if (micro) {
    to->buttons[0] = micro.buttonA.pressed;
    to->buttons[2] = micro.buttonX.pressed;
    to->buttons[8] = micro.buttonMenu.pressed;
    to->buttons[12] = micro.dpad.up.pressed;
    to->buttons[13] = micro.dpad.down.pressed;
    to->buttons[14] = micro.dpad.left.pressed;
    to->buttons[15] = micro.dpad.right.pressed;
    to->axes[0] = micro.dpad.xAxis.value;
    to->axes[1] = micro.dpad.yAxis.value;
  }
}

static int32_t slot_of(IncaGameRun *run, GCController *controller) {
  for (int32_t slot = 0; slot < INCA_GAME_CONTROLLERS; slot++) {
    if (run->controllers[slot] == controller) return slot;
  }
  return -1;
}

static void add_controller(IncaGameRun *run, GCController *controller, bool announce) {
  if (!controller) return;
  int32_t slot = slot_of(run, controller);
  bool known = slot >= 0;
  if (!known) slot = slot_of(run, nil);
  if (slot < 0) return;
  if (!known) run->controllers[slot] = [controller retain];
  read_controller(run->app->input, slot, controller);
  if (!known && announce) emit(run, CONTROLLER_CONNECTED, slot, 0, 0, 0, 0, controller_name(controller));
}

static void remove_controller(IncaGameRun *run, GCController *controller) {
  int32_t slot = controller ? slot_of(run, controller) : -1;
  if (slot < 0) return;
  run->controllers[slot] = nil;
  read_controller(run->app->input, slot, nil);
  emit(run, CONTROLLER_DISCONNECTED, slot, 0, 0, 0, 0, controller_name(controller));
  [controller release];
}

static void watch_controllers(IncaGameRun *run) {
  for (GCController *controller in GCController.controllers) add_controller(run, controller, false);
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  NSOperationQueue *queue = NSOperationQueue.mainQueue;
  run->connected = [[center addObserverForName:GCControllerDidConnectNotification
                                        object:nil
                                         queue:queue
                                    usingBlock:^(NSNotification *note) {
                                      if (run->on_event) add_controller(run, note.object, true);
                                    }] retain];
  run->disconnected = [[center addObserverForName:GCControllerDidDisconnectNotification
                                           object:nil
                                            queue:queue
                                       usingBlock:^(NSNotification *note) {
                                         if (run->on_event) remove_controller(run, note.object);
                                       }] retain];
}

// ---- Frames ----------------------------------------------------------------

static void count_frame(IncaGameRun *run) {
  run->frames++;
  double now = CACurrentMediaTime(), elapsed = now - run->fps_since;
  if (elapsed < 1) return;
  atomic_store(&run->app->fps, run->frames / elapsed);
  run->frames = 0;
  run->fps_since = now;
}

static void render(IncaGameRun *run) {
  if (!run->running || run->hidden || !atomic_exchange(&run->render_requested, false)) {
    pause_link(run);
    return;
  }
  int64_t input = run->app->input;
  for (int32_t slot = 0; slot < INCA_GAME_CONTROLLERS; slot++) read_controller(input, slot, run->controllers[slot]);
  ((void (*)(inca_function *))run->on_render->call)(run->on_render);
  count_frame(run);
  inca_game_input_next_frame(input);
  if (run->continuous || run->pan.inertial) request_render(run);
  if (!run->render_requested) pause_link(run);
}

@implementation IncaGameRun
- (void)dealloc {
  for (int32_t i = 0; i < INCA_GAME_CONTROLLERS; i++) [controllers[i] release];
  [app release];
  [super dealloc];
}

- (void)tick:(CADisplayLink *)sender {
  if (!running) return;
  if (!atomic_exchange(&pan_pending, true)) {
    dispatch_async(dispatch_get_main_queue(), ^{
      atomic_store(&self->pan_pending, false);
      if (self->running && step_pan(self, CACurrentMediaTime())) request_render(self);
    });
  }
  if (!atomic_exchange(&render_pending, true)) {
    dispatch_async(dispatch_get_main_queue(), ^{
      render(self);
      atomic_store(&self->render_pending, false);
    });
  }
}
@end

// ---- The app that runs -----------------------------------------------------

static os_unfair_lock active_lock = OS_UNFAIR_LOCK_INIT;
static IncaGameRun *active;

static void set_active(IncaGameRun *run) {
  os_unfair_lock_lock(&active_lock);
  active = run;
  os_unfair_lock_unlock(&active_lock);
}

// Does it to the app that runs, which may end meanwhile.
static bool with_active(void (*action)(IncaGameRun *)) {
  os_unfair_lock_lock(&active_lock);
  IncaGameRun *run = [active retain];
  os_unfair_lock_unlock(&active_lock);
  if (run) {
    @autoreleasepool {
      action(run);
      [run release];
    }
  }
  return run != nil;
}

void inca_game_app_wake(void) { with_active(request_drain); }
void inca_game_app_render(void) { with_active(request_render); }
void inca_game_app_stop(void) { with_active(stop); }

void inca_game_app_begin_pan(double x, double y) {
  if (!active) return;
  inca_game_pan *pan = &active->pan;
  cancel_pan(pan);
  pan->active = true;
  pan->x = x;
  pan->y = y;
  pan->sampled_at = CACurrentMediaTime();
  set_mouse(active, CGPointMake(x, y));
}

void inca_game_app_update_pan(double x, double y) {
  if (!active || !active->pan.active) return;
  inca_game_pan *pan = &active->pan;
  double delta_x = x - pan->x, delta_y = y - pan->y;
  pan->travel += sqrt(delta_x * delta_x + delta_y * delta_y);
  sample_speed(pan, delta_x, delta_y, CACurrentMediaTime());
  pan->x = x;
  pan->y = y;
  if (fabs(delta_x) <= 0.01 && fabs(delta_y) <= 0.01) set_mouse(active, CGPointMake(x, y));
  else emit_pan(active, x, y, delta_x, delta_y);
}

void inca_game_app_end_pan(void) {
  if (!active || !active->pan.active) return;
  inca_game_pan *pan = &active->pan;
  double now = CACurrentMediaTime();
  pan->active = false;
  // After a pause it no longer moves, whatever its last speed was.
  bool moving = pan->travel >= SHORTEST_GESTURE && pan->sampled_at > 0 && now - pan->sampled_at <= LONGEST_SAMPLE;
  if (moving && sqrt(pan->speed_x * pan->speed_x + pan->speed_y * pan->speed_y) >= SLOWEST_START) {
    pan->inertial = true;
    pan->inertial_x = pan->speed_x;
    pan->inertial_y = pan->speed_y;
    pan->inertial_at = now;
    request_render(active);
  } else {
    cancel_inertia(pan);
  }
  forget_speed(pan);
}

void inca_game_app_cancel_pan(void) {
  if (active) cancel_pan(&active->pan);
}
void inca_game_app_cancel_pan_inertia(void) {
  if (active) cancel_inertia(&active->pan);
}

#if TARGET_OS_IPHONE
// ---- The view --------------------------------------------------------------

// The same numbers, by what a keyboard sends.
static int32_t pressed_key(UIPress *press) {
  UIKeyboardHIDUsage code = press.key ? press.key.keyCode : 0;
  if (code >= UIKeyboardHIDUsageKeyboardA && code <= UIKeyboardHIDUsageKeyboardZ) return 1 + (int32_t)(code - UIKeyboardHIDUsageKeyboardA);
  if (code >= UIKeyboardHIDUsageKeyboard1 && code <= UIKeyboardHIDUsageKeyboard9) return 28 + (int32_t)(code - UIKeyboardHIDUsageKeyboard1);
  if (code >= UIKeyboardHIDUsageKeyboardF1 && code <= UIKeyboardHIDUsageKeyboardF12) return 50 + (int32_t)(code - UIKeyboardHIDUsageKeyboardF1);
  if (code >= UIKeyboardHIDUsageKeypad1 && code <= UIKeyboardHIDUsageKeypad9) return 63 + (int32_t)(code - UIKeyboardHIDUsageKeypad1);
  switch (code) {
    case UIKeyboardHIDUsageKeyboard0: return 27;
    case UIKeyboardHIDUsageKeyboardLeftArrow: return 37;
    case UIKeyboardHIDUsageKeyboardRightArrow: return 38;
    case UIKeyboardHIDUsageKeyboardUpArrow: return 39;
    case UIKeyboardHIDUsageKeyboardDownArrow: return 40;
    case UIKeyboardHIDUsageKeyboardEscape: return 41;
    case UIKeyboardHIDUsageKeyboardReturnOrEnter: return 42;
    case UIKeyboardHIDUsageKeyboardSpacebar: return 43;
    case UIKeyboardHIDUsageKeyboardDeleteOrBackspace: return 44;
    case UIKeyboardHIDUsageKeyboardTab: return 45;
    case UIKeyboardHIDUsageKeyboardLeftShift: case UIKeyboardHIDUsageKeyboardRightShift: return 46;
    case UIKeyboardHIDUsageKeyboardLeftControl: case UIKeyboardHIDUsageKeyboardRightControl: return 47;
    case UIKeyboardHIDUsageKeyboardLeftAlt: case UIKeyboardHIDUsageKeyboardRightAlt: return 48;
    case UIKeyboardHIDUsageKeyboardLeftGUI: case UIKeyboardHIDUsageKeyboardRightGUI: return 49;
    case UIKeyboardHIDUsageKeypad0: return 62;
    case UIKeyboardHIDUsageKeypadPeriod: return 72;
    case UIKeyboardHIDUsageKeypadEnter: return 73;
    case UIKeyboardHIDUsageKeypadPlus: return 74;
    case UIKeyboardHIDUsageKeypadHyphen: return 75;
    case UIKeyboardHIDUsageKeypadAsterisk: return 76;
    case UIKeyboardHIDUsageKeypadSlash: return 77;
    case UIKeyboardHIDUsageKeypadEqualSign: return 78;
    case UIKeyboardHIDUsageKeypadNumLock: return 79;
    default: return 0;
  }
}

// One finger is the mouse button "other", as in Doof, and two pan and magnify.
enum { TOUCH = 3 };
static const double TAP_TRAVEL = 10, DOUBLE_TAP_TIME = 0.32, DOUBLE_TAP_DISTANCE = 28;

@interface IncaGameView : UIView {
 @public
  IncaGameRun *run;
  // Two are down while both are set.
  UITouch *first, *second;
  CGPoint began, last_tap;
  double last_tap_at;
  bool travelled;
  // Between the two fingers.
  double spread;
}
@end

static double apart(CGPoint a, CGPoint b) { return hypot(a.x - b.x, a.y - b.y); }

@implementation IncaGameView
- (instancetype)initWithFrame:(CGRect)frame run:(IncaGameRun *)givenRun {
  if ((self = [super initWithFrame:frame])) {
    run = [givenRun retain];
    self.backgroundColor = UIColor.blackColor;
    self.multipleTouchEnabled = YES;
    [self.layer addSublayer:run->app->surface->layer];
  }
  return self;
}
- (void)dealloc {
  [first release];
  [second release];
  [run release];
  [super dealloc];
}

- (BOOL)canBecomeFirstResponder {
  return YES;
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (self.window) [self becomeFirstResponder];
  [self setNeedsLayout];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  if (!self.window) return;
  CAMetalLayer *layer = run->app->surface->layer;
  double scale = self.traitCollection.displayScale;
  CGSize points = self.bounds.size, size = CGSizeMake(fmax(points.width * scale, 1), fmax(points.height * scale, 1));
  // Without its usual animation.
  [CATransaction begin];
  CATransaction.disableActions = YES;
  layer.frame = self.bounds;
  layer.contentsScale = scale;
  layer.drawableSize = size;
  [CATransaction commit];
  emit(run, RESIZED, 0, (int32_t)size.width, (int32_t)size.height, 0, 0, "");
  request_render(run);
}

- (void)press:(CGPoint)at down:(bool)down {
  inca_game_input_set_mouse_button(run->app->input, TOUCH, down);
  set_mouse(run, at);
  emit(run, down ? MOUSE_DOWN : MOUSE_UP, TOUCH, at.x, at.y, 0, 0, "");
}

- (CGPoint)middle {
  CGPoint a = [first locationInView:self], b = [second locationInView:self];
  return CGPointMake((a.x + b.x) / 2, (a.y + b.y) / 2);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  cancel_inertia(&run->pan);
  for (UITouch *touch in touches) {
    CGPoint at = [touch locationInView:self];
    if (!first) {
      first = [touch retain];
      began = at;
      travelled = false;
      [self press:at down:true];
    } else if (!second) {
      second = [touch retain];
      last_tap_at = 0;
      [self press:[first locationInView:self] down:false];
      spread = apart([first locationInView:self], at);
      CGPoint middle = [self middle];
      inca_game_app_begin_pan(middle.x, middle.y);
    }
  }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (second) {
    if (![touches containsObject:first] && ![touches containsObject:second]) return;
    CGPoint middle = [self middle];
    inca_game_app_update_pan(middle.x, middle.y);
    double now = apart([first locationInView:self], [second locationInView:self]), delta = spread > 0 ? now / spread - 1 : 0;
    spread = now;
    if (fabs(delta) <= 0.000001) return;
    inca_game_input_add(run->app->input, INCA_GAME_MAGNIFICATION, delta);
    emit(run, MAGNIFY, 0, middle.x, middle.y, delta, 0, "");
  } else if (first && [touches containsObject:first]) {
    CGPoint at = [first locationInView:self], before = [first previousLocationInView:self];
    double x = at.x - before.x, y = at.y - before.y;
    if (apart(at, began) > TAP_TRAVEL) travelled = true;
    set_mouse(run, at);
    add_deltas(run, INCA_GAME_MOUSE_DELTA_X, x, y);
    emit(run, MOUSE_MOVE, 0, at.x, at.y, x, y, "");
  }
}

- (void)end:(NSSet<UITouch *> *)touches cancelled:(bool)cancelled {
  if (!(first && [touches containsObject:first]) && !(second && [touches containsObject:second])) return;
  if (second) {
    if (cancelled) inca_game_app_cancel_pan();
    else inca_game_app_end_pan();
  } else {
    CGPoint at = [first locationInView:self];
    double now = first.timestamp;
    [self press:at down:false];
    if (cancelled || travelled) {
      last_tap_at = 0;
    } else if (last_tap_at > 0 && now - last_tap_at <= DOUBLE_TAP_TIME && apart(at, last_tap) <= DOUBLE_TAP_DISTANCE) {
      last_tap_at = 0;
      emit(run, DOUBLE_TAP, 0, at.x, at.y, 0, 0, "");
    } else {
      last_tap_at = now;
      last_tap = at;
    }
  }
  // Of two fingers, the one that stays down no longer counts.
  [first release];
  [second release];
  first = second = nil;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self end:touches cancelled:false];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self end:touches cancelled:true];
}

- (void)keys:(NSSet<UIPress *> *)presses down:(bool)down {
  for (UIPress *press in presses) set_key(run, pressed_key(press), down);
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self keys:presses down:true];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self keys:presses down:false];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  [self keys:presses down:false];
}
@end

// ---- The application -------------------------------------------------------

// Its window, once iOS has one for it.
static UIWindow *window;
// What the window shows while an app runs.
static IncaGameView *shown;

@interface IncaGameController : UIViewController
@end

@implementation IncaGameController
- (BOOL)prefersStatusBarHidden {
  return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
  return YES;
}
@end

static void show(IncaGameView *view) {
  if (view != shown) {
    [shown removeFromSuperview];
    [shown release];
    shown = [view retain];
  }
  UIView *around = window.rootViewController.view;
  if (!view || !around) return;
  view.frame = around.bounds;
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [around addSubview:view];
}

static int (*program)(int, char **);
static int argument_count;
static char **argument_values;

@interface IncaGameScene : UIResponder <UIWindowSceneDelegate>
@end

static void hide(IncaGameRun *run) {
  run->hidden = true;
  pause_link(run);
}
static void unhide(IncaGameRun *run) {
  run->hidden = false;
  request_render(run);
}

@implementation IncaGameScene
// iOS may do this again, after it took away the window of an app that was in the
// background for long.
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
  if (![scene isKindOfClass:UIWindowScene.class]) return;
  [window release];
  window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  window.backgroundColor = UIColor.blackColor;
  window.rootViewController = [[[IncaGameController alloc] init] autorelease];
  [window makeKeyAndVisible];
  show(shown);
  static bool begun;
  if (begun) return;
  begun = true;
  // The program runs a loop of its own within this one. It must not begin in a
  // block of the main queue, which would then do nothing else.
  [self performSelector:@selector(begin) withObject:nil afterDelay:0];
}
- (void)begin {
  exit(program(argument_count, argument_values));
}
- (void)sceneDidEnterBackground:(UIScene *)scene {
  with_active(hide);
}
- (void)sceneWillEnterForeground:(UIScene *)scene {
  with_active(unhide);
}
@end

@interface IncaGameDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation IncaGameDelegate
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  UISceneConfiguration *configuration = [[[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role] autorelease];
  configuration.delegateClass = IncaGameScene.class;
  return configuration;
}
@end

// Starts UIKit, which never returns. The program begins once there is a window.
int inca_run_program(int count, char **values, int (*run)(int, char **)) {
  program = run;
  argument_count = count;
  argument_values = values;
  @autoreleasepool {
    return UIApplicationMain(count, values, nil, NSStringFromClass(IncaGameDelegate.class));
  }
}

#else
// ---- The window ------------------------------------------------------------

@interface IncaGameWindow : NSWindow
@end

@implementation IncaGameWindow
- (BOOL)canBecomeKeyWindow {
  return YES;
}
- (BOOL)canBecomeMainWindow {
  return YES;
}
@end

@interface IncaGameView : NSView <NSWindowDelegate> {
 @public
  IncaGameRun *run;
}
@end

static void fit_layer(IncaGameView *view) {
  CAMetalLayer *layer = view->run->app->surface->layer;
  NSSize size = [view convertSizeToBacking:view.bounds.size];
  layer.contentsScale = view.window ? view.window.backingScaleFactor : NSScreen.mainScreen.backingScaleFactor;
  layer.drawableSize = CGSizeMake(fmax(size.width, 1), fmax(size.height, 1));
}

@implementation IncaGameView
- (instancetype)initWithFrame:(NSRect)frame run:(IncaGameRun *)givenRun {
  if ((self = [super initWithFrame:frame])) {
    run = [givenRun retain];
    self.wantsLayer = YES;
    self.layer = run->app->surface->layer;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  }
  return self;
}
- (void)dealloc {
  [run release];
  [super dealloc];
}

- (BOOL)acceptsFirstResponder {
  return YES;
}
- (BOOL)canBecomeKeyView {
  return YES;
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
  close_requested(run);
  return YES;
}

- (void)setFrameSize:(NSSize)size {
  [super setFrameSize:size];
  if (!run) return;
  fit_layer(self);
  CGSize pixels = run->app->surface->layer.drawableSize;
  emit(run, RESIZED, 0, (int32_t)pixels.width, (int32_t)pixels.height, 0, 0, "");
  request_render(run);
}

// Its position, from the top.
- (NSPoint)locate:(NSEvent *)event {
  NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
  return NSMakePoint(point.x, self.bounds.size.height - point.y);
}

- (void)press:(NSEvent *)event down:(bool)down {
  // The numbers in mouse.inca: left, right, middle and other.
  int32_t button = event.buttonNumber >= 0 && event.buttonNumber < 3 ? (int32_t)event.buttonNumber : 3;
  NSPoint at = [self locate:event];
  inca_game_input_set_mouse_button(run->app->input, button, down);
  set_mouse(run, at);
  emit(run, down ? MOUSE_DOWN : MOUSE_UP, button, at.x, at.y, 0, 0, "");
}
- (void)mouseDown:(NSEvent *)event {
  [self press:event down:true];
}
- (void)rightMouseDown:(NSEvent *)event {
  [self press:event down:true];
}
- (void)otherMouseDown:(NSEvent *)event {
  [self press:event down:true];
}
- (void)mouseUp:(NSEvent *)event {
  [self press:event down:false];
}
- (void)rightMouseUp:(NSEvent *)event {
  [self press:event down:false];
}
- (void)otherMouseUp:(NSEvent *)event {
  [self press:event down:false];
}

- (void)mouseMoved:(NSEvent *)event {
  NSPoint at = [self locate:event];
  set_mouse(run, at);
  add_deltas(run, INCA_GAME_MOUSE_DELTA_X, event.deltaX, event.deltaY);
  emit(run, MOUSE_MOVE, 0, at.x, at.y, event.deltaX, event.deltaY, "");
}
- (void)mouseDragged:(NSEvent *)event {
  [self mouseMoved:event];
}
- (void)rightMouseDragged:(NSEvent *)event {
  [self mouseMoved:event];
}
- (void)otherMouseDragged:(NSEvent *)event {
  [self mouseMoved:event];
}

- (void)scrollWheel:(NSEvent *)event {
  NSPoint at = [self locate:event];
  double x = event.scrollingDeltaX, y = event.scrollingDeltaY;
  // A trackpad pans, and a wheel scrolls.
  if (event.hasPreciseScrollingDeltas) {
    emit_pan(run, at.x, at.y, x, y);
  } else {
    add_deltas(run, INCA_GAME_SCROLL_DELTA_X, x, y);
    emit(run, SCROLL, 0, at.x, at.y, x, y, "");
  }
}

- (void)magnifyWithEvent:(NSEvent *)event {
  double delta = event.magnification;
  if (fabs(delta) <= 0.000001) return;
  NSPoint at = [self locate:event];
  set_mouse(run, at);
  inca_game_input_add(run->app->input, INCA_GAME_MAGNIFICATION, delta);
  emit(run, MAGNIFY, 0, at.x, at.y, delta, 0, "");
}

- (void)keyDown:(NSEvent *)event {
  if (!event.isARepeat) set_key(run, key_number(event), true);
}
- (void)keyUp:(NSEvent *)event {
  set_key(run, key_number(event), false);
}
- (void)cancelOperation:(id)sender {
  set_key(run, ESCAPE, true);
  set_key(run, ESCAPE, false);
}
- (void)flagsChanged:(NSEvent *)event {
  NSEventModifierFlags flags = event.modifierFlags;
  set_modifier(run, SHIFT, &run->shift, flags & NSEventModifierFlagShift);
  set_modifier(run, CONTROL, &run->control, flags & NSEventModifierFlagControl);
  set_modifier(run, OPTION, &run->option, flags & NSEventModifierFlagOption);
  set_modifier(run, COMMAND, &run->command, flags & NSEventModifierFlagCommand);
}
@end

// ---- The menu --------------------------------------------------------------

// Quit ends the app as closing the window does, rather than the process.
@interface IncaGameMenuTarget : NSObject
@end

@implementation IncaGameMenuTarget
- (void)quit:(id)sender {
  if (!with_active(close_requested)) [NSApp terminate:sender];
}
@end

// The bundle's name, or else the title.
static NSString *menu_name(NSString *title) {
  for (NSString *key in @[ @"CFBundleDisplayName", @"CFBundleName" ]) {
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:key];
    if ([name isKindOfClass:NSString.class] && name.length) return name;
  }
  return title;
}

static NSMenu *add_menu(NSMenu *bar, NSString *title) {
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
  [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
  return menu;
}

// The usual menus, unless the program has made its own.
static void add_menus(NSString *title) {
  static IncaGameMenuTarget *target;
  if (NSApp.mainMenu) return;
  // With only one window, tabs are of no use.
  NSWindow.allowsAutomaticWindowTabbing = NO;
  if (!target) target = [[IncaGameMenuTarget alloc] init];
  NSString *name = menu_name(title);
  NSMenu *bar = [[[NSMenu alloc] initWithTitle:@""] autorelease];

  NSMenu *menu = add_menu(bar, name);
  [menu addItemWithTitle:[@"About " stringByAppendingString:name] action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
  [menu addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"].keyEquivalentModifierMask =
      NSEventModifierFlagOption | NSEventModifierFlagCommand;
  [menu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:[@"Quit " stringByAppendingString:name] action:@selector(quit:) keyEquivalent:@"q"].target = target;

  menu = add_menu(bar, @"Window");
  [menu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
  [menu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
  [menu addItemWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"f"].keyEquivalentModifierMask =
      NSEventModifierFlagControl | NSEventModifierFlagCommand;
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];

  NSApp.mainMenu = bar;
  NSApp.windowsMenu = menu;
}

// ---- Screens ---------------------------------------------------------------

// The screen that the mouse is on.
static NSScreen *find_screen(void) {
  for (NSScreen *screen in NSScreen.screens) {
    if (NSMouseInRect(NSEvent.mouseLocation, screen.frame, NO)) return screen;
  }
  NSScreen *main = NSScreen.mainScreen;
  return main ? main : NSScreen.screens.firstObject;
}

// What drives that screen. The caller releases it.
static id<MTLDevice> new_device(NSScreen *screen) {
  CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
  id<MTLDevice> device = display != kCGNullDirectDisplay ? CGDirectDisplayCopyCurrentMetalDevice(display) : nil;
  return device ? device : MTLCreateSystemDefaultDevice();
}

#endif

// ---- Apps ------------------------------------------------------------------

// `size` is in points.
static CAMetalLayer *make_layer(CGSize size, double scale, id<MTLDevice> device) {
  CAMetalLayer *layer = [CAMetalLayer layer];
  layer.device = device;
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  layer.framebufferOnly = YES;
  layer.opaque = YES;
  layer.maximumDrawableCount = 3;
  if (scale <= 0) scale = 1;
  layer.contentsScale = scale;
  layer.drawableSize = CGSizeMake(fmax(size.width * scale, 1), fmax(size.height * scale, 1));
  return layer;
}

int64_t inca_game_app_new(const char *title, bool windowed, int32_t width, int32_t height, int64_t input) {
  @autoreleasepool {
    IncaGameApp *app = [[IncaGameApp alloc] init];
    app->title = [NSString stringWithUTF8String:title];
    app->title = app->title ? [app->title retain] : @"";
    app->windowed = windowed;
    app->width = width > 1 ? width : 1;
    app->height = height > 1 ? height : 1;
    app->input = input;
#if TARGET_OS_IPHONE
    id<MTLDevice> device = [MTLCreateSystemDefaultDevice() autorelease];
    CGSize size = window ? window.bounds.size : CGSizeMake(1, 1);
    double scale = window ? window.traitCollection.displayScale : 1;
#else
    app->screen = [find_screen() retain];
    id<MTLDevice> device = [new_device(app->screen) autorelease];
    CGSize size = app->screen ? app->screen.frame.size : CGSizeMake(1, 1);
    double scale = app->screen ? app->screen.backingScaleFactor : 1;
#endif
    id<MTLCommandQueue> queue = [[device newCommandQueue] autorelease];
    if (queue) {
      app->surface = [[IncaGameSurface alloc] initWithDevice:device queue:queue layer:make_layer(size, scale, device)];
    } else {
      app->problem = device ? "Metal command queue initialization failed" : "Metal device initialization failed";
      app->surface = [[IncaGameSurface alloc] init];
    }
    return inca_game_handle(app);
  }
}

static IncaGameApp *app_of(int64_t handle) { return inca_game_object(handle); }
int64_t inca_game_app_surface(int64_t app) { return inca_game_handle([app_of(app)->surface retain]); }
double inca_game_app_fps(int64_t app) { return atomic_load(&app_of(app)->fps); }

// Whatever still keeps the run finds that it has ended.
static void finish(IncaGameRun *run) {
  atomic_store(&run->running, false);
  pause_link(run);
  [run->link invalidate];
  [run->link release];
  run->link = nil;
  if (run->drain_events) drain(run);
  set_active(nil);
  [NSNotificationCenter.defaultCenter removeObserver:run->connected];
  [NSNotificationCenter.defaultCenter removeObserver:run->disconnected];
  [run->connected release];
  [run->disconnected release];
  run->connected = run->disconnected = nil;
  run->on_event = run->on_render = run->drain_events = NULL;
}

// Has everything but its window.
static IncaGameRun *new_run(IncaGameApp *app, bool continuous, inca_function *on_event, inca_function *on_render, inca_function *drain_events) {
  IncaGameRun *run = [[[IncaGameRun alloc] init] autorelease];
  run->app = [app retain];
  run->on_event = on_event;
  run->on_render = on_render;
  run->drain_events = drain_events;
  run->continuous = continuous;
  run->running = true;
  run->fps_since = CACurrentMediaTime();
  atomic_store(&app->fps, 0);
  set_active(run);
  watch_controllers(run);
  return run;
}

// Draws with the screen, and handles what was waiting for the app.
static bool start(IncaGameRun *run, CADisplayLink *link) {
  if (!link) {
    run->drain_events = NULL;
    return inca_game_failed("Display link initialization failed");
  }
  run->link = [link retain];
  run->link.paused = YES;
  [run->link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  drain(run);
  request_render(run);
  return true;
}

#if TARGET_OS_IPHONE
bool inca_game_app_run(int64_t handle, bool continuous, inca_function *on_event, inca_function *on_render, inca_function *drain_events) {
  IncaGameApp *app = app_of(handle);
  if (app->problem) return inca_game_failed("%s", app->problem);
  @autoreleasepool {
    IncaGameRun *run = new_run(app, continuous, on_event, on_render, drain_events);
    run->hidden = window.windowScene.activationState == UISceneActivationStateBackground;
    show([[[IncaGameView alloc] initWithFrame:window.bounds run:run] autorelease]);
    [shown layoutIfNeeded];
    bool started = start(run, [CADisplayLink displayLinkWithTarget:run selector:@selector(tick:)]);
    // stop() ends this.
    while (started && run->running) {
      @autoreleasepool {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1e9, false);
      }
    }
    finish(run);
    show(nil);
    return started;
  }
}
#else
// In the middle of the screen, or all of it.
static NSWindow *make_window(IncaGameApp *app, NSScreen *screen) {
  NSRect all = screen.frame, visible = screen.visibleFrame, frame = NSMakeRect(0, 0, NSWidth(all), NSHeight(all));
  NSWindowStyleMask style = NSWindowStyleMaskBorderless;
  if (app->windowed) {
    double width = fmin(app->width, fmax(NSWidth(visible), 1)), height = fmin(app->height, fmax(NSHeight(visible), 1));
    frame = NSMakeRect(NSMidX(visible) - width / 2, NSMidY(visible) - height / 2, width, height);
    style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
  }
  IncaGameWindow *window = [[[IncaGameWindow alloc] initWithContentRect:frame
                                                              styleMask:style
                                                                backing:NSBackingStoreBuffered
                                                                  defer:NO
                                                                 screen:screen] autorelease];
  window.title = app->title;
  if (!app->windowed) {
    window.level = NSMainMenuWindowLevel + 1;
    window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
  }
  window.opaque = YES;
  window.backgroundColor = NSColor.blackColor;
  window.releasedWhenClosed = NO;
  // Without this, the mouse only counts as moving with a button down.
  window.acceptsMouseMovedEvents = YES;
  return window;
}

bool inca_game_app_run(int64_t handle, bool continuous, inca_function *on_event, inca_function *on_render, inca_function *drain_events) {
  IncaGameApp *app = app_of(handle);
  if (app->problem) return inca_game_failed("%s", app->problem);
  @autoreleasepool {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    add_menus(app->title);

    IncaGameRun *run = new_run(app, continuous, on_event, on_render, drain_events);
    NSWindow *window = make_window(app, app->screen ? app->screen : find_screen());
    NSRect content = [window contentRectForFrameRect:window.frame];
    IncaGameView *view = [[[IncaGameView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(content), NSHeight(content)) run:run] autorelease];
    window.contentView = view;
    [window makeFirstResponder:view];
    window.delegate = view;
    fit_layer(view);
    [window makeKeyAndOrderFront:nil];
    [window orderFrontRegardless];
    [NSApp activateIgnoringOtherApps:YES];

    bool started = start(run, [view displayLinkWithTarget:run selector:@selector(tick:)]);
    // It may have been stopped by now, by what was waiting for it.
    if (started && run->running) [NSApp run];
    finish(run);
    [window orderOut:nil];
    window.delegate = nil;
    [window close];
    return started;
  }
}
#endif

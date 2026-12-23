#include "inca.h"
// What is held down now, and what moved during this frame. Only for the main
// thread. Keys, buttons, axes and slots have the numbers that keys.inca,
// mouse.inca and controller.inca give them; others are ignored.

enum { INCA_GAME_KEYS = 128, INCA_GAME_MOUSE_BUTTONS = 8, INCA_GAME_CONTROLLERS = 4, INCA_GAME_BUTTONS = 16, INCA_GAME_AXES = 6 };

// The numbers in native.inca. All but the first two start each frame at 0.
enum {
  INCA_GAME_MOUSE_X, INCA_GAME_MOUSE_Y, INCA_GAME_MOUSE_DELTA_X, INCA_GAME_MOUSE_DELTA_Y, INCA_GAME_PAN_DELTA_X, INCA_GAME_PAN_DELTA_Y,
  INCA_GAME_SCROLL_DELTA_X, INCA_GAME_SCROLL_DELTA_Y, INCA_GAME_MAGNIFICATION, INCA_GAME_VALUES,
};

typedef struct inca_game_controller {
  bool connected;
  // NULL if it is not connected.
  char *name;
  bool buttons[INCA_GAME_BUTTONS];
  double axes[INCA_GAME_AXES];
} inca_game_controller;

typedef struct inca_game_input {
  bool keys[INCA_GAME_KEYS];
  bool mouse_buttons[INCA_GAME_MOUSE_BUTTONS];
  double values[INCA_GAME_VALUES];
  inca_game_controller controllers[INCA_GAME_CONTROLLERS];
} inca_game_input;

// Inca holds one as its address.
int64_t inca_game_input_new(void);
void inca_game_input_free(int64_t input);
void inca_game_input_next_frame(int64_t input);

void inca_game_input_set_key(int64_t input, int32_t key, bool down);
void inca_game_input_set_mouse_button(int64_t input, int32_t button, bool down);
void inca_game_input_set(int64_t input, int32_t which, double value);
void inca_game_input_add(int64_t input, int32_t which, double amount);
void inca_game_input_set_controller(int64_t input, int32_t slot, const char *name, bool connected);
void inca_game_input_set_button(int64_t input, int32_t slot, int32_t button, bool down);
void inca_game_input_set_axis(int64_t input, int32_t slot, int32_t axis, double value);

bool inca_game_input_key(int64_t input, int32_t key);
bool inca_game_input_mouse_button(int64_t input, int32_t button);
double inca_game_input_value(int64_t input, int32_t which);
bool inca_game_input_connected(int64_t input, int32_t slot);
const char *inca_game_input_name(int64_t input, int32_t slot);
bool inca_game_input_button(int64_t input, int32_t slot, int32_t button);
double inca_game_input_axis(int64_t input, int32_t slot, int32_t axis);

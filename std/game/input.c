#include "input.h"
#include <stdlib.h>
#include <string.h>

static inca_game_input *input_of(int64_t handle) { return (inca_game_input *)(intptr_t)handle; }
static bool within(int32_t index, int32_t count) { return index >= 0 && index < count; }

int64_t inca_game_input_new(void) {
  inca_game_input *input = calloc(1, sizeof *input);
  if (!input) abort();
  return (int64_t)(intptr_t)input;
}

void inca_game_input_free(int64_t input) {
  for (int32_t i = 0; i < INCA_GAME_CONTROLLERS; i++) free(input_of(input)->controllers[i].name);
  free(input_of(input));
}

void inca_game_input_next_frame(int64_t input) {
  for (int32_t i = INCA_GAME_MOUSE_DELTA_X; i < INCA_GAME_VALUES; i++) input_of(input)->values[i] = 0;
}

void inca_game_input_set_key(int64_t input, int32_t key, bool down) {
  if (within(key, INCA_GAME_KEYS)) input_of(input)->keys[key] = down;
}
bool inca_game_input_key(int64_t input, int32_t key) { return within(key, INCA_GAME_KEYS) && input_of(input)->keys[key]; }

void inca_game_input_set_mouse_button(int64_t input, int32_t button, bool down) {
  if (within(button, INCA_GAME_MOUSE_BUTTONS)) input_of(input)->mouse_buttons[button] = down;
}
bool inca_game_input_mouse_button(int64_t input, int32_t button) {
  return within(button, INCA_GAME_MOUSE_BUTTONS) && input_of(input)->mouse_buttons[button];
}

void inca_game_input_set(int64_t input, int32_t which, double value) { input_of(input)->values[which] = value; }
void inca_game_input_add(int64_t input, int32_t which, double amount) { input_of(input)->values[which] += amount; }
double inca_game_input_value(int64_t input, int32_t which) { return input_of(input)->values[which]; }

static inca_game_controller *controller_of(int64_t input, int32_t slot) {
  return within(slot, INCA_GAME_CONTROLLERS) ? &input_of(input)->controllers[slot] : NULL;
}

void inca_game_input_set_controller(int64_t input, int32_t slot, const char *name, bool connected) {
  inca_game_controller *controller = controller_of(input, slot);
  if (!controller) return;
  controller->connected = connected;
  // This is called for every frame, mostly with the name it has.
  if (connected && controller->name && !strcmp(controller->name, name)) return;
  free(controller->name);
  controller->name = connected ? strdup(name) : NULL;
}
bool inca_game_input_connected(int64_t input, int32_t slot) {
  const inca_game_controller *controller = controller_of(input, slot);
  return controller && controller->connected;
}
const char *inca_game_input_name(int64_t input, int32_t slot) {
  const inca_game_controller *controller = controller_of(input, slot);
  return controller && controller->name ? controller->name : "";
}

void inca_game_input_set_button(int64_t input, int32_t slot, int32_t button, bool down) {
  inca_game_controller *controller = controller_of(input, slot);
  if (controller && within(button, INCA_GAME_BUTTONS)) controller->buttons[button] = down;
}
bool inca_game_input_button(int64_t input, int32_t slot, int32_t button) {
  const inca_game_controller *controller = controller_of(input, slot);
  return controller && within(button, INCA_GAME_BUTTONS) && controller->buttons[button];
}

void inca_game_input_set_axis(int64_t input, int32_t slot, int32_t axis, double value) {
  inca_game_controller *controller = controller_of(input, slot);
  if (controller && within(axis, INCA_GAME_AXES)) controller->axes[axis] = value;
}
double inca_game_input_axis(int64_t input, int32_t slot, int32_t axis) {
  const inca_game_controller *controller = controller_of(input, slot);
  return controller && within(axis, INCA_GAME_AXES) ? controller->axes[axis] : 0;
}

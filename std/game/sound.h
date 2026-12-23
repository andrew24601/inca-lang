#include "inca.h"
// A sound, which can play over itself. Safe to use from any thread.
int64_t inca_game_sound_load(const char *path);
// Made of samples from -1 to 1.
int64_t inca_game_sound_new(int32_t sample_rate, const inca_array *samples);
double inca_game_sound_duration(int64_t sound);
// Gets a player ready, so that the sound starts without delay.
bool inca_game_sound_prepare(int64_t sound);
bool inca_game_sound_play(int64_t sound, double volume, double pan);
// Starts it on a queue of its own. Failures are logged.
void inca_game_sound_play_later(int64_t sound, double volume, double pan);
void inca_game_sound_stop(int64_t sound);
bool inca_game_sound_playing(int64_t sound);

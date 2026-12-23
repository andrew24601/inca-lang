#include "font.h"
#include "font_data.inc"

inca_array *inca_game_font_metrics(void) { return inca_array_of(&inca_element_byte, inbuilt_fnt_gz, sizeof inbuilt_fnt_gz); }
inca_array *inca_game_font_pixels(void) { return inca_array_of(&inca_element_byte, inbuilt_alpha4_gz, sizeof inbuilt_alpha4_gz); }

// JSON text to and from serial values.
#pragma once
#include "inca.h"

inca_serial inca_json_parse(const char *text, inca_array *problems);
inca_string *inca_json_format(inca_serial value);

#include "problem.h"
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

// Of any length, as shader compilers have a lot to say.
static _Thread_local char *problem;
const char *inca_game_problem(void) { return problem ? problem : ""; }

bool inca_game_failed(const char *format, ...) {
  va_list values;
  va_start(values, format);
  char *message;
  if (vasprintf(&message, format, values) < 0) message = NULL;
  va_end(values);
  free(problem);
  problem = message;
  return false;
}

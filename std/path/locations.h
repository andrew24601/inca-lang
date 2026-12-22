#include <stdbool.h>
#include <stddef.h>
// NULL means it could not be found.
const char *inca_path_home(void);
const char *inca_path_temp(void);
const char *inca_path_working(void);
const char *inca_path_executable(void);
const char *inca_path_application_base(bool cache);
// These leave a message in inca_path_problem when they fail.
bool inca_path_change(const char *path);
bool inca_path_ensure(const char *path);
const char *inca_path_problem(void);

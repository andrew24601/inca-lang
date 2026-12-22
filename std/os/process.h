#include "inca.h"
const char *inca_os_env(const char *name);
int32_t inca_os_pid(void);
const char *inca_os_platform(void);
const char *inca_os_architecture(void);

// See index.inca. Calls that fail leave a message in inca_process_problem.
int64_t inca_process_spawn(
    const char *command, const inca_array *args, const char *cwd, const inca_array *environment, const inca_array *names,
    int32_t settings, int64_t most, int64_t timeout);
void inca_process_free(int64_t process);
inca_array *inca_process_next(int64_t process, bool from_stderr);
bool inca_process_is_open(int64_t process, bool of_stderr);
bool inca_process_write(int64_t process, const char *value);
bool inca_process_close_stdin(int64_t process);
bool inca_process_is_running(int64_t process);
bool inca_process_wait(int64_t process);
bool inca_process_finish(int64_t process);
int32_t inca_process_exit_code(int64_t process);
inca_array *inca_process_output(int64_t process, bool of_stderr);
bool inca_process_truncated(int64_t process, bool of_stderr);
bool inca_process_terminate(int64_t process, int32_t signal);
const char *inca_process_problem(void);

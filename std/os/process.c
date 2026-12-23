#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "process.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <pthread.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#define INCA_IOS TARGET_OS_IPHONE
#endif

extern char **environ;

const char *inca_os_env(const char *name) { return getenv(name); }
int32_t inca_os_pid(void) { return (int32_t)getpid(); }

const char *inca_os_platform(void) {
#if INCA_IOS
  return "ios";
#elif defined(__APPLE__)
  return "darwin";
#elif defined(__linux__)
  return "linux";
#elif defined(__EMSCRIPTEN__)
  return "wasm";
#else
  return "unknown";
#endif
}

const char *inca_os_architecture(void) {
#if defined(__aarch64__)
  return "arm64";
#elif defined(__x86_64__)
  return "x64";
#elif defined(__arm__)
  return "arm";
#elif defined(__i386__)
  return "x86";
#elif defined(__riscv) && __riscv_xlen == 64
  return "riscv64";
#elif defined(__wasm32__)
  return "wasm32";
#else
  return "unknown";
#endif
}

enum { INHERIT_ENVIRONMENT = 1, WITH_STDIN = 2, MERGE_STDERR = 4, INHERIT_OUTPUT = 8, OWN_GROUP = 16 };

typedef struct process {
  pid_t id;
  bool own_group, exited;
  int32_t exit_code;
  int input;           // -1 once closed, like the outputs
  int output[2];       // stdout, stderr
  inca_array *kept[2]; // what `finish` read from them
  bool truncated[2];
  int64_t most, timeout, started;
} process;

static _Thread_local char problem[1024];
const char *inca_process_problem(void) { return problem; }
static bool failed(const char *what, int error) {
  snprintf(problem, sizeof problem, "%s: %s", what, strerror(error));
  return false;
}
static bool succeeded(void) { return problem[0] = 0, true; }
static process *at(int64_t handle) { return (process *)(intptr_t)handle; }

static int64_t now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return (int64_t)time.tv_sec * 1000000000 + time.tv_nsec;
}
static void pause_briefly(void) { nanosleep(&(struct timespec){.tv_nsec = 1000000}, NULL); }

static void close_end(int *end) {
  if (*end >= 0) close(*end);
  *end = -1;
}

// ---- Starting --------------------------------------------------------------

// Neither end reaches any other program that is started meanwhile, or that
// would keep the pipe open. The child gets its end by a dup2 that undoes this.
static bool open_pipe(int ends[2], const char *what) {
  if (pipe(ends) != 0) {
    ends[0] = ends[1] = -1;
    return failed(what, errno);
  }
  for (int i = 0; i < 2; i++) fcntl(ends[i], F_SETFD, FD_CLOEXEC);
  return true;
}

static bool overridden(const char *entry, const inca_array *names) {
  const char *separator = strchr(entry, '=');
  size_t length = separator ? (size_t)(separator - entry) : strlen(entry);
  for (int32_t i = 0; i < names->length; i++) {
    const inca_string *name = ((inca_string *const *)names->data)[i];
    if ((size_t)name->length == length && memcmp(name->bytes, entry, length) == 0) return true;
  }
  return false;
}

// Held for reading while a program starts, and for writing until new pipes are
// marked, since a program that started in between would keep them open.
static pthread_rwlock_t marking = PTHREAD_RWLOCK_INITIALIZER;

static char *text_at(const inca_array *texts, int32_t index) { return (char *)((inca_string *const *)texts->data)[index]->bytes; }

#if defined(__EMSCRIPTEN__) || INCA_IOS
#define posix_spawnp(...) ENOTSUP  // WebAssembly and iOS cannot start programs
#endif
#if INCA_IOS
#define posix_spawn_file_actions_addchdir_np(...) 0
#endif

static int start(
    pid_t *id, const char *command, char **arguments, char **environment, const char *cwd, int32_t settings,
    int input, int output, int errors) {
  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attributes;
  int error = posix_spawn_file_actions_init(&actions);
  if (error) return error;
  error = posix_spawnattr_init(&attributes);
  if (error) {
    posix_spawn_file_actions_destroy(&actions);
    return error;
  }
  if (output >= 0) error = posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO);
  if (!error && errors >= 0) error = posix_spawn_file_actions_adddup2(&actions, errors, STDERR_FILENO);
  if (!error && input >= 0) error = posix_spawn_file_actions_adddup2(&actions, input, STDIN_FILENO);
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  if (!error && cwd) error = posix_spawn_file_actions_addchdir_np(&actions, cwd);
#pragma GCC diagnostic pop
  if (!error && settings & OWN_GROUP) {
    error = posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP);
    if (!error) error = posix_spawnattr_setpgroup(&attributes, 0);
  }
  if (!error) {
    pthread_rwlock_rdlock(&marking);
    error = posix_spawnp(id, command, &actions, &attributes, arguments, environment);
    pthread_rwlock_unlock(&marking);
  }
  posix_spawnattr_destroy(&attributes);
  posix_spawn_file_actions_destroy(&actions);
  return error;
}

int64_t inca_process_spawn(
    const char *command, const inca_array *args, const char *cwd, const inca_array *environment, const inca_array *names,
    int32_t settings, int64_t most, int64_t timeout) {
  int input[2] = {-1, -1}, output[2] = {-1, -1}, errors[2] = {-1, -1};
  bool captured = !(settings & INHERIT_OUTPUT), separate = captured && !(settings & MERGE_STDERR);
  process *made = NULL;
  bool pipes = captured || settings & WITH_STDIN;
  if (pipes) pthread_rwlock_wrlock(&marking);
  bool opened = !((captured && !open_pipe(output, "Failed to create stdout pipe")) ||
      (separate && !open_pipe(errors, "Failed to create stderr pipe")) ||
      (settings & WITH_STDIN && !open_pipe(input, "Failed to create stdin pipe")));
  if (pipes) pthread_rwlock_unlock(&marking);
  if (!opened) goto done;
#if defined(__APPLE__)
  if (input[1] >= 0) fcntl(input[1], F_SETNOSIGPIPE, 1);
#endif

  size_t inherited = 0;
  while (settings & INHERIT_ENVIRONMENT && environ && environ[inherited]) inherited++;
  char **arguments = calloc((size_t)args->length + 2, sizeof *arguments);
  char **variables = calloc(inherited + (size_t)environment->length + 1, sizeof *variables);
  made = calloc(1, sizeof *made);
  if (!arguments || !variables || !made) abort();
  arguments[0] = (char *)command;
  for (int32_t i = 0; i < args->length; i++) arguments[i + 1] = text_at(args, i);
  size_t count = 0;
  for (size_t i = 0; i < inherited; i++) if (!overridden(environ[i], names)) variables[count++] = environ[i];
  for (int32_t i = 0; i < environment->length; i++) variables[count++] = text_at(environment, i);

  *made = (process){
      .own_group = settings & OWN_GROUP, .exit_code = -1, .input = -1, .output = {-1, -1},
      .most = most, .timeout = timeout, .started = now()};
  int error = start(&made->id, command, arguments, variables, cwd, settings, input[0], output[1], separate ? errors[1] : output[1]);
  free(arguments);
  free(variables);
  if (error) {
    failed("Failed to spawn process", error);
    free(made);
    made = NULL;
    goto done;
  }
  made->input = input[1];
  made->output[0] = output[0];
  made->output[1] = errors[0];
  input[1] = output[0] = errors[0] = -1;
  succeeded();

done:
  for (int i = 0; i < 2; i++) {
    close_end(&input[i]);
    close_end(&output[i]);
    close_end(&errors[i]);
  }
  return (int64_t)(intptr_t)made;
}

// ---- Ending ----------------------------------------------------------------

// Whether the process has ended, waiting for that if asked to.
static bool reap(process *p, bool wait) {
  if (p->exited) return true;
  int status;
  pid_t id;
  do id = waitpid(p->id, &status, wait ? 0 : WNOHANG); while (id < 0 && errno == EINTR);
  if (id != p->id) return false;
  p->exited = true;
  p->exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : WIFSIGNALED(status) ? 128 + WTERMSIG(status) : -1;
  return true;
}

static bool is_late(const process *p) { return p->timeout >= 0 && now() - p->started >= p->timeout; }

static bool stop_late(process *p) {
  pid_t target = p->own_group ? -p->id : p->id;
  kill(target, SIGTERM);
  for (int i = 0; i < 100 && !reap(p, false); i++) pause_briefly();
  if (!p->exited) {
    kill(target, SIGKILL);
    reap(p, true);
  }
  close_end(&p->output[0]);
  close_end(&p->output[1]);
  snprintf(problem, sizeof problem, "Process timed out after %lld ns", (long long)p->timeout);
  return false;
}

bool inca_process_wait(int64_t handle) {
  process *p = at(handle);
  if (p->timeout < 0) return reap(p, true) ? succeeded() : failed("Failed waiting for process", errno);
  while (!reap(p, false)) {
    if (is_late(p)) return stop_late(p);
    pause_briefly();
  }
  return succeeded();
}

bool inca_process_is_running(int64_t handle) { return !reap(at(handle), false) && kill(at(handle)->id, 0) == 0; }
int32_t inca_process_exit_code(int64_t handle) { return at(handle)->exit_code; }

bool inca_process_terminate(int64_t handle, int32_t number) {
  process *p = at(handle);
  if (p->exited) {
    snprintf(problem, sizeof problem, "Process is not running");
    return false;
  }
  return kill(p->id, number) == 0 ? succeeded() : failed("Failed to signal process", errno);
}

void inca_process_free(int64_t handle) {
  process *p = at(handle);
  close_end(&p->input);
  for (int i = 0; i < 2; i++) {
    close_end(&p->output[i]);
    if (p->kept[i]) INCA_RELEASE(p->kept[i]);
  }
  reap(p, false);
  free(p);
}

// ---- Input and output ------------------------------------------------------

bool inca_process_is_open(int64_t handle, bool of_stderr) { return at(handle)->output[of_stderr] >= 0; }

inca_array *inca_process_next(int64_t handle, bool from_stderr) {
  int *from = &at(handle)->output[from_stderr];
  succeeded();
  if (*from < 0) return NULL;
  inca_array *chunk = inca_array_new(&inca_element_byte, 4096);
  ssize_t count;
  do count = read(*from, chunk->data, 4096); while (count < 0 && errno == EINTR);
  if (count > 0) {
    chunk->length = (int32_t)count;
    return chunk;
  }
  if (count < 0) failed(from_stderr ? "Failed to read stderr" : "Failed to read stdout", errno);
  close_end(from);
  INCA_RELEASE(chunk);
  return NULL;
}

bool inca_process_write(int64_t handle, const char *value) {
  process *p = at(handle);
  if (p->input < 0) {
    snprintf(problem, sizeof problem, "Stdin is not open for this process");
    return false;
  }
  size_t left = (size_t)INCA_STRING_OF(value)->length;
  int error = 0;
#if !defined(__APPLE__)
  // Without this, writing to a program that has stopped reading ends this one.
  sigset_t pipe_signal, before;
  sigemptyset(&pipe_signal);
  sigaddset(&pipe_signal, SIGPIPE);
  pthread_sigmask(SIG_BLOCK, &pipe_signal, &before);
#endif
  while (left > 0 && !error) {
    ssize_t count = write(p->input, value, left);
    if (count < 0) error = errno == EINTR ? 0 : errno;
    else value += count, left -= (size_t)count;
  }
#if !defined(__APPLE__)
  if (error == EPIPE && !sigismember(&before, SIGPIPE)) sigtimedwait(&pipe_signal, NULL, &(struct timespec){0});
  pthread_sigmask(SIG_SETMASK, &before, NULL);
#endif
  if (error != EPIPE) return error ? failed("Failed to write to stdin", error) : succeeded();
  snprintf(problem, sizeof problem, "Cannot write to stdin: process closed the pipe");
  return false;
}

bool inca_process_close_stdin(int64_t handle) {
  int input = at(handle)->input;
  at(handle)->input = -1;
  return input < 0 || close(input) == 0 ? succeeded() : failed("Failed to close stdin", errno);
}

// Reads what has arrived on one output.
static bool collect(process *p, int which) {
  char buffer[65536];
  while (p->output[which] >= 0) {
    ssize_t count = read(p->output[which], buffer, sizeof buffer);
    if (count == 0) close_end(&p->output[which]);
    else if (count < 0 && errno != EINTR) {
      return errno == EAGAIN || errno == EWOULDBLOCK || failed(which ? "Failed to read stderr" : "Failed to read stdout", errno);
    } else if (count > 0) {
      inca_array *kept = p->kept[which];
      int64_t limit = p->most >= 0 && p->most < INT32_MAX ? p->most : INT32_MAX, keep = limit - kept->length;
      if (keep < count) p->truncated[which] = true;
      else keep = count;
      if (keep == 0) continue;
      int64_t needed = kept->length + keep, doubled = (int64_t)kept->capacity * 2;
      if (needed > kept->capacity) inca_array_reserve(kept, (int32_t)(doubled > needed && doubled <= INT32_MAX ? doubled : needed));
      memcpy((char *)kept->data + kept->length, buffer, (size_t)keep);
      kept->length = (int32_t)needed;
    }
  }
  return true;
}

bool inca_process_finish(int64_t handle) {
  process *p = at(handle);
  for (int i = 0; i < 2; i++) {
    p->kept[i] = inca_array_new(&inca_element_byte, 0);
    if (p->output[i] >= 0) fcntl(p->output[i], F_SETFL, fcntl(p->output[i], F_GETFL) | O_NONBLOCK);
  }
  close_end(&p->input);
  while (p->output[0] >= 0 || p->output[1] >= 0) {
    if (!collect(p, 0) || !collect(p, 1)) return false;
    struct pollfd ends[2];
    nfds_t count = 0;
    for (int i = 0; i < 2; i++) if (p->output[i] >= 0) ends[count++] = (struct pollfd){.fd = p->output[i], .events = POLLIN};
    if (count == 0) break;
    int wait = -1;
    if (p->timeout >= 0) {
      if (is_late(p)) return stop_late(p);
      int64_t left = (p->timeout - (now() - p->started)) / 1000000 + 1;
      wait = left > INT32_MAX ? INT32_MAX : left < 0 ? 0 : (int)left;
    }
    if (poll(ends, count, wait) < 0 && errno != EINTR) return failed("Failed polling process output", errno);
  }
  return inca_process_wait(handle);
}

inca_array *inca_process_output(int64_t handle, bool of_stderr) {
  inca_array *kept = at(handle)->kept[of_stderr];
  at(handle)->kept[of_stderr] = NULL;
  return kept;
}
bool inca_process_truncated(int64_t handle, bool of_stderr) { return at(handle)->truncated[of_stderr]; }

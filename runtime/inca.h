// Inca runtime interface. Included first by every generated header.
#ifndef INCA_H
#define INCA_H

// Otherwise -std=c11 hides what is not standard C, also from imported headers.
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <setjmp.h>
#include <stdint.h>
#include <string.h>

// ---- Objects ---------------------------------------------------------------

typedef struct inca_type {
  const char *name;
  // Releases everything the object owns; the runtime frees the object itself.
  void (*drop)(void *object);
} inca_type;

// Every class instance starts with this header; fields follow at offset 16.
typedef struct inca_object {
  const inca_type *type;
  uint64_t refs;
} inca_object;

_Static_assert(sizeof(inca_object) == 16, "object header size is part of every layout");

// Set in `refs` for static data such as string literals, which is never freed.
#define INCA_IMMORTAL ((uint64_t)1 << 63)
// Set in `refs` while a weak reference to the object exists.
#define INCA_WATCHED ((uint64_t)1 << 62)
#define INCA_COUNT (INCA_WATCHED - 1)

void *inca_new(const inca_type *type, size_t size);
void inca_destroy(inca_object *object);

// Threads share objects that do not change, but counting them does change
// `refs`, so that is atomic. The builtins also work in C++, unlike _Atomic.
// Letting go publishes what this thread did to the object, and whoever is last
// sees all of it before destroying the object.
static inline bool inca_is_immortal(const inca_object *object) {
  return __atomic_load_n(&object->refs, __ATOMIC_RELAXED) & INCA_IMMORTAL;
}
static inline void inca_retain_present(const void *pointer) {
  inca_object *object = (inca_object *)pointer;
  if (!inca_is_immortal(object)) __atomic_fetch_add(&object->refs, 1, __ATOMIC_RELAXED);
}
static inline void inca_release_present(const void *pointer) {
  inca_object *object = (inca_object *)pointer;
  if (!inca_is_immortal(object) && (__atomic_sub_fetch(&object->refs, 1, __ATOMIC_ACQ_REL) & INCA_COUNT) == 0) inca_destroy(object);
}

// These two accept NULL.
static inline void inca_retain(const void *pointer) { if (pointer) inca_retain_present(pointer); }
static inline void inca_release(const void *pointer) { if (pointer) inca_release_present(pointer); }

// Generated code must use these macros and never touch `refs` directly, so the
// counting strategy can change without changing the emitter. The second pair is
// for a reference that cannot be NULL, because its type has no `none`.
#define INCA_RETAIN(object) inca_retain(object)
#define INCA_RELEASE(object) inca_release(object)
#define INCA_RETAIN_PRESENT(object) inca_retain_present(object)
#define INCA_RELEASE_PRESENT(object) inca_release_present(object)

_Noreturn void inca_panic(const char *file, int32_t line, const char *message);

// Refers to an object without keeping it alive. All weak references to one
// object share one of these; NULL means none was ever given.
typedef struct inca_weak {
  inca_object object;
  inca_object *target;
  struct inca_weak *next;
} inca_weak;

inca_weak *inca_weak_of(void *target);
// An owned reference, or NULL when absent or gone.
void *inca_weak_get(const inca_weak *weak);

// ---- Strings ---------------------------------------------------------------

typedef struct inca_string {
  inca_object object;
  int64_t length;
  int64_t capacity;
  char bytes[];
} inca_string;

extern const inca_type inca_string_type;

// Defines a static string. The byte count includes the terminating zero.
#define INCA_LITERAL(name, count, text) \
  static struct { inca_object object; int64_t length; int64_t capacity; char bytes[count]; } name = \
    {{&inca_string_type, INCA_IMMORTAL}, (count) - 1, (count) - 1, text}
#define INCA_TEXT(name) ((inca_string *)&(name))

// Where a panic goes instead of ending the program. Objects held by the calls
// it abandons are never freed.
typedef struct inca_catcher {
  jmp_buf jump;
  struct inca_catcher *outer;
  int drop_depth;
  inca_string *message;
} inca_catcher;
void inca_catch(inca_catcher *catcher);
// Has a stack overflow on this thread say so. Called when a thread starts.
void inca_watch_stack(void);
void inca_uncatch(inca_catcher *catcher);
#define INCA_CATCH(catcher) (inca_catch(catcher), setjmp((catcher)->jump) == 0)

_Noreturn void inca_panic_text(const char *file, int32_t line, const char *prefix, const inca_string *message);

// Unless noted, functions borrow their arguments and return an owned result.
inca_string *inca_concat(int32_t count, const inca_string *const *parts);
// Takes ownership of `target`, and extends it in place when it is unshared.
inca_string *inca_append(inca_string *target, const inca_string *more);
bool inca_equal(const inca_string *a, const inca_string *b);
int32_t inca_compare(const inca_string *a, const inca_string *b);
uint32_t inca_char_at(const inca_string *s, int32_t index, const char *file, int32_t line);
int32_t inca_index_of(const inca_string *s, const inca_string *search);
bool inca_contains(const inca_string *s, const inca_string *search);
bool inca_starts_with(const inca_string *s, const inca_string *prefix);
bool inca_ends_with(const inca_string *s, const inca_string *suffix);
inca_string *inca_substring(const inca_string *s, int32_t start, int32_t end);
inca_string *inca_replace(const inca_string *s, const inca_string *from, const inca_string *to);
inca_string *inca_replace_all(const inca_string *s, const inca_string *from, const inca_string *to);
inca_string *inca_trim(const inca_string *s);
inca_string *inca_trim_start(const inca_string *s);
inca_string *inca_trim_end(const inca_string *s);
inca_string *inca_trim_end_char(const inca_string *s, uint32_t fill);
inca_string *inca_upper(const inca_string *s);
inca_string *inca_lower(const inca_string *s);
inca_string *inca_repeat(const inca_string *s, int32_t count, const char *file, int32_t line);
inca_string *inca_pad_start(const inca_string *s, int32_t length, uint32_t fill);
inca_string *inca_pad_end(const inca_string *s, int32_t length, uint32_t fill);

inca_string *inca_text_bool(bool value);
inca_string *inca_text_int(int32_t value);
inca_string *inca_text_long(int64_t value);
inca_string *inca_text_float(float value);
inca_string *inca_text_double(double value);
inca_string *inca_text_char(uint32_t value);
inca_string *inca_text_none(void);

// Copies a C string; NULL gives NULL.
inca_string *inca_text_from(const char *bytes);
// Copies `length` bytes, which may include zeros.
inca_string *inca_text_sized(const void *bytes, int64_t length);
// The string that text lent to a C function belongs to, for its length.
#define INCA_STRING_OF(text) ((const inca_string *)((text) - offsetof(inca_string, bytes)))
// What an imported function returned: its own C text is copied, and an
// inca_string is taken over.
static inline inca_string *inca_text_taken(inca_string *text) { return text; }
#define INCA_RETURNED_TEXT(value) _Generic((value), inca_string *: inca_text_taken, default: inca_text_from)(value)
inca_string *inca_text_string(const inca_string *value);
// Takes ownership of `inner`; NULL means no payload.
inca_string *inca_text_arm(const char *arm, inca_string *inner);

void inca_println(const inca_string *text);

// ---- Arrays ----------------------------------------------------------------

// How to handle one stored element. NULL functions mean plain bytes.
typedef struct inca_element {
  size_t size;
  void (*retain)(const void *element);
  void (*release)(const void *element);
  bool (*equal)(const void *a, const void *b);
  inca_string *(*text)(const void *element);
  // NULL means the bytes decide, as for equality.
  uint64_t (*hash)(const void *element);
  // The same for the same type in every module, unlike this address.
  uint64_t id;
  // Whether a mixed union keeps the value in a separate object.
  bool boxed;
} inca_element;

enum {
  INCA_ID_BOOL = 1, INCA_ID_BYTE, INCA_ID_INT, INCA_ID_LONG, INCA_ID_FLOAT, INCA_ID_DOUBLE, INCA_ID_CHAR, INCA_ID_STRING,
  INCA_ID_ARRAY, INCA_ID_MAP, INCA_ID_ANY,
  // Any class instance; its own header says which class.
  INCA_ID_OBJECT,
  // What a SerialValue holds besides scalars.
  INCA_ID_SERIAL_ARRAY, INCA_ID_SERIAL_BYTES, INCA_ID_SERIAL_OBJECT,
  INCA_ID_SERIAL,
};

uint64_t inca_hash_bytes(const void *bytes, size_t size);
static inline uint64_t inca_hash_mix(uint64_t a, uint64_t b) { return (a ^ b) * UINT64_C(0x9e3779b97f4a7c15) + (a >> 29); }
uint64_t inca_hash_string(const void *element);
// For elements that are one counted pointer.
void inca_retain_at(const void *element);
void inca_release_at(const void *element);
inca_string *inca_array_text_at(const void *element);
inca_string *inca_map_text_at(const void *element);

typedef struct inca_array {
  inca_object object;
  const inca_element *element;
  void *data;
  int32_t length;
  int32_t capacity;
} inca_array;

extern const inca_element inca_element_bool, inca_element_byte, inca_element_int, inca_element_long, inca_element_float,
    inca_element_double, inca_element_char, inca_element_string, inca_element_array, inca_element_object, inca_element_map,
    inca_element_any;

inca_array *inca_array_new(const inca_element *element, int32_t capacity);
// Copies constants, whose counts never need adjusting.
inca_array *inca_array_of(const inca_element *element, const void *values, int32_t count);
// Moves the bytes at `value` into the array, which then owns them.
void inca_array_push(inca_array *array, const void *value);
// Moves the last element out to `value`; false when empty.
bool inca_array_pop(inca_array *array, void *value);
void inca_array_reserve(inca_array *array, int32_t capacity);
inca_array *inca_array_slice(const inca_array *array, int32_t start, int32_t end);
inca_array *inca_array_drain(inca_array *array);
// Keeps the capacity.
void inca_array_clear(inca_array *array);
// Adds copies of what `values` holds, which may be the array itself.
void inca_array_push_all(inca_array *array, const inca_array *values);
// Takes over the value. An index equal to the length adds it at the end.
void inca_array_insert(inca_array *array, int32_t index, const void *value, const char *file, int32_t line);
// Hands the element over to `value`.
void inca_array_remove(inca_array *array, int32_t index, void *value, const char *file, int32_t line);
int32_t inca_array_index_of(const inca_array *array, const void *value);
inca_string *inca_array_text(const inca_array *array);
inca_array *inca_split(const inca_string *s, const inca_string *separator);

_Noreturn void inca_panic_index(int32_t index, const char *file, int32_t line);
static inline int32_t inca_index(const inca_array *array, int32_t index, const char *file, int32_t line) {
  if ((uint32_t)index >= (uint32_t)array->length) inca_panic_index(index, file, line);
  return index;
}

// The address of an element.
static inline void *inca_at(const inca_array *array, size_t size, int32_t index, const char *file, int32_t line) {
  return (char *)array->data + (size_t)inca_index(array, index, file, line) * size;
}

// ---- Functions -------------------------------------------------------------

// Captured values follow this. `call` really takes the function itself and
// then the arguments; callers cast it to the type the checker gave it.
typedef struct inca_function {
  inca_object object;
  void (*call)(void);
} inca_function;

// ---- Work on other threads ---

// Runs a function without parameters on another thread, soon.
int64_t inca_work_start(inca_function *function);
// Returns once it has run, and lets go of it at some later time.
void inca_work_finish(int64_t work);
void inca_work_forget(int64_t work);
// Has the main thread call a function once the work has run.
void inca_work_then(int64_t work, inca_function *function);
// Called when main() has returned. Sees to every inca_work_then, drops work
// that has not begun, and ends the program here if some is still running.
void inca_work_quit(int status);

// A function of the main thread, which takes one inca_object *. Any thread may post
// objects for it, and let go of it. Only the main thread touches the function.
int64_t inca_main_keep(inca_function *function);
void inca_main_post(int64_t handler, void *object);
void inca_main_drop(int64_t handler);
// Says that something other than work, such as a connection, will post calls
// (1), or no longer will (-1). The event loop waits for it.
void inca_main_outside(int32_t change);
// Makes the calls that wait now, and returns how many there were.
int32_t inca_main_run(void);
// Whether calls wait, or will once some work has run or from outside.
bool inca_main_expects(void);
// Returns when a call waits, or after a time at the latest. Without a time
// (-1) it returns false if nothing is left that could post one.
bool inca_main_wait(int64_t nanos);
// Runs all work that has not begun and makes all calls that wait, also those
// they lead to. For a library in WebAssembly, which has no event loop.
void inca_main_settle(void);
// Called on any thread when the first call begins to wait.
void inca_main_notify(void (*notify)(void));

extern const inca_type inca_function_type;

// Sorts in place and keeps the order of equal elements.
void inca_array_sort(inca_array *array, inca_function *function, int32_t (*compare)(inca_function *, const void *, const void *));

// ---- Mixed unions ----------------------------------------------------------

typedef struct inca_any {
  const inca_element *type;
  union {
    uint64_t bits;
    void *pointer;
  } payload;
} inca_any;

typedef struct inca_box {
  inca_object object;
  const inca_element *element;
  // Aligned for any value, also after a 32-bit pointer.
  __attribute__((aligned(8))) char bytes[];
} inca_box;

// Moves the bytes at `value` into a union, which then owns them.
inca_any inca_any_of(const inca_element *type, const void *value);
#define INCA_UNBOX(any) ((void *)((inca_box *)(any).payload.pointer)->bytes)
void inca_any_retain(inca_any any);
void inca_any_release(inca_any any);
bool inca_any_equal(inca_any a, inca_any b);
uint64_t inca_any_hash(inca_any any);
inca_string *inca_any_text(inca_any any);

// ---- Maps and sets ---------------------------------------------------------

// Entries stay in insertion order; `index` finds them by hash. An entry is its
// hash (0 once deleted), then the key, then the value.
typedef struct inca_map {
  inca_object object;
  const inca_element *key;
  // NULL for a set.
  const inca_element *value;
  char *entries;
  int32_t *index;
  // Entries present, entry slots in use, and entry slots allocated.
  int32_t length;
  int32_t used;
  int32_t capacity;
} inca_map;

inca_map *inca_map_new(const inca_element *key, const inca_element *value, int32_t capacity);
// The value stored for a key, or for a set the key itself; NULL when missing.
void *inca_map_find(const inca_map *map, const void *key);
void *inca_map_at(const inca_map *map, const void *key, const char *file, int32_t line);
// Moves both in. On return `value` holds nothing that is owned.
void inca_map_put(inca_map *map, void *key, void *value);
void inca_map_delete(inca_map *map, const void *key);
inca_array *inca_map_keys(const inca_map *map);
inca_array *inca_map_values(const inca_map *map);
inca_map *inca_map_clone(const inca_map *map);
inca_map *inca_map_drain(inca_map *map);
// Keeps the capacity.
void inca_map_clear(inca_map *map);
inca_string *inca_map_text(const inca_map *map);
// For loops: the key and value in a slot, or NULL for a deleted entry.
void *inca_map_key(const inca_map *map, int32_t slot);
void *inca_map_value(const inca_map *map, int32_t slot);

// ---- JSON-shaped values ----------------------------------------------------

// A SerialValue; without a value it is none, JSON's null. The compiler's name
// for this form comes first.
typedef struct inca_optional_4inca_any_6 {
  bool has;
  inca_any value;
} inca_serial;
extern const inca_element inca_element_serial;

// These take over what they are given.
inca_serial inca_serial_text(inca_string *text);
inca_serial inca_serial_array(inca_array *values);
inca_serial inca_serial_object(inca_map *values);
static inline inca_serial inca_serial_scalar(const inca_element *type, const void *value) { return (inca_serial){true, inca_any_of(type, value)}; }

// Whether the value is a number that is a `type`: 'b'yte, 'i'nt and 'l'ong
// take whole numbers in their range, and 'f'loat and 'd'ouble any number.
bool inca_serial_holds(inca_any any, char type);
// Only for values that hold such a number.
int64_t inca_serial_long(inca_any any);
double inca_serial_double(inca_any any);

// What generated decoders accept. The first few mean that kind of JSON value
// exactly. The rest are scalars of the language, which a lenient decoder also
// reads from other kinds.
enum {
  INCA_JSON_NULL = 1, INCA_JSON_BOOLEAN = 2, INCA_JSON_NUMBER = 4, INCA_JSON_STRING = 8, INCA_JSON_ARRAY = 16, INCA_JSON_OBJECT = 32,
  INCA_JSON_WHOLE = 64,
  INCA_JSON_AS_BOOL = 128, INCA_JSON_AS_BYTE = 256, INCA_JSON_AS_INT = 512, INCA_JSON_AS_LONG = 1024, INCA_JSON_AS_REAL = 2048,
  INCA_JSON_AS_CHAR = 4096, INCA_JSON_AS_STRING = 8192,
};
bool inca_json_fits(inca_serial json, int32_t kinds, bool lenient);
// "null", "boolean", "number", "string", "array" or "object".
inca_string *inca_json_kind(inca_serial json);
// Read what fits.
bool inca_json_bool(inca_serial json);
int64_t inca_json_long(inca_serial json);
double inca_json_real(inca_serial json);
uint32_t inca_json_char(inca_serial json);
inca_string *inca_json_string(inca_serial json);

// Strings, arrays, maps and sets all have a `length`.
#define INCA_LENGTH(value) ((value)->length)

// `lower` up to but not including `upper`.
typedef struct inca_range {
  int32_t lower;
  int32_t upper;
} inca_range;

// Whether a construction set the field with this slot id.
#define INCA_GIVEN(given, words, slot) ((slot) / 64 < (words) && ((given)[(slot) / 64] >> ((slot) % 64) & 1))

// Begins the C code of a module. Its programmer never sees that, so Clang has
// nothing to say about what Inca defines: a constant that overflows wraps, one
// near zero is zero, and a value may be compared with itself.
#ifdef __clang__
#define INCA_GENERATED \
  _Pragma("clang diagnostic ignored \"-Wtautological-compare\"") \
  _Pragma("clang diagnostic ignored \"-Winteger-overflow\"") \
  _Pragma("clang diagnostic ignored \"-Wliteral-range\"")
#else
#define INCA_GENERATED
#endif

// ---- Integers --------------------------------------------------------------

// C does not define these for NaN, which gives 0 here, or for what does not
// fit, which gives the nearest value that does. 2^31 and 2^63 are exact.
static inline int32_t inca_double_to_int(double value) {
  if (value != value) return 0;
  return value >= 2147483648.0 ? INT32_MAX : value <= -2147483648.0 ? INT32_MIN : (int32_t)value;
}
static inline int64_t inca_double_to_long(double value) {
  if (value != value) return 0;
  return value >= 9223372036854775808.0 ? INT64_MAX : value <= -9223372036854775808.0 ? INT64_MIN : (int64_t)value;
}
// Keeps the low bits, as from an int.
static inline uint8_t inca_double_to_byte(double value) { return (uint8_t)inca_double_to_int(value); }

static inline int32_t inca_div_int(int32_t a, int32_t b, const char *file, int32_t line) {
  if (b == 0) inca_panic(file, line, "Division by zero");
  return b == -1 ? (int32_t)(0u - (uint32_t)a) : a / b;
}
static inline int32_t inca_rem_int(int32_t a, int32_t b, const char *file, int32_t line) {
  if (b == 0) inca_panic(file, line, "Division by zero");
  return b == -1 ? 0 : a % b;
}
static inline int64_t inca_div_long(int64_t a, int64_t b, const char *file, int32_t line) {
  if (b == 0) inca_panic(file, line, "Division by zero");
  return b == -1 ? (int64_t)(0u - (uint64_t)a) : a / b;
}
static inline int64_t inca_rem_long(int64_t a, int64_t b, const char *file, int32_t line) {
  if (b == 0) inca_panic(file, line, "Division by zero");
  return b == -1 ? 0 : a % b;
}

// Whether a number survives conversion. Targets: b byte, i int, l long,
// f float, d double.
bool inca_long_fits(int64_t value, char target);
bool inca_double_fits(double value, char target);

// ---- WebAssembly -----------------------------------------------------------

#ifdef __EMSCRIPTEN__
// Declares a C function that JavaScript provides, under this name in what is
// given to the library's `load`:
//   INCA_HOST(showMessage) void show_message(const char *text);
#define INCA_HOST(name) __attribute__((import_module("host"), import_name("inca_host_" #name)))
// The same for a function that may return a promise. Inca code waits for it
// without holding up JavaScript, and goes on with what it promised.
#define INCA_HOST_ASYNC(name) __attribute__((import_module("host"), import_name("inca_wait_" #name)))
// Calls an exported function, which takes and returns JSON. The result begins
// with "=", or with "!" and the message of a panic; the caller frees it.
char *inca_library_call(inca_string *(*function)(inca_string *), const char *json);
// Sets up the library. NULL, or the message of a panic as above.
char *inca_library_start(void (*start)(void));
#endif

// ---- Program entry ---------------------------------------------------------

inca_array *inca_arguments(int count, char **values);
// Reports objects still alive when INCA_CHECK_LEAKS is set, and fails if there
// are any. After a caught panic, which abandons some, it only says so.
int inca_finish(int status);
// On iOS, main() calls this to run the program. C code that defines it can
// start UIKit first, and run the program from there.
int inca_run_program(int count, char **values, int (*run)(int, char **));

#endif

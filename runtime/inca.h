// Inca runtime interface. Included first by every generated header.
#ifndef INCA_H
#define INCA_H

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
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

void *inca_new(const inca_type *type, size_t size);
void inca_destroy(inca_object *object);
extern int64_t inca_live_objects;

static inline void inca_retain(const void *pointer) {
  inca_object *object = (inca_object *)pointer;
  if (object && !(object->refs & INCA_IMMORTAL)) object->refs++;
}

static inline void inca_release(const void *pointer) {
  inca_object *object = (inca_object *)pointer;
  if (object && !(object->refs & INCA_IMMORTAL) && --object->refs == 0) inca_destroy(object);
}

// Generated code must use these macros and never touch `refs` directly, so the
// counting strategy can change without changing the emitter.
#define INCA_RETAIN(object) inca_retain(object)
#define INCA_RELEASE(object) inca_release(object)

_Noreturn void inca_panic(const char *file, int32_t line, const char *message);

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
inca_string *inca_repeat(const inca_string *s, int32_t count);
inca_string *inca_pad_start(const inca_string *s, int32_t length, uint32_t fill);
inca_string *inca_pad_end(const inca_string *s, int32_t length, uint32_t fill);

inca_string *inca_text_bool(bool value);
inca_string *inca_text_int(int32_t value);
inca_string *inca_text_long(int64_t value);
inca_string *inca_text_float(float value);
inca_string *inca_text_double(double value);
inca_string *inca_text_char(uint32_t value);
inca_string *inca_text_none(void);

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
} inca_element;

typedef struct inca_array {
  inca_object object;
  const inca_element *element;
  void *data;
  int32_t length;
  int32_t capacity;
} inca_array;

extern const inca_element inca_element_bool, inca_element_byte, inca_element_int, inca_element_long, inca_element_float,
    inca_element_double, inca_element_char, inca_element_string, inca_element_array, inca_element_object;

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

// Strings and arrays both have a `length`.
#define INCA_LENGTH(value) ((value)->length)

// `lower` up to but not including `upper`.
typedef struct inca_range {
  int32_t lower;
  int32_t upper;
} inca_range;

// Whether a construction set the field with this slot id.
#define INCA_GIVEN(given, words, slot) ((slot) / 64 < (words) && ((given)[(slot) / 64] >> ((slot) % 64) & 1))

// ---- Integers --------------------------------------------------------------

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

// ---- Program entry ---------------------------------------------------------

inca_array *inca_arguments(int count, char **values);
// Reports objects still alive when INCA_CHECK_LEAKS is set.
int inca_finish(int status);

#endif

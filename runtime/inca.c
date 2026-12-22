// Inca runtime library. Single threaded; see spec/differences.md.

#include "inca.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>

// ---- Objects ---------------------------------------------------------------

int64_t inca_live_objects = 0;

static void *checked_alloc(void *memory) {
  if (!memory) {
    fputs("panic: out of memory\n", stderr);
    abort();
  }
  return memory;
}

void *inca_new(const inca_type *type, size_t size) {
  inca_object *object = checked_alloc(calloc(1, size));
  object->type = type;
  object->refs = 1;
  inca_live_objects++;
  return object;
}

// Dropping a long linked list recurses once per node. Past this depth, objects
// wait on a list (threaded through `refs`) and the outermost call frees them.
enum { MAX_DROP_DEPTH = 500 };
static int drop_depth = 0;
static inca_object *waiting = NULL;

static void destroy_now(inca_object *object) {
  if (object->type->drop) object->type->drop(object);
  inca_live_objects--;
  free(object);
}

void inca_destroy(inca_object *object) {
  if (drop_depth >= MAX_DROP_DEPTH) {
    object->refs = (uint64_t)(uintptr_t)waiting;
    waiting = object;
    return;
  }
  drop_depth++;
  destroy_now(object);
  if (drop_depth == 1) {
    while (waiting) {
      inca_object *next = waiting;
      waiting = (inca_object *)(uintptr_t)next->refs;
      destroy_now(next);
    }
  }
  drop_depth--;
}

_Noreturn void inca_panic(const char *file, int32_t line, const char *message) {
  fflush(stdout);
  fprintf(stderr, "panic: %s:%d: %s\n", file, line, message);
  abort();
}

_Noreturn void inca_panic_text(const char *file, int32_t line, const char *prefix, const inca_string *message) {
  fflush(stdout);
  fprintf(stderr, "panic: %s:%d: %s%.*s\n", file, line, prefix, (int)message->length, message->bytes);
  abort();
}

// ---- Strings ---------------------------------------------------------------

const inca_type inca_string_type = {"string", NULL};

static inca_string *new_string(const char *bytes, int64_t length) {
  inca_string *s = inca_new(&inca_string_type, sizeof(inca_string) + (size_t)length + 1);
  s->length = s->capacity = length;
  if (length) memcpy(s->bytes, bytes, (size_t)length);
  return s;
}

static inca_string *shared(const inca_string *s) {
  inca_retain(s);
  return (inca_string *)s;
}

inca_string *inca_concat(int32_t count, const inca_string *const *parts) {
  int64_t length = 0;
  for (int32_t i = 0; i < count; i++) length += parts[i]->length;
  inca_string *s = inca_new(&inca_string_type, sizeof(inca_string) + (size_t)length + 1);
  s->length = s->capacity = length;
  char *at = s->bytes;
  for (int32_t i = 0; i < count; i++) {
    memcpy(at, parts[i]->bytes, (size_t)parts[i]->length);
    at += parts[i]->length;
  }
  return s;
}

inca_string *inca_append(inca_string *target, const inca_string *more) {
  int64_t length = target->length + more->length;
  int64_t added = more->length;
  // Also correct for `s += s`: with one owner, `more` is `target` itself.
  bool itself = target == more;
  if (target->object.refs != 1 || length > target->capacity) {
    int64_t capacity = length > target->capacity * 2 ? length : target->capacity * 2;
    inca_string *grown = inca_new(&inca_string_type, sizeof(inca_string) + (size_t)capacity + 1);
    grown->capacity = capacity;
    memcpy(grown->bytes, target->bytes, (size_t)target->length);
    grown->length = target->length;
    memcpy(grown->bytes + grown->length, more->bytes, (size_t)added);
    inca_release(target);
    target = grown;
  } else {
    memcpy(target->bytes + target->length, itself ? target->bytes : more->bytes, (size_t)added);
  }
  target->length = length;
  target->bytes[length] = 0;
  return target;
}

bool inca_equal(const inca_string *a, const inca_string *b) {
  return a == b || (a->length == b->length && memcmp(a->bytes, b->bytes, (size_t)a->length) == 0);
}

int32_t inca_compare(const inca_string *a, const inca_string *b) {
  int64_t shorter = a->length < b->length ? a->length : b->length;
  int order = memcmp(a->bytes, b->bytes, (size_t)shorter);
  if (order) return order < 0 ? -1 : 1;
  return a->length == b->length ? 0 : a->length < b->length ? -1 : 1;
}

uint32_t inca_char_at(const inca_string *s, int32_t index, const char *file, int32_t line) {
  if (index < 0 || index >= s->length) inca_panic_index(index, file, line);
  return (unsigned char)s->bytes[index];
}

static int64_t find_from(const inca_string *s, const inca_string *search, int64_t start) {
  for (int64_t i = start; i + search->length <= s->length; i++) {
    if (memcmp(s->bytes + i, search->bytes, (size_t)search->length) == 0) return i;
  }
  return -1;
}

int32_t inca_index_of(const inca_string *s, const inca_string *search) { return (int32_t)find_from(s, search, 0); }
bool inca_contains(const inca_string *s, const inca_string *search) { return find_from(s, search, 0) >= 0; }

bool inca_starts_with(const inca_string *s, const inca_string *prefix) {
  return s->length >= prefix->length && memcmp(s->bytes, prefix->bytes, (size_t)prefix->length) == 0;
}

bool inca_ends_with(const inca_string *s, const inca_string *suffix) {
  return s->length >= suffix->length &&
         memcmp(s->bytes + s->length - suffix->length, suffix->bytes, (size_t)suffix->length) == 0;
}

inca_string *inca_substring(const inca_string *s, int32_t start, int32_t end) {
  if (start < 0) start = 0;
  if (end > s->length) end = (int32_t)s->length;
  if (start == 0 && end == s->length) return shared(s);
  return start >= end ? new_string("", 0) : new_string(s->bytes + start, end - start);
}

inca_string *inca_replace(const inca_string *s, const inca_string *from, const inca_string *to) {
  int64_t at = from->length ? find_from(s, from, 0) : -1;
  if (at < 0) return shared(s);
  inca_string *result = new_string(s->bytes, at);
  result = inca_append(result, to);
  inca_string *rest = new_string(s->bytes + at + from->length, s->length - at - from->length);
  result = inca_append(result, rest);
  inca_release(rest);
  return result;
}

inca_string *inca_replace_all(const inca_string *s, const inca_string *from, const inca_string *to) {
  int64_t at = from->length ? find_from(s, from, 0) : -1;
  if (at < 0) return shared(s);
  inca_string *result = new_string("", 0);
  int64_t start = 0;
  while (at >= 0) {
    inca_string *between = new_string(s->bytes + start, at - start);
    result = inca_append(result, between);
    inca_release(between);
    result = inca_append(result, to);
    start = at + from->length;
    at = find_from(s, from, start);
  }
  inca_string *rest = new_string(s->bytes + start, s->length - start);
  result = inca_append(result, rest);
  inca_release(rest);
  return result;
}

static bool is_space(char c) { return c == ' ' || (c >= '\t' && c <= '\r'); }

static inca_string *trimmed(const inca_string *s, bool front, bool back) {
  int64_t start = 0, end = s->length;
  while (front && start < end && is_space(s->bytes[start])) start++;
  while (back && end > start && is_space(s->bytes[end - 1])) end--;
  return new_string(s->bytes + start, end - start);
}
inca_string *inca_trim(const inca_string *s) { return trimmed(s, true, true); }
inca_string *inca_trim_start(const inca_string *s) { return trimmed(s, true, false); }
inca_string *inca_trim_end(const inca_string *s) { return trimmed(s, false, true); }
inca_string *inca_trim_end_char(const inca_string *s, uint32_t fill) {
  int64_t end = s->length;
  while (end > 0 && s->bytes[end - 1] == (char)fill) end--;
  return new_string(s->bytes, end);
}

static inca_string *mapped(const inca_string *s, int (*convert)(int)) {
  inca_string *result = new_string(s->bytes, s->length);
  for (int64_t i = 0; i < s->length; i++) result->bytes[i] = (char)convert((unsigned char)s->bytes[i]);
  return result;
}
inca_string *inca_upper(const inca_string *s) { return mapped(s, toupper); }
inca_string *inca_lower(const inca_string *s) { return mapped(s, tolower); }

inca_string *inca_repeat(const inca_string *s, int32_t count) {
  inca_string *result = new_string("", 0);
  for (int32_t i = 0; i < count; i++) result = inca_append(result, s);
  return result;
}

static inca_string *padding(int64_t minimum, uint32_t fill) {
  inca_string *unit = inca_text_char(fill);
  inca_string *result = new_string("", 0);
  while (result->length < minimum) result = inca_append(result, unit);
  inca_release(unit);
  return result;
}
inca_string *inca_pad_start(const inca_string *s, int32_t length, uint32_t fill) {
  return inca_append(padding(length - s->length, fill), s);
}
inca_string *inca_pad_end(const inca_string *s, int32_t length, uint32_t fill) {
  inca_string *pad = padding(length - s->length, fill);
  inca_string *result = inca_append(shared(s), pad);
  inca_release(pad);
  return result;
}

inca_string *inca_text_bool(bool value) { return value ? new_string("true", 4) : new_string("false", 5); }
static inca_string *from_buffer(const char *buffer) { return new_string(buffer, (int64_t)strlen(buffer)); }
inca_string *inca_text_long(int64_t value) {
  char buffer[32];
  snprintf(buffer, sizeof buffer, "%lld", (long long)value);
  return from_buffer(buffer);
}
inca_string *inca_text_int(int32_t value) { return inca_text_long(value); }
inca_string *inca_text_double(double value) {
  char buffer[64];
  snprintf(buffer, sizeof buffer, "%g", value);
  return from_buffer(buffer);
}
inca_string *inca_text_float(float value) { return inca_text_double(value); }
inca_string *inca_text_string(const inca_string *value) { return shared(value); }
inca_string *inca_text_arm(const char *arm, inca_string *inner) {
  inca_string *result = from_buffer(arm);
  inca_string *open = new_string("(", 1), *close = new_string(")", 1);
  result = inca_append(result, open);
  if (inner) result = inca_append(result, inner);
  result = inca_append(result, close);
  inca_release(open);
  inca_release(close);
  inca_release(inner);
  return result;
}
inca_string *inca_text_none(void) { return new_string("null", 4); }

inca_string *inca_text_char(uint32_t c) {
  char b[4];
  int64_t n = 0;
  if (c > 0x10ffff || (c >= 0xd800 && c <= 0xdfff)) inca_panic("<runtime>", 0, "Invalid Unicode code point");
  if (c <= 0x7f) {
    b[n++] = (char)c;
  } else if (c <= 0x7ff) {
    b[n++] = (char)(0xc0 | (c >> 6));
    b[n++] = (char)(0x80 | (c & 0x3f));
  } else if (c <= 0xffff) {
    b[n++] = (char)(0xe0 | (c >> 12));
    b[n++] = (char)(0x80 | ((c >> 6) & 0x3f));
    b[n++] = (char)(0x80 | (c & 0x3f));
  } else {
    b[n++] = (char)(0xf0 | (c >> 18));
    b[n++] = (char)(0x80 | ((c >> 12) & 0x3f));
    b[n++] = (char)(0x80 | ((c >> 6) & 0x3f));
    b[n++] = (char)(0x80 | (c & 0x3f));
  }
  return new_string(b, n);
}

void inca_println(const inca_string *text) {
  fwrite(text->bytes, 1, (size_t)text->length, stdout);
  putchar('\n');
}

// ---- Arrays ----------------------------------------------------------------

static void drop_array(void *object) {
  inca_array *array = object;
  if (array->element->release) {
    for (int32_t i = 0; i < array->length; i++) array->element->release((char *)array->data + (size_t)i * array->element->size);
  }
  free(array->data);
}
static const inca_type array_type = {"array", drop_array};

inca_array *inca_array_new(const inca_element *element, int32_t capacity) {
  inca_array *array = inca_new(&array_type, sizeof(inca_array));
  array->element = element;
  inca_array_reserve(array, capacity);
  return array;
}

void inca_array_reserve(inca_array *array, int32_t capacity) {
  if (capacity <= array->capacity) return;
  array->data = checked_alloc(realloc(array->data, (size_t)capacity * array->element->size));
  array->capacity = capacity;
}

inca_array *inca_array_of(const inca_element *element, const void *values, int32_t count) {
  inca_array *array = inca_array_new(element, count);
  memcpy(array->data, values, (size_t)count * element->size);
  array->length = count;
  return array;
}

void inca_array_push(inca_array *array, const void *value) {
  if (array->length == array->capacity) inca_array_reserve(array, array->capacity < 4 ? 4 : array->capacity * 2);
  memcpy((char *)array->data + (size_t)array->length * array->element->size, value, array->element->size);
  array->length++;
}

bool inca_array_pop(inca_array *array, void *value) {
  if (array->length == 0) return false;
  array->length--;
  memcpy(value, (char *)array->data + (size_t)array->length * array->element->size, array->element->size);
  return true;
}

inca_array *inca_array_slice(const inca_array *array, int32_t start, int32_t end) {
  if (start < 0) start = 0;
  if (end > array->length) end = array->length;
  int32_t count = end > start ? end - start : 0;
  inca_array *result = inca_array_new(array->element, count);
  if (count) memcpy(result->data, (char *)array->data + (size_t)start * array->element->size, (size_t)count * array->element->size);
  result->length = count;
  if (array->element->retain) {
    for (int32_t i = 0; i < count; i++) array->element->retain((char *)result->data + (size_t)i * array->element->size);
  }
  return result;
}

inca_array *inca_array_drain(inca_array *array) {
  inca_array *result = inca_array_new(array->element, 0);
  result->data = array->data;
  result->length = array->length;
  result->capacity = array->capacity;
  array->data = NULL;
  array->length = array->capacity = 0;
  return result;
}

int32_t inca_array_index_of(const inca_array *array, const void *value) {
  size_t size = array->element->size;
  for (int32_t i = 0; i < array->length; i++) {
    const void *item = (char *)array->data + (size_t)i * size;
    if (array->element->equal ? array->element->equal(item, value) : memcmp(item, value, size) == 0) return i;
  }
  return -1;
}

inca_string *inca_array_text(const inca_array *array) {
  inca_string *result = new_string("[", 1);
  inca_string *comma = new_string(", ", 2);
  for (int32_t i = 0; i < array->length; i++) {
    if (i) result = inca_append(result, comma);
    inca_string *item = array->element->text((char *)array->data + (size_t)i * array->element->size);
    result = inca_append(result, item);
    inca_release(item);
  }
  inca_release(comma);
  inca_string *end = new_string("]", 1);
  result = inca_append(result, end);
  inca_release(end);
  return result;
}

static void push_text(inca_array *array, const char *bytes, int64_t length) {
  inca_string *s = new_string(bytes, length);
  inca_array_push(array, &s);
}

inca_array *inca_split(const inca_string *s, const inca_string *separator) {
  inca_array *result = inca_array_new(&inca_element_string, 0);
  if (separator->length == 0) {
    for (int64_t i = 0; i < s->length; i++) push_text(result, s->bytes + i, 1);
    return result;
  }
  int64_t start = 0, at;
  while ((at = find_from(s, separator, start)) >= 0) {
    push_text(result, s->bytes + start, at - start);
    start = at + separator->length;
  }
  push_text(result, s->bytes + start, s->length - start);
  return result;
}

_Noreturn void inca_panic_index(int32_t index, const char *file, int32_t line) {
  char message[64];
  snprintf(message, sizeof message, "Index out of bounds: %d", index);
  inca_panic(file, line, message);
}

#define SCALAR_ELEMENT(name, type) \
  static inca_string *text_##name(const void *p) { return inca_text_##name(*(const type *)p); }
SCALAR_ELEMENT(bool, bool)
SCALAR_ELEMENT(int, int32_t)
SCALAR_ELEMENT(long, int64_t)
SCALAR_ELEMENT(float, float)
SCALAR_ELEMENT(double, double)
SCALAR_ELEMENT(char, uint32_t)
static inca_string *text_byte(const void *p) { return inca_text_int(*(const uint8_t *)p); }
static inca_string *text_string(const void *p) { return shared(*(inca_string *const *)p); }
static inca_string *text_array(const void *p) { return inca_array_text(*(inca_array *const *)p); }
static void retain_pointer(const void *p) { inca_retain(*(void *const *)p); }
static void release_pointer(const void *p) { inca_release(*(void *const *)p); }
static bool equal_string(const void *a, const void *b) { return inca_equal(*(inca_string *const *)a, *(inca_string *const *)b); }
// Bytes would treat 0.0 and -0.0 as different and a NaN as equal to itself.
static bool equal_float(const void *a, const void *b) { return *(const float *)a == *(const float *)b; }
static bool equal_double(const void *a, const void *b) { return *(const double *)a == *(const double *)b; }

const inca_element inca_element_bool = {sizeof(bool), NULL, NULL, NULL, text_bool};
const inca_element inca_element_byte = {1, NULL, NULL, NULL, text_byte};
const inca_element inca_element_int = {4, NULL, NULL, NULL, text_int};
const inca_element inca_element_long = {8, NULL, NULL, NULL, text_long};
const inca_element inca_element_float = {4, NULL, NULL, equal_float, text_float};
const inca_element inca_element_double = {8, NULL, NULL, equal_double, text_double};
const inca_element inca_element_char = {4, NULL, NULL, NULL, text_char};
const inca_element inca_element_string = {sizeof(void *), retain_pointer, release_pointer, equal_string, text_string};
const inca_element inca_element_array = {sizeof(void *), retain_pointer, release_pointer, NULL, text_array};
const inca_element inca_element_object = {sizeof(void *), retain_pointer, release_pointer, NULL, NULL};

// ---- Program entry ---------------------------------------------------------

inca_array *inca_arguments(int count, char **values) {
  inca_array *result = inca_array_new(&inca_element_string, count);
  for (int i = 1; i < count; i++) push_text(result, values[i], (int64_t)strlen(values[i]));
  return result;
}

int inca_finish(int status) {
  fflush(stdout);
  if (getenv("INCA_CHECK_LEAKS") && inca_live_objects != 0) {
    fprintf(stderr, "leak: %lld objects still alive\n", (long long)inca_live_objects);
    return 86;
  }
  return status;
}

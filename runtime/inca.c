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

// Weak references by the object they watch.
static inca_weak **watchers = NULL;
static size_t watcher_buckets = 0, watcher_count = 0;

static inca_weak **watcher_bucket(const inca_object *target) {
  return &watchers[((uintptr_t)target >> 4) * UINT64_C(0x9e3779b97f4a7c15) >> 20 & (watcher_buckets - 1)];
}

static void unwatch(inca_weak *weak) {
  inca_weak **link = watcher_bucket(weak->target);
  while (*link != weak) link = &(*link)->next;
  *link = weak->next;
  weak->target->refs &= ~INCA_WATCHED;
  weak->target = NULL;
  if (--watcher_count == 0) {
    free(watchers);
    watchers = NULL;
    watcher_buckets = 0;
  }
}

static void drop_weak(void *object) {
  inca_weak *weak = object;
  if (weak->target) unwatch(weak);
}
static const inca_type weak_type = {"weak", drop_weak};

static inca_weak *watcher_of(const inca_object *target) {
  inca_weak *weak = *watcher_bucket(target);
  while (weak->target != target) weak = weak->next;
  return weak;
}

inca_weak *inca_weak_of(void *pointer) {
  inca_object *target = pointer;
  if (!target) return NULL;
  if (target->refs & INCA_WATCHED) {
    inca_weak *weak = watcher_of(target);
    inca_retain(weak);
    return weak;
  }
  if (watcher_count >= watcher_buckets) {
    size_t old_buckets = watcher_buckets;
    inca_weak **old = watchers;
    watcher_buckets = old_buckets ? old_buckets * 2 : 16;
    watchers = checked_alloc(calloc(watcher_buckets, sizeof *watchers));
    for (size_t i = 0; i < old_buckets; i++) {
      for (inca_weak *weak = old[i], *next; weak; weak = next) {
        next = weak->next;
        inca_weak **bucket = watcher_bucket(weak->target);
        weak->next = *bucket;
        *bucket = weak;
      }
    }
    free(old);
  }
  inca_weak *weak = inca_new(&weak_type, sizeof *weak);
  inca_weak **bucket = watcher_bucket(target);
  weak->target = target;
  weak->next = *bucket;
  *bucket = weak;
  watcher_count++;
  target->refs |= INCA_WATCHED;
  return weak;
}

// A destructor may lend the object out, but the count must come back to this.
#define DYING ((uint64_t)1 << 32)

static void destroy_now(inca_object *object) {
  if (object->type->drop) {
    object->refs = DYING;
    object->type->drop(object);
    if ((object->refs & INCA_COUNT) != DYING) inca_panic("<runtime>", 0, "A destructor kept its object alive");
    if (object->refs & INCA_WATCHED) unwatch(watcher_of(object));
  }
  inca_live_objects--;
  free(object);
}

void inca_destroy(inca_object *object) {
  // Gone for weak references from this moment, even if freed later.
  if (object->refs & INCA_WATCHED) unwatch(watcher_of(object));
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

static _Thread_local inca_catcher *catching;
// Something was abandoned by a caught panic, so not everything can be freed.
static bool abandoned;

void inca_catch(inca_catcher *catcher) {
  catcher->outer = catching;
  catcher->drop_depth = drop_depth;
  catching = catcher;
}
void inca_uncatch(inca_catcher *catcher) { catching = catcher->outer; }

static _Noreturn void stop(const char *file, int32_t line, const char *prefix, const char *message, int64_t length) {
  inca_catcher *catcher = catching;
  if (catcher) {
    int64_t before = (int64_t)strlen(prefix);
    char *text = checked_alloc(malloc((size_t)(before + length) + 1));
    memcpy(text, prefix, (size_t)before);
    memcpy(text + before, message, (size_t)length);
    catcher->message = inca_text_sized(text, before + length);
    free(text);
    drop_depth = catcher->drop_depth;
    catching = catcher->outer;
    abandoned = true;
    longjmp(catcher->jump, 1);
  }
  fflush(stdout);
  fprintf(stderr, "panic: %s:%d: %s%.*s\n", file, line, prefix, (int)length, message);
  abort();
}

_Noreturn void inca_panic(const char *file, int32_t line, const char *message) {
  stop(file, line, "", message, (int64_t)strlen(message));
}
_Noreturn void inca_panic_text(const char *file, int32_t line, const char *prefix, const inca_string *message) {
  stop(file, line, prefix, message->bytes, message->length);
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
inca_string *inca_text_from(const char *bytes) { return bytes ? from_buffer(bytes) : NULL; }
inca_string *inca_text_sized(const void *bytes, int64_t length) { return new_string(bytes, length); }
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
void inca_retain_at(const void *p) { inca_retain(*(void *const *)p); }
void inca_release_at(const void *p) { inca_release(*(void *const *)p); }
inca_string *inca_array_text_at(const void *p) { return inca_array_text(*(inca_array *const *)p); }
inca_string *inca_map_text_at(const void *p) { return inca_map_text(*(inca_map *const *)p); }
static bool equal_string(const void *a, const void *b) { return inca_equal(*(inca_string *const *)a, *(inca_string *const *)b); }
// Bytes would treat 0.0 and -0.0 as different and a NaN as equal to itself.
static bool equal_float(const void *a, const void *b) { return *(const float *)a == *(const float *)b; }
static bool equal_double(const void *a, const void *b) { return *(const double *)a == *(const double *)b; }

static void retain_any(const void *p) { inca_any_retain(*(const inca_any *)p); }
static void release_any(const void *p) { inca_any_release(*(const inca_any *)p); }
static bool equal_any(const void *a, const void *b) { return inca_any_equal(*(const inca_any *)a, *(const inca_any *)b); }
static inca_string *text_any(const void *p) { return inca_any_text(*(const inca_any *)p); }
static uint64_t hash_any(const void *p) { return inca_any_hash(*(const inca_any *)p); }

const inca_element inca_element_bool = {sizeof(bool), NULL, NULL, NULL, text_bool, NULL, INCA_ID_BOOL, false};
const inca_element inca_element_byte = {1, NULL, NULL, NULL, text_byte, NULL, INCA_ID_BYTE, false};
const inca_element inca_element_int = {4, NULL, NULL, NULL, text_int, NULL, INCA_ID_INT, false};
const inca_element inca_element_long = {8, NULL, NULL, NULL, text_long, NULL, INCA_ID_LONG, false};
const inca_element inca_element_float = {4, NULL, NULL, equal_float, text_float, NULL, INCA_ID_FLOAT, false};
const inca_element inca_element_double = {8, NULL, NULL, equal_double, text_double, NULL, INCA_ID_DOUBLE, false};
const inca_element inca_element_char = {4, NULL, NULL, NULL, text_char, NULL, INCA_ID_CHAR, false};
const inca_element inca_element_string = {sizeof(void *), inca_retain_at, inca_release_at, equal_string, text_string, inca_hash_string, INCA_ID_STRING, false};
const inca_element inca_element_array = {sizeof(void *), inca_retain_at, inca_release_at, NULL, inca_array_text_at, NULL, INCA_ID_ARRAY, false};
const inca_element inca_element_map = {sizeof(void *), inca_retain_at, inca_release_at, NULL, inca_map_text_at, NULL, INCA_ID_MAP, false};
const inca_element inca_element_object = {sizeof(void *), inca_retain_at, inca_release_at, NULL, NULL, NULL, INCA_ID_OBJECT, false};
const inca_element inca_element_any = {sizeof(inca_any), retain_any, release_any, equal_any, text_any, hash_any, INCA_ID_ANY, false};

static bool same(const inca_element *element, const void *a, const void *b) {
  return element->equal ? element->equal(a, b) : memcmp(a, b, element->size) == 0;
}

uint64_t inca_hash_bytes(const void *bytes, size_t size) {
  const unsigned char *at = bytes;
  uint64_t hash = UINT64_C(0xcbf29ce484222325);
  for (size_t i = 0; i < size; i++) hash = (hash ^ at[i]) * UINT64_C(0x100000001b3);
  return hash ^ hash >> 32;
}
uint64_t inca_hash_string(const void *p) {
  const inca_string *s = *(inca_string *const *)p;
  return inca_hash_bytes(s->bytes, (size_t)s->length);
}
static uint64_t hash_of(const inca_element *element, const void *value) {
  return element->hash ? element->hash(value) : inca_hash_bytes(value, element->size);
}

// ---- Functions and sorting -------------------------------------------------

const inca_type inca_function_type = {"function", NULL};

typedef struct sort_job {
  size_t size;
  inca_function *function;
  int32_t (*compare)(inca_function *, const void *, const void *);
} sort_job;

static void merge_sort(const sort_job *job, char *items, char *spare, int32_t count) {
  if (count < 2) return;
  int32_t half = count / 2;
  size_t size = job->size;
  char *middle = items + (size_t)half * size, *end = items + (size_t)count * size;
  merge_sort(job, items, spare, half);
  merge_sort(job, middle, spare, count - half);
  memcpy(spare, items, (size_t)half * size);
  char *left = spare, *left_end = spare + (size_t)half * size, *right = middle, *out = items;
  while (left < left_end && right < end) {
    bool take_right = job->compare(job->function, right, left) < 0;
    char **from = take_right ? &right : &left;
    memcpy(out, *from, size);
    *from += size;
    out += size;
  }
  memcpy(out, left, (size_t)(left_end - left));
}

void inca_array_sort(inca_array *array, inca_function *function, int32_t (*compare)(inca_function *, const void *, const void *)) {
  if (array->length < 2) return;
  // Sort a copy, so a comparison that looks at the array sees it unchanged.
  inca_array *sorted = inca_array_slice(array, 0, array->length);
  char *spare = checked_alloc(malloc((size_t)array->length * array->element->size));
  sort_job job = {array->element->size, function, compare};
  merge_sort(&job, sorted->data, spare, sorted->length);
  free(spare);
  void *data = array->data;
  int32_t length = array->length, capacity = array->capacity;
  array->data = sorted->data;
  array->length = sorted->length;
  array->capacity = sorted->capacity;
  sorted->data = data;
  sorted->length = length;
  sorted->capacity = capacity;
  inca_release(sorted);
}

// ---- Mixed unions ----------------------------------------------------------

static void drop_box(void *object) {
  inca_box *box = object;
  if (box->element->release) box->element->release(box->bytes);
}
static const inca_type box_type = {"box", drop_box};

inca_any inca_any_of(const inca_element *type, const void *value) {
  inca_any any = {type, {0}};
  if (type->boxed) {
    inca_box *box = inca_new(&box_type, sizeof(inca_box) + type->size);
    box->element = type;
    memcpy(box->bytes, value, type->size);
    any.payload.pointer = box;
  } else {
    memcpy(&any.payload, value, type->size);
  }
  return any;
}
static const void *any_value(const inca_any *any) { return any->type->boxed ? INCA_UNBOX(*any) : (const void *)&any->payload; }
void inca_any_retain(inca_any any) {
  if (any.type->boxed) inca_retain(any.payload.pointer);
  else if (any.type->retain) any.type->retain(&any.payload);
}
void inca_any_release(inca_any any) {
  if (any.type->boxed) inca_release(any.payload.pointer);
  else if (any.type->release) any.type->release(&any.payload);
}
bool inca_any_equal(inca_any a, inca_any b) { return a.type->id == b.type->id && same(a.type, any_value(&a), any_value(&b)); }
uint64_t inca_any_hash(inca_any any) { return inca_hash_mix(any.type->id, hash_of(any.type, any_value(&any))); }
inca_string *inca_any_text(inca_any any) { return any.type->text(any_value(&any)); }

// ---- JSON-shaped values ----------------------------------------------------

static const inca_element serial_array = {sizeof(void *), inca_retain_at, inca_release_at, NULL, inca_array_text_at, NULL, INCA_ID_SERIAL_ARRAY, false};
static const inca_element serial_object = {sizeof(void *), inca_retain_at, inca_release_at, NULL, inca_map_text_at, NULL, INCA_ID_SERIAL_OBJECT, false};

static void retain_serial(const void *p) { const inca_serial *json = p; if (json->has) inca_any_retain(json->value); }
static void release_serial(const void *p) { const inca_serial *json = p; if (json->has) inca_any_release(json->value); }
static bool equal_serial(const void *p, const void *q) {
  const inca_serial *a = p, *b = q;
  return a->has == b->has && (!a->has || inca_any_equal(a->value, b->value));
}
static inca_string *text_serial(const void *p) { const inca_serial *json = p; return json->has ? inca_any_text(json->value) : inca_text_none(); }
const inca_element inca_element_serial = {sizeof(inca_serial), retain_serial, release_serial, equal_serial, text_serial, NULL, INCA_ID_SERIAL, false};

inca_serial inca_serial_text(inca_string *text) { return inca_serial_scalar(&inca_element_string, &text); }
inca_serial inca_serial_array(inca_array *values) { return inca_serial_scalar(&serial_array, &values); }
inca_serial inca_serial_object(inca_map *values) { return inca_serial_scalar(&serial_object, &values); }

static bool is_whole(uint64_t id) { return id == INCA_ID_BYTE || id == INCA_ID_INT || id == INCA_ID_LONG; }
static bool is_real(uint64_t id) { return id == INCA_ID_FLOAT || id == INCA_ID_DOUBLE; }

int64_t inca_serial_long(inca_any any) {
  switch (any.type->id) {
    case INCA_ID_BYTE: return *(const uint8_t *)&any.payload;
    case INCA_ID_INT: return *(const int32_t *)&any.payload;
    case INCA_ID_LONG: return *(const int64_t *)&any.payload;
    default: return (int64_t)inca_serial_double(any);
  }
}
double inca_serial_double(inca_any any) {
  switch (any.type->id) {
    case INCA_ID_FLOAT: return *(const float *)&any.payload;
    case INCA_ID_DOUBLE: return *(const double *)&any.payload;
    default: return (double)inca_serial_long(any);
  }
}
bool inca_serial_holds(inca_any any, char type) {
  uint64_t id = any.type->id;
  if (!is_whole(id) && !is_real(id)) return false;
  if (type == 'f' || type == 'd') return true;
  if (is_real(id)) {
    double value = inca_serial_double(any);
    // Every whole double in this range converts exactly.
    if (!(value >= -9223372036854775808.0 && value < 9223372036854775808.0) || trunc(value) != value) return false;
  }
  int64_t value = inca_serial_long(any);
  return type == 'l' || (type == 'i' ? value >= INT32_MIN && value <= INT32_MAX : value >= 0 && value <= 255);
}

static int32_t json_kind(inca_serial json) {
  if (!json.has) return INCA_JSON_NULL;
  switch (json.value.type->id) {
    case INCA_ID_BOOL: return INCA_JSON_BOOLEAN;
    case INCA_ID_BYTE: case INCA_ID_INT: case INCA_ID_LONG: case INCA_ID_FLOAT: case INCA_ID_DOUBLE: return INCA_JSON_NUMBER;
    case INCA_ID_SERIAL_ARRAY: return INCA_JSON_ARRAY;
    case INCA_ID_SERIAL_OBJECT: return INCA_JSON_OBJECT;
    default: return INCA_JSON_STRING;
  }
}
static bool is_text(inca_serial json) { return json.has && json.value.type->id == INCA_ID_STRING; }
static const inca_string *text_of(inca_serial json) { return json.value.payload.pointer; }

inca_string *inca_json_kind(inca_serial json) {
  switch (json_kind(json)) {
    case INCA_JSON_NULL: return inca_text_from("null");
    case INCA_JSON_BOOLEAN: return inca_text_from("boolean");
    case INCA_JSON_NUMBER: return inca_text_from("number");
    case INCA_JSON_ARRAY: return inca_text_from("array");
    case INCA_JSON_OBJECT: return inca_text_from("object");
    default: return inca_text_from("string");
  }
}

static bool is_word(const inca_string *text, const char *word) {
  size_t length = strlen(word);
  if ((size_t)text->length != length) return false;
  for (size_t i = 0; i < length; i++) {
    char c = text->bytes[i];
    if ((c >= 'A' && c <= 'Z' ? c + 32 : c) != word[i]) return false;
  }
  return true;
}
// The only character of a string, or -1.
static int64_t only_char(const inca_string *text) {
  const unsigned char *at = (const unsigned char *)text->bytes;
  int64_t length = text->length;
  if (length < 1 || length > 4) return -1;
  int count = at[0] < 0x80 ? 1 : at[0] >= 0xc2 && at[0] < 0xe0 ? 2 : at[0] >= 0xe0 && at[0] < 0xf0 ? 3 : at[0] >= 0xf0 && at[0] < 0xf5 ? 4 : 0;
  if (count != length) return -1;
  int64_t value = count == 1 ? at[0] : at[0] & (0xff >> (count + 1));
  for (int i = 1; i < count; i++) {
    if ((at[i] & 0xc0) != 0x80) return -1;
    value = value << 6 | (at[i] & 0x3f);
  }
  bool overlong = (count == 3 && value < 0x800) || (count == 4 && value < 0x10000);
  return overlong || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff) ? -1 : value;
}

static bool scalar_fits(inca_serial json, int32_t kind, int32_t as, bool lenient) {
  switch (as) {
    case INCA_JSON_WHOLE: return kind == INCA_JSON_NUMBER && inca_serial_holds(json.value, 'i');
    case INCA_JSON_AS_BOOL:
      if (kind == INCA_JSON_BOOLEAN) return true;
      if (!lenient) return false;
      return kind == INCA_JSON_NUMBER || (is_text(json) && (is_word(text_of(json), "true") || is_word(text_of(json), "false") ||
        is_word(text_of(json), "1") || is_word(text_of(json), "0")));
    case INCA_JSON_AS_BYTE: case INCA_JSON_AS_INT: case INCA_JSON_AS_LONG: case INCA_JSON_AS_REAL:
      if (kind == INCA_JSON_BOOLEAN) return lenient;
      return kind == INCA_JSON_NUMBER && inca_serial_holds(json.value, as == INCA_JSON_AS_BYTE ? 'b' : as == INCA_JSON_AS_INT ? 'i' : as == INCA_JSON_AS_LONG ? 'l' : 'd');
    case INCA_JSON_AS_STRING: return is_text(json) || (lenient && (kind & (INCA_JSON_NULL | INCA_JSON_BOOLEAN | INCA_JSON_NUMBER)));
    default: {
      if (!scalar_fits(json, kind, INCA_JSON_AS_STRING, lenient)) return false;
      inca_string *text = inca_json_string(json);
      bool fits = only_char(text) >= 0;
      INCA_RELEASE(text);
      return fits;
    }
  }
}
bool inca_json_fits(inca_serial json, int32_t kinds, bool lenient) {
  int32_t kind = json_kind(json);
  if (kinds & kind) return kind != INCA_JSON_STRING || is_text(json);
  for (int32_t as = INCA_JSON_WHOLE; as <= INCA_JSON_AS_STRING; as *= 2) if ((kinds & as) && scalar_fits(json, kind, as, lenient)) return true;
  return false;
}

bool inca_json_bool(inca_serial json) {
  switch (json_kind(json)) {
    case INCA_JSON_BOOLEAN: return *(const bool *)&json.value.payload;
    case INCA_JSON_NUMBER: return inca_serial_double(json.value) != 0;
    default: return is_word(text_of(json), "true") || is_word(text_of(json), "1");
  }
}
int64_t inca_json_long(inca_serial json) { return json_kind(json) == INCA_JSON_BOOLEAN ? inca_json_bool(json) : inca_serial_long(json.value); }
double inca_json_real(inca_serial json) { return json_kind(json) == INCA_JSON_BOOLEAN ? inca_json_bool(json) : inca_serial_double(json.value); }
inca_string *inca_json_string(inca_serial json) {
  switch (json_kind(json)) {
    case INCA_JSON_NULL: return inca_text_from("");
    case INCA_JSON_BOOLEAN: return inca_text_bool(inca_json_bool(json));
    case INCA_JSON_NUMBER: {
      if (is_whole(json.value.type->id)) return inca_text_long(inca_serial_long(json.value));
      char text[32];
      snprintf(text, sizeof text, "%g", inca_serial_double(json.value));
      return inca_text_from(text);
    }
    default: {
      inca_string *text = json.value.payload.pointer;
      INCA_RETAIN(text);
      return text;
    }
  }
}
uint32_t inca_json_char(inca_serial json) {
  inca_string *text = inca_json_string(json);
  uint32_t value = (uint32_t)only_char(text);
  INCA_RELEASE(text);
  return value;
}

// ---- Maps and sets ---------------------------------------------------------

static size_t padded(size_t size) { return (size + 7) & ~(size_t)7; }
static size_t entry_size(const inca_map *map) { return 8 + padded(map->key->size) + (map->value ? padded(map->value->size) : 0); }
static char *entry_at(const inca_map *map, int32_t slot) { return map->entries + (size_t)slot * entry_size(map); }
static uint64_t *entry_hash(char *entry) { return (uint64_t *)(void *)entry; }
static char *entry_key(char *entry) { return entry + 8; }
static char *entry_value(const inca_map *map, char *entry) { return entry + 8 + padded(map->key->size); }

static void drop_map(void *object) {
  inca_map *map = object;
  for (int32_t i = 0; i < map->used; i++) {
    char *entry = entry_at(map, i);
    if (!*entry_hash(entry)) continue;
    if (map->key->release) map->key->release(entry_key(entry));
    if (map->value && map->value->release) map->value->release(entry_value(map, entry));
  }
  free(map->entries);
  free(map->index);
}
static const inca_type map_type = {"map", drop_map};

// The index has twice as many places as there are entry slots, so that a
// search always meets an empty one. It holds entry slots plus one.
static int32_t *index_place(const inca_map *map, uint64_t hash) { return &map->index[hash >> 1 & (uint64_t)(map->capacity * 2 - 1)]; }
static int32_t *next_place(const inca_map *map, int32_t *place) {
  return ++place == map->index + map->capacity * 2 ? map->index : place;
}

// Makes room for `capacity` entries, a power of two, and drops deleted ones.
static void rebuild(inca_map *map, int32_t capacity) {
  size_t size = entry_size(map);
  char *entries = checked_alloc(malloc((size_t)capacity * size));
  int32_t count = 0;
  for (int32_t i = 0; i < map->used; i++) {
    char *entry = entry_at(map, i);
    if (*entry_hash(entry)) memcpy(entries + (size_t)count++ * size, entry, size);
  }
  free(map->entries);
  free(map->index);
  map->entries = entries;
  map->index = checked_alloc(calloc((size_t)capacity * 2, sizeof(int32_t)));
  map->used = count;
  map->capacity = capacity;
  for (int32_t i = 0; i < count; i++) {
    int32_t *place = index_place(map, *entry_hash(entry_at(map, i)));
    while (*place) place = next_place(map, place);
    *place = i + 1;
  }
}

inca_map *inca_map_new(const inca_element *key, const inca_element *value, int32_t count) {
  inca_map *map = inca_new(&map_type, sizeof(inca_map));
  map->key = key;
  map->value = value;
  if (count > 0) {
    int32_t capacity = 4;
    while (capacity < count) capacity *= 2;
    rebuild(map, capacity);
  }
  return map;
}

static char *find_entry(const inca_map *map, const void *key, uint64_t hash) {
  if (!map->length) return NULL;
  for (int32_t *place = index_place(map, hash); *place; place = next_place(map, place)) {
    char *entry = entry_at(map, *place - 1);
    if (*entry_hash(entry) == hash && same(map->key, entry_key(entry), key)) return entry;
  }
  return NULL;
}

void *inca_map_find(const inca_map *map, const void *key) {
  char *entry = find_entry(map, key, hash_of(map->key, key) | 1);
  return !entry ? NULL : map->value ? entry_value(map, entry) : entry_key(entry);
}

void *inca_map_at(const inca_map *map, const void *key, const char *file, int32_t line) {
  void *value = inca_map_find(map, key);
  if (!value) inca_panic(file, line, "Map key not found");
  return value;
}

void inca_map_put(inca_map *map, void *key, void *value) {
  uint64_t hash = hash_of(map->key, key) | 1;
  char *entry = find_entry(map, key, hash);
  if (entry) {
    if (map->value) {
      // Swap the values, so the old one is released after the map is whole.
      char *stored = entry_value(map, entry), *given = value;
      for (size_t i = 0; i < map->value->size; i++) {
        char byte = stored[i];
        stored[i] = given[i];
        given[i] = byte;
      }
      if (map->value->release) map->value->release(value);
    }
    if (map->key->release) map->key->release(key);
    return;
  }
  if (map->used == map->capacity) rebuild(map, map->capacity == 0 ? 4 : map->length * 2 > map->capacity ? map->capacity * 2 : map->capacity);
  entry = entry_at(map, map->used);
  *entry_hash(entry) = hash;
  memcpy(entry_key(entry), key, map->key->size);
  if (map->value) memcpy(entry_value(map, entry), value, map->value->size);
  int32_t *place = index_place(map, hash);
  while (*place) place = next_place(map, place);
  map->used++;
  map->length++;
  *place = map->used;
}

void inca_map_delete(inca_map *map, const void *key) {
  char *entry = find_entry(map, key, hash_of(map->key, key) | 1);
  if (!entry) return;
  // Releasing can run code that changes the map, so work from a copy.
  size_t size = entry_size(map);
  char *copy = checked_alloc(malloc(size));
  memcpy(copy, entry, size);
  *entry_hash(entry) = 0;
  map->length--;
  if (map->key->release) map->key->release(entry_key(copy));
  if (map->value && map->value->release) map->value->release(entry_value(map, copy));
  free(copy);
}

void *inca_map_key(const inca_map *map, int32_t slot) {
  char *entry = entry_at(map, slot);
  return *entry_hash(entry) ? entry_key(entry) : NULL;
}
void *inca_map_value(const inca_map *map, int32_t slot) { return entry_value(map, entry_at(map, slot)); }

static inca_array *map_column(const inca_map *map, bool values) {
  const inca_element *element = values ? map->value : map->key;
  inca_array *result = inca_array_new(element, map->length);
  for (int32_t i = 0; i < map->used; i++) {
    char *entry = entry_at(map, i);
    if (!*entry_hash(entry)) continue;
    void *item = values ? entry_value(map, entry) : entry_key(entry);
    if (element->retain) element->retain(item);
    inca_array_push(result, item);
  }
  return result;
}
inca_array *inca_map_keys(const inca_map *map) { return map_column(map, false); }
inca_array *inca_map_values(const inca_map *map) { return map_column(map, true); }

inca_map *inca_map_clone(const inca_map *map) {
  inca_map *result = inca_map_new(map->key, map->value, 0);
  if (!map->length) return result;
  size_t bytes = (size_t)map->capacity * entry_size(map), places = (size_t)map->capacity * 2 * sizeof(int32_t);
  result->entries = checked_alloc(malloc(bytes));
  memcpy(result->entries, map->entries, (size_t)map->used * entry_size(map));
  result->index = checked_alloc(malloc(places));
  memcpy(result->index, map->index, places);
  result->length = map->length;
  result->used = map->used;
  result->capacity = map->capacity;
  for (int32_t i = 0; i < result->used; i++) {
    char *entry = entry_at(result, i);
    if (!*entry_hash(entry)) continue;
    if (map->key->retain) map->key->retain(entry_key(entry));
    if (map->value && map->value->retain) map->value->retain(entry_value(map, entry));
  }
  return result;
}

inca_map *inca_map_drain(inca_map *map) {
  inca_map *result = inca_map_new(map->key, map->value, 0);
  inca_object object = result->object;
  *result = *map;
  result->object = object;
  map->entries = NULL;
  map->index = NULL;
  map->length = map->used = map->capacity = 0;
  return result;
}

static inca_string *append_bytes(inca_string *target, const char *bytes) {
  inca_string *more = from_buffer(bytes);
  target = inca_append(target, more);
  inca_release(more);
  return target;
}
static inca_string *append_text(inca_string *target, const inca_element *element, const void *value) {
  inca_string *more = element->text(value);
  target = inca_append(target, more);
  inca_release(more);
  return target;
}
inca_string *inca_map_text(const inca_map *map) {
  inca_string *result = new_string("{", 1);
  bool first = true;
  for (int32_t i = 0; i < map->used; i++) {
    char *entry = entry_at(map, i);
    if (!*entry_hash(entry)) continue;
    if (!first) result = append_bytes(result, ", ");
    first = false;
    result = append_text(result, map->key, entry_key(entry));
    if (!map->value) continue;
    result = append_bytes(result, ": ");
    result = append_text(result, map->value, entry_value(map, entry));
  }
  return append_bytes(result, "}");
}

// ---- Checked number conversion ---------------------------------------------

bool inca_long_fits(int64_t value, char target) {
  if (target == 'b') return value >= 0 && value <= 255;
  if (target == 'i') return value >= INT32_MIN && value <= INT32_MAX;
  // Rounding can reach 2^63, which does not convert back.
  double near = target == 'f' ? (double)(float)value : target == 'd' ? (double)value : 0;
  return target == 'l' || (near < 9223372036854775808.0 && (int64_t)near == value);
}

bool inca_double_fits(double value, char target) {
  if (target == 'd') return true;
  if (target == 'f') return isnan(value) || isinf(value) || (fabs(value) <= 3.4028234663852886e38 && (double)(float)value == value);
  if (!(value >= -9223372036854775808.0 && value < 9223372036854775808.0) || value != trunc(value)) return false;
  return inca_long_fits((int64_t)value, target);
}

// ---- Program entry ---------------------------------------------------------

inca_array *inca_arguments(int count, char **values) {
  inca_array *result = inca_array_new(&inca_element_string, count);
  for (int i = 1; i < count; i++) push_text(result, values[i], (int64_t)strlen(values[i]));
  return result;
}

int inca_finish(int status) {
  fflush(stdout);
  const char *check = getenv("INCA_CHECK_LEAKS");
  if (check && *check && !abandoned && inca_live_objects != 0) {
    fprintf(stderr, "leak: %lld objects still alive\n", (long long)inca_live_objects);
    return 86;
  }
  return status;
}

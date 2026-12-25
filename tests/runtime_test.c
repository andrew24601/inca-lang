// Exercises the runtime library directly, mainly for the sanitizers.
#include "inca.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(condition) do { if (!(condition)) { printf("line %d: %s\n", __LINE__, #condition); exit(1); } } while (0)
INCA_LITERAL(hello, 6, "hello");
INCA_LITERAL(ell, 4, "ell");
INCA_LITERAL(comma, 2, ",");
INCA_LITERAL(list, 6, "a,b,,");
INCA_LITERAL(empty, 1, "");
// Only their lengths are looked at.
static inca_string longest = {.length = INT32_MAX, .capacity = INT32_MAX};

typedef struct node { inca_object object; struct node *next; } node;
static void drop_node(void *p) { inca_release(((node *)p)->next); }
static const inca_type node_type = {"node", drop_node};

static bool is(inca_string *s, const char *expected) {
  bool same = s->length == (int64_t)strlen(expected) && strcmp(s->bytes, expected) == 0;
  if (!same) printf("got '%s', expected '%s'\n", s->bytes, expected);
  inca_release(s);
  return same;
}

// Orders tens only, so units show whether equal elements kept their order.
static int32_t by_tens(inca_function *f, const void *a, const void *b) {
  (void)f;
  return *(const int32_t *)a / 10 - *(const int32_t *)b / 10;
}

static void test_sort(void) {
  inca_array *numbers = inca_array_new(&inca_element_int, 0);
  for (int32_t i = 0; i < 1000; i++) { int32_t n = (i * 37 % 100) * 10 + i / 100; inca_array_push(numbers, &n); }
  inca_array_sort(numbers, NULL, by_tens);
  const int32_t *sorted = numbers->data;
  for (int32_t i = 1; i < 1000; i++) CHECK(sorted[i - 1] < sorted[i]);
  inca_release(numbers);
}

static void test_maps(void) {
  // Adding and deleting at random must match a plain table.
  static bool present[512];
  static int64_t values[512];
  inca_map *map = inca_map_new(&inca_element_int, &inca_element_long, 0);
  uint32_t random = 1;
  int32_t count = 0;
  for (int step = 0; step < 100000; step++) {
    random = random * 1664525u + 1013904223u;
    int32_t key = (int32_t)(random >> 16) % 512;
    if ((random >> 8 & 3) == 0) {
      inca_map_delete(map, &key);
      count -= present[key];
      present[key] = false;
    } else {
      int64_t value = step;
      inca_map_put(map, &key, &value);
      count += !present[key];
      present[key] = true;
      values[key] = step;
    }
  }
  inca_map *copy = inca_map_clone(map);
  for (int32_t key = 0; key < 512; key++) {
    int64_t *found = inca_map_find(map, &key), *copied = inca_map_find(copy, &key);
    CHECK((found != NULL) == present[key] && (copied != NULL) == present[key]);
    CHECK(!found || (*found == values[key] && *copied == values[key]));
  }
  inca_array *keys = inca_map_keys(map);
  CHECK(keys->length == count);
  inca_release(keys);
  inca_map *moved = inca_map_drain(map);
  int32_t slots = 0;
  for (int32_t i = 0; i < moved->used; i++) slots += inca_map_key(moved, i) != NULL;
  CHECK(slots == count && map->used == 0);
  // Cleared, it has room for as many again, and finds only what is new.
  int32_t capacity = moved->capacity;
  const void *entries = moved->entries;
  inca_map_clear(moved);
  CHECK(moved->length == 0 && moved->used == 0 && moved->capacity == capacity && moved->entries == entries);
  for (int32_t key = 0; key < 512; key++) CHECK(!inca_map_find(moved, &key));
  for (int32_t key = 0; key < capacity; key++) { int64_t value = key; int32_t k = key; inca_map_put(moved, &k, &value); }
  CHECK(moved->length == capacity && moved->entries == entries && *(int64_t *)inca_map_find(moved, &(int32_t){7}) == 7);
  inca_map_clear(map);
  CHECK(map->length == 0);
  inca_release(map);
  inca_release(copy);
  inca_release(moved);

  // Keys and values are counted, and entries keep the order they were added in.
  inca_map *texts = inca_map_new(&inca_element_string, &inca_element_string, 0);
  for (int round = 0; round < 3; round++) {
    inca_string *key = inca_append(INCA_TEXT(hello), INCA_TEXT(comma));
    inca_string *value = inca_append(INCA_TEXT(ell), INCA_TEXT(comma));
    inca_map_put(texts, &key, &value);
    key = INCA_TEXT(ell);
    value = INCA_TEXT(hello);
    inca_map_put(texts, &key, &value);
  }
  CHECK(is(inca_map_text(texts), "{hello,: ell,, ell: hello}"));
  inca_release(texts);
}

static void test_weak(void) {
  node *target = inca_new(&node_type, sizeof(node));
  target->next = NULL;
  inca_weak *first = inca_weak_of(target), *second = inca_weak_of(target);
  node *held = inca_weak_get(first);
  CHECK(held == target && first == second);
  inca_release(held);
  inca_release(target);
  CHECK(inca_weak_get(first) == NULL && inca_weak_get(second) == NULL);
  inca_release(first);
  inca_release(second);
  CHECK(inca_weak_get(NULL) == NULL);
}

// Work that fights over one object: its count, and weak references to it.
typedef struct { inca_function function; node *shared; inca_weak *watch; int depth; int64_t *sum; int64_t result; } job;
static void drop_job(void *p) { job *j = p; __atomic_store_n(j->sum, j->result, __ATOMIC_RELAXED); inca_release(j->shared); inca_release(j->watch); }
static const inca_type job_type = {"job", drop_job};
static int64_t start_job(node *shared, inca_weak *watch, int depth, int64_t *sum);
static void run_job(inca_function *function) {
  job *j = (job *)function;
  for (int i = 0; i < 300; i++) {
    inca_weak *weak = j->shared ? inca_weak_of(j->shared) : NULL;
    node *held = inca_weak_get(j->watch);
    if (held) { inca_retain(held); inca_release(held); j->result++; }
    inca_release(held);
    inca_release(weak);
    node *mine = inca_new(&node_type, sizeof(node));
    weak = inca_weak_of(mine);
    inca_release(mine);
    inca_release(weak);
  }
  if (!j->depth) return;
  // Waits for work of its own, which has to run even if every thread waits.
  int64_t sums[3], works[3];
  for (int i = 0; i < 3; i++) works[i] = start_job(j->shared, j->watch, j->depth - 1, &sums[i]);
  for (int i = 2; i >= 0; i--) { inca_work_finish(works[i]); inca_work_forget(works[i]); j->result += sums[i]; }
}
static int64_t start_job(node *shared, inca_weak *watch, int depth, int64_t *sum) {
  job *j = inca_new(&job_type, sizeof(job));
  j->function.call = (void (*)(void))run_job;
  j->shared = shared; j->watch = watch; j->depth = depth; j->sum = sum;
  inca_retain(shared); inca_retain(watch);
  int64_t work = inca_work_start(&j->function);
  inca_release(j);
  return work;
}
static void test_threads(void) {
  node *shared = inca_new(&node_type, sizeof(node));
  inca_weak *watch = inca_weak_of(shared);
  static int64_t sums[12];
  int64_t works[12];
  for (int i = 0; i < 12; i++) works[i] = start_job(shared, watch, 3, &sums[i]);
  for (int i = 0; i < 12; i++) {
    inca_work_finish(works[i]);
    inca_work_forget(works[i]);
    CHECK(sums[i] == 300 * 40);
  }
  inca_release(shared);
  CHECK(inca_weak_get(watch) == NULL);
  inca_release(watch);
  // The last reference goes away while others look for the object.
  for (int round = 0; round < 200; round++) {
    node *brief = inca_new(&node_type, sizeof(node));
    inca_weak *weak = inca_weak_of(brief);
    for (int i = 0; i < 4; i++) works[i] = start_job(i ? NULL : brief, weak, 0, &sums[i]);
    inca_release(brief);
    inca_release(weak);
    // Forgetting work that has not run yet must not stop it.
    inca_work_forget(works[2]);
    for (int i = 0; i < 4; i++) { if (i != 2) { inca_work_finish(works[i]); inca_work_forget(works[i]); } }
  }
}

// Work posts to the main thread, which also learns when the work is over.
typedef struct { inca_function function; int64_t handler; inca_object *object; } poster;
static void drop_poster(void *p) { poster *j = p; inca_main_drop(j->handler); inca_release(j->object); }
static const inca_type poster_type = {"poster", drop_poster};
static void run_poster(inca_function *f) { poster *j = (poster *)f; for (int i = 0; i < 100; i++) inca_main_post(j->handler, j->object); }
static int received, completed;
static void receive(inca_function *f, inca_object *object) { (void)f; CHECK(object); received++; }
static void complete(inca_function *f) { (void)f; completed++; }
static void drop_nothing(void *p) { (void)p; }
static const inca_type plain_type = {"plain", drop_nothing};
static inca_function *plain(void (*call)(void)) {
  inca_function *f = inca_new(&plain_type, sizeof *f);
  f->call = call;
  return f;
}
static void *end_outside(void *unused) { inca_main_outside(-1); return unused; }
static void test_main_calls(void) {
  CHECK(!inca_main_wait(-1) && !inca_main_expects() && inca_main_run() == 0);
  inca_main_outside(1);
  CHECK(inca_main_expects());
  pthread_t outsider;
  CHECK(pthread_create(&outsider, NULL, end_outside, NULL) == 0);
  // It waits for the other thread, and then there is nothing left to wait for.
  CHECK(!inca_main_wait(-1) && !inca_main_expects());
  pthread_join(outsider, NULL);
  inca_function *then = plain((void (*)(void))complete);
  for (int i = 0; i < 40; i++) {
    inca_function *function = plain((void (*)(void))receive);
    poster *j = inca_new(&poster_type, sizeof *j);
    j->function.call = (void (*)(void))run_poster;
    j->handler = inca_main_keep(function);
    j->object = inca_new(&node_type, sizeof(node));
    inca_release(function);
    int64_t work = inca_work_start(&j->function);
    inca_release(j);
    if (i % 3 == 0) inca_work_finish(work);
    // The last ones are left for inca_work_quit.
    inca_work_then(work, then);
    inca_work_forget(work);
    if (i == 29) while (inca_main_expects()) { CHECK(inca_main_wait(-1)); inca_main_run(); }
    if (i == 29) CHECK(received == 3000 && completed == 30);
  }
  inca_release(then);
}

static void test_any(void) {
  int32_t number = 7;
  int64_t wide = 7;
  inca_string *text = inca_append(INCA_TEXT(hello), INCA_TEXT(comma));
  inca_string *same = inca_append(INCA_TEXT(hello), INCA_TEXT(comma));
  inca_any a = inca_any_of(&inca_element_int, &number), b = inca_any_of(&inca_element_long, &wide);
  inca_any c = inca_any_of(&inca_element_string, &text), d = inca_any_of(&inca_element_string, &same);
  CHECK(inca_any_equal(a, a) && !inca_any_equal(a, b) && !inca_any_equal(a, c));
  CHECK(inca_any_equal(c, d) && inca_any_hash(c) == inca_any_hash(d));
  CHECK(is(inca_any_text(a), "7") && is(inca_any_text(c), "hello,"));
  inca_any_release(c);
  inca_any_release(d);
}

static void test_fits(void) {
  CHECK(inca_long_fits(255, 'b') && !inca_long_fits(256, 'b') && !inca_long_fits(-1, 'b'));
  CHECK(inca_long_fits(INT32_MIN, 'i') && !inca_long_fits((int64_t)INT32_MAX + 1, 'i'));
  CHECK(inca_long_fits(1 << 24, 'f') && !inca_long_fits((1 << 24) + 1, 'f'));
  CHECK(!inca_long_fits(INT64_MAX, 'd') && !inca_long_fits(INT64_MAX, 'f'));
  CHECK(inca_double_fits(-3.0, 'i') && !inca_double_fits(0.5, 'i') && !inca_double_fits(9223372036854775808.0, 'l'));
  CHECK(!inca_double_fits(0.0 / 0.0, 'i') && !inca_double_fits(0.1, 'f'));
}

// Whether running `statement` panics with this message.
#define PANICS(statement, expected) do { \
    inca_catcher catcher; \
    if (INCA_CATCH(&catcher)) { statement; printf("line %d: no panic\n", __LINE__); exit(1); } \
    CHECK(is(catcher.message, expected)); \
  } while (0)

// Comes after the check for leaks, which a caught panic makes useless.
static void test_limits(void) {
  const char *text = "A string cannot be longer than 2147483647 bytes";
  PANICS(inca_append(INCA_TEXT(comma), &longest), text);
  PANICS(inca_concat(2, (const inca_string *const[]){&longest, INCA_TEXT(comma)}), text);
  PANICS(inca_repeat(INCA_TEXT(ell), INT32_MAX, "", 0), text);
  inca_array *array = inca_array_new(&inca_element_bool, 0);
  array->length = array->capacity = INT32_MAX;
  bool value = true;
  PANICS(inca_array_push(array, &value), "An array cannot have more than 2147483647 elements");
  inca_array *one = inca_array_of(&inca_element_bool, &value, 1);
  PANICS(inca_array_push_all(array, one), "An array cannot have more than 2147483647 elements");
  PANICS(inca_array_insert(array, 0, &value, "f", 1), "An array cannot have more than 2147483647 elements");
  PANICS(inca_array_insert(one, -1, &value, "f", 1), "Index out of bounds: -1");
  PANICS(inca_array_remove(one, 1, &value, "f", 1), "Index out of bounds: 1");
  inca_release(one);
  array->length = array->capacity = 0;
  inca_release(array);
  PANICS(inca_map_new(&inca_element_int, NULL, INT32_MAX), "A map or set cannot have more than 536870912 entries");
}

int main(void) {
  test_sort();
  test_maps();
  test_weak();
  test_any();
  test_fits();

  // Appending to a literal copies it; appending to an unshared string reuses it.
  inca_string *s = inca_append(INCA_TEXT(hello), INCA_TEXT(comma));
  CHECK(INCA_TEXT(hello)->length == 5);
  for (int i = 0; i < 100; i++) s = inca_append(s, INCA_TEXT(comma));
  s = inca_append(s, s);
  CHECK(s->length == 212);
  // A shared string must not change under its other owner.
  inca_string *other = s;
  inca_retain(other);
  s = inca_append(s, INCA_TEXT(ell));
  CHECK(other->length == 212 && s->length == 215 && s != other);
  inca_release(other);
  inca_release(s);

  CHECK(inca_index_of(INCA_TEXT(hello), INCA_TEXT(ell)) == 1);
  CHECK(inca_index_of(INCA_TEXT(ell), INCA_TEXT(hello)) == -1);
  CHECK(is(inca_replace(INCA_TEXT(hello), INCA_TEXT(ell), INCA_TEXT(comma)), "h,o"));
  CHECK(is(inca_replace_all(INCA_TEXT(list), INCA_TEXT(comma), INCA_TEXT(ell)), "aellbellell"));
  CHECK(is(inca_replace_all(INCA_TEXT(list), INCA_TEXT(empty), INCA_TEXT(ell)), "a,b,,"));
  CHECK(is(inca_substring(INCA_TEXT(hello), -3, 2), "he"));
  CHECK(is(inca_substring(INCA_TEXT(hello), 4, 2), ""));
  CHECK(is(inca_pad_start(INCA_TEXT(ell), 6, 0xe9), "\xc3\xa9\xc3\xa9" "ell"));
  CHECK(is(inca_pad_end(INCA_TEXT(ell), 2, '.'), "ell"));
  CHECK(is(inca_text_double(0.1 + 0.2), "0.3"));
  CHECK(is(inca_text_char(0x1f642), "\xf0\x9f\x99\x82"));

  inca_array *parts = inca_split(INCA_TEXT(list), INCA_TEXT(comma));
  CHECK(parts->length == 4);
  inca_array *copy = inca_array_slice(parts, 0, 99);
  CHECK(is(inca_array_text(copy), "[a, b, , ]"));
  inca_string *last;
  CHECK(inca_array_pop(parts, &last) && is(last, ""));
  inca_array *moved = inca_array_drain(parts);
  CHECK(parts->length == 0 && moved->length == 3 && !inca_array_pop(parts, &last));
  int32_t capacity = moved->capacity;
  const void *data = moved->data;
  inca_array_clear(moved);
  CHECK(moved->length == 0 && moved->capacity == capacity && moved->data == data);
  inca_array_clear(parts);
  CHECK(parts->length == 0);
  inca_release(parts);
  inca_release(moved);
  inca_release(copy);

  CHECK(inca_div_int(INT32_MIN, -1, "", 0) == INT32_MIN && inca_rem_int(-7, 3, "", 0) == -1);

  // Freeing a very long chain must not overflow the stack.
  node *head = NULL;
  for (int i = 0; i < 1000000; i++) {
    node *n = inca_new(&node_type, sizeof(node));
    n->next = head;
    head = n;
  }
  inca_release(head);
  test_threads();
  test_main_calls();
  inca_work_quit(0);
  CHECK(completed == 40 && received == 4000);
  setenv("INCA_CHECK_LEAKS", "1", 1);
  CHECK(inca_finish(0) == 0);
  test_limits();
  puts("runtime ok");
  return 0;
}

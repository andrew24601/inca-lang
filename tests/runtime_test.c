// Exercises the runtime library directly, mainly for the sanitizers.
#include "inca.h"
#include <stdio.h>
#include <stdlib.h>

#define CHECK(condition) do { if (!(condition)) { printf("line %d: %s\n", __LINE__, #condition); exit(1); } } while (0)
INCA_LITERAL(hello, 6, "hello");
INCA_LITERAL(ell, 4, "ell");
INCA_LITERAL(comma, 2, ",");
INCA_LITERAL(list, 6, "a,b,,");
INCA_LITERAL(empty, 1, "");

typedef struct node { inca_object object; struct node *next; } node;
static void drop_node(void *p) { inca_release(((node *)p)->next); }
static const inca_type node_type = {"node", drop_node};

static bool is(inca_string *s, const char *expected) {
  bool same = s->length == (int64_t)strlen(expected) && strcmp(s->bytes, expected) == 0;
  if (!same) printf("got '%s', expected '%s'\n", s->bytes, expected);
  inca_release(s);
  return same;
}

int main(void) {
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
  CHECK(inca_live_objects == 0);
  puts("runtime ok");
  return 0;
}

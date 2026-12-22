// Inca runtime interface. Included first by every generated header.
#ifndef INCA_H
#define INCA_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct inca_type inca_type;

// Every class instance starts with this header; fields follow at offset 16.
typedef struct inca_object {
  const inca_type *type;
  uint64_t refs;
} inca_object;

_Static_assert(sizeof(inca_object) == 16, "object header size is part of every layout");

typedef struct inca_string inca_string;
typedef struct inca_array inca_array;

// Generated code must use these macros and never touch `refs` directly, so the
// counting strategy can change without changing the emitter.
void inca_retain(void *object);
void inca_release(void *object);
#define INCA_RETAIN(object) inca_retain(object)
#define INCA_RELEASE(object) inca_release(object)

#endif

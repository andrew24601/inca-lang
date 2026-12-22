#include "bytes.h"

static uint8_t *at(const inca_array *bytes, int32_t position) { return (uint8_t *)bytes->data + position; }

void inca_blob_resize(inca_array *bytes, int32_t length) {
  if (length > bytes->capacity) {
    int32_t doubled = bytes->capacity > INT32_MAX / 2 ? INT32_MAX : bytes->capacity * 2;
    inca_array_reserve(bytes, length > doubled ? length : doubled);
  }
  if (length > bytes->length) memset(at(bytes, bytes->length), 0, (size_t)(length - bytes->length));
  bytes->length = length;
}

void inca_blob_store(inca_array *bytes, int32_t position, int64_t value, int32_t width, bool little) {
  for (int32_t i = 0; i < width; i++) {
    at(bytes, position)[little ? i : width - 1 - i] = (uint8_t)((uint64_t)value >> (8 * i));
  }
}

int64_t inca_blob_load(const inca_array *bytes, int32_t position, int32_t width, bool little) {
  uint64_t value = 0;
  for (int32_t i = 0; i < width; i++) value |= (uint64_t)at(bytes, position)[little ? i : width - 1 - i] << (8 * i);
  return (int64_t)value;
}

void inca_blob_store_array(inca_array *bytes, int32_t position, const inca_array *value) {
  if (value->length) memcpy(at(bytes, position), value->data, (size_t)value->length);
}
void inca_blob_store_text(inca_array *bytes, int32_t position, const char *value) {
  size_t length = (size_t)INCA_STRING_OF(value)->length;
  if (length) memcpy(at(bytes, position), value, length);
}
inca_string *inca_blob_text(const inca_array *bytes, int32_t position, int32_t length) {
  return inca_text_sized(length ? (const char *)at(bytes, position) : "", length);
}

int32_t inca_blob_find(const inca_array *bytes, int32_t position, const inca_array *candidates) {
  bool wanted[256] = {false};
  for (int32_t i = 0; i < candidates->length; i++) wanted[*at(candidates, i)] = true;
  for (int32_t i = position; i < bytes->length; i++) if (wanted[*at(bytes, i)]) return i;
  return -1;
}

int64_t inca_blob_float_bits(float value) { uint32_t bits; memcpy(&bits, &value, sizeof bits); return bits; }
int64_t inca_blob_double_bits(double value) { int64_t bits; memcpy(&bits, &value, sizeof bits); return bits; }
float inca_blob_float(int64_t bits) { uint32_t low = (uint32_t)bits; float value; memcpy(&value, &low, sizeof value); return value; }
double inca_blob_double(int64_t bits) { double value; memcpy(&value, &bits, sizeof value); return value; }

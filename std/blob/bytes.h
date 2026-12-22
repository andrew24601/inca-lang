#include "inca.h"
// Callers check every position.
void inca_blob_resize(inca_array *bytes, int32_t length);
void inca_blob_store(inca_array *bytes, int32_t position, int64_t value, int32_t width, bool little);
void inca_blob_store_array(inca_array *bytes, int32_t position, const inca_array *value);
void inca_blob_store_text(inca_array *bytes, int32_t position, const char *value);
int64_t inca_blob_load(const inca_array *bytes, int32_t position, int32_t width, bool little);
inca_string *inca_blob_text(const inca_array *bytes, int32_t position, int32_t length);
int32_t inca_blob_find(const inca_array *bytes, int32_t position, const inca_array *candidates);
int64_t inca_blob_float_bits(float value);
int64_t inca_blob_double_bits(double value);
float inca_blob_float(int64_t bits);
double inca_blob_double(int64_t bits);

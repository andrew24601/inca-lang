#include "inca.h"
// `encoding` is the value of a TextEncoding. When not lossy, a failure gives
// an empty result and a status: one more than the value of an EncodingError.
inca_array *inca_text_encode(const char *value, int32_t encoding, bool lossy);
inca_string *inca_text_decode(const inca_array *bytes, int32_t position, int32_t length, int32_t encoding, bool lossy);
int32_t inca_text_status(void);

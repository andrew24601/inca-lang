#include "inca.h"
// How data is wrapped: not at all, or as gzip does.
enum { INCA_ZLIB_RAW, INCA_ZLIB_GZIP };
inca_array *inca_zlib_deflate(const inca_array *data, int32_t wrapping);
// NULL if the data is damaged; inca_zlib_problem says how.
inca_array *inca_zlib_inflate(const inca_array *data, int32_t wrapping);
const char *inca_zlib_problem(void);
int64_t inca_zlib_crc32(const inca_array *data);

// Compresses to gzip in steps. The last step has no data.
int64_t inca_zlib_encoder_new(void);
inca_array *inca_zlib_encoder_step(int64_t encoder, const inca_array *data, bool last);
void inca_zlib_encoder_free(int64_t encoder);

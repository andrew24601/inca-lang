#include "gzip.h"
#include <stdio.h>
#include <stdlib.h>
#include <zlib.h>

static _Thread_local char problem[200];
const char *inca_zlib_problem(void) { return problem; }

// What zlib says about its last call on the stream.
static void explain(const z_stream *stream, int code) {
  if (stream->msg) snprintf(problem, sizeof problem, ": %s", stream->msg);
  else snprintf(problem, sizeof problem, " with zlib code %d", code);
}

static _Noreturn void stop(const char *what, const z_stream *stream, int code) {
  explain(stream, code);
  char message[sizeof problem + 40];
  snprintf(message, sizeof message, "%s failed%s", what, problem);
  inca_panic("std/gzip", 0, message);
}

static int window(int32_t wrapping) { return wrapping == INCA_ZLIB_GZIP ? MAX_WBITS + 16 : -MAX_WBITS; }

static void begin(z_stream *stream, int32_t wrapping) {
  *stream = (z_stream){0};
  int code = deflateInit2(stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, window(wrapping), 8, Z_DEFAULT_STRATEGY);
  if (code != Z_OK) stop("Starting to compress", stream, code);
}

static void give(z_stream *stream, const inca_array *data) {
  stream->next_in = data->data;
  stream->avail_in = (uInt)data->length;
}

// Has zlib write at the end of the array, with at least some room there.
static int step(z_stream *stream, int (*work)(z_stream *, int), int flush, inca_array *output) {
  if (output->length == output->capacity) {
    if (output->capacity == INT32_MAX) inca_panic("std/gzip", 0, "The data does not fit in an array");
    inca_array_reserve(output, output->capacity > INT32_MAX / 2 ? INT32_MAX : output->capacity * 2);
  }
  stream->next_out = (Bytef *)output->data + output->length;
  stream->avail_out = (uInt)(output->capacity - output->length);
  int code = work(stream, flush);
  output->length = output->capacity - (int32_t)stream->avail_out;
  return code;
}

// Compresses all that the stream was given.
static inca_array *compress_all(z_stream *stream, int flush) {
  uLong most = deflateBound(stream, stream->avail_in);
  inca_array *output = inca_array_new(&inca_element_byte, most > INT32_MAX ? INT32_MAX : (int32_t)most);
  while (true) {
    int code = step(stream, deflate, flush, output);
    if (code == Z_STREAM_END) return output;
    if (code != Z_OK) stop("Compressing", stream, code);
    if (flush == Z_NO_FLUSH && !stream->avail_in && stream->avail_out) return output;
  }
}

inca_array *inca_zlib_deflate(const inca_array *data, int32_t wrapping) {
  z_stream stream;
  begin(&stream, wrapping);
  give(&stream, data);
  inca_array *output = compress_all(&stream, Z_FINISH);
  deflateEnd(&stream);
  return output;
}

inca_array *inca_zlib_inflate(const inca_array *data, int32_t wrapping) {
  z_stream stream = {0};
  int code = inflateInit2(&stream, window(wrapping));
  if (code != Z_OK) {
    explain(&stream, code);
    return NULL;
  }
  give(&stream, data);
  int32_t guess = data->length < INT32_MAX / 4 ? data->length * 4 : INT32_MAX;
  inca_array *output = inca_array_new(&inca_element_byte, guess < 1024 ? 1024 : guess);
  do code = step(&stream, inflate, Z_NO_FLUSH, output); while (code == Z_OK);
  if (code != Z_STREAM_END) {
    // Without more data to read, there is no progress to make.
    if (code == Z_BUF_ERROR) snprintf(problem, sizeof problem, ": truncated input");
    else explain(&stream, code);
    INCA_RELEASE(output);
    output = NULL;
  }
  inflateEnd(&stream);
  return output;
}

int64_t inca_zlib_crc32(const inca_array *data) { return (int64_t)crc32(crc32(0, NULL, 0), data->data, (uInt)data->length); }

int64_t inca_zlib_encoder_new(void) {
  z_stream *stream = malloc(sizeof *stream);
  if (!stream) abort();
  begin(stream, INCA_ZLIB_GZIP);
  return (int64_t)(intptr_t)stream;
}

inca_array *inca_zlib_encoder_step(int64_t encoder, const inca_array *data, bool last) {
  z_stream *stream = (z_stream *)(intptr_t)encoder;
  give(stream, data);
  return compress_all(stream, last ? Z_FINISH : Z_NO_FLUSH);
}

void inca_zlib_encoder_free(int64_t encoder) {
  z_stream *stream = (z_stream *)(intptr_t)encoder;
  deflateEnd(stream);
  free(stream);
}

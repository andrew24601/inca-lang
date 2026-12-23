#ifndef __APPLE__
#error "std/image needs macOS or iOS"
#endif
#include "image.h"
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// The values of ImageErrorKind.
enum { INVALID_ARGUMENT, INVALID_DATA, OUT_OF_BOUNDS, UNSUPPORTED_FORMAT, DECODE_FAILED, ENCODE_FAILED, IO_FAILED };

static _Thread_local int32_t kind;
static _Thread_local char message[300];
int32_t inca_image_kind(void) { return kind; }
const char *inca_image_message(void) { return message; }

// Keeps what went wrong for this thread, and returns NULL.
static inca_array *failed(int32_t why, const char *what) {
  kind = why;
  snprintf(message, sizeof message, "%s", what);
  return NULL;
}

// An array for so many pixels, whose contents are not set.
static inca_array *room(int32_t width, int32_t height) {
  int64_t size = (int64_t)width * height;
  if (size > INT32_MAX / 4) return failed(INVALID_ARGUMENT, "the image is too large");
  inca_array *pixels = inca_array_new(&inca_element_byte, (int32_t)size * 4);
  pixels->length = (int32_t)size * 4;
  return pixels;
}

inca_array *inca_image_blank(int32_t width, int32_t height) {
  inca_array *pixels = room(width, height);
  if (pixels) memset(pixels->data, 0, (size_t)pixels->length);
  return pixels;
}

inca_array *inca_image_take(const inca_array *bytes, bool straight) {
  inca_array *pixels = inca_array_new(&inca_element_byte, bytes->length);
  pixels->length = bytes->length;
  memcpy(pixels->data, bytes->data, (size_t)bytes->length);
  uint8_t *data = pixels->data;
  for (int32_t i = 0; straight && i < pixels->length; i += 4) {
    uint32_t alpha = data[i + 3];
    for (int c = 0; c < 3; c++) data[i + c] = (uint8_t)((data[i + c] * alpha + 127) / 255);
  }
  return pixels;
}

static void copy_rows(uint8_t *to, const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height) {
  const uint8_t *from = (const uint8_t *)pixels->data + ((size_t)y * (size_t)columns + (size_t)x) * 4;
  size_t row = (size_t)width * 4;
  for (int32_t i = 0; i < height; i++) memcpy(to + (size_t)i * row, from + (size_t)i * (size_t)columns * 4, row);
}

inca_array *inca_image_extract(const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height, bool straight) {
  inca_array *result = room(width, height);
  if (!result) return NULL;
  uint8_t *data = result->data;
  copy_rows(data, pixels, columns, x, y, width, height);
  for (int32_t i = 0; straight && i < result->length; i += 4) {
    uint32_t alpha = data[i + 3];
    for (int c = 0; c < 3; c++) {
      uint32_t value = alpha ? (data[i + c] * 255u + alpha / 2) / alpha : 0;
      data[i + c] = value > 255 ? 255 : (uint8_t)value;
    }
  }
  return result;
}

void inca_image_blit(
    inca_array *pixels, int32_t columns, const inca_array *source, int32_t source_columns,
    int32_t source_x, int32_t source_y, int32_t source_width, int32_t source_height, int32_t x, int32_t y,
    int32_t clip_x, int32_t clip_y, int32_t clip_width, int32_t clip_height, bool over) {
  // The part of the source that lands inside the clip rectangle.
  int64_t left = x < 0 ? -(int64_t)x : 0, top = y < 0 ? -(int64_t)y : 0;
  int64_t right = (int64_t)clip_width - x, bottom = (int64_t)clip_height - y;
  if (right > source_width) right = source_width;
  if (bottom > source_height) bottom = source_height;
  if (left >= right || top >= bottom) return;

  int32_t width = (int32_t)(right - left), height = (int32_t)(bottom - top);
  size_t row = (size_t)width * 4;
  source_x += (int32_t)left;
  source_y += (int32_t)top;
  uint8_t *copy = NULL;
  const uint8_t *from = (const uint8_t *)source->data + ((size_t)source_y * (size_t)source_columns + (size_t)source_x) * 4;
  size_t from_row = (size_t)source_columns * 4;
  if (source == pixels) {
    // What is written must not be read again.
    copy = malloc(row * (size_t)height);
    if (!copy) inca_panic("std/image", 0, "Out of memory");
    copy_rows(copy, source, source_columns, source_x, source_y, width, height);
    from = copy;
    from_row = row;
  }
  size_t start_x = (size_t)(clip_x + x + left), start_y = (size_t)(clip_y + y + top);
  uint8_t *to = (uint8_t *)pixels->data + (start_y * (size_t)columns + start_x) * 4;
  for (int32_t i = 0; i < height; i++, from += from_row, to += (size_t)columns * 4) {
    if (!over) {
      memcpy(to, from, row);
      continue;
    }
    for (size_t at = 0; at < row; at += 4) {
      uint32_t rest = 255u - from[at + 3];
      for (int c = 0; c < 4; c++) {
        uint32_t value = from[at + c] + (to[at + c] * rest + 127) / 255;
        to[at + c] = value > 255 ? 255 : (uint8_t)value;
      }
    }
  }
  free(copy);
}

// ImageIO leaves objects for the nearest pool to release. Threads that run
// `async` work have none, and never end, so each call here brings its own.
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);

enum { LAYOUT = kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big };

// ---- Drawing ---------------------------------------------------------------

// Draws over the whole of a new image.
static inca_array *draw(CGImageRef image, int32_t width, int32_t height, CGInterpolationQuality quality, int32_t kind) {
  inca_array *pixels = inca_image_blank(width, height);
  if (!pixels) return NULL;
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef context = space
      ? CGBitmapContextCreate(pixels->data, (size_t)width, (size_t)height, 8, (size_t)width * 4, space, LAYOUT) : NULL;
  CGColorSpaceRelease(space);
  if (!context) {
    INCA_RELEASE(pixels);
    return failed(kind, "could not create a bitmap to draw in");
  }
  CGContextSetInterpolationQuality(context, quality);
  CGContextSetBlendMode(context, kCGBlendModeCopy);
  CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
  CGContextRelease(context);
  return pixels;
}

// An image that uses the array's bytes, and has to go before the array.
static CGImageRef image_of(const inca_array *pixels, int32_t width, int32_t height) {
  CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels->data, (size_t)pixels->length, NULL);
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef image = provider && space
      ? CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, space, LAYOUT, provider, NULL, false, kCGRenderingIntentDefault)
      : NULL;
  CGColorSpaceRelease(space);
  CGDataProviderRelease(provider);
  return image;
}

inca_array *inca_image_resize(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height,
    int32_t new_width, int32_t new_height, int32_t resampling) {
  static const CGInterpolationQuality qualities[] = {kCGInterpolationNone, kCGInterpolationLow, kCGInterpolationHigh};
  inca_array *part = inca_image_extract(pixels, columns, x, y, width, height, false);
  if (!part) return NULL;
  void *pool = objc_autoreleasePoolPush();
  CGImageRef image = image_of(part, width, height);
  inca_array *result = image ? draw(image, new_width, new_height, qualities[resampling], INVALID_DATA)
                             : failed(INVALID_DATA, "could not create the resize source image");
  CGImageRelease(image);
  objc_autoreleasePoolPop(pool);
  INCA_RELEASE(part);
  return result;
}

// ---- Reading ---------------------------------------------------------------

static _Thread_local int32_t decoded_width, decoded_height;
int32_t inca_image_width(void) { return decoded_width; }
int32_t inca_image_height(void) { return decoded_height; }

static inca_array *decode_first(CGImageSourceRef source) {
  if (!source || CGImageSourceGetCount(source) == 0) return failed(DECODE_FAILED, "encoded data does not contain an image");
  // A thumbnail without a size limit is the image itself, turned as its
  // metadata says.
  const void *keys[] = {
    kCGImageSourceCreateThumbnailFromImageAlways, kCGImageSourceCreateThumbnailWithTransform, kCGImageSourceShouldCacheImmediately};
  const void *values[] = {kCFBooleanTrue, kCFBooleanTrue, kCFBooleanTrue};
  CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, options);
  CFRelease(options);
  if (!image) return failed(DECODE_FAILED, "ImageIO could not decode the first image frame");
  size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
  inca_array *pixels = NULL;
  if (width == 0 || height == 0 || width > INT32_MAX || height > INT32_MAX || (uint64_t)width * height > INT32_MAX / 4) {
    failed(INVALID_DATA, "decoded image dimensions are invalid or too large");
  } else {
    pixels = draw(image, (int32_t)width, (int32_t)height, kCGInterpolationDefault, DECODE_FAILED);
    decoded_width = (int32_t)width;
    decoded_height = (int32_t)height;
  }
  CGImageRelease(image);
  return pixels;
}

static inca_array *decode_data(CFDataRef data) {
  CGImageSourceRef source = data ? CGImageSourceCreateWithData(data, NULL) : NULL;
  inca_array *pixels = decode_first(source);
  if (source) CFRelease(source);
  return pixels;
}

inca_array *inca_image_decode(const inca_array *bytes) {
  void *pool = objc_autoreleasePoolPush();
  CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, bytes->data, bytes->length, kCFAllocatorNull);
  inca_array *pixels = decode_data(data);
  if (data) CFRelease(data);
  objc_autoreleasePoolPop(pool);
  return pixels;
}

static inca_array *unreadable(int error) {
  char message[200];
  snprintf(message, sizeof message, "could not read image file: %s", strerror(error));
  return failed(IO_FAILED, message);
}

inca_array *inca_image_read(const char *path) {
  int file = open(path, O_RDONLY | O_CLOEXEC);
  if (file < 0) return unreadable(errno);
  struct stat info;
  int error = fstat(file, &info) != 0 ? errno : S_ISDIR(info.st_mode) ? EISDIR : 0;
  size_t size = error ? 0 : (size_t)info.st_size, length = 0;
  char *bytes = error ? NULL : malloc(size + 1);
  if (!error && !bytes) error = ENOMEM;
  while (!error && length < size) {
    ssize_t count = read(file, bytes + length, size - length);
    if (count < 0 && errno != EINTR) error = errno;
    if (count == 0) break;
    if (count > 0) length += (size_t)count;
  }
  close(file);
  if (error) {
    free(bytes);
    return unreadable(error);
  }
  void *pool = objc_autoreleasePoolPush();
  CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, (const UInt8 *)bytes, (CFIndex)length, kCFAllocatorNull);
  inca_array *pixels = decode_data(data);
  if (data) CFRelease(data);
  objc_autoreleasePoolPop(pool);
  free(bytes);
  return pixels;
}

// ---- Writing ---------------------------------------------------------------

// What macOS calls the format, or NULL if it cannot write that.
static CFStringRef type_of(int32_t format) {
  const CFStringRef types[] = {
    CFSTR("public.png"), CFSTR("public.jpeg"), CFSTR("public.heic"), CFSTR("public.tiff"), CFSTR("com.compuserve.gif")};
  if (format < 0 || format > 4) return NULL;
  CFArrayRef known = CGImageDestinationCopyTypeIdentifiers();
  bool found = known && CFArrayContainsValue(known, CFRangeMake(0, CFArrayGetCount(known)), types[format]);
  if (known) CFRelease(known);
  return found ? types[format] : NULL;
}

// Uses up the destination.
static bool put(CGImageDestinationRef destination, CGImageRef image, int32_t format, double quality) {
  CFDictionaryRef properties = NULL;
  if (format == 1 || format == 2) {
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberDoubleType, &quality);
    const void *keys[] = {kCGImageDestinationLossyCompressionQuality}, *values[] = {number};
    properties = CFDictionaryCreate(NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(number);
  }
  CGImageDestinationAddImage(destination, image, properties);
  if (properties) CFRelease(properties);
  bool done = CGImageDestinationFinalize(destination);
  CFRelease(destination);
  return done;
}

static bool write_image(CGImageRef image, const char *path, CFStringRef type, int32_t format, double quality) {
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
  if (!url) return failed(INVALID_ARGUMENT, "image path is not valid");
  CGImageDestinationRef destination = CGImageDestinationCreateWithURL(url, type, 1, NULL);
  CFRelease(url);
  if (!destination) return failed(IO_FAILED, "could not create the image output file");
  return put(destination, image, format, quality) || failed(IO_FAILED, "ImageIO could not write the encoded image file");
}

static inca_array *encode_image(CGImageRef image, CFStringRef type, int32_t format, double quality) {
  CFMutableDataRef data = CFDataCreateMutable(NULL, 0);
  CGImageDestinationRef destination = CGImageDestinationCreateWithData(data, type, 1, NULL);
  inca_array *bytes = NULL;
  if (!destination) failed(ENCODE_FAILED, "could not create an in-memory image encoder");
  else if (!put(destination, image, format, quality)) failed(ENCODE_FAILED, "ImageIO could not finalize the encoded image blob");
  else if (CFDataGetLength(data) > INT32_MAX) failed(ENCODE_FAILED, "the encoded image is too large");
  else bytes = inca_array_of(&inca_element_byte, CFDataGetBytePtr(data), (int32_t)CFDataGetLength(data));
  CFRelease(data);
  return bytes;
}

// Writes to `path`, or gives the bytes in `*bytes` without one.
static bool save(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height,
    const char *path, int32_t format, double quality, inca_array **bytes) {
  CFStringRef type = type_of(format);
  if (!type) return failed(UNSUPPORTED_FORMAT, "the requested image encoder is not available on this OS");
  inca_array *part = inca_image_extract(pixels, columns, x, y, width, height, false);
  if (!part) return false;
  CGImageRef image = image_of(part, width, height);
  bool done = false;
  if (!image) failed(ENCODE_FAILED, "could not create an image for encoding");
  else if (path) done = write_image(image, path, type, format, quality);
  else done = (*bytes = encode_image(image, type, format, quality));
  CGImageRelease(image);
  INCA_RELEASE(part);
  return done;
}

bool inca_image_write(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height,
    const char *path, int32_t format, double quality) {
  void *pool = objc_autoreleasePoolPush();
  bool done = save(pixels, columns, x, y, width, height, path, format, quality, NULL);
  objc_autoreleasePoolPop(pool);
  return done;
}

inca_array *inca_image_encode(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height, int32_t format, double quality) {
  inca_array *bytes = NULL;
  void *pool = objc_autoreleasePoolPush();
  save(pixels, columns, x, y, width, height, NULL, format, quality, &bytes);
  objc_autoreleasePoolPop(pool);
  return bytes;
}

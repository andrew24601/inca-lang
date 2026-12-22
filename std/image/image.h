#include "inca.h"
// Pixels are rows of 4 bytes from the top: red, green, blue and alpha, with
// the colors already multiplied by alpha. A rectangle lies within its image,
// whose rows are `columns` pixels long.
//
// What returns an array returns NULL if it fails. Then inca_image_kind is the
// value of an ImageErrorKind, and inca_image_message says more.
int32_t inca_image_kind(void);
const char *inca_image_message(void);

inca_array *inca_image_blank(int32_t width, int32_t height);
// Copies pixels, and multiplies the colors by alpha if that is still to do.
inca_array *inca_image_take(const inca_array *bytes, bool straight);
// Copies a rectangle, and undoes that multiplication if asked to.
inca_array *inca_image_extract(const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height, bool straight);
// `x` and `y` are relative to the clip rectangle, which nothing outside of
// changes. The two images may be the same one.
void inca_image_blit(
    inca_array *pixels, int32_t columns, const inca_array *source, int32_t source_columns,
    int32_t source_x, int32_t source_y, int32_t source_width, int32_t source_height, int32_t x, int32_t y,
    int32_t clip_x, int32_t clip_y, int32_t clip_width, int32_t clip_height, bool over);

// Files and scaling, which the operating system does. Writing a file returns
// false if it fails.

// The first image of a file or of its contents, turned upright.
inca_array *inca_image_read(const char *path);
inca_array *inca_image_decode(const inca_array *bytes);
// The size of what this thread decoded last.
int32_t inca_image_width(void);
int32_t inca_image_height(void);

inca_array *inca_image_resize(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height,
    int32_t new_width, int32_t new_height, int32_t resampling);

// `format` is the value of an ImageFormat.
bool inca_image_write(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height,
    const char *path, int32_t format, double quality);
inca_array *inca_image_encode(
    const inca_array *pixels, int32_t columns, int32_t x, int32_t y, int32_t width, int32_t height, int32_t format, double quality);

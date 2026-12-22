#include "text.h"

enum { UTF8, UTF16_LE, UTF16_BE, LATIN1, WINDOWS1252, CP437, ASCII };
enum { OK, INVALID_DATA, UNREPRESENTABLE, TOO_LARGE };
static _Thread_local int32_t status;
int32_t inca_text_status(void) { return status; }

// What bytes 0x80 and up stand for. Windows-1252 differs from Latin-1 only in
// the first 32 of them.
static const uint16_t windows1252[32] = {
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
};
static const uint16_t cp437[128] = {
  0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7,
  0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5,
  0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9,
  0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192,
  0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA,
  0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB,
  0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556,
  0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510,
  0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F,
  0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567,
  0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B,
  0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580,
  0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4,
  0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229,
  0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248,
  0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0,
};

// The code point at `*at`, or -1 if the bytes there are not UTF-8.
static int32_t next_point(const uint8_t *bytes, int64_t length, int64_t *at) {
  uint8_t first = bytes[*at];
  if (first < 0x80) return (*at)++, first;
  int width = first >= 0xC2 && first <= 0xDF ? 2 : first >= 0xE0 && first <= 0xEF ? 3 : first >= 0xF0 && first <= 0xF4 ? 4 : 0;
  if (width == 0 || *at + width > length) return -1;
  int32_t point = first & (0xFF >> (width + 1));
  for (int i = 1; i < width; i++) {
    uint8_t more = bytes[*at + i];
    if ((more & 0xC0) != 0x80) return -1;
    point = point << 6 | (more & 0x3F);
  }
  static const int32_t least[] = {0, 0, 0x80, 0x800, 0x10000};
  if (point < least[width] || point > 0x10FFFF || (point >= 0xD800 && point <= 0xDFFF)) return -1;
  *at += width;
  return point;
}

static int put_point(uint8_t *out, uint32_t point) {
  if (point < 0x80) return out[0] = (uint8_t)point, 1;
  int width = point < 0x800 ? 2 : point < 0x10000 ? 3 : 4;
  for (int i = width - 1; i > 0; i--, point >>= 6) out[i] = (uint8_t)(0x80 | (point & 0x3F));
  out[0] = (uint8_t)((0xF00 >> width) | point);
  return width;
}

// The byte for a code point in a one-byte encoding, or -1.
static int one_byte(int32_t point, int32_t encoding) {
  if (point < 0x80) return point;
  if (encoding == LATIN1) return point <= 0xFF ? point : -1;
  if (encoding == WINDOWS1252 && point >= 0xA0 && point <= 0xFF) return point;
  const uint16_t *table = encoding == WINDOWS1252 ? windows1252 : cp437;
  int count = encoding == WINDOWS1252 ? 32 : encoding == CP437 ? 128 : 0;
  for (int i = 0; i < count; i++) if (table[i] == point) return 0x80 + i;
  return -1;
}

static int32_t point_of(uint8_t byte, int32_t encoding) {
  if (byte < 0x80 || encoding == LATIN1) return byte;
  if (encoding == ASCII) return -1;
  if (encoding == CP437) return cp437[byte - 0x80];
  return byte < 0xA0 ? windows1252[byte - 0x80] : byte;
}

static int put_unit(uint8_t *out, uint32_t unit, int32_t encoding) {
  out[encoding == UTF16_BE] = (uint8_t)unit;
  out[encoding == UTF16_LE] = (uint8_t)(unit >> 8);
  return 2;
}
static uint32_t unit_at(const uint8_t *bytes, int32_t encoding) {
  return (uint32_t)bytes[encoding == UTF16_BE] | (uint32_t)bytes[encoding == UTF16_LE] << 8;
}

static inca_array *failed(inca_array *out, int32_t why) {
  out->length = 0;
  status = why;
  return out;
}

inca_array *inca_text_encode(const char *value, int32_t encoding, bool lossy) {
  const uint8_t *bytes = (const uint8_t *)value;
  int64_t length = INCA_STRING_OF(value)->length;
  // No encoding needs more than two bytes for each byte of UTF-8.
  if (length > INT32_MAX / 2) return failed(inca_array_new(&inca_element_byte, 0), TOO_LARGE);
  inca_array *out = inca_array_new(&inca_element_byte, (int32_t)length * 2);
  uint8_t *to = out->data;
  for (int64_t at = 0; at < length;) {
    int32_t point = next_point(bytes, length, &at);
    if (point < 0) {
      if (!lossy) return failed(out, INVALID_DATA);
      point = '?';
      at++;
    }
    if (encoding == UTF8) to += put_point(to, (uint32_t)point);
    else if (encoding == UTF16_LE || encoding == UTF16_BE) {
      if (point > 0xFFFF) {
        to += put_unit(to, 0xD800 + ((uint32_t)(point - 0x10000) >> 10), encoding);
        point = 0xDC00 + ((point - 0x10000) & 0x3FF);
      }
      to += put_unit(to, (uint32_t)point, encoding);
    } else {
      int byte = one_byte(point, encoding);
      if (byte < 0) {
        if (!lossy) return failed(out, UNREPRESENTABLE);
        byte = '?';
      }
      *to++ = (uint8_t)byte;
    }
  }
  if (out->data) out->length = (int32_t)(to - (uint8_t *)out->data);
  status = OK;
  return out;
}

inca_string *inca_text_decode(const inca_array *source, int32_t position, int32_t length, int32_t encoding, bool lossy) {
  const uint8_t *bytes = length ? (const uint8_t *)source->data + position : (const uint8_t *)"";
  // At most three bytes of UTF-8 come from each byte.
  inca_array *buffer = inca_array_new(&inca_element_byte, 0);
  if (length > INT32_MAX / 3) {
    INCA_RELEASE(buffer);
    status = TOO_LARGE;
    return inca_text_sized("", 0);
  }
  inca_array_reserve(buffer, length * 3);
  uint8_t *to = buffer->data;
  bool wrong = false;
  for (int64_t at = 0; at < length && (lossy || !wrong);) {
    int32_t point;
    if (encoding == UTF8) {
      point = next_point(bytes, length, &at);
      if (point < 0) at++;
    } else if (encoding == UTF16_LE || encoding == UTF16_BE) {
      point = -1;
      if (at + 1 < length) {
        uint32_t unit = unit_at(bytes + at, encoding);
        if (unit < 0xD800 || unit > 0xDFFF) point = (int32_t)unit;
        else if (unit < 0xDC00 && at + 3 < length) {
          uint32_t low = unit_at(bytes + at + 2, encoding);
          if (low >= 0xDC00 && low <= 0xDFFF) {
            point = (int32_t)(0x10000 + ((unit - 0xD800) << 10 | (low - 0xDC00)));
            at += 2;
          }
        }
      }
      at += 2;
    } else point = point_of(bytes[at++], encoding);
    if (point < 0) wrong = true;
    to += put_point(to, point < 0 ? 0xFFFD : (uint32_t)point);
  }
  status = wrong && !lossy ? INVALID_DATA : OK;
  int64_t size = status == OK && length ? to - (uint8_t *)buffer->data : 0;
  inca_string *text = inca_text_sized(size ? buffer->data : "", size);
  INCA_RELEASE(buffer);
  return text;
}

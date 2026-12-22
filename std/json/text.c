#include "text.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

// ---- Parsing ---------------------------------------------------------------

typedef struct {
  const char *text;
  int64_t length;
  int64_t at;
  inca_array *problems;
} Parser;

// Deeper nesting than this would risk running out of stack.
enum { DEEPEST = 10000 };

static bool more(const Parser *p) { return p->at < p->length; }
static char peek(const Parser *p) { return more(p) ? p->text[p->at] : '\0'; }
static bool is_digit(char c) { return c >= '0' && c <= '9'; }

static void skip_space(Parser *p) {
  while (more(p) && (peek(p) == ' ' || (peek(p) >= '\t' && peek(p) <= '\r'))) p->at++;
}

// Always false, so that callers can return it.
static bool fail(Parser *p, const char *message) {
  int line = 1, column = 1;
  for (int64_t i = 0; i < p->at && i < p->length; i++) {
    if (p->text[i] == '\n') { line++; column = 1; } else column++;
  }
  char full[160];
  snprintf(full, sizeof full, "%s at line %d, column %d", message, line, column);
  inca_string *text = inca_text_from(full);
  inca_array_push(p->problems, &text);
  return false;
}

static bool word(Parser *p, const char *expected) {
  size_t length = strlen(expected);
  if (p->length - p->at < (int64_t)length || memcmp(p->text + p->at, expected, length) != 0) return fail(p, "Invalid token");
  p->at += (int64_t)length;
  return true;
}

static bool hex(Parser *p, uint32_t *value) {
  *value = 0;
  for (int i = 0; i < 4; i++) {
    if (!more(p)) return fail(p, "Incomplete unicode escape");
    char c = p->text[p->at++];
    int digit = is_digit(c) ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
    if (digit < 0) return fail(p, "Invalid unicode escape");
    *value = *value << 4 | (uint32_t)digit;
  }
  return true;
}

static bool escaped_char(Parser *p, uint32_t *value) {
  if (!hex(p, value)) return false;
  if (*value >= 0xD800 && *value <= 0xDBFF) {
    if (p->length - p->at < 2 || p->text[p->at] != '\\' || p->text[p->at + 1] != 'u') return fail(p, "Expected unicode low surrogate");
    p->at += 2;
    uint32_t low;
    if (!hex(p, &low)) return false;
    if (low < 0xDC00 || low > 0xDFFF) return fail(p, "Invalid unicode low surrogate");
    *value = 0x10000 + ((*value - 0xD800) << 10) + (low - 0xDC00);
  } else if (*value >= 0xDC00 && *value <= 0xDFFF) return fail(p, "Unexpected unicode low surrogate");
  return true;
}

static size_t put_char(char *out, uint32_t c) {
  if (c < 0x80) { out[0] = (char)c; return 1; }
  if (c < 0x800) { out[0] = (char)(0xC0 | c >> 6); out[1] = (char)(0x80 | (c & 0x3F)); return 2; }
  if (c < 0x10000) {
    out[0] = (char)(0xE0 | c >> 12); out[1] = (char)(0x80 | (c >> 6 & 0x3F)); out[2] = (char)(0x80 | (c & 0x3F));
    return 3;
  }
  out[0] = (char)(0xF0 | c >> 18); out[1] = (char)(0x80 | (c >> 12 & 0x3F)); out[2] = (char)(0x80 | (c >> 6 & 0x3F)); out[3] = (char)(0x80 | (c & 0x3F));
  return 4;
}

// NULL after a failure.
static inca_string *string(Parser *p) {
  if (peek(p) != '"') { fail(p, "Expected JSON string"); return NULL; }
  int64_t start = ++p->at;
  while (more(p) && peek(p) != '"' && peek(p) != '\\' && (unsigned char)peek(p) >= 0x20) p->at++;
  if (peek(p) == '"') return inca_text_sized(p->text + start, p->at++ - start);
  // Something to decode, which never gets longer than it was.
  int64_t end = p->at;
  while (end < p->length && p->text[end] != '"') end += p->text[end] == '\\' ? 2 : 1;
  char *out = malloc((size_t)((end < p->length ? end : p->length) - start) + 4);
  if (!out) abort();
  size_t used = (size_t)(p->at - start);
  memcpy(out, p->text + start, used);
  while (more(p)) {
    char c = p->text[p->at++];
    if (c == '"') {
      inca_string *result = inca_text_sized(out, (int64_t)used);
      free(out);
      return result;
    }
    if ((unsigned char)c < 0x20) { fail(p, "Unescaped control character in string"); free(out); return NULL; }
    if (c != '\\') { out[used++] = c; continue; }
    if (!more(p)) { fail(p, "Unterminated escape sequence"); free(out); return NULL; }
    c = p->text[p->at++];
    switch (c) {
      case '"': case '\\': case '/': out[used++] = c; break;
      case 'b': out[used++] = '\b'; break;
      case 'f': out[used++] = '\f'; break;
      case 'n': out[used++] = '\n'; break;
      case 'r': out[used++] = '\r'; break;
      case 't': out[used++] = '\t'; break;
      case 'u': {
        uint32_t value;
        if (!escaped_char(p, &value)) { free(out); return NULL; }
        used += put_char(out + used, value);
        break;
      }
      default: fail(p, "Invalid escape sequence"); free(out); return NULL;
    }
  }
  free(out);
  fail(p, "Unterminated string literal");
  return NULL;
}

static bool digits(Parser *p) {
  if (!is_digit(peek(p))) return false;
  while (is_digit(peek(p))) p->at++;
  return true;
}

static bool number(Parser *p, inca_serial *result) {
  int64_t start = p->at;
  bool whole = true;
  if (peek(p) == '-') p->at++;
  if (peek(p) == '0') {
    p->at++;
    if (is_digit(peek(p))) return fail(p, "Leading zeros are not allowed in JSON numbers");
  } else if (!digits(p)) return fail(p, "Invalid JSON number");
  if (peek(p) == '.') {
    whole = false;
    p->at++;
    if (!digits(p)) return fail(p, "Invalid JSON number");
  }
  if (peek(p) == 'e' || peek(p) == 'E') {
    whole = false;
    p->at++;
    if (peek(p) == '+' || peek(p) == '-') p->at++;
    if (!digits(p)) return fail(p, "Invalid JSON number exponent");
  }
  // The text goes on after the number, with something that cannot be part of
  // it, or ends with a zero byte.
  if (whole) {
    errno = 0;
    long long value = strtoll(p->text + start, NULL, 10);
    if (errno != ERANGE) {
      int32_t small = (int32_t)value;
      int64_t large = value;
      *result = value == small ? inca_serial_scalar(&inca_element_int, &small) : inca_serial_scalar(&inca_element_long, &large);
      return true;
    }
  }
  errno = 0;
  double value = strtod(p->text + start, NULL);
  if (errno == ERANGE || !isfinite(value)) return fail(p, "JSON number out of range");
  *result = inca_serial_scalar(&inca_element_double, &value);
  return true;
}

static bool any(Parser *p, inca_serial *result, int depth);

static bool array(Parser *p, inca_serial *result, int depth) {
  inca_array *values = inca_array_new(&inca_element_serial, 0);
  p->at++;
  skip_space(p);
  if (peek(p) == ']') p->at++;
  else while (true) {
    inca_serial item;
    if (!any(p, &item, depth)) { inca_release(values); return false; }
    inca_array_push(values, &item);
    skip_space(p);
    char c = peek(p);
    if (c == ']') { p->at++; break; }
    if (c != ',') { inca_release(values); return fail(p, "Expected ',' or ']'"); }
    p->at++;
    skip_space(p);
  }
  *result = inca_serial_array(values);
  return true;
}

static bool object(Parser *p, inca_serial *result, int depth) {
  inca_map *values = inca_map_new(&inca_element_string, &inca_element_serial, 0);
  p->at++;
  skip_space(p);
  if (peek(p) == '}') p->at++;
  else while (true) {
    inca_string *key = string(p);
    if (!key) { inca_release(values); return false; }
    skip_space(p);
    if (peek(p) != ':') { inca_release(key); inca_release(values); return fail(p, "Expected ':' after object key"); }
    p->at++;
    skip_space(p);
    inca_serial value;
    if (!any(p, &value, depth)) { inca_release(key); inca_release(values); return false; }
    inca_map_put(values, &key, &value);
    skip_space(p);
    char c = peek(p);
    if (c == '}') { p->at++; break; }
    if (c != ',') { inca_release(values); return fail(p, "Expected ',' or '}'"); }
    p->at++;
    skip_space(p);
  }
  *result = inca_serial_object(values);
  return true;
}

static bool any(Parser *p, inca_serial *result, int depth) {
  if (!more(p)) return fail(p, "Unexpected end of JSON input");
  if (depth == DEEPEST) return fail(p, "JSON is nested too deeply");
  char c = peek(p);
  bool yes = c == 't';
  switch (c) {
    case 'n': *result = (inca_serial){0}; return word(p, "null");
    case 't': case 'f': *result = inca_serial_scalar(&inca_element_bool, &yes); return word(p, yes ? "true" : "false");
    case '[': return array(p, result, depth + 1);
    case '{': return object(p, result, depth + 1);
    case '"': {
      inca_string *text = string(p);
      if (text) *result = inca_serial_text(text);
      return text != NULL;
    }
    default: return c == '-' || is_digit(c) ? number(p, result) : fail(p, "Unexpected character in JSON input");
  }
}

inca_serial inca_json_parse(const char *text, inca_array *problems) {
  Parser p = {text, INCA_STRING_OF(text)->length, 0, problems};
  inca_serial result = {0};
  skip_space(&p);
  if (!any(&p, &result, 0)) return (inca_serial){0};
  skip_space(&p);
  if (more(&p)) {
    fail(&p, "Unexpected trailing characters");
    if (result.has) inca_any_release(result.value);
    return (inca_serial){0};
  }
  return result;
}

// ---- Formatting ------------------------------------------------------------

typedef struct { char *bytes; size_t length, capacity; } Text;

static void put(Text *out, const void *bytes, size_t length) {
  if (out->length + length > out->capacity) {
    out->capacity = (out->length + length) * 2 + 64;
    out->bytes = realloc(out->bytes, out->capacity);
    if (!out->bytes) abort();
  }
  memcpy(out->bytes + out->length, bytes, length);
  out->length += length;
}
static void put_text(Text *out, const char *text) { put(out, text, strlen(text)); }

static void put_string(Text *out, const inca_string *text) {
  put(out, "\"", 1);
  int64_t start = 0;
  for (int64_t i = 0; i < text->length; i++) {
    unsigned char c = (unsigned char)text->bytes[i];
    if (c >= 0x20 && c != '"' && c != '\\') continue;
    put(out, text->bytes + start, (size_t)(i - start));
    start = i + 1;
    char code[8];
    char letter = c == '"' || c == '\\' ? (char)c : c == '\b' ? 'b' : c == '\f' ? 'f' : c == '\n' ? 'n' : c == '\r' ? 'r' : c == '\t' ? 't' : '\0';
    if (letter) snprintf(code, sizeof code, "\\%c", letter);
    else snprintf(code, sizeof code, "\\u%04x", c);
    put_text(out, code);
  }
  put(out, text->bytes + start, (size_t)(text->length - start));
  put(out, "\"", 1);
}

static void put_bytes(Text *out, const inca_array *array) {
  static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const uint8_t *bytes = array->data;
  put(out, "\"", 1);
  for (int32_t i = 0; i < array->length; i += 3) {
    int32_t left = array->length - i;
    uint32_t group = (uint32_t)bytes[i] << 16 | (left > 1 ? (uint32_t)bytes[i + 1] << 8 : 0) | (left > 2 ? bytes[i + 2] : 0);
    char code[4] = {alphabet[group >> 18], alphabet[group >> 12 & 63], left > 1 ? alphabet[group >> 6 & 63] : '=', left > 2 ? alphabet[group & 63] : '='};
    put(out, code, 4);
  }
  put(out, "\"", 1);
}

static void put_value(Text *out, const inca_serial *json) {
  if (!json->has) { put_text(out, "null"); return; }
  const void *payload = &json->value.payload;
  char number[40];
  switch (json->value.type->id) {
    case INCA_ID_BOOL: put_text(out, *(const bool *)payload ? "true" : "false"); break;
    case INCA_ID_STRING: put_string(out, json->value.payload.pointer); break;
    case INCA_ID_SERIAL_BYTES: put_bytes(out, json->value.payload.pointer); break;
    case INCA_ID_FLOAT: case INCA_ID_DOUBLE: {
      double value = inca_serial_double(json->value);
      if (isfinite(value)) snprintf(number, sizeof number, "%.17g", value);
      put_text(out, isfinite(value) ? number : "null");
      break;
    }
    case INCA_ID_SERIAL_ARRAY: {
      const inca_array *array = json->value.payload.pointer;
      put(out, "[", 1);
      for (int32_t i = 0; i < array->length; i++) {
        if (i > 0) put(out, ",", 1);
        put_value(out, (const inca_serial *)array->data + i);
      }
      put(out, "]", 1);
      break;
    }
    case INCA_ID_SERIAL_OBJECT: {
      const inca_map *map = json->value.payload.pointer;
      bool first = true;
      put(out, "{", 1);
      for (int32_t slot = 0; slot < map->used; slot++) {
        inca_string *const *key = inca_map_key(map, slot);
        if (!key) continue;
        if (!first) put(out, ",", 1);
        first = false;
        put_string(out, *key);
        put(out, ":", 1);
        put_value(out, inca_map_value(map, slot));
      }
      put(out, "}", 1);
      break;
    }
    default: snprintf(number, sizeof number, "%lld", (long long)inca_serial_long(json->value)); put_text(out, number); break;
  }
}

inca_string *inca_json_format(inca_serial value) {
  Text out = {0};
  put_value(&out, &value);
  inca_string *result = inca_text_sized(out.bytes, (int64_t)out.length);
  free(out.bytes);
  return result;
}

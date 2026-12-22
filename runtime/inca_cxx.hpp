// What generated bridges to C++ are made of. See src/emit/bridge.do.
#pragma once

#include "doof_runtime.hpp"

#include <new>
#include <optional>

namespace inca {

// ---- Objects: a C++ object is held by an Inca object of its own ----

template <class T> struct Holder {
  inca_object object;
  std::shared_ptr<T> value;
};

template <class T> void drop(void *object) {
  using Pointer = std::shared_ptr<T>;
  static_cast<Holder<T> *>(object)->value.~Pointer();
}

// NULL for an empty pointer, which only an optional may become.
template <class T> inca_object *give(const inca_type *type, std::shared_ptr<T> value) {
  if (!value) return nullptr;
  auto *holder = static_cast<Holder<T> *>(inca_new(type, sizeof(Holder<T>)));
  new (&holder->value) std::shared_ptr<T>(std::move(value));
  return &holder->object;
}

template <class T> T *present(T *object, const char *what) {
  if (!object) inca_panic("C++", 0, what);
  return object;
}

template <class T> std::shared_ptr<T> take(const void *object) {
  return object ? static_cast<const Holder<T> *>(object)->value : nullptr;
}

// ---- Text ----

inline std::string text(const inca_string *value) { return std::string(value->bytes, static_cast<size_t>(value->length)); }
inline std::optional<std::string> optional_text(const inca_string *value) {
  return value ? std::optional<std::string>(text(value)) : std::nullopt;
}
inline inca_string *give_text(const std::string &value) { return inca_text_sized(value.data(), static_cast<int64_t>(value.size())); }
inline inca_string *give_text(const std::optional<std::string> &value) { return value ? give_text(*value) : nullptr; }

// ---- Arrays: copied in both directions ----

template <class From, class Change> auto list(const inca_array *array, Change change) {
  using To = decltype(change(std::declval<From>()));
  if (!array) return std::shared_ptr<std::vector<To>>();
  auto *values = static_cast<const From *>(array->data);
  auto result = std::make_shared<std::vector<To>>();
  if constexpr (std::is_same_v<From, To> && !std::is_same_v<To, bool>) {
    if (array->length) result->assign(values, values + array->length);
  } else {
    result->reserve(static_cast<size_t>(array->length));
    for (int32_t i = 0; i < array->length; i++) result->push_back(change(values[i]));
  }
  return result;
}

template <class To, class From, class Change>
inca_array *give_list(const inca_element *element, const std::shared_ptr<std::vector<From>> &values, Change change) {
  if (!values) return nullptr;
  if (values->size() > INT32_MAX) inca_panic("C++", 0, "Array is too long");
  auto *array = inca_array_new(element, static_cast<int32_t>(values->size()));
  if constexpr (std::is_same_v<From, To> && !std::is_same_v<To, bool>) {
    if (!values->empty()) std::memcpy(array->data, values->data(), values->size() * sizeof(To));
    array->length = static_cast<int32_t>(values->size());
  } else {
    for (const auto &value : *values) {
      To changed = change(value);
      inca_array_push(array, &changed);
    }
  }
  return array;
}

// ---- Functions ----

// An Inca function that C++ keeps. Must be used on the program's own thread,
// since reference counts are not atomic.
class Kept {
 public:
  explicit Kept(inca_function *function) : function_(function) { INCA_RETAIN(function_); }
  Kept(const Kept &other) : function_(other.function_) { INCA_RETAIN(function_); }
  Kept &operator=(const Kept &) = delete;
  ~Kept() { INCA_RELEASE(function_); }
  inca_function *get() const { return function_; }

 private:
  inca_function *function_;
};

// An argument for a call, released after it.
template <class T> class Owned {
 public:
  explicit Owned(T *value) : value_(value) {}
  Owned(const Owned &) = delete;
  ~Owned() { INCA_RELEASE(value_); }
  T *get() const { return value_; }

 private:
  T *value_;
};

}  // namespace inca

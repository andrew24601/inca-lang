// The part of doof's runtime that C++ code written for doof packages uses, so
// that it compiles for Inca without changes.
#pragma once

#include <cmath>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

extern "C" {
#include "inca.h"
}

namespace doof {

template <class T> struct Success { T value; };
template <> struct Success<void> {};
template <class E> struct Failure { E error; };
template <> struct Failure<void> {};

template <class T, class E> using Result = std::variant<Success<T>, Failure<E>>;

template <class T, class E> bool is_success(const Result<T, E> &result) { return result.index() == 0; }
template <class T, class E> bool is_failure(const Result<T, E> &result) { return result.index() == 1; }
template <class T, class E> const T &success_value(const Result<T, E> &result) { return std::get<0>(result).value; }
template <class T, class E> const E &failure_error(const Result<T, E> &result) { return std::get<1>(result).error; }

template <class Signature> class callback;
template <class R, class... Args> class callback<R(Args...)> {
 public:
  callback() = default;
  template <class F, class = std::enable_if_t<!std::is_same_v<std::decay_t<F>, callback>>>
  callback(F function) : function_(std::move(function)) {}
  R call(Args... args) const { return function_(std::forward<Args>(args)...); }
  R operator()(Args... args) const { return function_(std::forward<Args>(args)...); }
  explicit operator bool() const { return static_cast<bool>(function_); }

 private:
  std::function<R(Args...)> function_;
};

[[noreturn]] inline void panic(const std::string &message) { inca_panic("C++", 0, message.c_str()); }

}  // namespace doof

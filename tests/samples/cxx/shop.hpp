// Written for doof packages, and used here as it is.
#pragma once

#include "doof_runtime.hpp"

#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace shop {

inline int32_t &openCount() { static int32_t count = 0; return count; }

class Item {
 public:
  Item(std::string name, int32_t price) : name_(std::move(name)), price_(price) { openCount()++; }
  ~Item() { openCount()--; }
  static std::shared_ptr<Item> create(const std::string &name, int32_t price) { return std::make_shared<Item>(name, price); }
  std::string name() const { return name_; }
  int32_t price() const { return price_; }
  void setPrice(int32_t price) { price_ = price; }

 private:
  std::string name_;
  int32_t price_;
};

class Shop {
 public:
  static std::shared_ptr<Shop> constructor(const std::string &owner) { auto shop = std::make_shared<Shop>(); shop->owner_ = owner; return shop; }
  static doof::Result<std::shared_ptr<Shop>, std::string> open(int32_t shelves) {
    if (shelves < 0) return doof::Failure<std::string>{"no shelves: " + std::to_string(shelves)};
    return doof::Success<std::shared_ptr<Shop>>{constructor("nobody")};
  }
  std::string owner() const { return owner_; }
  void add(const std::shared_ptr<Item> &item) { items_.push_back(item); if (listener_) listener_.call(item, static_cast<int32_t>(items_.size())); }
  std::shared_ptr<Item> cheapest() const {
    auto found = std::min_element(items_.begin(), items_.end(), [](const auto &a, const auto &b) { return a->price() < b->price(); });
    return found == items_.end() ? nullptr : *found;
  }
  std::shared_ptr<std::vector<std::string>> names() const {
    auto names = std::make_shared<std::vector<std::string>>();
    for (const auto &item : items_) names->push_back(item->name());
    return names;
  }
  std::shared_ptr<std::vector<std::shared_ptr<Item>>> items() const { return std::make_shared<std::vector<std::shared_ptr<Item>>>(items_); }
  int64_t total(doof::callback<int32_t(std::string, int32_t)> change) const {
    int64_t sum = 0;
    for (const auto &item : items_) sum += change.call(item->name(), item->price());
    return sum;
  }
  void onAdd(doof::callback<void(std::shared_ptr<Item>, int32_t)> listener) { listener_ = listener; }
  doof::Result<void, std::string> remove(const std::string &name) {
    for (auto i = items_.begin(); i != items_.end(); ++i) if ((*i)->name() == name) { items_.erase(i); return doof::Success<void>{}; }
    return doof::Failure<std::string>{"there is no " + name};
  }

 private:
  std::string owner_;
  std::vector<std::shared_ptr<Item>> items_;
  doof::callback<void(std::shared_ptr<Item>, int32_t)> listener_;
};

inline std::shared_ptr<std::vector<uint8_t>> reversed(const std::shared_ptr<std::vector<uint8_t>> &bytes) {
  return std::make_shared<std::vector<uint8_t>>(bytes->rbegin(), bytes->rend());
}
inline double sum(const std::shared_ptr<std::vector<double>> &values) { double sum = 0; for (double value : *values) sum += value; return sum; }
inline std::string joined(const std::shared_ptr<std::vector<std::string>> &words) { std::string text; for (const auto &word : *words) text += word + "|"; return text; }
inline std::string shout(doof::callback<std::string(std::string)> change) { return change.call("quiet") + "!"; }

}  // namespace shop

#ifndef RUNNER_LIVE_BUFFER_H_
#define RUNNER_LIVE_BUFFER_H_

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
#include <mutex>
#include <vector>

// 只在 mpv 的读线程等待，Flutter 写线程遇到背压立即返回。
class LiveBuffer {
 public:
  static constexpr size_t kLimit = 4 * 1024 * 1024;

  int Write(const uint8_t* bytes, size_t size) {
    std::lock_guard<std::mutex> guard(mutex_);
    if (closed_ || !bytes || !size || size > kLimit) return -1;
    if (size > kLimit - buffered_) return 0;
    chunks_.emplace_back(bytes, bytes + size);
    buffered_ += size;
    ready_.notify_one();
    return 1;
  }

  int64_t Read(char* out, uint64_t size) {
    std::unique_lock<std::mutex> guard(mutex_);
    ready_.wait(guard, [this] { return closed_ || !chunks_.empty(); });
    if (closed_) return 0;
    const auto& chunk = chunks_.front();
    const auto count = static_cast<size_t>(
        std::min<uint64_t>(size, chunk.size() - offset_));
    std::memcpy(out, chunk.data() + offset_, count);
    offset_ += count;
    if (offset_ == chunk.size()) {
      buffered_ -= chunk.size();
      offset_ = 0;
      chunks_.pop_front();
    }
    return static_cast<int64_t>(count);
  }

  void Close() {
    std::lock_guard<std::mutex> guard(mutex_);
    closed_ = true;
    chunks_.clear();
    ready_.notify_all();
  }

 private:
  std::mutex mutex_;
  std::condition_variable ready_;
  std::deque<std::vector<uint8_t>> chunks_;
  size_t buffered_ = 0;
  size_t offset_ = 0;
  bool closed_ = false;
};

#endif

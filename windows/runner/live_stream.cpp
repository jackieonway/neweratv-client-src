#ifdef _WIN32
#include <windows.h>
#include <stream_cb.h>
#define NTV_EXPORT __declspec(dllexport)
#else
#include <mpv/stream_cb.h>
#define NTV_EXPORT __attribute__((visibility("default")))
#endif

#include <atomic>
#include <memory>
#include <unordered_map>

#include "live_buffer.h"

namespace {
// mpv 可在播放器释放后才关闭流。回调仅持有不可复用的编号，
// 不跨线程保留 Dart 指针，也不在等待分片时占用注册表锁。
std::mutex registry_mutex;
std::unordered_map<uintptr_t, std::shared_ptr<LiveBuffer>> streams;
std::atomic<uintptr_t> next_id{1};

std::shared_ptr<LiveBuffer> Find(uintptr_t id) {
  std::lock_guard<std::mutex> guard(registry_mutex);
  const auto it = streams.find(id);
  return it == streams.end() ? nullptr : it->second;
}

void Close(void* token) {
  const auto id = reinterpret_cast<uintptr_t>(token);
  auto stream = Find(id);
  if (!stream) return;
  stream->Close();
  std::lock_guard<std::mutex> guard(registry_mutex);
  streams.erase(id);
}

int64_t Read(void* token, char* out, uint64_t size) {
  auto stream = Find(reinterpret_cast<uintptr_t>(token));
  return stream ? stream->Read(out, size) : 0;
}

int Open(void* token, char* uri, mpv_stream_cb_info* info) {
  if (std::strcmp(uri, "ntvlive://stream.ts") != 0 ||
      !Find(reinterpret_cast<uintptr_t>(token))) {
    return MPV_ERROR_LOADING_FAILED;
  }
  *info = {};
  info->cookie = token;
  info->read_fn = Read;
  info->cancel_fn = Close;
  info->close_fn = Close;
  return 0;
}
}  // namespace

extern "C" NTV_EXPORT uintptr_t ntv_live_attach(uintptr_t handle) {
#ifdef _WIN32
  const auto module = GetModuleHandleW(L"libmpv-2.dll");
  if (!module || !handle) return 0;
  auto address = GetProcAddress(module, "mpv_stream_cb_add_ro");
  if (!address) return 0;
  decltype(&mpv_stream_cb_add_ro) attach = nullptr;
  static_assert(sizeof(attach) == sizeof(address));
  std::memcpy(&attach, &address, sizeof(attach));
#else
  if (!handle) return 0;
  const auto attach = mpv_stream_cb_add_ro;
#endif
  const uintptr_t id = next_id++;
  {
    std::lock_guard<std::mutex> guard(registry_mutex);
    streams.emplace(id, std::make_shared<LiveBuffer>());
  }
  void* token = reinterpret_cast<void*>(id);
  if (attach(reinterpret_cast<mpv_handle*>(handle), "ntvlive", token, Open) < 0) {
    Close(token);
    return 0;
  }
  return id;
}

extern "C" NTV_EXPORT int ntv_live_write(
    uintptr_t id, const uint8_t* bytes, size_t size) {
  auto stream = Find(id);
  return stream ? stream->Write(bytes, size) : -1;
}

extern "C" NTV_EXPORT void ntv_live_close(uintptr_t id) {
  Close(reinterpret_cast<void*>(id));
}

#include "../../windows/runner/live_buffer.h"

#include <cassert>
#include <future>

int main() {
  LiveBuffer queue;
  std::vector<uint8_t> chunk(LiveBuffer::kLimit, 42);
  char output[8]{};
  assert(queue.Write(chunk.data(), chunk.size()) == 1);
  chunk.front() = 1;
  assert(queue.Write(chunk.data(), 1) == 0);
  assert(queue.Read(output, sizeof(output)) == sizeof(output));
  assert(output[0] == 42);
  queue.Close();
  assert(queue.Write(chunk.data(), 1) < 0);
  assert(queue.Read(output, sizeof(output)) == 0);

  LiveBuffer next;
  auto read = std::async(std::launch::async, [&]() {
    return next.Read(output, sizeof(output));
  });
  assert(next.Write(chunk.data(), 1) == 1);
  assert(read.get() == 1 && output[0] == 1);
  auto pending = std::async(std::launch::async, [&]() {
    return next.Read(output, sizeof(output));
  });
  next.Close();
  assert(pending.get() == 0);
}

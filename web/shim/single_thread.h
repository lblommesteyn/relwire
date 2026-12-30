// SPDX-License-Identifier: Apache-2.0
// WebAssembly here has one thread and no <mutex> or <thread>. Verilator's runtime
// names these types even for a single-threaded model, so they do nothing.
#pragma once
#include <functional>
namespace std {
struct mutex { void lock() {} void unlock() {} bool try_lock() { return true; } };
struct recursive_mutex : mutex {};
template <class M> struct lock_guard { explicit lock_guard(M &) {} };
template <class M> struct unique_lock { explicit unique_lock(M &) {} void lock() {} void unlock() {} };
struct condition_variable_any {
  void notify_one() {}
  void notify_all() {}
  template <class L> void wait(L &) {}
  template <class L, class P> void wait(L &, P) {}
};
struct thread {
  struct id {
    bool operator==(id) const { return true; }
    bool operator!=(id) const { return false; }
    bool operator<(id) const { return false; }
  };
  thread() = default;
  template <class F, class... A> explicit thread(F &&, A &&...) {}
  void join() {}
  id get_id() const { return {}; }
  static unsigned hardware_concurrency() { return 1; }
};
namespace this_thread {
inline thread::id get_id() { return {}; }
inline void yield() {}
}
}

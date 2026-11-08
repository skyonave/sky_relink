#include <windows.h>

#include <cstdint>
#include <string>
#include <thread>
#include <vector>

#include "routing_host.h"

namespace {
class Handle {
 public:
  explicit Handle(HANDLE value = nullptr) : value_(value) {}
  ~Handle() { reset(); }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  HANDLE get() const { return value_; }
  void reset() {
    if (value_ && value_ != INVALID_HANDLE_VALUE) CloseHandle(value_);
    value_ = nullptr;
  }
 private:
  HANDLE value_;
};

bool ReadBytes(HANDLE input, void* data, DWORD size) {
  auto* bytes = static_cast<char*>(data);
  while (size != 0) {
    DWORD count = 0;
    if (!ReadFile(input, bytes, size, &count, nullptr) || !count) return false;
    bytes += count;
    size -= count;
  }
  return true;
}
}  // namespace

int RunRoutingHost(const wchar_t* executable, const wchar_t* working_directory, bool sing_box) {
  const HANDLE lease = GetStdHandle(STD_INPUT_HANDLE);
  uint32_t size = 0;
  if (!ReadBytes(lease, &size, sizeof(size)) || size == 0 || size > 131072) return 1;
  std::vector<char> config(size);
  if (!ReadBytes(lease, config.data(), size)) return 1;

  Handle job(CreateJobObjectW(nullptr, nullptr));
  if (!job.get()) return 1;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation,
                               &limits, sizeof(limits))) return 1;
  Handle lease_ended(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!lease_ended.get()) return 1;

  SECURITY_ATTRIBUTES inheritable{sizeof(inheritable), nullptr, TRUE};
  HANDLE child_input = nullptr, config_writer = nullptr;
  if (!CreatePipe(&child_input, &config_writer, &inheritable, 0)) return 1;
  Handle config_input(child_input), writer(config_writer);
  if (!SetHandleInformation(writer.get(), HANDLE_FLAG_INHERIT, 0)) return 1;

  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES;
  startup.hStdInput = config_input.get();
  startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
  startup.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  PROCESS_INFORMATION process{};
  std::wstring command = std::wstring(L"\"") + executable +
      (sing_box ? L"\" run -D \"" : L"\" -d \"") + working_directory +
      (sing_box ? L"\" -c stdin" : L"\" -f -");
  if (!CreateProcessW(executable, command.data(), nullptr, nullptr, TRUE,
      CREATE_NO_WINDOW | CREATE_SUSPENDED, nullptr, working_directory, &startup,
      &process)) return 1;
  Handle child(process.hProcess), thread(process.hThread);
  config_input.reset();
  if (!AssignProcessToJobObject(job.get(), child.get()) ||
      ResumeThread(thread.get()) == static_cast<DWORD>(-1)) {
    TerminateProcess(child.get(), 1);
    WaitForSingleObject(child.get(), 2000);
    return 1;
  }
  DWORD written = 0;
  const BOOL ok = WriteFile(writer.get(), config.data(), size, &written, nullptr);
  SecureZeroMemory(config.data(), config.size());
  writer.reset();
  if (!ok || written != size) return 1;

  std::thread monitor([&]() {
    while (WaitForSingleObject(lease_ended.get(), 40) == WAIT_TIMEOUT) {
      DWORD available = 0;
      if (!PeekNamedPipe(lease, nullptr, 0, nullptr, &available, nullptr)) break;
      if (available) {
        char discarded;
        DWORD count = 0;
        if (!ReadFile(lease, &discarded, 1, &count, nullptr) || !count) break;
      }
    }
    SetEvent(lease_ended.get());
  });
  const HANDLE wait[] = {lease_ended.get(), child.get()};
  const auto stopped = WaitForMultipleObjects(ARRAYSIZE(wait), wait, FALSE, INFINITE);
  SetEvent(lease_ended.get());
  monitor.join();
  job.reset();
  WaitForSingleObject(child.get(), 2000);
  return stopped == WAIT_OBJECT_0 ? 0 : 1;
}
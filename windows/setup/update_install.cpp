#include "update_install.h"

#include <windows.h>
#include <bcrypt.h>
#include <sddl.h>

#include <array>
#include <chrono>
#include <cstdint>
#include <cwchar>
#include <string_view>

#include "owned_files.h"
#include "runtime_cleanup.h"

namespace fs = std::filesystem;
namespace relink_setup {
namespace {

constexpr wchar_t kWorker[] = L"relink_setup_maintenance.exe";
constexpr wchar_t kInstaller[] = L"setup.msi";
constexpr uint64_t kMaxInstallerSize = 256ULL * 1024 * 1024;

fs::path UpdateRoot() {
  return KnownFolder(FOLDERID_ProgramFilesX64) / L"SkyRelinkUpdates";
}

fs::path ModulePath() {
  std::wstring path(32768, L'\0');
  const DWORD length = GetModuleFileNameW(nullptr, path.data(),
                                          static_cast<DWORD>(path.size()));
  if (!length || length >= path.size()) Fail("Cannot locate the update helper");
  path.resize(length);
  return fs::path(path);
}

bool IsJob(const fs::path& path) {
  const auto name = path.filename().native();
  GUID id{};
  return name.size() == 38 && SUCCEEDED(CLSIDFromString(name.c_str(), &id));
}

void PruneJobs(const fs::path& root) {
  const auto cutoff = fs::file_time_type::clock::now() - std::chrono::hours(24);
  for (const auto& entry : fs::directory_iterator(root)) {
    std::error_code error;
    if (!IsJob(entry.path()) || entry.last_write_time(error) >= cutoff || error)
      continue;
    try {
      const auto guard = PinDirectory(entry.path());
      if (!guard) continue;
      DeleteFileW((entry.path() / kInstaller).c_str());
      DeleteFileW((entry.path() / kWorker).c_str());
    } catch (const std::exception&) {
      continue;
    }
    RemoveDirectoryW(entry.path().c_str());
  }
}

uint64_t ParseNumber(std::wstring_view value, uint64_t maximum) {
  uint64_t number = 0;
  if (value.empty() || value.size() > 10)
    Fail("Invalid update parameter", ERROR_INVALID_DATA);
  for (const wchar_t digit : value) {
    if (digit < L'0' || digit > L'9')
      Fail("Invalid update parameter", ERROR_INVALID_DATA);
    number = number * 10 + (digit - L'0');
  }
  if (!number || number > maximum)
    Fail("Invalid update parameter", ERROR_INVALID_DATA);
  return number;
}

Handle VerifyInstaller(const fs::path& path, std::wstring_view expected_hash,
                       uint64_t expected_size) {
  if (expected_hash.size() != 64 ||
      expected_hash.find_first_not_of(L"0123456789abcdef") != std::wstring::npos)
    Fail("Invalid update checksum", ERROR_INVALID_DATA);
  const HANDLE raw = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                 nullptr, OPEN_EXISTING,
                                 FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN,
                                 nullptr);
  if (raw == INVALID_HANDLE_VALUE) Fail("Cannot open update package");
  Handle file(raw, CloseHandle);
  BY_HANDLE_FILE_INFORMATION info{};
  LARGE_INTEGER size{};
  if (!GetFileInformationByHandle(file.get(), &info) ||
      (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
      !GetFileSizeEx(file.get(), &size) || static_cast<uint64_t>(size.QuadPart) != expected_size)
    Fail("Invalid update package", ERROR_INVALID_DATA);

  BCRYPT_ALG_HANDLE algorithm = nullptr;
  if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) < 0)
    Fail("Cannot initialize SHA-256", ERROR_INVALID_DATA);
  const auto close_algorithm = [](void* value) { BCryptCloseAlgorithmProvider(value, 0); };
  const std::unique_ptr<void, decltype(close_algorithm)> provider(algorithm, close_algorithm);
  BCRYPT_HASH_HANDLE hash = nullptr;
  if (BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0) < 0)
    Fail("Cannot initialize update checksum", ERROR_INVALID_DATA);
  const std::unique_ptr<void, decltype(&BCryptDestroyHash)> digest(hash, BCryptDestroyHash);
  std::array<unsigned char, 64 * 1024> buffer{};
  DWORD read = 0;
  do {
    if (!ReadFile(file.get(), buffer.data(), static_cast<DWORD>(buffer.size()), &read, nullptr) ||
        BCryptHashData(hash, buffer.data(), read, 0) < 0)
      Fail("Cannot read update checksum", ERROR_INVALID_DATA);
  } while (read);
  std::array<unsigned char, 32> bytes{};
  if (BCryptFinishHash(hash, bytes.data(), static_cast<ULONG>(bytes.size()), 0) < 0)
    Fail("Cannot read update checksum", ERROR_INVALID_DATA);
  std::wstring actual;
  constexpr wchar_t hex[] = L"0123456789abcdef";
  for (const auto byte : bytes) {
    actual += hex[byte >> 4];
    actual += hex[byte & 0x0f];
  }
  if (actual != expected_hash) Fail("Update checksum mismatch", ERROR_CRC);
  // Keep the verified file open without write or delete sharing during MSI execution.
  return file;
}

Handle Launch(const fs::path& executable, std::wstring arguments) {
  std::wstring command = L"\"" + executable.native() + L"\" " + arguments;
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, FALSE,
                       0, nullptr, executable.parent_path().c_str(), &startup, &child))
    Fail("Cannot start update process");
  CloseHandle(child.hThread);
  return Handle(child.hProcess, CloseHandle);
}

DWORD RunInstaller(const fs::path& installer) {
  wchar_t system[MAX_PATH]{};
  const auto length = GetSystemDirectoryW(system, ARRAYSIZE(system));
  if (!length || length >= ARRAYSIZE(system)) Fail("Cannot locate Windows Installer");
  const auto child = Launch(fs::path(system) / L"msiexec.exe",
                            L"/i \"" + installer.native() + L"\" /passive /norestart");
  DWORD result = ERROR_INSTALL_FAILURE;
  if (WaitForSingleObject(child.get(), INFINITE) != WAIT_OBJECT_0 ||
      !GetExitCodeProcess(child.get(), &result))
    Fail("Cannot read Windows Installer result");
  return result;
}

fs::path ProcessImage(HANDLE process) {
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  if (!QueryFullProcessImageNameW(process, 0, path.data(), &length))
    Fail("Cannot identify the running Relink executable");
  path.resize(length);
  return fs::path(path);
}

void Report(const std::wstring& text, UINT style) {
  MessageBoxW(nullptr, text.c_str(), L"Sky Relink", MB_OK | style | MB_SETFOREGROUND);
}

}  // namespace

fs::path StageUpdate() {
  const auto root = UpdateRoot();
  const auto parent = PinDirectory(root.parent_path());
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)", SDDL_REVISION_1,
          &descriptor, nullptr)) Fail("Cannot secure update directory");
  const std::unique_ptr<void, decltype(&LocalFree)> security(descriptor, LocalFree);
  SECURITY_ATTRIBUTES attributes{sizeof(SECURITY_ATTRIBUTES), descriptor, FALSE};
  if (!CreateDirectoryW(root.c_str(), &attributes) && GetLastError() != ERROR_ALREADY_EXISTS)
    Fail("Cannot create update directory");
  const auto root_guard = PinDirectory(root);
  if (!root_guard) Fail("Missing update directory", ERROR_PATH_NOT_FOUND);
  PruneJobs(root);
  GUID id{};
  wchar_t name[39]{};
  if (FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id, name, ARRAYSIZE(name)))
    Fail("Cannot name update directory", ERROR_GEN_FAILURE);
  const auto job = root / name;
  if (!CreateDirectoryW(job.c_str(), &attributes)) Fail("Cannot stage update");
  if (!CopyFileW(ModulePath().c_str(), (job / kWorker).c_str(), TRUE)) {
    const auto error = GetLastError();
    RemoveDirectoryW(job.c_str());
    Fail("Cannot copy update helper", error);
  }
  return job;
}

int ApplyUpdate(const wchar_t* parent, const wchar_t* digest,
                const wchar_t* size, bool english) {
  const auto job = ModulePath().parent_path();
  const auto root = UpdateRoot();
  if (!Equal(job.parent_path().native(), root.native()) || !IsJob(job))
    Fail("Unexpected update staging directory", ERROR_INVALID_PARAMETER);
  const auto root_guard = PinDirectory(root);
  const auto job_guard = PinDirectory(job);
  const Handle mutex(CreateMutexW(nullptr, FALSE, L"Global\\SkyRelink.Updater"),
                     CloseHandle);
  if (!mutex) Fail("Cannot lock the updater");
  const auto locked = WaitForSingleObject(mutex.get(), 0);
  if (locked != WAIT_OBJECT_0 && locked != WAIT_ABANDONED)
    Fail("Another update is in progress", ERROR_BUSY);
  const auto installer = job / kInstaller;
  auto file = VerifyInstaller(installer, digest, ParseNumber(size, kMaxInstallerSize));
  const auto parent_id = static_cast<DWORD>(ParseNumber(parent, MAXDWORD));
  const Handle process(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, parent_id),
                       CloseHandle);
  if (!process) Fail("Cannot find the running Relink instance");
  const auto previous = ProcessImage(process.get());
  if (!Equal(previous.filename().native(), L"sky_relink.exe"))
    Fail("Unexpected update requester", ERROR_INVALID_PARAMETER);
  try {
    StopInstalledClient(previous);
  } catch (const std::exception&) {
    return ERROR_BUSY;
  }

  DWORD result = ERROR_INSTALL_FAILURE;
  try {
    result = RunInstaller(installer);
  } catch (const std::exception&) {
    // Report the failed installation and attempt to reopen the previous app.
  }
  file.reset();
  DeleteFileW(installer.c_str());
  if (result == ERROR_SUCCESS_REBOOT_REQUIRED || result == ERROR_SUCCESS_REBOOT_INITIATED) {
    Report(english ? L"Restart Windows to finish updating Sky Relink."
                   : L"Перезагрузите Windows, чтобы завершить обновление Sky Relink.",
           MB_ICONINFORMATION);
    return 0;
  }
  if (result != ERROR_SUCCESS) {
    Report((english ? L"Could not install the Sky Relink update. Windows Installer code: "
                    : L"Не удалось установить обновление Sky Relink. Код Windows Installer: ") +
               std::to_wstring(result),
           MB_ICONERROR);
  }
  try {
    const auto registered = ReadInstallLocation(kRelinkInstallKey);
    const auto executable = result == ERROR_SUCCESS && !registered.empty()
        ? fs::path(registered) / L"sky_relink.exe" : previous;
    Launch(executable, L"");
  } catch (const std::exception&) {
    Report(english ? L"Open Sky Relink from the Start menu."
                   : L"Откройте Sky Relink через меню «Пуск».",
           MB_ICONINFORMATION);
  }
  ReleaseMutex(mutex.get());
  return static_cast<int>(result);
}

}  // namespace relink_setup

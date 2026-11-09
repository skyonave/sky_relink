#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <stdexcept>

#include "owned_files.h"

namespace fs = std::filesystem;
namespace relink_setup {
namespace {

bool Missing(DWORD code) {
  return code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND;
}

Handle OpenEntry(const fs::path& path, DWORD access) {
  const HANDLE handle = CreateFileW(
      path.c_str(), access, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
      OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
      nullptr);
  if (handle != INVALID_HANDLE_VALUE) return Handle(handle, CloseHandle);
  const DWORD code = GetLastError();
  if (!Missing(code)) Fail("Cannot open a Relink path", code);
  return Handle(nullptr, CloseHandle);
}

DWORD Attributes(HANDLE handle) {
  BY_HANDLE_FILE_INFORMATION info{};
  if (!GetFileInformationByHandle(handle, &info))
    Fail("Cannot inspect a Relink path");
  return info.dwFileAttributes;
}

bool Directory(DWORD attributes) {
  return (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

bool ReparsePoint(DWORD attributes) {
  return (attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

void RequireRegularDirectory(HANDLE handle) {
  const DWORD attributes = Attributes(handle);
  if (!Directory(attributes) || ReparsePoint(attributes))
    Fail("Unexpected Relink directory type", ERROR_INVALID_DATA);
}

void DeleteEntry(HANDLE handle) {
  FILE_DISPOSITION_INFO disposition{TRUE};
  if (!SetFileInformationByHandle(handle, FileDispositionInfo, &disposition,
                                  sizeof(disposition)))
    Fail("Cannot delete a Relink path");
}

void ClearReadOnly(HANDLE handle) {
  const HANDLE raw = ReOpenFile(handle, FILE_WRITE_ATTRIBUTES,
                                FILE_SHARE_READ | FILE_SHARE_WRITE |
                                    FILE_SHARE_DELETE,
                                FILE_FLAG_OPEN_REPARSE_POINT);
  if (raw == INVALID_HANDLE_VALUE) Fail("Cannot update a Relink file");
  const Handle writable(raw, CloseHandle);
  FILE_BASIC_INFO info{};
  if (!GetFileInformationByHandleEx(handle, FileBasicInfo, &info, sizeof(info)))
    Fail("Cannot read Relink file attributes");
  info.FileAttributes &= ~FILE_ATTRIBUTE_READONLY;
  if (info.FileAttributes == 0) info.FileAttributes = FILE_ATTRIBUTE_NORMAL;
  if (!SetFileInformationByHandle(writable.get(), FileBasicInfo, &info, sizeof(info)))
    Fail("Cannot update Relink file attributes");
}

}  // namespace

[[noreturn]] void Fail(const char* message, DWORD code) {
  throw std::runtime_error(std::string(message) + " (Windows " +
                           std::to_string(code) + ").");
}

bool Equal(const std::wstring& left, const std::wstring& right) {
  return CompareStringOrdinal(left.c_str(), -1, right.c_str(), -1, TRUE) ==
         CSTR_EQUAL;
}

fs::path KnownFolder(const KNOWNFOLDERID& folder) {
  PWSTR raw = nullptr;
  const HRESULT result = SHGetKnownFolderPath(folder, KF_FLAG_DONT_VERIFY, nullptr, &raw);
  const std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> value(raw, CoTaskMemFree);
  if (FAILED(result)) Fail("Cannot locate a Windows folder", result);
  return fs::path(value.get());
}

std::wstring ReadInstallLocation(const wchar_t* key) {
  wchar_t buffer[MAX_PATH]{};
  DWORD bytes = sizeof(buffer);
  const auto status = RegGetValueW(HKEY_LOCAL_MACHINE, key, L"InstallLocation",
                                  RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY,
                                  nullptr, buffer, &bytes);
  if (status == ERROR_FILE_NOT_FOUND || status == ERROR_PATH_NOT_FOUND) return {};
  if (status != ERROR_SUCCESS) Fail("Cannot read the Relink installation path", status);
  return buffer;
}

Handle PinDirectory(const fs::path& path) {
  auto handle = OpenEntry(path, FILE_READ_ATTRIBUTES);
  if (handle) RequireRegularDirectory(handle.get());
  return handle;
}

void RemoveEntry(const fs::path& path) {
  const auto handle = OpenEntry(path, FILE_READ_ATTRIBUTES | DELETE);
  if (!handle) return;
  const DWORD attributes = Attributes(handle.get());
  // Keep each directory open without share-delete while traversing its children.
  // A junction or symlink is deleted by its own handle and never enumerated.
  if (Directory(attributes) && !ReparsePoint(attributes)) {
    for (const auto& entry : fs::directory_iterator(path)) RemoveEntry(entry.path());
  } else if (!ReparsePoint(attributes) && (attributes & FILE_ATTRIBUTE_READONLY)) {
    ClearReadOnly(handle.get());
  }
  DeleteEntry(handle.get());
}

void RemoveData(const fs::path& path, bool cache, bool personal) {
  const auto handle = OpenEntry(path, FILE_READ_ATTRIBUTES | DELETE);
  if (!handle) return;
  RequireRegularDirectory(handle.get());
  if (cache) RemoveEntry(path / L"routing");
  if (personal) {
    for (const auto& entry : fs::directory_iterator(path)) {
      if (!Equal(entry.path().filename().native(), L"routing")) RemoveEntry(entry.path());
    }
  }
  if (fs::is_empty(path)) DeleteEntry(handle.get());
}

void RemoveMatchingLink(const fs::path& path, auto matches) {
  auto handle = OpenEntry(path, FILE_READ_ATTRIBUTES);
  if (!handle) return;
  const DWORD attributes = Attributes(handle.get());
  if (Directory(attributes) || ReparsePoint(attributes)) return;
  Microsoft::WRL::ComPtr<IShellLinkW> shortcut;
  Microsoft::WRL::ComPtr<IPersistFile> persisted;
  HRESULT status = CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&shortcut));
  if (SUCCEEDED(status)) status = shortcut.As(&persisted);
  if (SUCCEEDED(status)) status = persisted->Load(path.c_str(), STGM_READ);
  if (FAILED(status)) Fail("Cannot inspect the shortcut", status);
  if (matches(shortcut.Get())) {
    persisted.Reset();
    shortcut.Reset();
    handle.reset();
    RemoveEntry(path);
  }
}

void RemoveStartupLink(const fs::path& path) {
  RemoveMatchingLink(path, [](IShellLinkW* link) {
    wchar_t description[256]{};
    const auto status = link->GetDescription(description, ARRAYSIZE(description));
    if (FAILED(status)) Fail("Cannot inspect the startup shortcut", status);
    const std::wstring value(description), prefix = L"Sky Relink startup v1 ";
    return value.starts_with(prefix) && value.size() == prefix.size() + 2 &&
           value.find_first_not_of(L"01", prefix.size()) == std::wstring::npos;
  });
}

void RemoveAppLink(const fs::path& path, const fs::path& target) {
  RemoveMatchingLink(path, [&](IShellLinkW* link) {
    wchar_t value[MAX_PATH]{};
    const auto status = link->GetPath(value, ARRAYSIZE(value), nullptr, SLGP_RAWPATH);
    return status == S_OK && Equal(value, target.native());
  });
}

}  // namespace relink_setup

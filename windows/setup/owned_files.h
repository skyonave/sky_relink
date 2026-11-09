#pragma once

#include <windows.h>
#include <shlobj.h>

#include <filesystem>
#include <memory>
#include <string>

namespace relink_setup {

using Handle = std::unique_ptr<void, decltype(&CloseHandle)>;
inline constexpr wchar_t kRelinkInstallKey[] = L"Software\\SkyRelink";

[[noreturn]] void Fail(const char* message, DWORD code = GetLastError());
bool Equal(const std::wstring& left, const std::wstring& right);
std::filesystem::path KnownFolder(const KNOWNFOLDERID& folder);
std::wstring ReadInstallLocation(const wchar_t* key);
Handle PinDirectory(const std::filesystem::path& path);
void RemoveEntry(const std::filesystem::path& path);
void RemoveData(const std::filesystem::path& path, bool cache, bool personal);
void RemoveStartupLink(const std::filesystem::path& path);
void RemoveAppLink(const std::filesystem::path& path, const std::filesystem::path& target);

}  // namespace relink_setup

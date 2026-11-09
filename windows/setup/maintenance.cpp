#include <filesystem>
#include <iostream>
#include <string_view>
#include <vector>

#include "owned_files.h"
#include "runtime_cleanup.h"

namespace fs = std::filesystem;
namespace relink_setup {
namespace {

struct Roots {
  fs::path local;
  fs::path startup;
};

constexpr wchar_t kLegacyKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\SkyRelink";
constexpr wchar_t kInstallKey[] = L"Software\\SkyRelink";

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

fs::path Normalize(const wchar_t* value) {
  auto path = fs::path(value).make_preferred().lexically_normal();
  if (path.has_relative_path() && path.filename().empty()) path = path.parent_path();
  return path;
}

std::vector<Handle> PinInstallPath(const fs::path& app) {
  const auto drive = app.root_name().native();
  if (!app.is_absolute() || !app.has_relative_path() || drive.size() != 2 ||
      drive.back() != L':' || GetDriveTypeW(app.root_path().c_str()) != DRIVE_FIXED ||
      app.native().size() >= MAX_PATH - 64)
    Fail("Choose a folder on a local fixed drive", ERROR_INVALID_NAME);
  std::vector<Handle> guards;
  auto parent = app.root_path();
  for (const auto& part : app.relative_path()) {
    const auto name = part.native();
    if (name.empty() || name == L".." || name.back() == L'.' || name.back() == L' ' ||
        name.find_first_of(L"<>:\"/\\|?*") != std::wstring::npos)
      Fail("Invalid installation folder", ERROR_INVALID_NAME);
    parent /= part;
    auto guard = PinDirectory(parent);
    if (guard) guards.push_back(std::move(guard));
  }
  return guards;
}

bool IsWithin(const fs::path& path, const fs::path& parent) {
  for (auto current = path; !current.empty();) {
    if (Equal(current.native(), parent.native())) return true;
    const auto next = current.parent_path();
    if (current == next) break;
    current = next;
  }
  return false;
}

Roots FixtureRoots(const wchar_t* value) {
  const fs::path fixture = fs::absolute(value).lexically_normal();
  wchar_t buffer[MAX_PATH + 1]{};
  const DWORD size = GetTempPathW(ARRAYSIZE(buffer), buffer);
  if (size == 0 || size >= ARRAYSIZE(buffer)) Fail("Cannot locate the test directory");
  const auto temp = fs::path(buffer).lexically_normal().parent_path();
  const std::wstring name = fixture.filename().native();
  const std::wstring prefix = L"relink-installer-fixture-";
  if (!Equal(fixture.parent_path().native(), temp.native()) ||
      !name.starts_with(prefix) || name.size() != prefix.size() + 32 ||
      name.find_first_not_of(L"0123456789abcdef", prefix.size()) != std::wstring::npos)
    Fail("Invalid installer fixture root", ERROR_INVALID_PARAMETER);
  if (!PinDirectory(fixture)) Fail("Missing installer fixture root", ERROR_PATH_NOT_FOUND);
  return {fixture / L"LocalAppData", fixture / L"Startup"};
}

int Run(int argc, wchar_t** argv) {
  if (argc < 2) Fail("Invalid setup operation", ERROR_INVALID_PARAMETER);
  const std::wstring_view operation(argv[1]);
  if (operation == L"RemoveUser") {
    const bool fixture = argc == 6 && std::wstring_view(argv[4]) == L"--fixture";
    if (argc != 4 && !fixture) Fail("Invalid setup operation", ERROR_INVALID_PARAMETER);
    const std::wstring_view keep_cache(argv[2]), keep_data(argv[3]);
    if ((!keep_cache.empty() && keep_cache != L"0" && keep_cache != L"1") ||
        (!keep_data.empty() && keep_data != L"0" && keep_data != L"1"))
      Fail("Invalid cleanup options", ERROR_INVALID_PARAMETER);
    const Roots roots = fixture ? FixtureRoots(argv[5]) :
        Roots{KnownFolder(FOLDERID_LocalAppData), KnownFolder(FOLDERID_Startup)};
    const auto local = PinDirectory(roots.local);
    const auto startup = PinDirectory(roots.startup);
    RemoveStartupLink(roots.startup / L"Sky Relink.lnk");
    RemoveData(roots.local / L"SkyRelink", keep_cache != L"1", keep_data != L"1");
    return 0;
  }
  if (argc != (operation == L"RetireLegacy" ? 4 : 3))
    Fail("Invalid setup operation", ERROR_INVALID_PARAMETER);
  const auto app = Normalize(argv[2]);
  const auto program_files = KnownFolder(FOLDERID_ProgramFilesX64);
  const auto engines = program_files / L"SkyRelinkEngines";
  const auto tunnel = program_files / L"SkyRelinkTunnel";
  if (operation == L"PrepareInstall") {
    const auto guards = PinInstallPath(app);
    const auto installed = Normalize(ReadInstallLocation(kInstallKey).c_str());
    const auto legacy = Normalize(ReadInstallLocation(kLegacyKey).c_str());
    for (const auto& reserved : {engines, tunnel, KnownFolder(FOLDERID_Windows)}) {
      if (IsWithin(app, reserved)) Fail("Choose a different installation folder", ERROR_INVALID_NAME);
    }
    for (const auto& existing : {installed, legacy}) {
      if (!existing.empty() && !Equal(app.native(), existing.native()) &&
          (IsWithin(app, existing) || IsWithin(existing, app)))
        Fail("Choose a folder outside the previous installation", ERROR_INVALID_NAME);
    }
    if (const auto directory = PinDirectory(app); directory && !fs::is_empty(app) &&
        !Equal(app.native(), installed.native()) && !Equal(app.native(), legacy.native()))
      Fail("Choose an empty folder for Sky Relink", ERROR_DIR_NOT_EMPTY);
    return 0;
  }
  if (operation == L"StopClient") {
    const auto guards = PinInstallPath(app);
    StopInstalledClient(app / L"sky_relink.exe");
    return 0;
  }
  if (operation == L"RemoveMachine") {
    const auto guard = PinDirectory(program_files);
    RemoveTunnelRuntime(app, engines, tunnel);
    RemoveEntry(engines);
    RemoveEntry(tunnel);
    return 0;
  }
  if (operation == L"RetireLegacy") {
    const auto legacy = Normalize(ReadInstallLocation(kLegacyKey).c_str());
    if (legacy.empty()) return 0;
    // Released EXE installers always used this exact folder.
    if (!Equal(legacy.native(), (program_files / L"Sky Relink").native()))
      Fail("Unexpected legacy Relink installation path", ERROR_INVALID_DATA);
    const bool relocated = !Equal(legacy.native(), app.native());
    if (relocated || std::wstring_view(argv[3]) != L"1") {
      const auto menu = KnownFolder(FOLDERID_CommonPrograms);
      const auto guard = PinDirectory(menu);
      RemoveAppLink(menu / L"Sky Relink.lnk", legacy / L"sky_relink.exe");
    }
    {
      const auto guards = PinInstallPath(legacy);
      RemoveEntry(legacy / L"Uninstall.exe");
      if (relocated) {
        for (const auto* name : {L"sky_relink.exe", L"relink_awg_worker.exe",
                                 L"flutter_windows.dll", L"data", L"engines"})
          RemoveEntry(legacy / name);
      }
    }
    if (relocated) RemoveDirectoryW(legacy.c_str());
    const auto status = RegDeleteKeyExW(HKEY_LOCAL_MACHINE, kLegacyKey, KEY_WOW64_64KEY, 0);
    if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND)
      Fail("Cannot retire the previous setup registration", status);
    return 0;
  }
  Fail("Invalid setup operation", ERROR_INVALID_PARAMETER);
}

}  // namespace
}  // namespace relink_setup

int wmain(int argc, wchar_t** argv) {
  const HRESULT initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (FAILED(initialized)) {
    std::cout << "Could not initialize Windows setup. Code: " << initialized << '\n';
    return 1;
  }
  int result = 1;
  try {
    result = relink_setup::Run(argc, argv);
  } catch (const std::exception& error) {
    std::cout << error.what() << '\n';
  }
  CoUninitialize();
  return result;
}

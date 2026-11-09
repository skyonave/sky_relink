#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <cfgmgr32.h>
#include <devguid.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <setupapi.h>
#include <tlhelp32.h>

#include <array>
#include <chrono>
#include <type_traits>
#include <vector>

#include "owned_files.h"
#include "runtime_cleanup.h"

namespace fs = std::filesystem;
namespace relink_setup {
namespace {

using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
using Service = std::unique_ptr<std::remove_pointer_t<SC_HANDLE>,
                                decltype(&CloseServiceHandle)>;
constexpr wchar_t kClientName[] = L"sky_relink.exe";
constexpr wchar_t kServiceName[] = L"SkyRelinkTunnel";

bool WaitFor(auto ready, Clock::duration timeout) {
  const auto deadline = Clock::now() + timeout;
  do {
    if (ready()) return true;
    Sleep(150);
  } while (Clock::now() < deadline);
  return ready();
}

bool HasProcess(auto matches) {
  const HANDLE raw = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (raw == INVALID_HANDLE_VALUE) Fail("Cannot list running processes");
  const Handle snapshot(raw, CloseHandle);
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  if (!Process32FirstW(snapshot.get(), &entry)) Fail("Cannot list running processes");
  do {
    if (matches(entry)) return true;
  } while (Process32NextW(snapshot.get(), &entry));
  if (GetLastError() != ERROR_NO_MORE_FILES) Fail("Cannot list running processes");
  return false;
}

fs::path ProcessImage(DWORD id) {
  const Handle process(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id),
                       CloseHandle);
  std::wstring image(32768, L'\0');
  DWORD size = static_cast<DWORD>(image.size());
  if (!process || !QueryFullProcessImageNameW(process.get(), 0, image.data(), &size))
    return {};
  image.resize(size);
  return fs::path(image);
}

bool InstalledClientRunning(const fs::path& executable) {
  return HasProcess([&](const PROCESSENTRY32W& entry) {
    return Equal(entry.szExeFile, kClientName) &&
           Equal(ProcessImage(entry.th32ProcessID).native(), executable.native());
  });
}

DWORD ServiceState(SC_HANDLE service) {
  SERVICE_STATUS_PROCESS status{};
  DWORD size = 0;
  if (!QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO,
                            reinterpret_cast<BYTE*>(&status), sizeof(status), &size))
    Fail("Cannot read the tunnel service status");
  return status.dwCurrentState;
}

void RequireOwnedService(SC_HANDLE service, const fs::path& worker) {
  DWORD size = 0;
  QueryServiceConfigW(service, nullptr, 0, &size);
  if (GetLastError() != ERROR_INSUFFICIENT_BUFFER || size == 0)
    Fail("Cannot read the tunnel service configuration");
  std::vector<BYTE> bytes(size);
  auto* config = reinterpret_cast<QUERY_SERVICE_CONFIGW*>(bytes.data());
  if (!QueryServiceConfigW(service, config, size, &size))
    Fail("Cannot read the tunnel service configuration");
  const std::wstring command(config->lpBinaryPathName);
  const std::wstring prefix = L"\"" + worker.native() + L"\" --service ";
  if (command.size() <= prefix.size() ||
      !Equal(command.substr(0, prefix.size()), prefix) ||
      command.find_first_not_of(L"0123456789", prefix.size()) != std::wstring::npos)
    Fail("SkyRelinkTunnel has an unexpected executable", ERROR_INVALID_DATA);
}

void RemoveService(const fs::path& worker) {
  const Service manager(OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT),
                        CloseServiceHandle);
  if (!manager) Fail("Cannot open the service manager");
  Service service(OpenServiceW(manager.get(), kServiceName,
                               SERVICE_QUERY_CONFIG | SERVICE_QUERY_STATUS |
                                   SERVICE_STOP | DELETE),
                  CloseServiceHandle);
  if (!service) {
    const DWORD code = GetLastError();
    if (code == ERROR_SERVICE_DOES_NOT_EXIST) return;
    if (code != ERROR_SERVICE_MARKED_FOR_DELETE) Fail("Cannot open the tunnel service", code);
  } else {
    RequireOwnedService(service.get(), worker);
    const DWORD state = ServiceState(service.get());
    if (state != SERVICE_STOPPED && state != SERVICE_STOP_PENDING) {
      SERVICE_STATUS status{};
      if (!ControlService(service.get(), SERVICE_CONTROL_STOP, &status) &&
          GetLastError() != ERROR_SERVICE_NOT_ACTIVE)
        Fail("Cannot stop the tunnel service");
    }
    if (!WaitFor([&] { return ServiceState(service.get()) == SERVICE_STOPPED; }, 9s))
      Fail("The tunnel service did not stop", ERROR_TIMEOUT);
    if (!DeleteService(service.get()) && GetLastError() != ERROR_SERVICE_MARKED_FOR_DELETE)
      Fail("Cannot delete the tunnel service");
    service.reset();
  }
  if (!WaitFor([&] {
        const Service found(OpenServiceW(manager.get(), kServiceName, SERVICE_QUERY_STATUS),
                            CloseServiceHandle);
        if (found) return false;
        const DWORD code = GetLastError();
        if (code == ERROR_SERVICE_DOES_NOT_EXIST) return true;
        if (code == ERROR_SERVICE_MARKED_FOR_DELETE) return false;
        Fail("Cannot verify removal of the tunnel service", code);
      }, 4s))
    Fail("Windows is still releasing the tunnel service", ERROR_TIMEOUT);
}

std::wstring RegistryString(HKEY key, const wchar_t* subkey, const wchar_t* name) {
  wchar_t value[256]{};
  DWORD size = sizeof(value);
  const auto status = RegGetValueW(key, subkey, name, RRF_RT_REG_SZ, nullptr, value, &size);
  if (status == ERROR_FILE_NOT_FOUND || status == ERROR_PATH_NOT_FOUND) return {};
  if (status != ERROR_SUCCESS) Fail("Cannot read the adapter registration", status);
  return value;
}

bool OwnedAlias(const std::wstring& alias) {
  return Equal(alias, L"SkyRelinkTunnel") || Equal(alias, L"SkyRelinkRules");
}

bool IsRelinkAdapter(HDEVINFO devices, SP_DEVINFO_DATA& device) {
  const HKEY key = SetupDiOpenDevRegKey(devices, &device, DICS_FLAG_GLOBAL,
                                       0, DIREG_DRV, KEY_QUERY_VALUE);
  if (key == INVALID_HANDLE_VALUE) {
    const DWORD code = GetLastError();
    if (code == ERROR_KEY_DOES_NOT_EXIST || code == ERROR_FILE_NOT_FOUND) return false;
    Fail("Cannot inspect a network adapter", code);
  }
  const std::unique_ptr<std::remove_pointer_t<HKEY>, decltype(&RegCloseKey)>
      driver(key, RegCloseKey);
  const std::wstring id = RegistryString(driver.get(), nullptr, L"NetCfgInstanceId");
  GUID guid{};
  if (id.size() != 38 || FAILED(CLSIDFromString(id.c_str(), &guid))) return false;
  MIB_IF_ROW2 row{};
  if (ConvertInterfaceGuidToLuid(&guid, &row.InterfaceLuid) == NO_ERROR &&
      GetIfEntry2(&row) == NO_ERROR)
    return OwnedAlias(row.Alias);
  const std::wstring connection =
      L"SYSTEM\\CurrentControlSet\\Control\\Network\\"
      L"{4D36E972-E325-11CE-BFC1-08002BE10318}\\" + id + L"\\Connection";
  return OwnedAlias(RegistryString(HKEY_LOCAL_MACHINE, connection.c_str(), L"Name"));
}

void RemoveAdapters() {
  const HDEVINFO raw = SetupDiGetClassDevsW(&GUID_DEVCLASS_NET, nullptr, nullptr, 0);
  if (raw == INVALID_HANDLE_VALUE) Fail("Cannot list network adapters");
  const std::unique_ptr<std::remove_pointer_t<HDEVINFO>,
                        decltype(&SetupDiDestroyDeviceInfoList)>
      devices(raw, SetupDiDestroyDeviceInfoList);
  struct Adapter {
    SP_DEVINFO_DATA device;
    std::wstring id;
  };
  std::vector<Adapter> owned;
  for (DWORD index = 0;; ++index) {
    SP_DEVINFO_DATA device{};
    device.cbSize = sizeof(device);
    if (!SetupDiEnumDeviceInfo(devices.get(), index, &device)) {
      if (GetLastError() != ERROR_NO_MORE_ITEMS) Fail("Cannot list network adapters");
      break;
    }
    if (!IsRelinkAdapter(devices.get(), device)) continue;
    wchar_t instance[MAX_DEVICE_ID_LEN]{};
    if (!SetupDiGetDeviceInstanceIdW(devices.get(), &device, instance,
                                    ARRAYSIZE(instance), nullptr))
      Fail("Cannot identify a Relink adapter");
    const std::wstring id(instance), prefix = L"SWD\\WINTUN\\";
    GUID guid{};
    if (id.size() != prefix.size() + 38 ||
        !Equal(id.substr(0, prefix.size()), prefix) ||
        FAILED(CLSIDFromString(id.c_str() + prefix.size(), &guid)))
      Fail("A Relink-named adapter is not a Wintun adapter", ERROR_INVALID_DATA);
    owned.push_back({device, id});
  }
  for (auto& adapter : owned) {
    SP_DEVINSTALL_PARAMS_W install{};
    install.cbSize = sizeof(install);
    if (!SetupDiGetDeviceInstallParamsW(devices.get(), &adapter.device, &install))
      Fail("Cannot inspect the Relink adapter installation");
    install.Flags |= DI_QUIETINSTALL;
    if (!SetupDiSetDeviceInstallParamsW(devices.get(), &adapter.device, &install))
      Fail("Cannot configure the Relink adapter removal");
    SP_REMOVEDEVICE_PARAMS removal{};
    removal.ClassInstallHeader.cbSize = sizeof(removal.ClassInstallHeader);
    removal.ClassInstallHeader.InstallFunction = DIF_REMOVE;
    removal.Scope = DI_REMOVEDEVICE_GLOBAL;
    if (!SetupDiSetClassInstallParamsW(devices.get(), &adapter.device,
                                       &removal.ClassInstallHeader, sizeof(removal)) ||
        !SetupDiCallClassInstaller(DIF_REMOVE, devices.get(), &adapter.device))
      Fail("Cannot remove the Relink adapter");
    if (!WaitFor([&] {
          DEVINST node = 0;
          const CONFIGRET status = CM_Locate_DevNodeW(
              &node, adapter.id.data(), CM_LOCATE_DEVNODE_PHANTOM);
          if (status == CR_NO_SUCH_DEVNODE) return true;
          if (status == CR_SUCCESS) return false;
          Fail("Cannot verify removal of the Relink adapter", CM_MapCrToWin32Err(status, ERROR_GEN_FAILURE));
        }, 4s))
      Fail("Windows is still releasing the Relink adapter", ERROR_TIMEOUT);
  }
}

}  // namespace

void StopInstalledClient(const fs::path& executable) {
  if (!InstalledClientRunning(executable)) return;
  const HWND window = FindWindowW(L"SkyRelink.MainWindow", L"Sky Relink");
  DWORD owner = 0;
  if (window) GetWindowThreadProcessId(window, &owner);
  if (!owner || !Equal(ProcessImage(owner).native(), executable.native()) ||
      !PostMessageW(window, WM_APP + 3, 0, 0) ||
      !WaitFor([&] { return !InstalledClientRunning(executable); }, 8s))
    Fail("Close Sky Relink from the tray and retry", ERROR_BUSY);
}

void RemoveTunnelRuntime(const fs::path& app, const fs::path& engines,
                         const fs::path& tunnel) {
  if (HasProcess([](const PROCESSENTRY32W& entry) {
        return Equal(entry.szExeFile, kClientName);
      }))
    Fail("Close all Sky Relink instances and retry", ERROR_BUSY);
  RemoveService(tunnel / L"relink_awg_worker.exe");
  if (HasProcess([&](const PROCESSENTRY32W& entry) {
        if (!Equal(entry.szExeFile, L"relink_awg_worker.exe") &&
            !Equal(entry.szExeFile, L"mihomo.exe") &&
            !Equal(entry.szExeFile, L"sing-box.exe"))
          return false;
        const auto parent = ProcessImage(entry.th32ProcessID).parent_path();
        return Equal(parent.native(), app.native()) ||
               Equal(parent.native(), engines.native()) ||
               Equal(parent.native(), tunnel.native());
      }))
    Fail("Windows is still releasing a Relink component", ERROR_BUSY);
  RemoveAdapters();
}

}  // namespace relink_setup

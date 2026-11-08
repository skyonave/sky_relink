#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include <cstdint>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>
#include <string_view>

#include "windows_sessions.h"
#include "routing_host.h"

namespace {
constexpr wchar_t kTunnelName[] = L"SkyRelinkTunnel";
constexpr wchar_t kPipe[] =
    L"\\\\.\\pipe\\ProtectedPrefix\\Administrators\\AmneziaWG\\SkyRelinkTunnel";

void PrintServiceState() {
  const auto manager = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return;
  const auto service = OpenServiceW(manager, kTunnelName, SERVICE_QUERY_STATUS);
  if (service) {
    SERVICE_STATUS state{};
    if (QueryServiceStatus(service, &state)) {
      std::cout << "service_state=" << state.dwCurrentState << '\n';
    }
    CloseServiceHandle(service);
  } else if (GetLastError() == ERROR_SERVICE_DOES_NOT_EXIST) {
    std::cout << "service_state=0\n";
  }
  CloseServiceHandle(manager);
}

int PrintStatistics() {
  MIB_IF_ROW2 adapter{};
  if (ConvertInterfaceAliasToLuid(kTunnelName, &adapter.InterfaceLuid) == NO_ERROR &&
      GetIfEntry2(&adapter) == NO_ERROR &&
      adapter.OperStatus == IfOperStatusUp) {
    // The adapter sees decrypted IP traffic, after keepalives and handshake frames.
    std::cout << "data_rx_bytes=" << adapter.InOctets << '\n';
  }
  const HANDLE pipe = CreateFileW(kPipe, GENERIC_READ | GENERIC_WRITE, 0,
                                  nullptr, OPEN_EXISTING, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    std::cout << "uapi_error=" << GetLastError() << '\n';
    PrintServiceState();
    return 1;
  }
  constexpr char request[] = "get=1\n\n";
  DWORD count = 0;
  std::string response;
  if (WriteFile(pipe, request, sizeof(request) - 1, &count, nullptr) &&
      count == sizeof(request) - 1) {
    char chunk[4096];
    while (response.size() < 32768 &&
           ReadFile(pipe, chunk, sizeof(chunk), &count, nullptr) && count != 0) {
      response.append(chunk, count);
      if (response.ends_with("\n\n")) break;
    }
  }
  CloseHandle(pipe);
  if (!response.ends_with("errno=0\n\n")) return 1;
  std::string_view lines(response);
  while (!lines.empty()) {
    const auto end = lines.find('\n');
    if (end == std::string_view::npos) break;
    const auto line = lines.substr(0, end);
    lines.remove_prefix(end + 1);
    if (line.starts_with("rx_bytes=") || line.starts_with("tx_bytes=") ||
        line.starts_with("last_handshake_time_sec=")) {
      std::cout << line << '\n';
    }
  }
  return 0;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc < 2) return 1;
  const std::wstring_view operation(argv[1]);
  if (operation == L"--sing-box-host")
    return argc == 4 ? RunRoutingHost(argv[2], argv[3], true) : 1;
  if (operation == L"--routing-host")
    return argc == 4 ? RunRoutingHost(argv[2], argv[3]) : 1;
  if (operation == L"--route-interface")
    return argc == 3 ? PrintRouteInterface(argv[2]) : 1;
  if (argc != (operation == L"--service" ? 3 : 2)) return 1;
  if (operation == L"--stats") return PrintStatistics();
  if (operation == L"--routing-tun-status") return PrintRoutingTunStatus();
  if (operation == L"--sessions") return PrintTcpSessions();
  if (operation == L"--user-processes") return PrintUserProcesses();
  if (operation == L"--udp-sessions") return PrintUdpSessions();
  if (operation == L"--udp-events") return PrintUdpSessions(true);
  if (operation != L"--service" && operation != L"--check" &&
      operation != L"--probe" && operation != L"--cleanup") return 1;

  wchar_t executable[32768];
  const auto length = GetModuleFileNameW(nullptr, executable, ARRAYSIZE(executable));
  if (length == 0 || length >= ARRAYSIZE(executable)) return 1;
  const auto directory = std::filesystem::path(executable).parent_path();
  if (!SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32 |
                                LOAD_LIBRARY_SEARCH_APPLICATION_DIR)) return 1;
  const HMODULE library = LoadLibraryExW(
      (directory / L"tunnel.dll").c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!library) return 1;
  using RunTunnel = unsigned char(__cdecl*)(const wchar_t*, const wchar_t*);
  using SetRuntimeDirectory = void(__cdecl*)(const wchar_t*);
  using SetOwnerProcess = void(__cdecl*)(uint32_t);
  using CleanupAdapter = int32_t(__cdecl*)();
  using ProbeHandshake = int32_t(__cdecl*)(const wchar_t*);
  const auto run = reinterpret_cast<RunTunnel>(
      GetProcAddress(library, "WireGuardTunnelService"));
  const auto set_directory = reinterpret_cast<SetRuntimeDirectory>(
      GetProcAddress(library, "RelinkSetRuntimeDirectory"));
  const auto probe = reinterpret_cast<ProbeHandshake>(
      GetProcAddress(library, "RelinkProbeHandshake"));
  const auto set_owner = reinterpret_cast<SetOwnerProcess>(
      GetProcAddress(library, "RelinkSetOwnerProcess"));
  const auto cleanup = reinterpret_cast<CleanupAdapter>(
      GetProcAddress(library, "RelinkCleanupAdapter"));
  if (!run || !set_directory || !probe || !set_owner || !cleanup) return 1;
  if (operation == L"--check") {
    const HMODULE driver = LoadLibraryExW(
        (directory / L"wintun.dll").c_str(), nullptr,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    return driver && GetProcAddress(driver, "WintunCreateAdapter") ? 0 : 1;
  }
  set_directory(directory.c_str());
  if (operation == L"--cleanup") return cleanup();

  std::ifstream config_file;
  if (operation == L"--service") {
    config_file.open(directory / L"active.conf", std::ios::binary);
    if (!config_file) return 1;
  }
  std::istream& input = operation == L"--probe" ? std::cin : config_file;
  std::string config(32769, '\0');
  input.read(config.data(), static_cast<std::streamsize>(config.size()));
  config.resize(static_cast<size_t>(input.gcount()));
  if (config_file.is_open()) config_file.close();
  if (config.empty() || config.size() > 32768 ||
      config.find('\0') != std::string::npos) return 1;
  const auto bytes = static_cast<int>(config.size());
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       config.data(), bytes, nullptr, 0);
  if (!size) return 1;
  std::wstring wide(size, L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, config.data(), bytes,
                           wide.data(), size)) return 1;
  SecureZeroMemory(config.data(), config.size());
  if (operation == L"--probe") {
    std::cout << probe(wide.c_str()) << '\n';
    return 0;
  }
  wchar_t* end = nullptr;
  const unsigned long owner_pid = std::wcstoul(argv[2], &end, 10);
  if (!end || *end || !owner_pid) return 1;
  set_owner(owner_pid);
  return run(wide.c_str(), kTunnelName) ? 0 : 1;
}

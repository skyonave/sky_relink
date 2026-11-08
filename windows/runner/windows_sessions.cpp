#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <tlhelp32.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <objbase.h>
#include <evntrace.h>
#include <evntcons.h>

#include <atomic>
#include <chrono>
#include <mutex>
#include <cstdint>
#include <cstring>
#include <thread>

#include <iostream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

#include "windows_sessions.h"

namespace {
constexpr size_t kMaxTableBytes = 16 * 1024 * 1024;
constexpr size_t kMaxRows = 2048;

std::string AddressText(ADDRESS_FAMILY family, const void* address) {
  char text[INET6_ADDRSTRLEN]{};
  return InetNtopA(family, address, text, ARRAYSIZE(text)) ? text : "";
}

using LocalRoutes = std::unordered_map<std::string, std::string>;
LocalRoutes ReadLocalRoutes() {
  LocalRoutes routes;
  PMIB_UNICASTIPADDRESS_TABLE table = nullptr;
  if (GetUnicastIpAddressTable(AF_UNSPEC, &table) != NO_ERROR) return routes;
  for (ULONG i = 0; i < table->NumEntries; ++i) {
    const auto& row = table->Table[i];
    const auto family = row.Address.si_family;
    if (family != AF_INET && family != AF_INET6) continue;
    const void* address = family == AF_INET
        ? static_cast<const void*>(&row.Address.Ipv4.sin_addr)
        : static_cast<const void*>(&row.Address.Ipv6.sin6_addr);
    MIB_IF_ROW2 interface_row{};
    interface_row.InterfaceLuid = row.InterfaceLuid;
    if (GetIfEntry2(&interface_row) != NO_ERROR) continue;
    const auto label = interface_row.Type == IF_TYPE_SOFTWARE_LOOPBACK
        ? "local"
        : interface_row.InterfaceAndOperStatusFlags.HardwareInterface ? "direct" : "unknown";
    routes.emplace(AddressText(family, address), label);
  }
  FreeMibTable(table);
  return routes;
}

std::string RouteFor(const LocalRoutes& routes, const std::string& address) {
  const auto route = routes.find(address);
  return route == routes.end() ? "unknown" : route->second;
}

std::string ImagePath(HANDLE process) {
  std::wstring path(4096, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  const BOOL found = QueryFullProcessImageNameW(process, 0, path.data(), &length);
  if (!found || length == 0) return {};
  const int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.data(),
      static_cast<int>(length), nullptr, 0, nullptr, nullptr);
  if (size <= 0) return {};
  std::string result(size, '\0');
  if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.data(),
      static_cast<int>(length), result.data(), size, nullptr, nullptr)) return {};
  return result;
}

std::string ProcessPath(DWORD pid) {
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};
  auto path = ImagePath(process);
  CloseHandle(process);
  return path;
}

std::vector<BYTE> ProcessUser(HANDLE process) {
  HANDLE token = nullptr;
  if (!OpenProcessToken(process, TOKEN_QUERY, &token)) return {};
  DWORD size = 0;
  GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  std::vector<BYTE> user(size);
  const BOOL read = size &&
      GetTokenInformation(token, TokenUser, user.data(), size, &size);
  CloseHandle(token);
  if (!read) user.clear();
  return user;
}

template <typename Table, typename Address>
bool PrintFamily(ULONG family, Address address,
                 std::unordered_map<DWORD, std::string>& paths,
                 const LocalRoutes& routes) {
  DWORD size = 0;
  for (int attempt = 0; attempt < 4; ++attempt) {
    if (size > kMaxTableBytes) return false;
    std::vector<DWORD> storage((size + sizeof(DWORD) - 1) / sizeof(DWORD));
    const auto result = GetExtendedTcpTable(storage.empty() ? nullptr : storage.data(),
        &size, FALSE, family, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
    if (result == ERROR_INSUFFICIENT_BUFFER) continue;
    if (result != NO_ERROR || storage.empty()) return false;
    const auto* table = reinterpret_cast<const Table*>(storage.data());
    size_t emitted = 0;
    for (DWORD i = 0; i < table->dwNumEntries && emitted < kMaxRows; ++i) {
      const auto& row = table->table[i];
      if (row.dwState != MIB_TCP_STATE_ESTAB || row.dwOwningPid == 0) continue;
      const auto [local, remote] = address(row);
      char localText[INET6_ADDRSTRLEN]{}, remoteText[INET6_ADDRSTRLEN]{};
      if (!InetNtopA(static_cast<INT>(family), local, localText, ARRAYSIZE(localText)) ||
          !InetNtopA(static_cast<INT>(family), remote, remoteText, ARRAYSIZE(remoteText))) continue;
      auto [path, inserted] = paths.try_emplace(row.dwOwningPid);
      if (inserted) path->second = ProcessPath(row.dwOwningPid);
      std::cout << row.dwOwningPid << '\t' << localText << '\t'
                << ntohs(static_cast<u_short>(row.dwLocalPort)) << '\t' << remoteText
                << '\t' << ntohs(static_cast<u_short>(row.dwRemotePort)) << '\t'
                << path->second << '\t' << RouteFor(routes, localText) << '\n';
      ++emitted;
    }
    return true;
  }
  return false;
}
}  // namespace

int PrintUserProcesses() {
  DWORD session = 0;
  if (!ProcessIdToSessionId(GetCurrentProcessId(), &session)) return 1;
  const auto user = ProcessUser(GetCurrentProcess());
  if (user.empty()) return 1;
  const auto sid = reinterpret_cast<const TOKEN_USER*>(user.data())->User.Sid;
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return 1;

  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL found = Process32FirstW(snapshot, &entry); found;
       found = Process32NextW(snapshot, &entry)) {
    DWORD process_session = 0;
    if (entry.th32ProcessID == GetCurrentProcessId() ||
        !ProcessIdToSessionId(entry.th32ProcessID, &process_session) ||
        process_session != session) continue;
    const HANDLE process =
        OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
    if (!process) continue;
    const auto owner = ProcessUser(process);
    if (!owner.empty() &&
        EqualSid(sid, reinterpret_cast<const TOKEN_USER*>(owner.data())->User.Sid)) {
      const auto path = ImagePath(process);
      if (!path.empty()) std::cout << path << '\n';
    }
    CloseHandle(process);
  }
  const auto result = GetLastError();
  CloseHandle(snapshot);
  return result == ERROR_NO_MORE_FILES ? 0 : 1;
}

int PrintTcpSessions() {
  const auto routes = ReadLocalRoutes();
  std::unordered_map<DWORD, std::string> paths;
  const bool ipv4 = PrintFamily<MIB_TCPTABLE_OWNER_PID>(AF_INET,
      [](const MIB_TCPROW_OWNER_PID& row) {
        return std::pair{&row.dwLocalAddr, &row.dwRemoteAddr};
      }, paths, routes);
  const bool ipv6 = PrintFamily<MIB_TCP6TABLE_OWNER_PID>(AF_INET6,
      [](const MIB_TCP6ROW_OWNER_PID& row) {
        return std::pair{row.ucLocalAddr, row.ucRemoteAddr};
      }, paths, routes);
  return ipv4 && ipv6 ? 0 : 1;
}
namespace {
// Version 2 UdpIp events contain addresses and ports after the PID and length.
const GUID kUdpIp = {0xbf3a50c5, 0xa9c9, 0x4988,
    {0xa0, 0x05, 0x2d, 0xf0, 0xb7, 0xc8, 0x0f, 0x80}};

struct UdpFlow {
  DWORD pid;
  std::string local;
  uint16_t local_port;
  std::string remote;
  uint16_t remote_port;
  uint64_t sent = 0;
  uint64_t received = 0;
};
using UdpFlows = std::unordered_map<std::string, UdpFlow>;
struct UdpCapture {
  std::mutex mutex;
  UdpFlows flows;
};

template <typename T>
T EventValue(const BYTE* data) {
  T value;
  memcpy(&value, data, sizeof(value));
  return value;
}

void WINAPI CollectUdp(PEVENT_RECORD record) {
  const auto& header = record->EventHeader;
  const auto opcode = header.EventDescriptor.Opcode;
  if (!IsEqualGUID(header.ProviderId, kUdpIp) ||
      header.EventDescriptor.Version != 2 ||
      (opcode != 10 && opcode != 11 && opcode != 26 && opcode != 27)) return;
  const bool outgoing = opcode == 10 || opcode == 26;
  const ADDRESS_FAMILY family = opcode < 26 ? AF_INET : AF_INET6;
  const size_t address_size = family == AF_INET ? 4 : 16;
  if (!record->UserData || record->UserDataLength < 12 + address_size * 2) return;
  const auto* data = static_cast<const BYTE*>(record->UserData);
  const DWORD pid = EventValue<DWORD>(data);
  if (pid == 0 || pid == MAXDWORD) return;
  const DWORD size = EventValue<DWORD>(data + 4);
  const auto destination = AddressText(family, data + 8);
  const auto source = AddressText(family, data + 8 + address_size);
  const auto destination_port = ntohs(EventValue<uint16_t>(data + 8 + address_size * 2));
  const auto source_port = ntohs(EventValue<uint16_t>(data + 10 + address_size * 2));
  if (source.empty() || destination.empty() || !source_port || !destination_port) return;
  UdpFlow flow{pid, outgoing ? source : destination, outgoing ? source_port : destination_port,
      outgoing ? destination : source, outgoing ? destination_port : source_port};
  const auto key = std::to_string(pid) + '\t' + flow.local + '\t' +
      std::to_string(flow.local_port) + '\t' + flow.remote + '\t' + std::to_string(flow.remote_port);
  auto& capture = *static_cast<UdpCapture*>(record->UserContext);
  const std::lock_guard lock(capture.mutex);
  auto& flows = capture.flows;
  auto found = flows.find(key);
  if (found == flows.end()) {
    if (flows.size() >= kMaxRows) return;
    found = flows.emplace(key, std::move(flow)).first;
  }
  if (outgoing) found->second.sent += size;
  else found->second.received += size;
}
void WriteUdpBatch(UdpCapture& capture, bool live) {
  UdpFlows flows;
  {
    const std::lock_guard lock(capture.mutex);
    flows.swap(capture.flows);
  }
  const auto routes = ReadLocalRoutes();
  std::unordered_map<DWORD, std::string> paths;
  for (const auto& [key, flow] : flows) {
    auto [path, inserted] = paths.try_emplace(flow.pid);
    if (inserted) path->second = ProcessPath(flow.pid);
    std::cout << key << '\t' << path->second << '\t' << RouteFor(routes, flow.local)
              << '\t' << flow.sent << '\t' << flow.received << '\n';
  }
  if (live) std::cout << ".\n" << std::flush;
}
}  // namespace
int PrintUdpSessions(bool live) {
  struct {
    EVENT_TRACE_PROPERTIES properties{};
    wchar_t name[96]{};
  } buffer;
  const std::wstring name = L"SkyRelink.Network." + std::to_wstring(GetCurrentProcessId());
  auto& properties = buffer.properties;
  properties.Wnode.BufferSize = sizeof(buffer);
  properties.Wnode.Flags = WNODE_FLAG_TRACED_GUID;
  properties.Wnode.ClientContext = 1;
  if (FAILED(CoCreateGuid(&properties.Wnode.Guid))) return 1;
  properties.LogFileMode = EVENT_TRACE_REAL_TIME_MODE | EVENT_TRACE_SYSTEM_LOGGER_MODE;
  properties.EnableFlags = EVENT_TRACE_FLAG_NETWORK_TCPIP;
  properties.LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  properties.FlushTimer = 1;
  properties.BufferSize = 16;
  TRACEHANDLE logger = 0;
  const auto status = StartTraceW(&logger, name.c_str(), &properties);
  if (status != ERROR_SUCCESS) return status == ERROR_ACCESS_DENIED ? 2 : 1;

  UdpCapture capture;
  EVENT_TRACE_LOGFILEW stream{};
  stream.LoggerName = const_cast<wchar_t*>(name.c_str());
  stream.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
  stream.EventRecordCallback = CollectUdp;
  stream.Context = &capture;
  const TRACEHANDLE handle = OpenTraceW(&stream);
  if (handle == INVALID_PROCESSTRACE_HANDLE) {
    ControlTraceW(logger, name.c_str(), &properties, EVENT_TRACE_CONTROL_STOP);
    return 1;
  }
  std::atomic<bool> finished = false;
  ULONG processed = ERROR_SUCCESS;
  std::jthread reader([&]() {
    TRACEHANDLE consumer = handle;
    processed = ProcessTrace(&consumer, 1, nullptr, nullptr);
    finished = true;
  });

  using namespace std::chrono;
  if (live) {
    const HANDLE lease = GetStdHandle(STD_INPUT_HANDLE);
    auto next_batch = steady_clock::now() + seconds(1);
    while (!finished && std::cout &&
           PeekNamedPipe(lease, nullptr, 0, nullptr, nullptr, nullptr)) {
      if (steady_clock::now() >= next_batch) {
        WriteUdpBatch(capture, true);
        next_batch += seconds(1);
      }
      std::this_thread::sleep_for(milliseconds(50));
    }
  } else {
    std::this_thread::sleep_for(milliseconds(1300));
  }
  const auto stopped =
      ControlTraceW(logger, name.c_str(), &properties, EVENT_TRACE_CONTROL_STOP);
  if (stopped != ERROR_SUCCESS) CloseTrace(handle);
  reader.join();
  if (stopped == ERROR_SUCCESS) CloseTrace(handle);
  if (processed != ERROR_SUCCESS && processed != ERROR_CANCELLED) return 1;
  if (!live) WriteUdpBatch(capture, false);
  return 0;
}
int PrintRouteInterface(const wchar_t* address) {
  SOCKADDR_INET destination{};
  destination.Ipv4.sin_family = AF_INET;
  if (InetPtonW(AF_INET, address, &destination.Ipv4.sin_addr) != 1) return 1;
  MIB_IPFORWARD_ROW2 route{};
  SOCKADDR_INET source{};
  if (GetBestRoute2(nullptr, 0, nullptr, &destination, 0, &route, &source) != NO_ERROR)
    return 1;
  MIB_IF_ROW2 interface_row{};
  interface_row.InterfaceLuid = route.InterfaceLuid;
  if (GetIfEntry2(&interface_row) != NO_ERROR) return 1;
  const std::wstring_view alias(interface_row.Alias);
  if (alias == L"SkyRelinkRules") std::cout << "relink\n";
  else if (interface_row.InterfaceAndOperStatusFlags.HardwareInterface)
    std::cout << "physical\n";
  else std::cout << "other\n";
  return 0;
}
int PrintRoutingTunStatus() {
  NET_LUID luid{};
  if (ConvertInterfaceAliasToLuid(L"SkyRelinkRules", &luid) != NO_ERROR) {
    std::cout << "missing\n";
    return 0;
  }
  MIB_IF_ROW2 adapter{};
  adapter.InterfaceLuid = luid;
  if (GetIfEntry2(&adapter) != NO_ERROR) return 1;
  if (adapter.OperStatus != IfOperStatusUp) {
    std::cout << "starting\n";
    return 0;
  }

  PMIB_IPFORWARD_TABLE2 table = nullptr;
  if (GetIpForwardTable2(AF_INET, &table) != NO_ERROR) return 1;
  bool routed = false;
  for (ULONG i = 0; i < table->NumEntries; ++i) {
    const auto& row = table->Table[i];
    if (row.InterfaceLuid.Value == luid.Value &&
        row.DestinationPrefix.PrefixLength <= 1 &&
        row.ValidLifetime > 0) {
      routed = true;
      break;
    }
  }
  FreeMibTable(table);
  std::cout << (routed ? "ready\n" : "no-routes\n");
  return 0;
}
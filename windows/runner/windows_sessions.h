#ifndef RUNNER_WINDOWS_SESSIONS_H_
#define RUNNER_WINDOWS_SESSIONS_H_

int PrintTcpSessions();
int PrintUserProcesses();
int PrintUdpSessions(bool live = false);
int PrintRouteInterface(const wchar_t* destination);
int PrintRoutingTunStatus();

#endif  // RUNNER_WINDOWS_SESSIONS_H_
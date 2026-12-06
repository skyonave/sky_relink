//go:build relink_desktop && !ios

package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"time"

	"dev.skyonet/relink/apple/internal/lease"
	core "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
	"golang.org/x/sys/unix"
)

// Only fixed executable and socket paths and the calling UID cross the
// authorization boundary. AppleScript quotes each argument for the shell.
const authorize = `on run argv
    set command to "exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv)
    do shell script command with administrator privileges
end run`

func openNetwork(ctx context.Context, dir string) (*net.UnixConn, int, error) {
	executable, err := os.Executable()
	if err != nil {
		return nil, -1, err
	}
	helper := filepath.Join(filepath.Dir(executable), "RelinkNetwork")
	address := &net.UnixAddr{Name: filepath.Join(dir, "control"), Net: "unix"}
	listener, err := net.ListenUnix("unix", address)
	if err != nil {
		return nil, -1, err
	}
	defer listener.Close()
	cmd := exec.CommandContext(ctx, "/usr/bin/osascript", "-e", authorize, helper, address.Name, strconv.Itoa(os.Getuid()))
	if err = cmd.Start(); err != nil {
		return nil, -1, err
	}
	go func() {
		cmd.Wait()
		listener.Close()
	}()
	conn, err := listener.AcceptUnix()
	if err != nil {
		return nil, -1, err
	}
	if err = lease.CheckPeer(conn, 0); err != nil {
		conn.Close()
		return nil, -1, err
	}
	conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	fd, err := lease.ReceiveDevice(conn)
	if err != nil {
		conn.Close()
		return nil, -1, err
	}
	conn.SetReadDeadline(time.Time{})
	return conn, fd, nil
}

type desktopProfile struct {
	Config string
	Naive  string
}

type desktopStatus struct {
	Phase     string `json:"phase"`
	Error     string `json:"error,omitempty"`
	Received  int64  `json:"rx"`
	Sent      int64  `json:"tx"`
	Health    string `json:"health,omitempty"`
	CheckedAt int64  `json:"checkedAt,omitempty"`
	Delay     *int   `json:"delay,omitempty"`
}

func main() {
	// Reserve stdout for status messages even if a dependency logs to fd 1.
	fd, err := unix.Dup(1)
	if err != nil {
		return
	}
	unix.CloseOnExec(fd)
	if unix.Dup2(2, 1) != nil {
		return
	}
	output := os.NewFile(uintptr(fd), "status")
	defer output.Close()
	events := json.NewEncoder(output)
	if code := runDesktop(os.Stdin, events); code != "" {
		events.Encode(desktopStatus{Phase: "error", Error: code})
	}
}

func runDesktop(input io.Reader, events *json.Encoder) string {
	scanner := bufio.NewScanner(input)
	scanner.Buffer(make([]byte, 4096), 16<<20)
	var profile desktopProfile
	if !scanner.Scan() || json.Unmarshal(scanner.Bytes(), &profile) != nil || profile.Config == "" {
		return "profile"
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	sessions := make(chan struct{}, 1)
	probes := make(chan struct{}, 1)
	go func() {
		defer cancel()
		for scanner.Scan() {
			if scanner.Text() == "sessions" {
				select {
				case sessions <- struct{}{}:
				default:
				}
			} else if scanner.Text() == "probe" {
				select {
				case probes <- struct{}{}:
				default:
				}
			}
		}
	}()
	// A short private path fits sockaddr_un even on macOS with a long TMPDIR.
	dir, err := os.MkdirTemp("/private/tmp", "sky-relink-")
	if err != nil {
		return "storage_failure"
	}
	defer os.RemoveAll(dir)
	// A manual disconnected check runs in a fresh process. Never apply the
	// tunnel configuration, open a device, or request authorization on this path.
	if len(os.Args) > 1 {
		if len(os.Args) != 2 || os.Args[1] != "--check" {
			return "arguments"
		}
		cfg, stage := prepareEngine(profile.Config, profile.Naive, dir)
		if stage != 0 {
			return "core_" + strconv.Itoa(stage)
		}
		defer closeTransport()
		proxy := cfg.Proxies["Relink"]
		if proxy == nil {
			return "profile"
		}
		delay := checkInternet(proxy)
		if delay < 0 {
			return "unreachable"
		}
		events.Encode(desktopStatus{Phase: "checked", Delay: &delay})
		return ""
	}
	var conn *net.UnixConn
	stage := startEngine(profile.Config, profile.Naive, dir, func() (int, error) {
		var fd int
		conn, fd, err = openNetwork(ctx, dir)
		return fd, err
	})
	if conn != nil {
		defer conn.Close()
	}
	if stage == 4 {
		if errors.Is(err, net.ErrClosed) {
			return "vpn_permission"
		}
		return "network_setup"
	}
	if stage != 0 {
		return "core_" + strconv.Itoa(stage)
	}
	lost := make(chan struct{})
	go func() {
		io.Copy(io.Discard, conn)
		close(lost)
	}()
	code := monitor(ctx, events, probes, sessions, lost)
	stopEngine()
	// Wait for the helper to release DNS and routes before a profile switch.
	conn.CloseWrite()
	select {
	case <-lost:
	case <-time.After(2 * time.Second):
	}
	return code
}

// Only expose fields displayed by the desktop session table. Never serialize
// the full tracker (which can include credentials and internal metadata).
func snapshotSessions() [][]any {
	rows := make([][]any, 0)
	statistic.DefaultManager.Range(func(t statistic.Tracker) bool {
		info := t.Info()
		m := info.Metadata
		if m == nil {
			return true
		}
		path := m.ProcessPath
		if path == "" {
			path = m.Process
		}
		protocol, route := 0, 3
		if m.NetWork == core.UDP {
			protocol = 1
		}
		for _, hop := range info.Chain {
			if hop == "DIRECT" {
				route = 1
			}
			if hop == "Relink" {
				route = 0
				break
			}
		}
		// NetworkSession.toMessage order. Darwin's process lookup provides a
		// path but no PID, represented as zero by the Flutter table.
		rows = append(rows, []any{0, m.SrcIP.String(), m.SrcPort, m.String(), m.DstPort, path, protocol, route, info.UploadTotal.Load(), info.DownloadTotal.Load()})
		return len(rows) < 2048
	})
	return rows
}

func monitor(ctx context.Context, events *json.Encoder, probes, sessions <-chan struct{}, lost <-chan struct{}) string {
	status := desktopStatus{Phase: "connected"}
	publish := func() error {
		status.Sent, status.Received = statistic.DefaultManager.Total()
		return events.Encode(status)
	}
	if publish() != nil {
		return ""
	}
	traffic := time.NewTicker(time.Second)
	defer traffic.Stop()
	periodic := time.NewTicker(time.Minute)
	defer periodic.Stop()
	result := make(chan int, 1)
	checking := false
	probe := func() {
		if checking {
			return
		}
		checking = true
		go func() { result <- measureDelay() }()
	}
	probe()
	for {
		select {
		case <-ctx.Done():
			return ""
		case <-lost:
			return "network_lost"
		case <-sessions:
			if events.Encode(map[string]any{"sessions": snapshotSessions()}) != nil {
				return ""
			}
			continue
		case <-traffic.C:
		case <-periodic.C:
			probe()
		case <-probes:
			probe()
		case delay := <-result:
			checking = false
			status.CheckedAt = time.Now().UnixMilli()
			status.Health, status.Delay = "unreachable", nil
			if delay >= 0 {
				status.Health, status.Delay = "ok", &delay
			}
		}
		if publish() != nil {
			return ""
		}
	}
}

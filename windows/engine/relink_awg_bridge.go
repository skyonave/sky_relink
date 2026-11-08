package main

import "C"

import (
	"context"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"github.com/amnezia-vpn/amneziawg-windows/v3/conf"
	"github.com/amnezia-vpn/amneziawg-windows/v3/tunnel/winipcfg"
	"golang.org/x/sys/windows"
)

var relinkOwnerPID uint32
var relinkRuntimeDir string
var relinkGetBestInterface = windows.NewLazySystemDLL("iphlpapi.dll").NewProc("GetBestInterfaceEx")

//export RelinkSetOwnerProcess
func RelinkSetOwnerProcess(pid uint32) {
	relinkOwnerPID = pid
}

type relinkBoundSocket struct {
	conn.Bind
	interfaceIndex uint32
	ipv4           bool
}

func (b *relinkBoundSocket) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	receivers, actualPort, err := b.Bind.Open(port)
	if err != nil {
		return nil, 0, err
	}
	binder := b.Bind.(conn.BindSocketToInterface)
	if b.ipv4 {
		err = binder.BindSocketToInterface4(b.interfaceIndex, false)
	} else {
		err = binder.BindSocketToInterface6(b.interfaceIndex, false)
	}
	if err != nil {
		b.Bind.Close()
		return nil, 0, err
	}
	return receivers, actualPort, nil
}

func relinkEndpointSocket(uapi string) (*relinkBoundSocket, error) {
	for _, line := range strings.Split(uapi, "\n") {
		endpoint, ok := strings.CutPrefix(line, "endpoint=")
		if !ok {
			continue
		}
		host, _, err := net.SplitHostPort(endpoint)
		if err != nil {
			return nil, err
		}
		if i := strings.LastIndexByte(host, '%'); i >= 0 {
			host = host[:i]
		}
		ip := net.ParseIP(host)
		var addr winipcfg.RawSockaddrInet
		if err := addr.SetIP(ip, 0); err != nil {
			return nil, err
		}
		var index uint32
		code, _, _ := relinkGetBestInterface.Call(uintptr(unsafe.Pointer(&addr)), uintptr(unsafe.Pointer(&index)))
		if code != 0 {
			return nil, windows.Errno(code)
		}
		return &relinkBoundSocket{conn.NewDefaultBind(), index, ip.To4() != nil}, nil
	}
	return nil, errors.New("No peer endpoint in the tunnel configuration")
}

func relinkHandshakeComplete(dev *device.Device) bool {
	status, err := dev.IpcGet()
	if err != nil {
		return false
	}
	for _, line := range strings.Split(status, "\n") {
		if value, ok := strings.CutPrefix(line, "last_handshake_time_sec="); ok && value != "0" {
			return true
		}
	}
	return false
}

//export RelinkSetRuntimeDirectory
func RelinkSetRuntimeDirectory(path *uint16) {
	relinkRuntimeDir = windows.UTF16PtrToString(path)
	conf.PresetRootDirectory(relinkRuntimeDir)
}

func relinkMarkAdapter(adapter *tun.NativeTun) error {
	guid, err := winipcfg.LUID(adapter.LUID()).GUID()
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(relinkRuntimeDir, "adapter.guid"), []byte(guid.String()), 0600)
}

func relinkNetworkLease() (time.Time, error) {
	info, err := os.Stat(filepath.Join(relinkRuntimeDir, "network.lease"))
	if err != nil {
		return time.Time{}, err
	}
	return info.ModTime(), nil
}

func relinkNetworkConfirmed() bool {
	data, err := os.ReadFile(filepath.Join(relinkRuntimeDir, "network.lease"))
	return err == nil && string(data) == "connected"
}

func relinkCleanupAdapter() error {
	marker := filepath.Join(relinkRuntimeDir, "adapter.guid")
	data, err := os.ReadFile(marker)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	guid, err := windows.GUIDFromString(strings.TrimSpace(string(data)))
	if err != nil {
		return err
	}
	// The GUID was captured from the adapter returned by WintunCreateAdapter.
	script := `$ErrorActionPreference = 'Stop'
$guid = [guid]'` + guid.String() + `'
$adapter = Get-NetAdapter -IncludeHidden | Where-Object { [guid]$_.InterfaceGuid -eq $guid }
if (!$adapter) { exit 0 }
if (@($adapter).Count -ne 1 -or $adapter.Name -ne 'SkyRelinkTunnel' -or
    $adapter.PnPDeviceID -notmatch '^SWD\\WINTUN\\\{[0-9a-f-]{36}\}$') { exit 2 }
$id = $adapter.PnPDeviceID
Disable-NetAdapter -InputObject $adapter -Confirm:$false -ErrorAction SilentlyContinue
& "$env:SystemRoot\System32\pnputil.exe" /remove-device $id | Out-Null
if (Get-NetAdapter -IncludeHidden | Where-Object { [guid]$_.InterfaceGuid -eq $guid }) { exit 3 }`
	ctx, cancel := context.WithTimeout(context.Background(), 9*time.Second)
	defer cancel()
	powershell := filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	command := exec.CommandContext(ctx, powershell, "-NoProfile", "-NonInteractive", "-Command", script)
	command.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if err := command.Run(); err != nil {
		return err
	}
	if err := os.Remove(marker); !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

//export RelinkCleanupAdapter
func RelinkCleanupAdapter() int32 {
	if relinkCleanupAdapter() != nil {
		return 1
	}
	return 0
}

// Probe a peer without creating a Windows adapter or changing routes.
type probeDevice struct {
	events chan tun.Event
}

func (p *probeDevice) File() *os.File { return nil }
func (p *probeDevice) Read(_ [][]byte, _ []int, _ int) (int, error) {
	<-p.events
	return 0, io.EOF
}
func (p *probeDevice) Write(packets [][]byte, _ int) (int, error) { return len(packets), nil }
func (p *probeDevice) MTU() (int, error)                          { return 1280, nil }
func (p *probeDevice) Name() (string, error)                      { return "RelinkProbe", nil }
func (p *probeDevice) Events() <-chan tun.Event                   { return p.events }
func (p *probeDevice) BatchSize() int                             { return 1 }
func (p *probeDevice) Close() error                               { close(p.events); return nil }

//export RelinkProbeHandshake
func RelinkProbeHandshake(input *uint16) int32 {
	cfg, err := conf.FromWgQuickWithUnknownEncoding(windows.UTF16PtrToString(input), "RelinkProbe")
	if err != nil || len(cfg.Peers) != 1 {
		return -1
	}
	cfg.Peers[0].PersistentKeepalive = "1"
	cfg.Interface.RekeyTimeout = "2"
	uapi, err := cfg.ToUAPI()
	if err != nil {
		return -2
	}
	dev := device.NewDevice(&probeDevice{events: make(chan tun.Event)}, conn.NewDefaultBind(),
		device.NewLogger(device.LogLevelSilent, ""))
	defer dev.Close()
	if dev.IpcSet(uapi) != nil {
		return -1
	}
	started := time.Now()
	if dev.Up() != nil {
		return -3
	}
	for time.Since(started) < 4500*time.Millisecond {
		if relinkHandshakeComplete(dev) {
			return int32(max(1, time.Since(started).Milliseconds()))
		}
		time.Sleep(40 * time.Millisecond)
	}
	return -4
}

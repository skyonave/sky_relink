// The privileged process owns only the interface, its routes and temporary DNS.
// The unprivileged engine receives a duplicate utun descriptor over a private socket.
package main

import (
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"strconv"

	"dev.skyonet/relink/apple/internal/lease"
	tun "github.com/metacubex/sing-tun"
	"golang.org/x/sys/unix"
)

func main() {
	if os.Geteuid() != 0 || len(os.Args) != 3 {
		os.Exit(1)
	}
	uid, err := strconv.ParseUint(os.Args[2], 10, 32)
	if err != nil || uid == 0 {
		os.Exit(1)
	}
	if serve(os.Args[1], uint32(uid)) != nil {
		os.Exit(1)
	}
}

func serve(path string, uid uint32) error {
	conn, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		return err
	}
	defer conn.Close()
	if err = lease.CheckPeer(conn, uid); err != nil {
		return err
	}

	name := tun.CalculateInterfaceName("")
	device, err := tun.New(tun.Options{
		Name: name, MTU: 1400,
		Inet4Address: []netip.Prefix{netip.MustParsePrefix("198.18.0.1/30")},
		Inet6Address: []netip.Prefix{netip.MustParsePrefix("fdfe:dcba:9876::1/126")},
		AutoRoute:    true, DNSMode: tun.DNSModeNative,
		DNSServers: []netip.Addr{netip.MustParseAddr("198.18.0.2")},
	})
	if err != nil {
		return err
	}
	defer device.Close()

	// sing-tun owns the socket and exposes no File method. Match the exact
	// kernel interface name in this isolated process before passing its fd.
	for fd := 3; fd < 1024; fd++ {
		found, err := unix.GetsockoptString(fd, 2, 2)
		if err != nil || found != name {
			continue
		}
		if _, _, err = conn.WriteMsgUnix([]byte{1}, unix.UnixRights(fd), nil); err != nil {
			return err
		}
		// EOF also covers a crashed worker. Closing the device removes its
		// interface routes and releases the temporary SystemConfiguration key.
		_, err = io.Copy(io.Discard, conn)
		return err
	}
	return errors.New("utun socket unavailable")
}

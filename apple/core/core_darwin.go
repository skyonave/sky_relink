//go:build darwin && !relink_desktop

package main

/*
#include <stdint.h>
*/
import "C"

import (
	"context"
	"github.com/metacubex/mihomo/tunnel/statistic"
	"golang.org/x/sys/unix"
	"net"
	"net/netip"
	"time"
)

// Only accept the utun socket with the address assigned to this provider.
func tunnelFD() (int, error) {
	for fd := 0; fd < 1024; fd++ {
		name, err := unix.GetsockoptString(fd, 2, 2)
		if err != nil {
			continue
		}
		iface, err := net.InterfaceByName(name)
		if err != nil {
			continue
		}
		addresses, _ := iface.Addrs()
		for _, address := range addresses {
			p, err := netip.ParsePrefix(address.String())
			if err == nil && p.Addr().String() == "198.18.0.1" {
				return unix.Dup(fd)
			}
		}
	}
	return -1, unix.ENODEV
}

//export RelinkStart
func RelinkStart(config, naive, directory *C.char) C.int {
	return C.int(startEngine(C.GoString(config), C.GoString(naive), C.GoString(directory), tunnelFD))
}

//export RelinkRestart
func RelinkRestart(config, naive, directory, host *C.char) C.int {
	return startResolved(config, naive, directory, host, true)
}

//export RelinkStartSaved
func RelinkStartSaved(config, naive, directory, host *C.char) C.int {
	return startResolved(config, naive, directory, host, false)
}

func startResolved(config, naive, directory, host *C.char, restart bool) C.int {
	cfg, transport := C.GoString(config), C.GoString(naive)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	addresses, err := net.DefaultResolver.LookupNetIP(ctx, "ip", C.GoString(host))
	if err != nil || len(addresses) == 0 {
		return 6
	}
	address := addresses[0]
	for _, ip := range addresses {
		if ip.Unmap().Is4() {
			address = ip.Unmap()
			break
		}
	}
	if transport != "" {
		transport, err = withEndpoint(transport, "outbounds", address.String())
		if err == nil && !restart {
			socket, bindErr := net.Listen("tcp4", "127.0.0.1:0")
			if bindErr != nil {
				return 3
			}
			port := socket.Addr().(*net.TCPAddr).Port
			socket.Close()
			transport, err = withEntryValue(transport, "inbounds", "listen_port", port)
			if err == nil {
				cfg, err = withEntryValue(cfg, "proxies", "port", port)
			}
		}
	} else {
		cfg, err = withEndpoint(cfg, "proxies", address.String())
	}
	if err != nil {
		return 2
	}
	if restart {
		stopEngine()
	}
	return C.int(startEngine(cfg, transport, C.GoString(directory), tunnelFD))
}

//export RelinkStop
func RelinkStop() { stopEngine() }

//export RelinkDelay
func RelinkDelay() C.int { return C.int(measureDelay()) }

//export RelinkBytes
func RelinkBytes(sent C.int) C.longlong {
	up, down := statistic.DefaultManager.Total()
	if sent != 0 {
		return C.longlong(up)
	}
	return C.longlong(down)
}
func main() {}

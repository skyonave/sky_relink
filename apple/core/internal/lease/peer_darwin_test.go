package lease

import (
	"net"
	"os"
	"path/filepath"
	"testing"

	"golang.org/x/sys/unix"
)

// Exercise the same socket and descriptor transfer as the administrator helper,
// using an ordinary pipe so the test needs no VPN or elevated privileges.
func TestPrivateDescriptorTransfer(t *testing.T) {
	dir, err := os.MkdirTemp("/private/tmp", "relink-lease-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	addr := &net.UnixAddr{Name: filepath.Join(dir, "socket"), Net: "unix"}
	listener, err := net.ListenUnix("unix", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	sender, err := net.DialUnix("unix", nil, addr)
	if err != nil {
		t.Fatal(err)
	}
	defer sender.Close()
	receiver, err := listener.AcceptUnix()
	if err != nil {
		t.Fatal(err)
	}
	defer receiver.Close()
	uid := uint32(os.Getuid())
	for _, conn := range []*net.UnixConn{sender, receiver} {
		if err := CheckPeer(conn, uid); err != nil {
			t.Fatal(err)
		}
		if CheckPeer(conn, uid+1) == nil {
			t.Fatal("accepted unrelated peer")
		}
	}
	read, write, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer read.Close()
	defer write.Close()
	if _, _, err = sender.WriteMsgUnix([]byte{1}, unix.UnixRights(int(write.Fd())), nil); err != nil {
		t.Fatal(err)
	}
	fd, err := ReceiveDevice(receiver)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fd)
	if _, err = unix.Write(fd, []byte{42}); err != nil {
		t.Fatal(err)
	}
	var result [1]byte
	if _, err = read.Read(result[:]); err != nil || result[0] != 42 {
		t.Fatal("descriptor transfer failed", err)
	}
	if _, err = sender.Write([]byte{1}); err != nil {
		t.Fatal(err)
	}
	if _, err = ReceiveDevice(receiver); err == nil {
		t.Fatal("accepted missing descriptor")
	}
}

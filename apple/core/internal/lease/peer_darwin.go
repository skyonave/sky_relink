// Package lease authenticates the local socket that owns a macOS tunnel.
package lease

import (
	"errors"
	"net"

	"golang.org/x/sys/unix"
)

func CheckPeer(conn *net.UnixConn, uid uint32) error {
	raw, err := conn.SyscallConn()
	if err != nil {
		return err
	}
	var peer *unix.Xucred
	var lookup error
	if err = raw.Control(func(fd uintptr) {
		peer, lookup = unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
	}); err != nil {
		return err
	}
	if lookup != nil {
		return lookup
	}
	if peer.Uid != uid {
		return errors.New("unexpected tunnel peer")
	}
	return nil
}

func ReceiveDevice(conn *net.UnixConn) (int, error) {
	control := make([]byte, unix.CmsgSpace(4))
	var status [1]byte
	n, size, flags, _, err := conn.ReadMsgUnix(status[:], control)
	if err != nil {
		return -1, err
	}
	if n != 1 || status[0] != 1 || flags&unix.MSG_CTRUNC != 0 {
		return -1, errors.New("network setup failed")
	}
	messages, err := unix.ParseSocketControlMessage(control[:size])
	if err != nil || len(messages) != 1 {
		return -1, errors.New("missing tunnel descriptor")
	}
	fds, err := unix.ParseUnixRights(&messages[0])
	if err != nil || len(fds) != 1 {
		for _, fd := range fds {
			unix.Close(fd)
		}
		return -1, errors.New("invalid tunnel descriptor")
	}
	unix.CloseOnExec(fds[0])
	return fds[0], nil
}

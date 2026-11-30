// Receive the VpnService descriptor and replace this process with the packaged core.
#include <stddef.h>
#include <signal.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/prctl.h>

int main(int argc, char **argv) {
    if (argc < 4) return 1;
    pid_t owner = getppid();
    if (owner <= 1 || prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != owner) return 2;
    if (strcmp(argv[1], "-") != 0) {
        struct sockaddr_un addr = {.sun_family = AF_UNIX};
        size_t len = strlen(argv[1]);
        if (len >= sizeof(addr.sun_path) - 1) return 3;
        memcpy(addr.sun_path + 1, argv[1], len);
        int sock = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        if (sock < 0 || connect(sock, (struct sockaddr *)&addr,
                offsetof(struct sockaddr_un, sun_path) + 1 + len)) return 4;
        char byte;
        struct iovec io = {&byte, 1};
        union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int))]; } control;
        struct msghdr msg = {.msg_iov=&io, .msg_iovlen=1, .msg_control=control.bytes,
                             .msg_controllen=sizeof(control.bytes)};
        if (recvmsg(sock, &msg, 0) != 1) return 5;
        struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
        if (!c || c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_RIGHTS ||
                c->cmsg_len != CMSG_LEN(sizeof(int))) return 6;
        int tun;
        memcpy(&tun, CMSG_DATA(c), sizeof(tun));
        close(sock);
        if (dup2(tun, 3) < 0 || fcntl(3, F_SETFD, 0) < 0) return 7;
        if (tun != 3) close(tun);
    }
    execv(argv[2], argv + 2);
    return 8;
}

// clawd-hook — forwards one Claude Code hook event (JSON on stdin) to Clawd Island
// over a Unix socket. It prints nothing and always exits 0, so it can never block,
// fail, or alter a Claude session. If the island isn't running it returns instantly.
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

int main(void) {
    signal(SIGPIPE, SIG_IGN);

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;

    const char *override = getenv("CLAWD_ISLAND_SOCK");
    const char *home = getenv("HOME");
    int len;
    if (override && *override) {
        len = snprintf(addr.sun_path, sizeof addr.sun_path, "%s", override);
    } else if (home && *home) {
        len = snprintf(addr.sun_path, sizeof addr.sun_path, "%s/.claude/clawd-island/island.sock", home);
    } else {
        return 0;
    }
    if (len < 0 || (size_t)len >= sizeof addr.sun_path) return 0;

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;

    struct timeval tv = {.tv_sec = 1, .tv_usec = 0};
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);

    int connected = connect(fd, (struct sockaddr *)&addr, sizeof addr) == 0;

    // Always drain stdin fully so the writer never sees a broken pipe.
    char buf[65536];
    ssize_t n;
    while ((n = read(STDIN_FILENO, buf, sizeof buf)) > 0) {
        if (!connected) continue;
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(fd, buf + off, (size_t)(n - off));
            if (w <= 0) { connected = 0; break; }
            off += w;
        }
    }
    close(fd);
    return 0;
}

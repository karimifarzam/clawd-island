// clawd-hook — forwards one coding agent's hook event (JSON on stdin) to Clawd Island
// over a Unix socket. It never blocks, fails, or alters a session: it always exits 0, and
// if the island isn't running it returns instantly.
//
//     clawd-hook                         Claude Code. Prints nothing.
//     clawd-hook codex                   Codex. Its events look like Claude Code's. Prints nothing.
//     clawd-hook antigravity <Event>     Antigravity. Its events don't reliably say which event
//                                        they are, so the hook's settings pass the name, and it
//                                        expects an answer: this prints the one that changes
//                                        nothing ({"decision":"allow"} before a tool, {} otherwise).
//
// In front of the event it sends one line, "#env {…}", saying which agent sent it and where
// the session runs: the desktop app's id for it, how Claude Code was started, and the
// terminal. That is what lets a click on the island open the right session.
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

// Appends "key":"value" with only harmless characters of the value kept (these are ids and names).
static size_t field(char *out, size_t cap, size_t len, const char *key, const char *value) {
    if (!value || !*value || len + strlen(key) + 8 >= cap) return len;
    len += (size_t)snprintf(out + len, cap - len, "%s\"%s\":\"", len > 6 ? "," : "", key);
    for (size_t i = 0; value[i] && i < 96 && len + 4 < cap; i++) {
        char c = value[i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') out[len++] = c;
    }
    out[len++] = '"';
    out[len] = 0;
    return len;
}

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);

    const char *agent = argc > 1 ? argv[1] : "claude";
    const char *event = argc > 2 ? argv[2] : NULL;
    int antigravity = strcmp(agent, "antigravity") == 0;
    int claude = strcmp(agent, "claude") == 0;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;

    const char *override = getenv("CLAWD_ISLAND_SOCK");
    const char *home = getenv("HOME");
    int len = -1;
    if (override && *override) {
        len = snprintf(addr.sun_path, sizeof addr.sun_path, "%s", override);
    } else if (home && *home) {
        len = snprintf(addr.sun_path, sizeof addr.sun_path, "%s/.claude/clawd-island/island.sock", home);
    }

    int fd = -1;
    int connected = 0;
    if (len > 0 && (size_t)len < sizeof addr.sun_path) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (fd >= 0) {
            struct timeval tv = {.tv_sec = 1, .tv_usec = 0};
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
            connected = connect(fd, (struct sockaddr *)&addr, sizeof addr) == 0;
        }
    }

    if (connected) {
        char env[640];
        size_t n = (size_t)snprintf(env, sizeof env, "#env {");
        n = field(env, sizeof env, n, "agent", agent);
        n = field(env, sizeof env, n, "event", event);
        // Only Claude Code's own variables say anything about a Claude Code session; another
        // agent started from inside one would otherwise inherit them.
        if (claude) {
            n = field(env, sizeof env, n, "host", getenv("CLAUDE_CODE_HOST_SESSION_ID"));
            n = field(env, sizeof env, n, "entry", getenv("CLAUDE_CODE_ENTRYPOINT"));
        }
        n = field(env, sizeof env, n, "term", getenv("TERM_PROGRAM"));
        env[n++] = '}';
        env[n++] = '\n';
        if (write(fd, env, n) != (ssize_t)n) connected = 0;
    }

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
    if (fd >= 0) close(fd);

    if (antigravity) {
        // "allow" hands the tool call on to Antigravity's own permission rules, as if there were no hook.
        const char *answer = event && strcmp(event, "PreToolUse") == 0 ? "{\"decision\":\"allow\"}\n" : "{}\n";
        ssize_t ignored = write(STDOUT_FILENO, answer, strlen(answer));
        (void)ignored;
    }
    return 0;
}

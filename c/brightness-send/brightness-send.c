/* brightness-send: send one brightness step to quickintosh-helperd.
 *
 *   brightness-send +1 | -1 | +0.33 | -0.33 | +10%
 *
 * Sends the argument as one datagram to $XDG_RUNTIME_DIR/quickintosh-brightness.sock
 * (helperd applies the perceptual curve). If helperd is not listening, falls back
 * to ~/.config/quickintosh/hypr/macos-brightness.sh with the same argument.
 * No fork on the fast path: brightness keys repeat quickly.
 *
 * Rewritten from scratch; the original source was lost.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static int valid_arg(const char *s) {
    size_t n = strlen(s);
    if (n == 0 || n > 16) return 0;
    for (size_t i = 0; i < n; i++)
        if (!strchr("+-.%0123456789", s[i])) return 0;
    return 1;
}

int main(int argc, char **argv) {
    const char *arg = argc > 1 ? argv[1] : "+1";
    if (!valid_arg(arg)) {
        fprintf(stderr, "usage: brightness-send [+N|-N|+N%%|-N%%]\n");
        return 2;
    }

    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    const char *rt = getenv("XDG_RUNTIME_DIR");
    int len = rt && *rt
        ? snprintf(addr.sun_path, sizeof addr.sun_path, "%s/quickintosh-brightness.sock", rt)
        : snprintf(addr.sun_path, sizeof addr.sun_path, "/run/user/%u/quickintosh-brightness.sock", getuid());

    if (len > 0 && (size_t)len < sizeof addr.sun_path) {
        int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
        if (fd >= 0) {
            ssize_t sent = sendto(fd, arg, strlen(arg), 0, (struct sockaddr *)&addr, sizeof addr);
            close(fd);
            if (sent == (ssize_t)strlen(arg)) return 0;
        }
    }

    const char *home = getenv("HOME");
    if (!home || !*home) return 1;
    char script[4096];
    if (snprintf(script, sizeof script, "%s/.config/quickintosh/hypr/macos-brightness.sh", home) >= (int)sizeof script)
        return 1;
    execl(script, "macos-brightness.sh", arg, (char *)NULL);
    perror("brightness-send: fallback");
    return 1;
}

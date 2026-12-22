/* brightness-send: send one brightness step to quickintosh-helperd.
 *
 *   brightness-send +1 | -1 | +0.33 | -0.33 | +10%
 *
 * Sends the argument as one datagram to $XDG_RUNTIME_DIR/quickintosh-brightness.sock
 * (helperd applies the perceptual curve). If helperd is not listening, or has stopped
 * reading, falls back to ~/.config/quickintosh/hypr/macos-brightness.sh.
 * No fork on the fast path: brightness keys repeat quickly.
 *
 * Rewritten from scratch; the original source was lost.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#ifndef MSG_NOSIGNAL    /* macOS, for `make test` */
#define MSG_NOSIGNAL 0
#endif

#define CURVE_STEPS 24.0          /* full range; same as helperd and the script */
#define SEND_TIMEOUT_USEC 150000  /* a full queue for this long means helperd is stuck */

/* Accepts [+-]digits[.digits][%] and nothing else ("--1", "1e9", "nan", "." are out).
 * On success stores the change in curve steps, the only unit the script understands. */
static int parse_step(const char *s, double *steps) {
    if (strlen(s) > 16) return 0;
    const char *p = s + (*s == '+' || *s == '-');
    size_t whole = strspn(p, "0123456789");
    if (whole == 0) return 0;
    p += whole;
    if (*p == '.') {
        size_t frac = strspn(p + 1, "0123456789");
        if (frac == 0) return 0;
        p += 1 + frac;
    }
    int percent = *p == '%';
    if (p[percent] != '\0') return 0;
    *steps = strtod(s, NULL) * (percent ? CURVE_STEPS / 100.0 : 1.0);
    return 1;
}

/* 0 when helperd has the message, otherwise an errno value. */
static int send_step(const char *arg) {
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    const char *rt = getenv("XDG_RUNTIME_DIR");
    int len = rt && *rt
        ? snprintf(addr.sun_path, sizeof addr.sun_path, "%s/quickintosh-brightness.sock", rt)
        : snprintf(addr.sun_path, sizeof addr.sun_path, "/run/user/%lu/quickintosh-brightness.sock",
                   (unsigned long)getuid());
    if (len < 0 || (size_t)len >= sizeof addr.sun_path) return ENAMETOOLONG;

    int type = SOCK_DGRAM;
#ifdef SOCK_CLOEXEC
    type |= SOCK_CLOEXEC;
#endif
    int fd = socket(AF_UNIX, type, 0);
    if (fd < 0) return errno;

    /* Without a limit, a stuck helperd would leave one hung process per key repeat. */
    struct timeval limit = { .tv_usec = SEND_TIMEOUT_USEC };
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit);

    ssize_t sent;
    do
        sent = sendto(fd, arg, strlen(arg), MSG_NOSIGNAL, (struct sockaddr *)&addr, sizeof addr);
    while (sent < 0 && errno == EINTR);
    int err = sent < 0 ? errno : 0;
    close(fd);
    return err;
}

int main(int argc, char **argv) {
    const char *arg = argc > 1 ? argv[1] : "+1";
    double steps;
    if (argc > 2 || !parse_step(arg, &steps)) {
        fprintf(stderr, "usage: brightness-send [+N|-N|+N%%|-N%%]\n");
        return 2;
    }

    int err = send_step(arg);
    if (err == 0) return 0;

    const char *home = getenv("HOME");
    char script[4096];
    if (!home || !*home ||
        snprintf(script, sizeof script, "%s/.config/quickintosh/hypr/macos-brightness.sh", home) >= (int)sizeof script) {
        fprintf(stderr, "brightness-send: helperd: %s; no usable $HOME for the fallback\n", strerror(err));
        return 1;
    }
    char step_arg[32];
    snprintf(step_arg, sizeof step_arg, "%+.4f", steps);
    execl(script, "macos-brightness.sh", step_arg, (char *)NULL);
    fprintf(stderr, "brightness-send: helperd: %s; %s: %s\n", strerror(err), script, strerror(errno));
    return 1;
}

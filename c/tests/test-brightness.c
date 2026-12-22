/* Unit tests for brightness-send, built together with its source. */
#define main brightness_send_main
#include "../brightness-send/brightness-send.c"
#undef main

static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

static int near(const char *s, double want) {
    double v;
    return parse_step(s, &v) && v - want < 1e-9 && want - v < 1e-9;
}

int main(void) {
    CHECK(near("+1", 1) && near("-0.33", -0.33) && near("5", 5));
    CHECK(near("+10%", 2.4) && near("-100%", -24));
    static const char *const bad[] = { "", "+", ".", "+.5", "1.", "--1", "+-1", "1%%", "%", "1%2",
        "1e9", "nan", "inf", "0x1", " 1", "1 ", "1;id", "12345678901234567" };
    double v;
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++)
        if (parse_step(bad[i], &v)) { fprintf(stderr, "accepted \"%s\"\n", bad[i]); failures++; }

    char dir[] = "/tmp/bq-bright-XXXXXX";
    if (!mkdtemp(dir)) return 1;
    setenv("XDG_RUNTIME_DIR", dir, 1);
    CHECK(send_step("+1") == ENOENT);

    struct sockaddr_un a = { .sun_family = AF_UNIX };
    snprintf(a.sun_path, sizeof a.sun_path, "%s/quickintosh-brightness.sock", dir);
    int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
    CHECK(bind(fd, (struct sockaddr *)&a, sizeof a) == 0);
    CHECK(send_step("+0.33") == 0);
    char buf[32] = "";
    CHECK(recv(fd, buf, sizeof buf - 1, 0) == 5 && !strcmp(buf, "+0.33"));

    /* Nobody reads any more: must give up instead of hanging. */
    alarm(20);
    int err = 0;
    for (int i = 0; i < 5000 && !err; i++) err = send_step("+1");
    CHECK(err != 0);
    close(fd);
    CHECK(send_step("+1") == ECONNREFUSED);
    unlink(a.sun_path);

    char longdir[200];
    memset(longdir, 'x', sizeof longdir - 1);
    longdir[sizeof longdir - 1] = '\0';
    setenv("XDG_RUNTIME_DIR", longdir, 1);
    CHECK(send_step("+1") == ENAMETOOLONG);
    rmdir(dir);

    if (!failures) puts("brightness-send: all passed");
    return failures != 0;
}

/* Unit tests for brightness-send, built together with its source. */
#define main brightness_send_main
#include "../brightness-send/brightness-send.c"
#undef main
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>

static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

static int near(const char *s, double want) {
    double v;
    return parse_step(s, &v) && v - want < 1e-9 && want - v < 1e-9;
}

/* Run the real main() in a child whose $HOME is `home`; returns its exit status. */
static int run_main(const char *home, const char *arg) {
    pid_t pid = fork();
    if (pid == 0) {
        home ? setenv("HOME", home, 1) : unsetenv("HOME");
        if (!freopen("/dev/null", "w", stderr)) _exit(99);
        char *argv[] = { "brightness-send", (char *)arg, NULL };
        _exit(brightness_send_main(arg ? 2 : 1, argv));
    }
    int st = -1;
    waitpid(pid, &st, 0);
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* helperd is gone: the script gets the step, in steps, whatever $HOME looks like. */
static void test_fallback(const char *dir) {
    char home[128], path[256], out[300], cmd[700], got[64] = "";
    snprintf(home, sizeof home, "%s/a 'b\" $(c);d", dir);
    snprintf(path, sizeof path, "%s/.config/quickintosh/hypr", home);
    for (char *p = path + strlen(dir) + 1; ; p++)
        if (*p == '/' || !*p) {
            char c = *p;
            *p = '\0';
            mkdir(path, 0700);
            *p = c;
            if (!c) break;
        }
    snprintf(out, sizeof out, "%s/out", dir);
    setenv("BQ_OUT", out, 1);
    CHECK(run_main(home, "+1") == 1); /* no script either */
    snprintf(cmd, sizeof cmd, "%s/macos-brightness.sh", path);
    FILE *f = fopen(cmd, "w");
    if (!f) { CHECK(!"fopen"); return; }
    fputs("#!/bin/sh\nprintf '%s:%s' $# \"$1\" > \"$BQ_OUT\"\n", f);
    fclose(f);
    chmod(cmd, 0700);
    static const char *const want[][2] = {
        { "+0.33", "1:+0.3300" }, { "-10%", "1:-2.4000" }, { "+500%", "1:+120.0000" },
        { NULL, "1:+1.0000" }, { "999999999999999", "1:+999999999999999.0000" } };
    for (size_t i = 0; i < sizeof want / sizeof *want; i++) {
        CHECK(run_main(home, want[i][0]) == 0);
        memset(got, 0, sizeof got);
        if ((f = fopen(out, "r"))) { CHECK(fread(got, 1, sizeof got - 1, f) > 0); fclose(f); }
        if (strcmp(got, want[i][1])) { fprintf(stderr, "script got %s, want %s\n", got, want[i][1]); failures++; }
    }
    CHECK(run_main(NULL, "+1") == 1);
    CHECK(run_main("", "+1") == 1);
    CHECK(run_main(home, "--1") == 2);
    unlink(out);
    unlink(cmd);
    for (char *p = path + strlen(path); p > path + strlen(dir); p--)
        if (*p == '/' || !*p) { *p = '\0'; rmdir(path); }
}

static void on_alarm(int sig) { (void)sig; }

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
    /* A signal during the wait must neither lose the step nor count as an answer. */
    alarm(0);
    sigaction(SIGALRM, &(struct sigaction){ .sa_handler = on_alarm }, NULL);
    setitimer(ITIMER_REAL, &(struct itimerval){ .it_value.tv_usec = 50000 }, NULL);
    err = send_step("+1");
    setitimer(ITIMER_REAL, &(struct itimerval){ .it_value.tv_usec = 0 }, NULL);
    CHECK(err != 0 && err != EINTR);
    close(fd);
    CHECK(send_step("+1") == ECONNREFUSED);
    unlink(a.sun_path);
    test_fallback(dir);

    char longdir[200];
    memset(longdir, 'x', sizeof longdir - 1);
    longdir[sizeof longdir - 1] = '\0';
    setenv("XDG_RUNTIME_DIR", longdir, 1);
    CHECK(send_step("+1") == ENAMETOOLONG);
    rmdir(dir);

    if (!failures) puts("brightness-send: all passed");
    return failures != 0;
}

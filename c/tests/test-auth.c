/* Unit tests for common/bq-auth.h. Run with `make test`, on Linux or macOS. */
#include "../common/bq-auth.h"
#include <sys/stat.h>
#include <unistd.h>

static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

static struct bq_tally fail_at(uint64_t t) { return (struct bq_tally){ .status = BQ_TALLY_VALID, .time = t }; }

static void test_conf(void) {
    struct bq_faillock_conf c;
    bq_faillock_conf_defaults(&c);
    CHECK(c.deny == 3 && c.fail_interval == 900 && c.unlock_time == 600);
    bq_faillock_conf_line(&c, "# deny = 9\n");
    CHECK(c.deny == 3);
    bq_faillock_conf_line(&c, "deny = 5\n");
    bq_faillock_conf_line(&c, "  fail_interval=60 # note\n");
    bq_faillock_conf_line(&c, "unlock_time = never\n");
    bq_faillock_conf_line(&c, "dir = /var/lib/faillock\n");
    CHECK(c.deny == 5 && c.fail_interval == 60 && c.unlock_time == 0 && !strcmp(c.dir, "/var/lib/faillock"));
    bq_faillock_conf_line(&c, "deny = -1\n");
    bq_faillock_conf_line(&c, "deny = 70000\n");
    bq_faillock_conf_line(&c, "deny\n");
    bq_faillock_conf_line(&c, "denyx = 9\n");
    bq_faillock_conf_line(&c, "deny2 = 9\n");
    bq_faillock_conf_line(&c, "deny = # 9\n");
    bq_faillock_conf_line(&c, "dir = relative\n");
    bq_faillock_conf_line(&c, "\n");
    bq_faillock_conf_line(&c, "");
    CHECK(c.deny == 5 && !strcmp(c.dir, "/var/lib/faillock"));
    /* All of these work in pam_faillock, so they have to work here. */
    bq_faillock_conf_line(&c, "deny 6\n");
    CHECK(c.deny == 6);
    bq_faillock_conf_line(&c, "deny=7x");
    CHECK(c.deny == 7);
    bq_faillock_conf_line(&c, "\tdeny\t=\t8\t\n");
    CHECK(c.deny == 8);
    bq_faillock_conf_line(&c, "unlock_time = 30\n");
    bq_faillock_conf_line(&c, "unlock_time never  # note\n");
    CHECK(c.unlock_time == 0);
    CHECK(!c.admin_group);
    bq_faillock_conf_line(&c, "admin_group =\n");
    CHECK(!c.admin_group);
    bq_faillock_conf_line(&c, "admin_group = wheel\n");
    CHECK(c.admin_group);
}

static void test_eval(void) {
    struct bq_faillock_conf c;
    bq_faillock_conf_defaults(&c);
    struct bq_tally r[3] = { fail_at(1000), fail_at(1010), fail_at(1020) };
    struct bq_faillock_state s;

    s = bq_faillock_eval(&c, NULL, 0, 1000);
    CHECK(s.known && !s.locked && s.remaining == 3);
    s = bq_faillock_eval(&c, r, 2, 1030);
    CHECK(!s.locked && s.remaining == 1);
    s = bq_faillock_eval(&c, r, 3, 1030);
    CHECK(s.locked && s.remaining == 0 && s.unlock_in == 591);
    s = bq_faillock_eval(&c, r, 3, 1621);       /* lock expired */
    CHECK(!s.locked && s.remaining == 3);
    s = bq_faillock_eval(&c, r, 2, 5000);       /* failures too old to matter */
    CHECK(!s.locked && s.remaining == 3);
    r[1].status = 0;                            /* cleared record */
    s = bq_faillock_eval(&c, r, 3, 1030);
    CHECK(!s.locked && s.remaining == 1);
    r[1].status = BQ_TALLY_VALID;
    c.unlock_time = 0;
    s = bq_faillock_eval(&c, r, 3, 999999);
    CHECK(s.locked && s.unlock_in == 0);
    c.admin_group = true;                       /* other rules may apply: no claims */
    s = bq_faillock_eval(&c, r, 3, 1030);
    CHECK(!s.known && !s.locked);
    c.admin_group = false;
    r[2].time = 2000;                           /* clock went backwards */
    c.unlock_time = 600;
    s = bq_faillock_eval(&c, r, 3, 1030);
    CHECK(!s.locked && s.remaining == 1);
    c.deny = 0;
    CHECK(!bq_faillock_eval(&c, r, 3, 1030).known);
}

static void test_read(void) {
    char dir[] = "/tmp/bq-auth-XXXXXX", path[64];
    if (!mkdtemp(dir)) { CHECK(!"mkdtemp"); return; }
    snprintf(path, sizeof path, "%s/me", dir);

    struct bq_faillock_state s = bq_faillock_read("/nonexistent", dir, "me", 1030);
    CHECK(s.known && s.remaining == 3);
    struct bq_tally r[2] = { fail_at(1000), fail_at(1010) };
    FILE *f = fopen(path, "w");
    fwrite(r, sizeof r[0], 2, f);
    fclose(f);
    s = bq_faillock_read("/nonexistent", dir, "me", 1030);
    CHECK(s.known && s.remaining == 1);
    CHECK(!bq_faillock_read("/nonexistent", dir, "../me", 1030).known);
    CHECK(!bq_faillock_read("/nonexistent", dir, NULL, 1030).known);

    /* A setting in the tail of an overlong comment is still a comment. */
    char conf[64];
    snprintf(conf, sizeof conf, "%s/conf", dir);
    f = fopen(conf, "w");
    fputc('#', f);
    for (int i = 0; i < 510; i++) fputc('x', f);
    fputs("deny = 1\ndeny = 4\n", f);
    fclose(f);
    s = bq_faillock_read(conf, dir, "me", 1030);
    CHECK(s.known && !s.locked && s.remaining == 2);
    unlink(conf);
    f = fopen(path, "a");
    fputs("torn", f);                           /* a record cut short does not count */
    fclose(f);
    s = bq_faillock_read("/nonexistent", dir, "me", 1030);
    CHECK(s.known && s.remaining == 1);

    if (geteuid() != 0) {
        chmod(path, 0);
        CHECK(!bq_faillock_read("/nonexistent", dir, "me", 1030).known);
    }
    unlink(path);
    rmdir(dir);
}

static void test_policy(void) {
    CHECK(bq_fp_retry_delay(BQ_FP_END_MISMATCH, 1, 0) > 0);
    CHECK(bq_fp_retry_delay(BQ_FP_END_MISMATCH, 3, 0) == -1);
    CHECK(bq_fp_retry_delay(BQ_FP_END_BUSY, 0, 8) > 0);
    CHECK(bq_fp_retry_delay(BQ_FP_END_BUSY, 0, 9) == -1);
    CHECK(bq_fp_retry_delay(BQ_FP_END_OTHER, 0, 0) == -1);

    CHECK(bq_login_check_from_status(0) == BQ_LOGIN_YES);
    CHECK(bq_login_check_from_status(7) == BQ_LOGIN_NO);
    /* Every other result must stay "unknown": treating one as "no" would let the login
     * password be stored. */
    for (int i = -1; i < 256; i++)
        if (i != 0 && i != 7)
            CHECK(bq_login_check_from_status(i) == BQ_LOGIN_UNKNOWN);
}

static void test_names(void) {
    char n[64], tiny[4];
    CHECK(bq_other_keyring_name("access to “Work” is locked", n, sizeof n) && !strcmp(n, "Work"));
    CHECK(bq_other_keyring_name("the keyring “a “b” c”", n, sizeof n) && !strcmp(n, "a “b” c"));
    CHECK(!bq_other_keyring_name("the keyring “Login”", n, sizeof n));
    CHECK(!bq_other_keyring_name("your login keyring", n, sizeof n));
    CHECK(!bq_other_keyring_name("open “ only", n, sizeof n));
    CHECK(!bq_other_keyring_name(NULL, n, sizeof n));
    CHECK(bq_other_keyring_name("“Personal”", tiny, sizeof tiny) && !strcmp(tiny, "Per"));
    CHECK(bq_other_keyring_name("“aaéé”", tiny, sizeof tiny) && !strcmp(tiny, "aa"));
}

static void test_can_seal(void) {
    static char big[BQ_MAX_SECRET + 1];
    memset(big, 'x', BQ_MAX_SECRET);
    CHECK(!bq_can_seal(NULL) && !bq_can_seal("") && bq_can_seal("a") && !bq_can_seal(big));
    big[BQ_MAX_SECRET - 1] = '\0';
    CHECK(bq_can_seal(big));
}

int main(void) {
    test_conf(); test_eval(); test_read(); test_policy(); test_names(); test_can_seal();
    if (!failures) puts("bq-auth: all passed");
    return failures != 0;
}

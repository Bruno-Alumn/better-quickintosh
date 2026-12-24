/* bq-auth.h - toolkit-free logic behind the auth dialogs. Plain C with no GLib or Linux
 * headers, so `make test` can check it on any machine. */
#ifndef BQ_AUTH_H
#define BQ_AUTH_H

#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

/* ---------- pam_faillock tally ---------- */

/* On-disk record of pam_faillock (faillock.h, struct tally). The file is owned by the
 * user it describes, so the agent can read the real failure count, including failed sudo
 * and lock screen attempts it never saw. */
struct bq_tally {
    char     source[52];
    uint16_t reserved;
    uint16_t status;
    uint64_t time;
};
#define BQ_TALLY_VALID 0x1
_Static_assert(sizeof(struct bq_tally) == 64, "pam_faillock tally record is 64 bytes");

struct bq_faillock_conf {
    unsigned deny;          /* 0 = faillock disabled */
    uint64_t fail_interval;
    uint64_t unlock_time;   /* 0 = never unlocks by itself */
    char     dir[256];
    bool     admin_group;   /* some users follow other rules: do not guess */
};

struct bq_faillock_state {
    bool     known;         /* false: could not tell, rely on the per-dialog cap */
    bool     locked;
    unsigned remaining;     /* wrong passwords left until the account locks */
    uint64_t unlock_in;     /* seconds until unlock when locked; 0 = needs an admin */
};

static inline void
bq_faillock_conf_defaults(struct bq_faillock_conf *c)
{
    memset(c, 0, sizeof *c);
    c->deny = 3;
    c->fail_interval = 900;
    c->unlock_time = 600;
    snprintf(c->dir, sizeof c->dir, "/run/faillock");
}

/* Apply one line of /etc/security/faillock.conf, read like read_config_file() and
 * set_conf_opt() do: '#' starts a comment, "name = value" and "name value" are the same,
 * and a number may have anything after it. */
static inline void
bq_faillock_conf_line(struct bq_faillock_conf *c, const char *line)
{
    char name[32], value[256] = "";
    int at = 0;
    if (sscanf(line, " %31[a-z_]%n", name, &at) != 1 || !strchr(" \t\r\n=#", line[at]))
        return;
    line += at + strspn(line + at, " \t\r\n");
    if (*line == '=')
        line++;
    sscanf(line, " %255[^\r\n#]", value);
    for (size_t n = strlen(value); n > 0 && (value[n - 1] == ' ' || value[n - 1] == '\t'); n--)
        value[n - 1] = '\0';

    if (strcmp(name, "dir") == 0) {
        if (value[0] == '/')
            snprintf(c->dir, sizeof c->dir, "%s", value);
        return;
    }
    if (strcmp(name, "admin_group") == 0) {
        c->admin_group = value[0] != '\0';
        return;
    }
    if (strcmp(name, "unlock_time") == 0 && strcmp(value, "never") == 0) {
        c->unlock_time = 0;
        return;
    }
    if (value[0] < '0' || value[0] > '9')
        return;
    unsigned long n = strtoul(value, NULL, 10);
    if (strcmp(name, "deny") == 0 && n <= UINT16_MAX)
        c->deny = (unsigned)n;
    else if (strcmp(name, "fail_interval") == 0 && n <= 604800)
        c->fail_interval = n;
    else if (strcmp(name, "unlock_time") == 0 && n <= 604800)
        c->unlock_time = n;
}

/* Mirrors check_tally() in pam_faillock.c. */
static inline struct bq_faillock_state
bq_faillock_eval(const struct bq_faillock_conf *c, const struct bq_tally *rec,
                 size_t count, uint64_t now)
{
    /* Members of admin_group are never locked, or for another time; claiming a lock would
     * keep them from entering a password that PAM accepts. */
    struct bq_faillock_state st = { .known = c->deny > 0 && !c->admin_group };
    if (!st.known)
        return st;
    st.remaining = c->deny;

    uint64_t latest = 0;
    for (size_t i = 0; i < count; i++)
        if ((rec[i].status & BQ_TALLY_VALID) && rec[i].time > latest)
            latest = rec[i].time;

    unsigned at_latest = 0, at_now = 0;
    for (size_t i = 0; i < count; i++) {
        if (!(rec[i].status & BQ_TALLY_VALID))
            continue;
        if (latest - rec[i].time < c->fail_interval)
            at_latest++;
        /* What a failure happening right now would be counted together with. */
        if (now < rec[i].time || now - rec[i].time < c->fail_interval)
            at_now++;
    }

    if (at_latest >= c->deny) {
        if (c->unlock_time && latest + c->unlock_time < now)
            return st;  /* lock expired: the module starts over */
        st.locked = true;
        st.remaining = 0;
        st.unlock_in = c->unlock_time ? latest + c->unlock_time - now + 1 : 0;
        return st;
    }
    st.remaining = at_now < c->deny ? c->deny - at_now : 1;
    return st;
}

/* Current state for `user`. A missing file means no failures; an unreadable one (another
 * user's) means unknown. */
static inline struct bq_faillock_state
bq_faillock_read(const char *conf_path, const char *dir_override, const char *user, uint64_t now)
{
    const struct bq_faillock_state unknown = { .known = false };
    struct bq_faillock_conf conf;
    bq_faillock_conf_defaults(&conf);

    FILE *f = fopen(conf_path, "re");
    if (f) {
        char line[512];
        bool whole = true; /* the rest of an overlong comment is not a setting */
        while (fgets(line, sizeof line, f)) {
            if (whole)
                bq_faillock_conf_line(&conf, line);
            whole = strchr(line, '\n') != NULL;
        }
        fclose(f);
    }
    if (dir_override)
        snprintf(conf.dir, sizeof conf.dir, "%s", dir_override);
    if (!user || !*user || strchr(user, '/'))
        return unknown;

    char path[512];
    if (snprintf(path, sizeof path, "%s/%s", conf.dir, user) >= (int)sizeof path)
        return unknown;
    f = fopen(path, "re");
    if (!f)
        return errno == ENOENT ? bq_faillock_eval(&conf, NULL, 0, now) : unknown;
    struct bq_tally rec[64];
    size_t n = fread(rec, sizeof rec[0], sizeof rec / sizeof rec[0], f);
    bool bad = ferror(f) != 0;
    fclose(f);
    return bad ? unknown : bq_faillock_eval(&conf, rec, n, now);
}

/* ---------- Touch ID retry policy ---------- */

/* fprintd-verify is one-shot: it exits after a mismatch, and exits at once when another
 * client still holds the sensor. Decide what to do when it goes away without a match. */
enum bq_fp_end { BQ_FP_END_OTHER, BQ_FP_END_MISMATCH, BQ_FP_END_BUSY };

#define BQ_FP_MAX_MISMATCHES 3
#define BQ_FP_MAX_BUSY       8

/* Milliseconds to wait before running it again, or -1 to ask for the password. The
 * counts include the event that just happened. */
static inline int
bq_fp_retry_delay(enum bq_fp_end why, int mismatches, int busy)
{
    if (why == BQ_FP_END_MISMATCH && mismatches < BQ_FP_MAX_MISMATCHES)
        return 250;
    if (why == BQ_FP_END_BUSY && busy <= BQ_FP_MAX_BUSY)
        return 400;
    return -1;
}

/* Why there is no Touch ID, from a line of fprintd-verify or from a D-Bus error of fprintd.
 * Both name the error (net.reactivated.Fprint.Error.X), and names are never translated. */
enum bq_fp_why {
    BQ_FP_WHY_UNKNOWN,
    BQ_FP_WHY_BUSY,
    BQ_FP_WHY_NO_READER,
    BQ_FP_WHY_NO_FINGER,
    BQ_FP_WHY_STOPPED,   /* it worked, and then fprintd or the reader went away */
};

static inline enum bq_fp_why
bq_fp_why_from_text(const char *text)
{
    if (!text)
        return BQ_FP_WHY_UNKNOWN;
    if (strstr(text, "Error.AlreadyInUse"))
        return BQ_FP_WHY_BUSY;
    if (strstr(text, "Error.NoSuchDevice"))
        return BQ_FP_WHY_NO_READER;
    if (strstr(text, "Error.NoEnrolledPrints") || strstr(text, "No fingers enrolled"))
        return BQ_FP_WHY_NO_FINGER;
    if (strstr(text, "verify-disconnected") || strstr(text, "verify-unknown-error"))
        return BQ_FP_WHY_STOPPED;
    return BQ_FP_WHY_UNKNOWN;
}

static inline const char *
bq_fp_why_hint(enum bq_fp_why why)
{
    switch (why) {
    case BQ_FP_WHY_BUSY:      return "Touch ID is in use by another program. Enter your password.";
    case BQ_FP_WHY_NO_READER: return "No Touch ID reader found. Enter your password.";
    case BQ_FP_WHY_NO_FINGER: return "No fingerprint is enrolled. Enter your password.";
    case BQ_FP_WHY_STOPPED:   return "Touch ID stopped responding. Enter your password.";
    case BQ_FP_WHY_UNKNOWN:   break;
    }
    return "Touch ID unavailable. Enter your password.";
}

/* ---------- Who is asking ---------- */

/* Programs that only pass on what someone typed or started elsewhere. */
static inline bool
bq_is_go_between(const char *name)
{
    static const char *const names[] = {
        "sh", "bash", "dash", "zsh", "fish", "ksh", "nu", "busybox", "env", "nohup", "setsid",
        "timeout", "xargs", "stdbuf", "sudo", "doas", "pkexec", "systemd-run", "make",
    };
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++)
        if (strcmp(name, names[i]) == 0)
            return true;
    return false;
}

/* What to call a process: the file it runs (`exe`, the target of /proc/PID/exe, or NULL when
 * it may not be read), or `comm` for scripts, where the file is only the interpreter. False
 * if there is neither. */
static inline bool
bq_program_name(const char *exe, const char *comm, char *out, size_t cap)
{
    static const char *const interpreters[] = { "python", "perl", "ruby", "node", "gjs", "lua" };
    const char *name = exe ? strrchr(exe, '/') : NULL;
    name = name ? name + 1 : NULL;
    for (size_t i = 0; name && i < sizeof interpreters / sizeof interpreters[0]; i++)
        if (strncmp(name, interpreters[i], strlen(interpreters[i])) == 0 && comm && *comm)
            name = NULL;
    if (!name || !*name)
        name = comm;
    if (!name || !*name || cap == 0)
        return false;

    size_t n = strlen(name);
    static const char deleted[] = " (deleted)", wrapped[] = "-wrapped";
    if (n > sizeof deleted - 1 && strcmp(name + n - (sizeof deleted - 1), deleted) == 0)
        n -= sizeof deleted - 1;
    /* Nix hides the real program as ".name-wrapped". */
    if (name[0] == '.' && n > sizeof wrapped &&
        strncmp(name + n - (sizeof wrapped - 1), wrapped, sizeof wrapped - 1) == 0) {
        name++;
        n -= sizeof wrapped;
    }
    if (n >= cap)
        n = cap - 1;
    memcpy(out, name, n);
    out[n] = '\0';
    return n > 0;
}

/* The parent in a line of /proc/PID/stat, "PID (NAME) STATE PPID ...", or 0. NAME may contain
 * anything, so start after the last bracket. */
static inline int
bq_stat_parent(const char *stat)
{
    const char *p = stat ? strrchr(stat, ')') : NULL;
    int ppid = 0;
    return p && sscanf(p + 1, " %*c %d", &ppid) == 1 && ppid > 0 ? ppid : 0;
}

/* ---------- unix_chkpwd ---------- */

enum bq_login_check { BQ_LOGIN_UNKNOWN, BQ_LOGIN_NO, BQ_LOGIN_YES };

/* Exit status of unix_chkpwd: PAM_SUCCESS (0) = this is the login password, PAM_AUTH_ERR
 * (7) = it is not. Anything else (audit failure, no shadow entry, killed: pass -1) says
 * nothing about the password and must not be read as "no". */
static inline enum bq_login_check
bq_login_check_from_status(int status)
{
    return status == 0 ? BQ_LOGIN_YES : status == 7 ? BQ_LOGIN_NO : BQ_LOGIN_UNKNOWN;
}

/* ---------- gnome-keyring prompt text ---------- */

/* Copy the name of the keyring a prompt is about into `out`. Returns false when it is the
 * login keyring or no name is given. gnome-keyring quotes names as “name”. */
static inline bool
bq_other_keyring_name(const char *text, char *out, size_t cap)
{
    static const char open_q[] = "\xe2\x80\x9c", close_q[] = "\xe2\x80\x9d";
    const char *a = text ? strstr(text, open_q) : NULL;
    if (!a || cap == 0)
        return false;
    a += sizeof open_q - 1;
    /* Names may contain quotes themselves: take the last closing one. */
    const char *b = NULL;
    for (const char *p = a; (p = strstr(p, close_q)) != NULL; p += sizeof close_q - 1)
        b = p;
    if (!b || b == a)
        return false;
    size_t n = (size_t)(b - a);
    if (n >= cap) {
        n = cap - 1;
        while (n > 0 && ((unsigned char)a[n] & 0xC0) == 0x80)
            n--; /* never end inside a UTF-8 character */
    }
    memcpy(out, a, n);
    out[n] = '\0';
    return strcasecmp(out, "login") != 0;
}

/* If `text` was made from the format `fmt`, which has one %s, copy what replaced it into
 * `out`. For the texts of gnome-keyring in other languages, which use other quotes. */
static inline bool
bq_match_format(const char *fmt, const char *text, char *out, size_t cap)
{
    const char *hole = fmt ? strstr(fmt, "%s") : NULL;
    if (!hole || !text || cap == 0)
        return false;
    size_t before = (size_t)(hole - fmt), after = strlen(hole + 2), len = strlen(text);
    if (len <= before + after || strncmp(text, fmt, before) != 0 ||
        strcmp(text + len - after, hole + 2) != 0)
        return false;
    size_t n = len - before - after;
    if (n >= cap) {
        n = cap - 1;
        while (n > 0 && ((unsigned char)text[before + n] & 0xC0) == 0x80)
            n--;
    }
    memcpy(out, text + before, n);
    out[n] = '\0';
    return true;
}

/* ---------- Sealed keyring passwords ---------- */

#define BQ_MAX_SECRET 4096

/* Whether `password` survives being sealed and read back as a NUL-terminated string of at
 * most BQ_MAX_SECRET - 1 bytes. Anything else would pair Touch ID with a password that can
 * never be unsealed. */
static inline bool
bq_can_seal(const char *password)
{
    size_t n = password ? strlen(password) : 0;
    return n > 0 && n < BQ_MAX_SECRET;
}

#endif

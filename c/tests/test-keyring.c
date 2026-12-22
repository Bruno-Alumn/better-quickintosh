/* Drives macos-keyring-prompter's prompt with stand-in helpers (tests/helpers).
 * Needs GTK and a display: `make test-gtk`. */
#define main prompter_main
#define HELPER_DIR "tests/helpers"
#include "../macos-keyring-prompter/macos-keyring-prompter.c"
#undef main
#include <glib/gstdio.h>
#include <sys/wait.h>

static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

#define LOGIN_TEXT "The login keyring did not get unlocked when you logged into your computer."
#define WORK_TEXT  "An application wants access to the keyring “Work”, but it is locked"

static void run_ms(int ms) {
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end)
        if (!g_main_context_iteration(NULL, FALSE)) g_usleep(1000);
}
#define WAIT_FOR(cond) do { for (int i_ = 0; i_ < 1000 && !(cond); i_++) run_ms(5); CHECK(cond); } while (0)

/* `done` counts answers to the latest question only. The answer to an earlier one, such as
 * the cancellation of a dropped prompt, arrives from an idle callback at any later time. */
static int done, question;
static char *got;
static void on_password(GObject *src, GAsyncResult *res, gpointer data) {
    g_autofree char *pw = g_strdup(gcr_prompt_password_finish(GCR_PROMPT(src), res, NULL));
    if (GPOINTER_TO_INT(data) != question) return;
    g_free(got);
    got = g_steal_pointer(&pw);
    done++;
}
static void on_confirm(GObject *src, GAsyncResult *res, gpointer data) {
    gcr_prompt_confirm_finish(GCR_PROMPT(src), res, NULL);
    if (GPOINTER_TO_INT(data) == question) done++;
}

static MacosPrompt *ask(MacosPrompt *p, const char *text, gboolean is_new) {
    if (!p) p = g_object_new(MACOS_TYPE_PROMPT, NULL);
    gcr_prompt_set_description(GCR_PROMPT(p), text);
    gcr_prompt_set_password_new(GCR_PROMPT(p), is_new);
    done = 0;
    gcr_prompt_password_async(GCR_PROMPT(p), NULL, on_password, GINT_TO_POINTER(++question));
    run_ms(10);
    return p;
}
static void submit(MacosPrompt *p, const char *pw) {
    expand_password_entry(p);
    gtk_editable_set_text(GTK_EDITABLE(p->pw_entry), pw);
    if (p->password_new) gtk_editable_set_text(GTK_EDITABLE(p->pw_confirm), pw);
    submit_password(p);
    WAIT_FOR(done == 1);
}
/* What gcr does with a finished prompt. */
static void drop(MacosPrompt *p) {
    gcr_prompt_close(GCR_PROMPT(p));
    g_object_run_dispose(G_OBJECT(p));
    g_object_unref(p);
}
static char *sealed(const char *keyring) {
    g_autofree char *path = get_cred_path(keyring);
    char *text = NULL;
    g_file_get_contents(path, &text, NULL, NULL);
    return text;
}
static bool sealed_is(const char *keyring, const char *want) {
    g_autofree char *text = sealed(keyring);
    return g_strcmp0(text, want) == 0;
}
static int stray_files(void) {
    g_autofree char *path = get_cred_dir();
    g_autoptr(GDir) dir = g_dir_open(path, 0, NULL);
    int n = 0;
    for (const char *f; dir && (f = g_dir_read_name(dir));) n += g_str_has_suffix(f, ".tmp");
    return n;
}

static void test_pair_and_unlock(void) {
    MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
    CHECK(p->offer_enroll && !p->fprint_proc);
    submit(p, "kr-pass");
    CHECK(!g_strcmp0(got, "kr-pass"));
    drop(p);
    WAIT_FOR(g_cred_ops == 0);
    CHECK(sealed_is(NULL, "kr-pass") && stray_files() == 0);

    g_setenv("FAKE_FP", "verify-match", TRUE);
    p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(done == 1);
    CHECK(!g_strcmp0(got, "kr-pass"));
    drop(p);
    g_unsetenv("FAKE_FP");
}

static void test_names(void) {
    MacosPrompt *p = ask(NULL, "An application wants access to the keyring “Bob &amp; Co”, but it is locked", FALSE);
    g_autofree char *path = g_strdup(p->cred_path), *want = get_cred_path("Bob & Co");
    CHECK(!strcmp(path, want) && !strcmp(gtk_label_get_text(p->title_lbl), "Bob & Co"));
    ask(p, "Choose a new password for the “Bob & Co” keyring", TRUE);
    CHECK(!strcmp(p->cred_path, want));
    drop(p);
}

/* A question about something else after the password must not redirect it. */
static void test_seal_goes_to_its_keyring(void) {
    MacosPrompt *p = ask(NULL, WORK_TEXT, FALSE);
    submit(p, "work-pass");
    gcr_prompt_set_description(GCR_PROMPT(p), LOGIN_TEXT);
    done = 0;
    gcr_prompt_confirm_async(GCR_PROMPT(p), NULL, on_confirm, GINT_TO_POINTER(++question));
    run_ms(10);
    submit_password(p);
    WAIT_FOR(done == 1);
    drop(p);
    WAIT_FOR(g_cred_ops == 0);
    CHECK(sealed_is("Work", "work-pass") && sealed_is(NULL, "kr-pass"));
}

/* The login password is refused, and offered again once the keyring gets another one. */
static void test_login_password(void) {
    cred_delete_all();
    MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
    submit(p, "login-pw");
    drop(p);
    WAIT_FOR(g_cred_ops == 0);
    CHECK(sealed_is(NULL, NULL) && stray_files() == 0);
    p = ask(NULL, LOGIN_TEXT, FALSE);
    CHECK(!p->offer_enroll);
    drop(p);
    p = ask(NULL, "Choose a new password for the “Login” keyring", TRUE);
    submit(p, "kr-pass2");
    drop(p);
    p = ask(NULL, LOGIN_TEXT, FALSE);
    CHECK(p->offer_enroll);
    submit(p, "kr-pass2");
    drop(p);
    WAIT_FOR(g_cred_ops == 0);
    CHECK(sealed_is(NULL, "kr-pass2"));

    /* It becomes the login password later on: never released, and forgotten. */
    g_autofree char *path = get_cred_path(NULL);
    check_result_forget(path);
    g_setenv("FAKE_LOGIN_PW", "kr-pass2", TRUE);
    g_setenv("FAKE_FP", "verify-match", TRUE);
    p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(p->password_expanded);
    CHECK(done == 0 && sealed_is(NULL, NULL) && !p->unsealed_pw);
    drop(p);
    g_setenv("FAKE_LOGIN_PW", "login-pw", TRUE);
    g_unsetenv("FAKE_FP");
}

static void test_too_long(void) {
    cred_delete_all();
    g_autofree char *big = g_strnfill(BQ_MAX_SECRET, 'x');
    MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
    submit(p, big);
    drop(p);
    WAIT_FOR(g_cred_ops == 0);
    CHECK(sealed_is(NULL, NULL));
}

/* The prompt goes away while its password is being unsealed: disposed on this thread only. */
static int finalized, off_thread;
static void on_gone(gpointer main_thread, GObject *where) {
    (void)where;
    g_atomic_int_inc(&finalized);
    if (g_thread_self() != main_thread) g_atomic_int_inc(&off_thread);
}
static void test_dropped_while_unsealing(void) {
    g_autofree char *path = get_cred_path(NULL);
    g_file_set_contents(path, "kr-pass", -1, NULL);
    g_setenv("FAKE_FP", "verify-match", TRUE);
    g_setenv("FAKE_DELAY", "0.05", TRUE);
    for (int i = 0; i < 20; i++) {
        MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
        WAIT_FOR(p->unseal_cancel);
        g_object_run_dispose(G_OBJECT(p));
        g_object_weak_ref(G_OBJECT(p), on_gone, g_thread_self());
        g_object_unref(p);
        run_ms(10);
    }
    WAIT_FOR(g_atomic_int_get(&finalized) == 20);
    CHECK(off_thread == 0);
    g_unsetenv("FAKE_DELAY");
    g_unsetenv("FAKE_FP");
}

/* Whether `pid` has exited. It is ours to reap only where we can become a subreaper, which
 * qemu-user (an amd64 container on another host) refuses, so look in /proc as well. */
static bool has_ended(pid_t pid) {
    if (pid <= 0 || waitpid(pid, NULL, WNOHANG) == pid) return true;
    g_autofree char *path = g_strdup_printf("/proc/%d/stat", (int)pid), *text = NULL;
    if (!g_file_get_contents(path, &text, NULL, NULL)) return true;
    const char *state = strrchr(text, ')'); /* "pid (name) state ..." */
    return state && state[1] == ' ' && state[2] == 'Z';
}

/* Killed while scanning: fprintd-verify must not go on holding the sensor. */
static void test_scan_dies_with_us(const char *dir) {
    g_autofree char *file = g_build_filename(dir, "pid", NULL);
    prctl(PR_SET_CHILD_SUBREAPER, 1);
    pid_t child = fork();
    if (child == 0) {
        g_setenv("FAKE_FP_PID", file, TRUE);
        spawn_fprint(g_object_new(MACOS_TYPE_PROMPT, NULL));
        while (access(file, F_OK) != 0) g_usleep(1000);
        kill(getpid(), SIGKILL);
    }
    waitpid(child, NULL, 0);
    g_autofree char *text = NULL;
    CHECK(g_file_get_contents(file, &text, NULL, NULL));
    pid_t scan = text ? atoi(text) : -1;
    bool ended = scan <= 0;
    for (int i = 0; i < 400 && !ended; i++) {
        ended = has_ended(scan);
        g_usleep(5000);
    }
    CHECK(scan > 0 && ended);
    if (!ended) kill(scan, SIGKILL);
    prctl(PR_SET_CHILD_SUBREAPER, 0);
}

int main(void) {
    g_autoptr(GError) err = NULL;
    g_autofree char *dir = g_dir_make_tmp("bq-keyring-XXXXXX", &err);
    if (!dir) return 1;
    g_setenv("XDG_DATA_HOME", dir, TRUE);
    g_setenv("FAKE_LOGIN_PW", "login-pw", TRUE);
    test_scan_dies_with_us(dir); /* forks: before any thread exists */

    g_autoptr(AdwApplication) app = adw_application_new("org.quickintosh.KeyringTest", G_APPLICATION_NON_UNIQUE);
    if (!g_application_register(G_APPLICATION(app), NULL, NULL)) return 77;
    g_gtk_app = GTK_APPLICATION(app);
    test_pair_and_unlock();
    test_names();
    test_seal_goes_to_its_keyring();
    test_login_password();
    test_too_long();
    test_dropped_while_unsealing();
    cred_delete_all();
    if (!failures) puts("keyring-prompter: all passed");
    return failures != 0;
}

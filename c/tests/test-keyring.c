/* Drives macos-keyring-prompter's prompt with stand-in helpers (tests/helpers).
 * Needs GTK and a display: `make test-gtk`. */
#define main prompter_main
#define HELPER_DIR "tests/helpers"
static const char *test_tr(const char *text);
#define KEYRING_TR(text) test_tr(text)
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
    set_active(p, true); /* there is no window manager here to do it */
    return p;
}
static const char *hint(MacosPrompt *p) { return gtk_label_get_text(p->hint_lbl); }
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

/* gnome-keyring's Spanish, as in its po/es.po. */
static bool spanish;
static const char *test_tr(const char *text) {
    static const char *const es[][2] = {
        { "Login", "Inicio de sesión" },
        { "The login keyring did not get unlocked when you logged into your computer.",
          "El depósito de claves de inicio de sesión no se desbloqueó cuando inició sesión en su equipo." },
        { "An application wants access to the keyring “%s”, but it is locked",
          "Una aplicación quiere acceder al depósito de claves «%s», pero está bloqueado" },
    };
    for (gsize i = 0; spanish && i < G_N_ELEMENTS(es); i++)
        if (!strcmp(text, es[i][0])) return es[i][1];
    return text;
}
static void test_other_language(void) {
    spanish = true;
    MacosPrompt *p = ask(NULL, test_tr("The login keyring did not get unlocked when you logged into your computer."), FALSE);
    g_autofree char *login = get_cred_path(NULL), *work = get_cred_path("Tú & yo");
    CHECK(p->touchid_eligible && !strcmp(p->cred_path, login));
    ask(p, "Una aplicación quiere acceder al depósito de claves «Tú &amp; yo», pero está bloqueado", FALSE);
    CHECK(p->touchid_eligible && !strcmp(p->cred_path, work));
    CHECK(!strcmp(gtk_label_get_text(p->title_lbl), "Tú & yo"));
    ask(p, "Una aplicación quiere acceder al depósito de claves «Inicio de sesión», pero está bloqueado", FALSE);
    CHECK(p->touchid_eligible && !strcmp(p->cred_path, login));
    ask(p, "Una aplicación quiere acceder a la clave privada «id_rsa», pero está bloqueada", FALSE);
    CHECK(!p->touchid_eligible);
    drop(p);
    spanish = false;
}

static void pair(void) {
    g_autofree char *path = get_cred_path(NULL);
    g_file_set_contents(path, "kr-pass", -1, NULL);
}

/* Every way for Touch ID to be missing ends at the password field, with the reason. */
static void test_why_no_touchid(void) {
    static const char *const cases[][2] = {
        { "Impossible to verify: GDBus.Error:net.reactivated.Fprint.Error.NoSuchDevice: No devices available", "No Touch ID reader found." },
        { "ListEnrolledFingers failed: GDBus.Error:net.reactivated.Fprint.Error.NoEnrolledPrints: x", "No fingerprint is enrolled." },
        { "failed to claim device: GDBus.Error:net.reactivated.Fprint.Error.AlreadyInUse: Device was already claimed", "Touch ID is in use" },
        { "Verify result: verify-disconnected (done)", "Touch ID stopped responding." },
        { "Impossible to verify: GDBus.Error:org.freedesktop.DBus.Error.ServiceUnknown: x", "Touch ID unavailable." },
    };
    pair();
    for (gsize i = 0; i < G_N_ELEMENTS(cases); i++) {
        g_setenv("FAKE_FP_SAYS", cases[i][0], TRUE);
        MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
        WAIT_FOR(p->password_expanded);
        CHECK(g_str_has_prefix(hint(p), cases[i][1]) && done == 0 && !p->fprint_proc);
        g_unsetenv("FAKE_FP_SAYS");
        submit(p, "kr-pass");
        drop(p);
    }
}

/* fprintd dies in the middle of a scan; the real fprintd-verify then waits for ever. The
 * session bus plays the system bus. */
static guint own_fprintd(GDBusConnection *bus) {
    return g_bus_own_name_on_connection(bus, "net.reactivated.Fprint", G_BUS_NAME_OWNER_FLAGS_NONE, NULL, NULL, NULL, NULL);
}
static void test_fprintd_dies(void) {
    g_autoptr(GDBusConnection) bus = g_dbus_connection_new_for_address_sync(
        g_getenv("DBUS_SESSION_BUS_ADDRESS"),
        G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION, NULL, NULL, NULL);
    CHECK(bus != NULL);
    if (!bus) return;
    pair();

    guint id = own_fprintd(bus);
    MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(p->fprint_owned && p->fprint_started);
    run_ms(50);
    CHECK(!p->password_expanded);
    g_bus_unown_name(id);
    WAIT_FOR(p->password_expanded);
    CHECK(!strcmp(hint(p), bq_fp_why_hint(BQ_FP_WHY_STOPPED)) && !p->fprint_proc && done == 0);
    submit(p, "kr-pass");
    drop(p);

    /* An idle fprintd that quits just before the scan starts is replaced by a new one. */
    p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(p->fprint_started);
    p->fprint_started = false;
    on_fprintd_appeared(NULL, NULL, NULL, p);
    on_fprintd_vanished(NULL, NULL, p);
    on_fprintd_appeared(NULL, NULL, NULL, p);
    p->fprint_started = true;
    check_fprint_lost(p);
    CHECK(p->fprint_proc && !p->password_expanded);
    drop(p);
}

/* The lock screen needs the sensor: a sheet without the focus lets go of it. */
static int runs(const char *file) {
    g_autofree char *text = NULL;
    int n = 0;
    if (g_file_get_contents(file, &text, NULL, NULL))
        for (char *c = text; *c; c++) n += *c == '\n';
    return n;
}
static void test_lets_go_when_locked(const char *dir) {
    g_autofree char *file = g_build_filename(dir, "runs", NULL);
    g_setenv("FAKE_FP_RUNS", file, TRUE);
    pair();
    MacosPrompt *p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(p->fprint_started);
    set_active(p, false);
    CHECK(!p->fprint_proc && p->fprint_wanted && !p->password_expanded);
    run_ms(500);
    CHECK(runs(file) == 1);
    /* Unlocked, but the sensor is not back yet; the next time it is. */
    g_setenv("FAKE_FP_SAYS", "Verify result: verify-unknown-error (done)", TRUE);
    set_active(p, true);
    WAIT_FOR(p->password_expanded);
    gtk_editable_set_text(GTK_EDITABLE(p->pw_entry), "half");
    g_unsetenv("FAKE_FP_SAYS");
    set_active(p, false);
    g_setenv("FAKE_FP", "verify-match", TRUE);
    set_active(p, true);
    WAIT_FOR(done == 1);
    CHECK(!g_strcmp0(got, "kr-pass") && runs(file) == 3);
    drop(p);

    /* Three wrong fingers are three wrong fingers, whatever happens in between. */
    g_setenv("FAKE_FP", "verify-no-match", TRUE);
    p = ask(NULL, LOGIN_TEXT, FALSE);
    WAIT_FOR(p->password_expanded);
    CHECK(!strcmp(hint(p), "Touch ID requires your password."));
    int before = runs(file);
    set_active(p, false);
    set_active(p, true);
    run_ms(100);
    CHECK(runs(file) == before && !p->fprint_proc);
    drop(p);
    g_unsetenv("FAKE_FP");
    g_unsetenv("FAKE_FP_RUNS");
    unlink(file);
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
    if (g_getenv("DBUS_SESSION_BUS_ADDRESS"))
        g_setenv("DBUS_SYSTEM_BUS_ADDRESS", g_getenv("DBUS_SESSION_BUS_ADDRESS"), TRUE);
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
    test_other_language();
    test_why_no_touchid();
    test_fprintd_dies();
    test_lets_go_when_locked(dir);
    cred_delete_all();
    if (!failures) puts("keyring-prompter: all passed");
    return failures != 0;
}

/* Drives macos-polkit-agent's dialog against scripted helper sessions: the functions below
 * replace libpolkit-agent's. Needs GTK and a display: `make test-gtk`. */
#define main agent_main
#define FAILLOCK_CONF "/nonexistent"
static const char *test_socket = "/nonexistent";
#define HELPER_SOCKET test_socket
#include "../macos-polkit-agent/macos-polkit-agent.c"
#undef main

static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

/* ---------- Scripted PolkitAgentSession ---------- */

typedef struct { GObject parent; char *answer; bool done; } Fake;
typedef struct { GObjectClass parent; } FakeClass;
G_DEFINE_TYPE(Fake, fake, G_TYPE_OBJECT)
static Fake *fakes[32];
static int n_fakes;

static void fake_finalize(GObject *o) {
    for (int i = 0; i < n_fakes; i++) if (fakes[i] == (Fake *)o) fakes[i] = NULL;
    g_free(((Fake *)o)->answer);
    G_OBJECT_CLASS(fake_parent_class)->finalize(o);
}
static void fake_init(Fake *f) { (void)f; }
static void fake_class_init(FakeClass *k) {
    GType t = G_TYPE_FROM_CLASS(k);
    G_OBJECT_CLASS(k)->finalize = fake_finalize;
    g_signal_new("request", t, G_SIGNAL_RUN_LAST, 0, NULL, NULL, NULL, G_TYPE_NONE, 2, G_TYPE_STRING, G_TYPE_BOOLEAN);
    g_signal_new("show-info", t, G_SIGNAL_RUN_LAST, 0, NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_STRING);
    g_signal_new("show-error", t, G_SIGNAL_RUN_LAST, 0, NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_STRING);
    g_signal_new("completed", t, G_SIGNAL_RUN_LAST, 0, NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_BOOLEAN);
}

PolkitAgentSession *polkit_agent_session_new(PolkitIdentity *id, const gchar *cookie) {
    (void)id; (void)cookie;
    g_assert(n_fakes < (int)G_N_ELEMENTS(fakes));
    return (PolkitAgentSession *)(fakes[n_fakes++] = g_object_new(fake_get_type(), NULL));
}
void polkit_agent_session_initiate(PolkitAgentSession *s) { (void)s; }
void polkit_agent_session_response(PolkitAgentSession *s, const gchar *r) {
    Fake *f = (Fake *)s;
    g_free(f->answer);
    f->answer = g_strdup(r);
}
static void complete(Fake *f, gboolean ok) {
    if (f->done) return;
    f->done = true;
    g_signal_emit_by_name(f, "completed", ok);
}
void polkit_agent_session_cancel(PolkitAgentSession *s) { complete((Fake *)s, FALSE); }

/* ---------- Scaffolding ---------- */

static void run_ms(int ms) {
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end)
        if (!g_main_context_iteration(NULL, FALSE)) g_usleep(1000);
}

#define WAIT_FOR(cond) do { for (int i_ = 0; i_ < 1000 && !(cond); i_++) run_ms(5); CHECK(cond); } while (0)

static int results, granted;
static void on_done(GObject *src, GAsyncResult *res, gpointer data) {
    (void)data;
    results++;
    granted += macos_polkit_listener_initiate_authentication_finish(POLKIT_AGENT_LISTENER(src), res, NULL);
}

static AuthRequest *begin(GCancellable *c) {
    n_fakes = results = granted = 0;
    GList *ids = g_list_append(NULL, polkit_unix_user_new((gint)getuid()));
    macos_polkit_listener_initiate_authentication(POLKIT_AGENT_LISTENER(g_listener), "a.b", "msg", "",
                                                  NULL, "cookie", ids, c, on_done, NULL);
    g_list_free_full(ids, g_object_unref);
    run_ms(20);
    return g_listener->active_req;
}
static void touchid_ready(int i) { g_signal_emit_by_name(fakes[i], "show-info", "Place your finger on the reader"); }
static void ask(int i, gboolean echo) { g_signal_emit_by_name(fakes[i], "request", "Password: ", echo); }
static void type(AuthRequest *r, const char *pw) {
    if (!r->password_expanded) expand_password_entry(r, false);
    gtk_editable_set_text(GTK_EDITABLE(r->pw_entry), pw);
}
static bool enabled(AuthRequest *r) { return gtk_widget_get_sensitive(GTK_WIDGET(r->pw_entry)); }
static const char *hint(AuthRequest *r) { return gtk_label_get_text(r->hint_lbl); }

/* ---------- Cases ---------- */

/* Touch ID times out just as a password is typed: the first session takes it, and the second
 * one must not reopen the dialog while it is being checked. */
static void test_late_second_session(void) {
    AuthRequest *r = begin(NULL);
    touchid_ready(0);
    type(r, "wrong");
    submit_response(r);
    CHECK(n_fakes == 2);
    ask(0, FALSE);
    CHECK(!g_strcmp0(fakes[0]->answer, "wrong"));
    ask(1, FALSE);
    CHECK(!enabled(r) && !strcmp(hint(r), "Authenticating…"));
    complete(fakes[0], FALSE);
    CHECK(enabled(r) && !strcmp(hint(r), "Try Again") && n_fakes == 2);
    type(r, "right");
    submit_response(r);
    CHECK(!g_strcmp0(fakes[1]->answer, "right"));
    complete(fakes[1], TRUE);
    WAIT_FOR(results == 1);
    run_ms(20);
    CHECK(results == 1 && granted == 1 && !g_listener->active_req);
}

/* The same, but the wrong password is rejected before the second session gets to ask. */
static void test_rejected_before_second_asks(void) {
    AuthRequest *r = begin(NULL);
    touchid_ready(0);
    type(r, "wrong");
    submit_response(r);
    ask(0, FALSE);
    complete(fakes[0], FALSE);
    CHECK(enabled(r) && !strcmp(hint(r), "Try Again"));
    type(r, "right");
    submit_response(r);
    ask(1, FALSE);
    CHECK(!g_strcmp0(fakes[1]->answer, "right"));
    complete(fakes[1], TRUE);
    WAIT_FOR(results == 1);
    run_ms(20);
    CHECK(results == 1 && granted == 1);
}

static void test_keeps_half_typed_password(void) {
    AuthRequest *r = begin(NULL);
    touchid_ready(0);
    type(r, "half");
    run_ms(550);
    complete(fakes[0], FALSE); /* helper died; nothing was rejected */
    CHECK(!strcmp(gtk_editable_get_text(GTK_EDITABLE(r->pw_entry)), "half") && n_fakes == 2);
    CHECK(r->failed_attempts == 0);
    on_cancel_clicked(NULL, r);
    run_ms(20);
    CHECK(results == 1 && granted == 0);
}

static void test_attempt_cap(void) {
    AuthRequest *r = begin(NULL);
    for (int i = 0; i < MAX_PASSWORD_ATTEMPTS; i++) {
        CHECK(results == 0);
        ask(i, FALSE);
        type(r, "wrong");
        submit_response(r);
        complete(fakes[i], FALSE);
        run_ms(20);
    }
    CHECK(results == 1 && granted == 0 && n_fakes == MAX_PASSWORD_ATTEMPTS);
}

/* With a helper that survives cancelling, the Touch ID session is finished off with the
 * password that worked, but never with a one-time code. */
static void test_drain(void) {
    test_socket = "/";
    AuthRequest *r = begin(NULL);
    touchid_ready(0);
    type(r, "right");
    submit_response(r);
    ask(1, FALSE);
    complete(fakes[1], TRUE);
    CHECK(fakes[0] && !fakes[0]->done);
    ask(0, FALSE);
    CHECK(!g_strcmp0(fakes[0]->answer, "right"));
    complete(fakes[0], TRUE);
    WAIT_FOR(results == 1);
    run_ms(20);
    CHECK(results == 1 && granted == 1 && !fakes[0]);

    r = begin(NULL);
    touchid_ready(0);
    type(r, "right");
    submit_response(r);
    ask(1, FALSE);
    ask(1, TRUE);
    gtk_editable_set_text(GTK_EDITABLE(r->echo_entry), "123456");
    submit_response(r);
    CHECK(!g_strcmp0(fakes[1]->answer, "123456") && !g_strcmp0(r->typed.sent_password, "right"));
    complete(fakes[1], TRUE);
    ask(0, FALSE);
    CHECK(!g_strcmp0(fakes[0]->answer, "right"));
    complete(fakes[0], TRUE);
    WAIT_FOR(results == 1);
    test_socket = "/nonexistent";
}

/* polkitd gives up while a password is being checked and another request is queued. */
static void test_cancel_in_flight(void) {
    g_autoptr(GCancellable) a = g_cancellable_new(), b = g_cancellable_new();
    AuthRequest *r = begin(a);
    touchid_ready(0);
    type(r, "pw");
    submit_response(r);
    GList *ids = g_list_append(NULL, polkit_unix_user_new((gint)getuid()));
    macos_polkit_listener_initiate_authentication(POLKIT_AGENT_LISTENER(g_listener), "c.d", "second", "",
                                                  NULL, "cookie2", ids, b, on_done, NULL);
    g_list_free_full(ids, g_object_unref);
    g_cancellable_cancel(a);
    CHECK(g_listener->active_req && g_listener->active_req != r);
    run_ms(50);
    CHECK(results == 1 && granted == 0 && n_fakes == 3);
    g_cancellable_cancel(b);
    run_ms(50);
    CHECK(results == 2 && !g_listener->active_req);

    /* Cancelled in the moment between success and the dialog closing: stays a success. */
    g_autoptr(GCancellable) c = g_cancellable_new();
    begin(c);
    complete(fakes[0], TRUE);
    macos_polkit_listener_cancel_all(g_listener);
    g_cancellable_cancel(c);
    run_ms(200);
    CHECK(results == 1);
}

/* PAM asks for the password: the dialog says why Touch ID is over. */
static void test_why_no_touchid(void) {
    /* fprintd died: pam_fprintd gives up without a word. */
    AuthRequest *r = begin(NULL);
    touchid_ready(0);
    ask(0, FALSE);
    CHECK(r->password_expanded && enabled(r) && !strcmp(hint(r), bq_fp_why_hint(BQ_FP_WHY_STOPPED)));
    CHECK(!r->why_cancel);
    on_cancel_clicked(NULL, r);

    r = begin(NULL);
    touchid_ready(0);
    g_signal_emit_by_name(fakes[0], "show-info", "Verification timed out");
    ask(0, FALSE);
    CHECK(!strcmp(hint(r), "Enter your password to allow this."));
    on_cancel_clicked(NULL, r);

    /* A wrong finger and then a timeout is a timeout; five wrong ones are not. */
    r = begin(NULL);
    touchid_ready(0);
    g_signal_emit_by_name(fakes[0], "show-error", "Failed to match fingerprint");
    touchid_ready(0);
    g_signal_emit_by_name(fakes[0], "show-error", "Failed to match fingerprint");
    ask(0, FALSE);
    CHECK(!strcmp(hint(r), "Touch ID requires your password.") && r->touchid_used_up);
    on_cancel_clicked(NULL, r);

    /* Never got a turn: fprintd is asked, but never overwrites something newer. */
    r = begin(NULL);
    ask(0, FALSE);
    CHECK(r->why_cancel && !strcmp(hint(r), "Enter your password to allow this."));
    show_why(r, "GDBus.Error:net.reactivated.Fprint.Error.NoSuchDevice: No devices available");
    CHECK(!strcmp(hint(r), bq_fp_why_hint(BQ_FP_WHY_NO_READER)) && !r->why_cancel);
    type(r, "wrong");
    submit_response(r);
    show_why(r, NULL);
    CHECK(!strcmp(hint(r), "Authenticating…"));
    ask_why(r);
    on_cancel_clicked(NULL, r); /* with the question still open */
    run_ms(100);

    r = begin(NULL);
    ask(0, FALSE);
    WAIT_FOR(!r->why_cancel); /* no fprintd on this bus */
    CHECK(!strcmp(hint(r), bq_fp_why_hint(BQ_FP_WHY_UNKNOWN)));
    on_cancel_clicked(NULL, r);
    run_ms(20);
}

/* Unlocking the session gives Touch ID another turn, unless that could cost something. */
static void test_back_from_lock(void) {
    AuthRequest *r = begin(NULL);
    set_active(r, false);
    set_active(r, true);
    CHECK(n_fakes == 1); /* Touch ID still has its turn */
    ask(0, FALSE);
    set_active(r, true);
    CHECK(n_fakes == 1); /* never away */
    set_active(r, false);
    type(r, "half");
    set_active(r, true);
    CHECK(n_fakes == 1 && !strcmp(gtk_editable_get_text(GTK_EDITABLE(r->pw_entry)), "half"));
    clear_inputs(r);
    test_socket = "/";
    set_active(r, false);
    set_active(r, true);
    CHECK(n_fakes == 1);
    test_socket = "/nonexistent";
    set_active(r, false);
    set_active(r, true);
    CHECK(n_fakes == 2 && r->failed_attempts == 0);
    touchid_ready(1);
    CHECK(!strcmp(hint(r), "Touch ID or enter your password to allow this."));
    complete(fakes[1], TRUE);
    WAIT_FOR(results == 1);
    CHECK(granted == 1);

    r = begin(NULL);
    ask(0, FALSE);
    r->touchid_used_up = true;
    set_active(r, false);
    set_active(r, true);
    CHECK(n_fakes == 1);
    on_cancel_clicked(NULL, r);
    run_ms(20);
}

static void test_program(const char *self) {
    g_autofree char *want = g_path_get_basename(self);
    g_autofree char *got = asking_program(getpid());
    CHECK(!g_strcmp0(got, want));
    /* A command typed in a shell is asked for by what the shell runs in: us. */
    g_autoptr(GSubprocess) sh = g_subprocess_new(G_SUBPROCESS_FLAGS_STDIN_PIPE, NULL, "sh", "-c", "read x; :", NULL);
    run_ms(300);
    g_autofree char *via = asking_program(atoi(g_subprocess_get_identifier(sh)));
    /* Under qemu-user every other process runs "qemu", so there is no shell to see. */
    g_autofree char *exe_path = g_strdup_printf("/proc/%s/exe", g_subprocess_get_identifier(sh));
    g_autofree char *exe = g_file_read_link(exe_path, NULL);
    CHECK(!g_strcmp0(via, want) || (exe && strstr(exe, "qemu")));
    g_subprocess_force_exit(sh);
    CHECK(!asking_program(0) && !asking_program(-5) && !asking_program(999999999));

    g_autoptr(PolkitDetails) d = polkit_details_new();
    g_autofree char *pid = g_strdup_printf("%d", (int)getpid());
    polkit_details_insert(d, "polkit.subject-pid", pid);
    GList *ids = g_list_append(NULL, polkit_unix_user_new((gint)getuid()));
    macos_polkit_listener_initiate_authentication(POLKIT_AGENT_LISTENER(g_listener), "a.b", "msg", "", d, "cookie", ids, NULL, on_done, NULL);
    g_list_free_full(ids, g_object_unref);
    AuthRequest *r = g_listener->active_req;
    g_autofree char *title = g_strdup_printf("“%s” wants to make changes.", want);
    CHECK(!strcmp(gtk_label_get_text(r->title_lbl), title));
    on_cancel_clicked(NULL, r);
    r = begin(NULL);
    CHECK(!strcmp(gtk_label_get_text(r->title_lbl), "Authentication Required"));
    on_cancel_clicked(NULL, r);
    run_ms(20);
}

int main(int argc, char **argv) {
    (void)argc;
    if (g_getenv("DBUS_SESSION_BUS_ADDRESS"))
        g_setenv("DBUS_SYSTEM_BUS_ADDRESS", g_getenv("DBUS_SESSION_BUS_ADDRESS"), TRUE);
    g_autoptr(AdwApplication) app = adw_application_new(NULL, G_APPLICATION_NON_UNIQUE);
    if (!g_application_register(G_APPLICATION(app), NULL, NULL)) return 77;
    g_gtk_app = GTK_APPLICATION(app);
    g_listener = g_object_new(MACOS_TYPE_POLKIT_LISTENER, NULL);
    test_late_second_session();
    test_rejected_before_second_asks();
    test_keeps_half_typed_password();
    test_attempt_cap();
    test_drain();
    test_cancel_in_flight();
    test_why_no_touchid();
    test_back_from_lock();
    test_program(argv[0]);
    g_clear_object(&g_listener);
    if (!failures) puts("polkit-agent: all passed");
    return failures != 0;
}

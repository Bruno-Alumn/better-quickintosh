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

int main(void) {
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
    g_clear_object(&g_listener);
    if (!failures) puts("polkit-agent: all passed");
    return failures != 0;
}

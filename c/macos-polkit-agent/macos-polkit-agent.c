/*
 * macos-polkit-agent — Authentic macOS LocalAuthentication / Touch ID
 * PolkitAgentListener implementation (polkit-agent-1 + gtk4 + libadwaita).
 *
 * Visually matches macos-keyring-prompter:
 *  - 260px wide vertical NSAlert card (12px radius, padding 22/16/16/16)
 *  - Official Apple SF Symbol Touch ID icons (touchid-scan.svg / touchid-ok.svg, 66x66)
 *  - Auto Light/Dark mode sync from ~/.config/quickintosh/shell-config.json
 *  - Stacked full-width AppKit buttons (27px tall, 6px radius, 6px gap)
 *  - Horizontal macOS shake on authentication mismatch / retry
 *  - Seamless pam_fprintd.so (Touch ID first) + pam_unix.so (password fallback)
 *
 * PAM runs its modules one after the other, so while pam_fprintd waits for a finger a
 * typed password would sit there for up to 15 s. To accept either at any time, like
 * macOS, the password gets a second helper session of its own: the first one holds the
 * sensor, so pam_fprintd bows out of the second at once and pam_unix asks right away.
 */

#define _GNU_SOURCE
#define POLKIT_AGENT_I_KNOW_API_IS_SUBJECT_TO_CHANGE

#include <adwaita.h>
#include <gio/gio.h>
#include <glib-unix.h>
#include <gtk/gtk.h>
#include <polkit/polkit.h>
#include <polkitagent/polkitagent.h>
#include <pwd.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

#include "../common/bq-auth.h"
#include "../common/mac-alert.h"

#define APP_ID            "org.quickintosh.PolkitAgent"
#define APP_ID_DEMO       "org.quickintosh.PolkitAgentDemo"
#define AGENT_OBJECT_PATH "/org/freedesktop/PolicyKit1/AuthenticationAgent"
/* pam_faillock's default is deny=3; stopping at 2 keeps one typo in reserve so a
 * mistyped dialog never locks sudo, login and the lock screen for 10 minutes. */
#define MAX_PASSWORD_ATTEMPTS 2
#ifndef FAILLOCK_CONF /* overridden by tests */
#define FAILLOCK_CONF     "/etc/security/faillock.conf"
#endif
#define REGISTER_RETRIES  15
#ifndef HELPER_SOCKET /* overridden by tests */
#define HELPER_SOCKET     "/run/polkit/agent-helper.socket"
#endif
#define DRAIN_SECONDS     60

/* ---------- Global Application State ---------- */

static GtkApplication *g_gtk_app = NULL;
static GtkCssProvider *g_css_provider = NULL;
static bool g_demo_mode = false;
static bool g_demo_expanded = false;
static bool g_force_light = false;

/* ---------- Helpers ---------- */

static void
apply_theme(void)
{
    bool light = g_force_light || is_light_mode();
    AdwStyleManager *sm = adw_style_manager_get_default();
    adw_style_manager_set_color_scheme(
        sm, light ? ADW_COLOR_SCHEME_FORCE_LIGHT : ADW_COLOR_SCHEME_FORCE_DARK);

    if (!g_css_provider) {
        g_css_provider = gtk_css_provider_new();
        GdkDisplay *display = gdk_display_get_default();
        if (display) {
            gtk_style_context_add_provider_for_display(
                display,
                GTK_STYLE_PROVIDER(g_css_provider),
                GTK_STYLE_PROVIDER_PRIORITY_USER);
        }
    }
    gtk_css_provider_load_from_string(g_css_provider, light ? CSS_LIGHT : CSS_DARK);
}

static bool
str_contains_ci(const char *haystack, const char *needle)
{
    if (!haystack || !needle)
        return false;
    return strcasestr(haystack, needle) != NULL;
}

static char *
identity_display_name(PolkitIdentity *id)
{
    if (POLKIT_IS_UNIX_USER(id)) {
        uid_t uid = (uid_t)polkit_unix_user_get_uid(POLKIT_UNIX_USER(id));
        struct passwd *pw = getpwuid(uid);
        if (pw) {
            if (pw->pw_gecos && pw->pw_gecos[0] != '\0') {
                g_auto(GStrv) parts = g_strsplit(pw->pw_gecos, ",", 2);
                if (parts && parts[0] && parts[0][0] != '\0')
                    return g_strdup_printf("%s (%s)", parts[0], pw->pw_name);
            }
            return g_strdup(pw->pw_name);
        }
        const char *name = polkit_unix_user_get_name(POLKIT_UNIX_USER(id));
        if (name && *name)
            return g_strdup(name);
    }
    return polkit_identity_to_string(id);
}

static char *
clean_prompt_placeholder(const char *req)
{
    if (!req || !*req)
        return g_strdup("Password");
    if (str_contains_ci(req, "password"))
        return g_strdup("Password");

    char *copy = g_strstrip(g_strdup(req));
    size_t len = strlen(copy);
    while (len > 0 && (copy[len - 1] == ':' || copy[len - 1] == ' '))
        copy[--len] = '\0';
    if (len == 0) {
        g_free(copy);
        return g_strdup("Password");
    }
    return copy;
}

/* The program that wants the authorization, for the title: the first one from `pid` upwards
 * that is not a shell or another go-between, so a command typed in a terminal is asked for by
 * the terminal, as on macOS. NULL if unknown. Any program can choose its own name, so this
 * says who seems to ask and must never decide anything. */
static char *
asking_program(int pid)
{
    char first[48] = "", name[48];
    for (int depth = 0; pid > 1 && depth < 8; depth++) {
        g_autofree char *exe_path = g_strdup_printf("/proc/%d/exe", pid);
        g_autofree char *comm_path = g_strdup_printf("/proc/%d/comm", pid);
        g_autofree char *stat_path = g_strdup_printf("/proc/%d/stat", pid);
        g_autofree char *comm = NULL, *stat = NULL;
        g_autofree char *exe = g_file_read_link(exe_path, NULL); /* only for our own programs */
        g_file_get_contents(comm_path, &comm, NULL, NULL);
        g_file_get_contents(stat_path, &stat, NULL, NULL);
        if (comm)
            g_strchomp(comm);
        if (!bq_program_name(exe, comm, name, sizeof name))
            break;
        if (!first[0])
            g_strlcpy(first, name, sizeof first);
        if (!bq_is_go_between(name))
            break;
        name[0] = '\0';
        pid = bq_stat_parent(stat);
    }
    const char *found = first[0] && name[0] ? name : first;
    if (!*found)
        return NULL;

    /* Nothing that could break the line, turn it around or pass for our own quotes. */
    g_autofree char *valid = g_utf8_make_valid(found, -1);
    GString *clean = g_string_new(NULL);
    for (const char *p = valid; *p; p = g_utf8_next_char(p)) {
        gunichar ch = g_utf8_get_char(p);
        if (g_unichar_isprint(ch) && ch != 0x201C && ch != 0x201D && ch != 0xFFFD)
            g_string_append_unichar(clean, ch);
    }
    g_strstrip(clean->str);
    if (*clean->str)
        return g_string_free(clean, FALSE);
    g_string_free(clean, TRUE);
    return NULL;
}

/* ---------- PolkitAgentListener Subclass Declaration ---------- */

#define MACOS_TYPE_POLKIT_LISTENER (macos_polkit_listener_get_type())
G_DECLARE_FINAL_TYPE(MacosPolkitListener, macos_polkit_listener,
                     MACOS, POLKIT_LISTENER, PolkitAgentListener)

typedef struct _AuthRequest AuthRequest;

struct _MacosPolkitListener {
    PolkitAgentListener parent_instance;
    GQueue             *pending_queue;
    AuthRequest        *active_req;
};

G_DEFINE_TYPE(MacosPolkitListener, macos_polkit_listener, POLKIT_AGENT_TYPE_LISTENER)

/* ---------- Authentication Request / Dialog Context ---------- */

/* How pam_fprintd's turn is going. It says nothing when it gives up for another reason than a
 * timeout or too many wrong fingers. */
enum fp_state { FP_NOT_SEEN, FP_WAITING, FP_MISMATCH, FP_TIMED_OUT };

/* One polkit-agent-helper conversation. */
typedef struct {
    AuthRequest         *req;
    PolkitAgentSession  *session;          /* NULL when not running */
    bool                 awaiting_request; /* PAM is waiting for an answer */
    bool                 received_any_request;
    bool                 echo_on;          /* that answer is not a password */
    bool                 touchid_active;   /* pam_fprintd holds the sensor */
    enum fp_state        fp;
    gint64               start_us;
    char                *sent_password;    /* last password sent, for drain_session() */
} AuthSession;

struct _AuthRequest {
    MacosPolkitListener *listener;
    GTask               *task;
    GCancellable        *cancellable;
    gulong               cancel_handler_id;

    char                *action_id;
    char                *message;
    char                *program;           /* who asks, or NULL */
    char                *cookie;
    GList               *identities;        /* element-type PolkitIdentity* */
    PolkitIdentity      *selected_identity; /* borrowed from identities */

    AuthSession          main;              /* Touch ID first, then password */
    AuthSession          typed;             /* started for a password typed during Touch ID */
    bool                 finished;
    bool                 gained_auth;
    bool                 request_echo_on;
    bool                 password_expanded;
    bool                 has_error_hint;
    int                  rapid_fail_count;
    int                  failed_attempts;   /* wrong-password count for this dialog */
    char                *pending_password;
    GCancellable        *why_cancel;        /* asking fprintd why there was no Touch ID */
    bool                 lost_focus;        /* the lock screen came up, for example */
    bool                 touchid_used_up;   /* too many wrong fingers */

    guint                success_delay_id;

    /* GTK4 UI */
    GtkWindow           *window;
    GtkWidget           *card_box;
    GtkImage            *icon_img;
    GtkLabel            *title_lbl;
    GtkLabel            *desc_lbl;
    GtkDropDown         *user_dropdown;
    GtkLabel            *hint_lbl;
    GtkPasswordEntry    *pw_entry;
    GtkEntry            *echo_entry;
    GtkButton           *primary_btn;
    GtkButton           *cancel_btn;
};

static void auth_request_start(AuthRequest *req);
static void auth_request_finish(AuthRequest *req, bool gained,
                                PolkitError err_code, const char *err_msg);
static void start_polkit_session(AuthRequest *req);

/* ---------- UI Helpers ---------- */

static void
set_icon_file(AuthRequest *req, const char *filename)
{
    if (!req->icon_img || !filename)
        return;
    g_autofree char *path = get_icon_path(filename);
    g_autoptr(GError) err = NULL;
    g_autoptr(GdkTexture) tex = gdk_texture_new_from_filename(path, &err);
    if (tex)
        gtk_image_set_from_paintable(req->icon_img, GDK_PAINTABLE(tex));
}

static void
set_hint(AuthRequest *req, const char *text, const char *css_class)
{
    if (!req->hint_lbl)
        return;
    gtk_widget_remove_css_class(GTK_WIDGET(req->hint_lbl), "mac-hint-warn");
    gtk_widget_remove_css_class(GTK_WIDGET(req->hint_lbl), "mac-hint-ok");
    if (css_class && *css_class)
        gtk_widget_add_css_class(GTK_WIDGET(req->hint_lbl), css_class);
    if (text && *text) {
        gtk_label_set_text(req->hint_lbl, text);
        gtk_widget_set_visible(GTK_WIDGET(req->hint_lbl), TRUE);
    } else {
        gtk_widget_set_visible(GTK_WIDGET(req->hint_lbl), FALSE);
    }
}

static void
trigger_shake(AuthRequest *req)
{
    if (req->icon_img)
        shake_widget(GTK_WIDGET(req->icon_img));
}

static GtkWidget *
active_input_widget(AuthRequest *req)
{
    if (req->request_echo_on && req->echo_entry)
        return GTK_WIDGET(req->echo_entry);
    return GTK_WIDGET(req->pw_entry);
}

static void
set_inputs_sensitive(AuthRequest *req, gboolean sensitive)
{
    if (req->pw_entry)
        gtk_widget_set_sensitive(GTK_WIDGET(req->pw_entry), sensitive);
    if (req->echo_entry)
        gtk_widget_set_sensitive(GTK_WIDGET(req->echo_entry), sensitive);
    if (req->primary_btn)
        gtk_widget_set_sensitive(GTK_WIDGET(req->primary_btn), sensitive);
    if (req->user_dropdown)
        gtk_widget_set_sensitive(GTK_WIDGET(req->user_dropdown), sensitive);
}

static void
clear_inputs(AuthRequest *req)
{
    if (req->pw_entry)
        gtk_editable_set_text(GTK_EDITABLE(req->pw_entry), "");
    if (req->echo_entry)
        gtk_editable_set_text(GTK_EDITABLE(req->echo_entry), "");
}

static void
expand_password_entry(AuthRequest *req, bool echo_on)
{
    req->password_expanded = true;
    req->request_echo_on = echo_on;

    gtk_widget_set_visible(GTK_WIDGET(req->pw_entry), !echo_on);
    gtk_widget_set_visible(GTK_WIDGET(req->echo_entry), echo_on);
    gtk_button_set_label(req->primary_btn, "Authenticate");

    set_inputs_sensitive(req, TRUE);
    focus_entry(active_input_widget(req));
}

/* ---------- pam_faillock ---------- */

/* pam_faillock's view of the selected user. Its tally also contains failures this dialog
 * never saw (sudo, the lock screen, earlier dialogs). Only readable for ourselves. */
static struct bq_faillock_state
faillock_state(AuthRequest *req)
{
    const struct bq_faillock_state unknown = { .known = false };
    if (!POLKIT_IS_UNIX_USER(req->selected_identity))
        return unknown;
    uid_t uid = (uid_t)polkit_unix_user_get_uid(POLKIT_UNIX_USER(req->selected_identity));
    /* root follows even_deny_root and root_unlock_time instead */
    struct passwd *pw = uid != 0 && uid == getuid() ? getpwuid(uid) : NULL;
    return pw ? bq_faillock_read(FAILLOCK_CONF, NULL, pw->pw_name, (uint64_t)time(NULL))
              : unknown;
}

/* If the account is locked, say so and return true: PAM would reject any password. */
static bool
warn_if_locked(AuthRequest *req)
{
    struct bq_faillock_state fl = faillock_state(req);
    if (!fl.known || !fl.locked)
        return false;
    g_autofree char *text = NULL;
    unsigned minutes = (unsigned)((fl.unlock_in + 59) / 60);
    if (fl.unlock_in > 0)
        text = g_strdup_printf("Too many failed attempts. Use Touch ID or try again in %u minute%s.",
                               minutes, minutes == 1 ? "" : "s");
    else
        text = g_strdup("Too many failed attempts. This account is locked.");
    req->has_error_hint = true;
    set_hint(req, text, "mac-hint-warn");
    return true;
}

/* Called when the password field appears. Returns true if it set a hint. */
static bool
warn_password_budget(AuthRequest *req)
{
    if (g_demo_mode)
        return false;
    if (warn_if_locked(req))
        return true;
    struct bq_faillock_state fl = faillock_state(req);
    if (!fl.known || fl.remaining != 1)
        return false;
    set_hint(req, "One more incorrect password will lock your account.", "mac-hint-warn");
    return true;
}

/* ---------- Why there is no Touch ID ---------- */

/* pam_fprintd stays silent when it cannot use the sensor, so ask fprintd itself. That happens
 * once, after PAM has gone on to the password; the password field does not wait for it. */

typedef struct {
    AuthRequest  *req;    /* only valid while `cancel` has not been cancelled */
    GCancellable *cancel;
} WhyQuery;

static void
why_query_free(WhyQuery *q)
{
    g_object_unref(q->cancel);
    g_free(q);
}
G_DEFINE_AUTOPTR_CLEANUP_FUNC(WhyQuery, why_query_free)

static void
forget_why(AuthRequest *req)
{
    g_cancellable_cancel(req->why_cancel);
    g_clear_object(&req->why_cancel);
}

static void
show_why(AuthRequest *req, const char *error)
{
    forget_why(req);
    /* Never over something newer: a password being checked, a warning, Touch ID again. */
    if (req->main.awaiting_request && !req->typed.session && !req->has_error_hint)
        set_hint(req, bq_fp_why_hint(bq_fp_why_from_text(error)), NULL);
}

static void
on_fingers_listed(GObject *conn, GAsyncResult *res, gpointer user_data)
{
    g_autoptr(WhyQuery) q = user_data;
    g_autoptr(GError) err = NULL;
    g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(conn), res, &err);
    if (!g_cancellable_is_cancelled(q->cancel))
        show_why(q->req, err ? err->message : NULL);
}

static void
on_default_device(GObject *conn, GAsyncResult *res, gpointer user_data)
{
    g_autoptr(WhyQuery) q = user_data;
    g_autoptr(GError) err = NULL;
    g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(conn), res, &err);
    if (g_cancellable_is_cancelled(q->cancel))
        return;
    if (!reply) {
        show_why(q->req, err->message);
        return;
    }
    const char *path = NULL;
    GCancellable *cancel = q->cancel;
    g_variant_get(reply, "(&o)", &path);
    g_dbus_connection_call(G_DBUS_CONNECTION(conn), "net.reactivated.Fprint", path,
                           "net.reactivated.Fprint.Device", "ListEnrolledFingers",
                           g_variant_new("(s)", ""), NULL, G_DBUS_CALL_FLAGS_NONE, 5000,
                           cancel, on_fingers_listed, g_steal_pointer(&q));
}

static void
on_system_bus(GObject *source, GAsyncResult *res, gpointer user_data)
{
    (void)source;
    g_autoptr(WhyQuery) q = user_data;
    g_autoptr(GError) err = NULL;
    /* Succeeds even when cancelled. */
    g_autoptr(GDBusConnection) conn = g_bus_get_finish(res, &err);
    if (g_cancellable_is_cancelled(q->cancel))
        return;
    if (!conn) {
        show_why(q->req, NULL);
        return;
    }
    GCancellable *cancel = q->cancel;
    g_dbus_connection_call(conn, "net.reactivated.Fprint", "/net/reactivated/Fprint/Manager",
                           "net.reactivated.Fprint.Manager", "GetDefaultDevice", NULL,
                           G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 5000,
                           cancel, on_default_device, g_steal_pointer(&q));
}

static void
ask_why(AuthRequest *req)
{
    /* Another user's fingers are not ours to ask about. */
    if (!POLKIT_IS_UNIX_USER(req->selected_identity) ||
        (uid_t)polkit_unix_user_get_uid(POLKIT_UNIX_USER(req->selected_identity)) != getuid())
        return;
    forget_why(req);
    req->why_cancel = g_cancellable_new();
    WhyQuery *q = g_new0(WhyQuery, 1);
    q->req = req;
    q->cancel = g_object_ref(req->why_cancel);
    g_bus_get(G_BUS_TYPE_SYSTEM, q->cancel, on_system_bus, q);
}

/* ---------- PolkitAgentSession Lifecycle ---------- */

static void on_session_request(PolkitAgentSession *, const gchar *, gboolean, gpointer);
static void on_session_show_info(PolkitAgentSession *, const gchar *, gpointer);
static void on_session_show_error(PolkitAgentSession *, const gchar *, gpointer);
static void on_session_completed(PolkitAgentSession *, gboolean, gpointer);

static gboolean
unref_later(gpointer session)
{
    g_object_unref(session);
    return G_SOURCE_REMOVE;
}

static void
teardown_session(AuthSession *as, bool cancel)
{
    PolkitAgentSession *sess = as->session;
    secure_free_string(&as->sent_password);
    *as = (AuthSession){ .req = as->req };
    if (!sess)
        return;

    g_signal_handlers_disconnect_by_data(sess, as);
    if (cancel)
        polkit_agent_session_cancel(sess);
    /* Often called from one of the session's own signals. libpolkit-agent touches the
     * session again after emitting some of them, so let it unwind first. */
    g_idle_add(unref_later, sess);
}

/* A setuid helper dies with polkit_agent_session_cancel(). A socket-activated one (polkit
 * 127+) cannot be killed: it waits out pam_fprintd, finds nobody to ask for a password, and
 * pam_faillock then records a failure the user never made. So with the socket every
 * abandoned session costs one attempt, unless drain_session() can prevent it. */
static bool
helper_survives_cancel(void)
{
    return access(HELPER_SOCKET, F_OK) == 0;
}

typedef struct {
    PolkitAgentSession *session;
    char               *password;
    guint               timeout_id;
} Drain;

static void
drain_end(Drain *d, bool cancel)
{
    g_signal_handlers_disconnect_by_data(d->session, d);
    if (cancel)
        polkit_agent_session_cancel(d->session);
    g_idle_add(unref_later, d->session);
    g_clear_handle_id(&d->timeout_id, g_source_remove);
    secure_free_string(&d->password);
    g_free(d);
}

static void
on_drain_request(PolkitAgentSession *session, const gchar *request, gboolean echo_on, gpointer data)
{
    (void)request;
    Drain *d = data;
    if (echo_on || !d->password) {
        drain_end(d, true);
        return;
    }
    polkit_agent_session_response(session, d->password);
    secure_free_string(&d->password);
}

static void
on_drain_completed(PolkitAgentSession *session, gboolean gained, gpointer data)
{
    (void)session; (void)gained; /* polkitd has already closed this request */
    drain_end(data, false);
}

static gboolean
on_drain_timeout(gpointer data)
{
    Drain *d = data;
    d->timeout_id = 0;
    drain_end(d, true);
    return G_SOURCE_REMOVE;
}

/* The request was granted by the other session, with `password`. Let this one finish in
 * the background with the same correct password, so that PAM succeeds and clears the
 * tally instead of adding to it. */
static void
drain_session(AuthSession *as, const char *password)
{
    PolkitAgentSession *sess = as->session;
    if (!sess || !password || !helper_survives_cancel()) {
        teardown_session(as, true);
        return;
    }
    bool awaiting = as->awaiting_request;
    g_signal_handlers_disconnect_by_data(sess, as);
    secure_free_string(&as->sent_password);
    *as = (AuthSession){ .req = as->req };

    Drain *d = g_new0(Drain, 1);
    d->session = sess;
    d->password = g_strdup(password);
    d->timeout_id = g_timeout_add_seconds(DRAIN_SECONDS, on_drain_timeout, d);
    g_signal_connect(sess, "request",   G_CALLBACK(on_drain_request),   d);
    g_signal_connect(sess, "completed", G_CALLBACK(on_drain_completed), d);
    if (awaiting)
        on_drain_request(sess, NULL, FALSE, d);
}

static void
start_session(AuthRequest *req, AuthSession *as)
{
    teardown_session(as, true);
    as->req = req;
    as->start_us = g_get_monotonic_time();
    as->session = polkit_agent_session_new(req->selected_identity, req->cookie);
    g_signal_connect(as->session, "request",    G_CALLBACK(on_session_request),    as);
    g_signal_connect(as->session, "show-info",  G_CALLBACK(on_session_show_info),  as);
    g_signal_connect(as->session, "show-error", G_CALLBACK(on_session_show_error), as);
    g_signal_connect(as->session, "completed",  G_CALLBACK(on_session_completed),  as);

    /* Reports failure to start through "completed", possibly before returning, which may
     * finish and free the request: don't touch it afterwards. */
    polkit_agent_session_initiate(as->session);
}

static void
start_polkit_session(AuthRequest *req)
{
    teardown_session(&req->typed, true);
    teardown_session(&req->main, true);
    secure_free_string(&req->pending_password);
    forget_why(req);

    if (g_demo_mode)
        return;

    if (!req->selected_identity || !req->cookie) {
        auth_request_finish(req, false, POLKIT_ERROR_FAILED,
                            "Missing identity or cookie");
        return;
    }
    start_session(req, &req->main);
}

/* May a password be checked while the Touch ID session is still running? If that session
 * cannot be killed and the password is wrong, giving up costs a second attempt. Do it once
 * per dialog, and only when both together cannot lock the account; after that the password
 * waits for pam_fprintd to finish. */
static bool
may_check_in_parallel(AuthRequest *req)
{
    if (!helper_survives_cancel())
        return true;
    struct bq_faillock_state fl = faillock_state(req);
    return req->failed_attempts == 0 && (!fl.known || fl.remaining >= 3);
}

/* A password is waiting while pam_fprintd holds the sensor: give it its own session. */
static void
start_typed_session_if_needed(AuthRequest *req)
{
    if (!req->pending_password || !req->main.touchid_active || req->typed.session)
        return;
    if (may_check_in_parallel(req))
        start_session(req, &req->typed);
    else
        set_hint(req, "Waiting for Touch ID to finish…", NULL);
}

/* Is `as` busy checking a password, or about to be given the one that is waiting? Until it
 * is done, the other session must not touch the UI. */
static bool
is_checking(const AuthSession *as)
{
    const AuthRequest *req = as->req;
    return as->session && !as->awaiting_request &&
           (as->received_any_request || (as == &req->typed && req->pending_password));
}

static void
answer_request(AuthSession *as, char *response)
{
    as->awaiting_request = false;
    as->req->has_error_hint = false;
    set_hint(as->req, "Authenticating…", NULL);
    polkit_agent_session_response(as->session, response);
    if (as->echo_on) {
        secure_free(response); /* a one-time code: useless to the other session */
        return;
    }
    secure_free_string(&as->sent_password);
    as->sent_password = response;
}

static gboolean
on_success_delay_done(gpointer user_data)
{
    AuthRequest *req = user_data;
    req->success_delay_id = 0;
    auth_request_finish(req, true, POLKIT_ERROR_FAILED, NULL);
    return G_SOURCE_REMOVE;
}

static void
show_success(AuthRequest *req, const char *text)
{
    req->gained_auth = true;
    set_inputs_sensitive(req, FALSE);
    if (req->cancel_btn)
        gtk_widget_set_sensitive(GTK_WIDGET(req->cancel_btn), FALSE);
    set_icon_file(req, "touchid-ok.svg");
    set_hint(req, text, "mac-hint-ok");
    req->success_delay_id = g_timeout_add(140, on_success_delay_done, req);
}

static void
on_session_show_info(PolkitAgentSession *session,
                     const gchar        *text,
                     gpointer            user_data)
{
    (void)session;
    AuthSession *as = user_data;
    AuthRequest *req = as->req;
    if (req->finished || req->gained_auth)
        return;

    if (str_contains_ci(text, "finger") ||
        str_contains_ci(text, "touch") ||
        str_contains_ci(text, "swipe")) {
        as->touchid_active = true;
        as->fp = FP_WAITING;
        set_icon_file(req, "touchid-scan.svg");
        if (!req->has_error_hint && !req->pending_password)
            set_hint(req, "Touch ID or enter your password to allow this.", NULL);
        start_typed_session_if_needed(req);
    } else if (str_contains_ci(text, "locked") || str_contains_ci(text, "to unlock")) {
        /* pam_faillock: must survive the password request that follows it. */
        if (!warn_if_locked(req)) {
            req->has_error_hint = true;
            set_hint(req, text, "mac-hint-warn");
        }
    } else if (as->touchid_active && str_contains_ci(text, "timed out")) {
        as->fp = FP_TIMED_OUT;
    } else if (as == &req->main && text && *text &&
               !req->has_error_hint && !req->pending_password && !req->typed.session) {
        set_hint(req, text, NULL);
    }
}

static void
on_session_show_error(PolkitAgentSession *session,
                      const gchar        *text,
                      gpointer            user_data)
{
    (void)session;
    AuthSession *as = user_data;
    AuthRequest *req = as->req;
    if (req->finished || req->gained_auth)
        return;

    req->has_error_hint = true;
    trigger_shake(req);

    if (str_contains_ci(text, "match") ||
        str_contains_ci(text, "verification failed") ||
        str_contains_ci(text, "authentication failure")) {
        as->fp = FP_MISMATCH;
        set_hint(req, "Try Again", "mac-hint-warn");
    } else if (str_contains_ci(text, "retry") ||
               str_contains_ci(text, "short") ||
               str_contains_ci(text, "center") ||
               str_contains_ci(text, "remove")) {
        as->fp = FP_WAITING; /* a bad scan is not a wrong finger */
        set_hint(req, "Place finger firmly on Touch ID.", "mac-hint-warn");
    } else if (text && *text) {
        set_hint(req, text, "mac-hint-warn");
    } else {
        set_hint(req, "Try Again", "mac-hint-warn");
    }
}

static void
on_session_request(PolkitAgentSession *session,
                   const gchar        *request,
                   gboolean            echo_on,
                   gpointer            user_data)
{
    AuthSession *as = user_data;
    AuthRequest *req = as->req;
    if (req->finished || req->gained_auth || session != as->session)
        return;

    bool first = !as->received_any_request && as == &req->main;
    bool stopped = first && as->touchid_active && as->fp == FP_WAITING;
    bool used_up = first && as->touchid_active && as->fp == FP_MISMATCH;
    req->touchid_used_up |= used_up;
    as->awaiting_request = true;
    as->received_any_request = true;
    as->echo_on = echo_on;
    as->touchid_active = false;

    /* The user already submitted a password: send it now */
    if (req->pending_password && !echo_on) {
        answer_request(as, g_steal_pointer(&req->pending_password));
        return;
    }
    /* Touch ID ran out while a typed password is being checked, or the second session came
     * up only after the first one took the password: leave the UI alone. */
    if (is_checking(as == &req->main ? &req->typed : &req->main))
        return;

    g_autofree char *ph = clean_prompt_placeholder(request);
    if (echo_on)
        gtk_entry_set_placeholder_text(req->echo_entry, ph);
    else
        g_object_set(req->pw_entry, "placeholder-text", ph, NULL);

    expand_password_entry(req, echo_on ? true : false);
    if (warn_password_budget(req))
        return;
    if (used_up || stopped) {
        set_hint(req, used_up ? "Touch ID requires your password."
                              : bq_fp_why_hint(BQ_FP_WHY_STOPPED), "mac-hint-warn");
    } else if (!req->has_error_hint) {
        set_hint(req, "Enter your password to allow this.", NULL);
        if (first && as->fp == FP_NOT_SEEN && !echo_on)
            ask_why(req);
    }
}

static void
on_session_completed(PolkitAgentSession *session,
                     gboolean            gained_authorization,
                     gpointer            user_data)
{
    AuthSession *as = user_data;
    AuthRequest *req = as->req;
    if (req->finished || req->gained_auth || session != as->session)
        return;

    bool via_touchid = as->touchid_active;
    gint64 elapsed_us = g_get_monotonic_time() - as->start_us;
    bool had_request = as->received_any_request;
    char *password = g_steal_pointer(&as->sent_password);
    AuthSession *other = as == &req->main ? &req->typed : &req->main;

    teardown_session(as, false);

    if (gained_authorization)
        drain_session(other, password);
    secure_free_string(&password);

    if (gained_authorization) {
        secure_free_string(&req->pending_password);
        if (req->cancellable && req->cancel_handler_id) {
            g_cancellable_disconnect(req->cancellable, req->cancel_handler_id);
            req->cancel_handler_id = 0;
        }
        show_success(req, via_touchid ? "Touch ID Verified" : "Authenticated");
        return;
    }

    /* Guard against runaway immediate PAM failure loops */
    if (!had_request && elapsed_us < 500000) {
        req->rapid_fail_count++;
        if (req->rapid_fail_count >= 3) {
            auth_request_finish(req, false, POLKIT_ERROR_FAILED,
                                "Authentication service failed repeatedly");
            return;
        }
    } else {
        req->rapid_fail_count = 0;
    }

    /* Stop before pam_faillock (deny=3 by default on Arch) locks the whole account:
     * each failed session counts against sudo/login/hyprlock as well. Earlier failures
     * elsewhere shrink the allowance further. */
    if (had_request) {
        struct bq_faillock_state fl = faillock_state(req);
        if (++req->failed_attempts >= MAX_PASSWORD_ATTEMPTS ||
            (fl.known && fl.remaining <= 1)) {
            auth_request_finish(req, false, POLKIT_ERROR_FAILED,
                                "Too many failed attempts");
            return;
        }
    } else if (other->session) {
        /* This one never got to ask; a waiting password goes to the other session. */
        return;
    }

    /* The other session is still checking a password. */
    if (is_checking(other))
        return;

    /* Authentication failed (e.g. wrong password) -> shake + retry. Touch ID keeps
     * running if it still is; otherwise start over. Without a request no password was
     * rejected, so keep what the user is in the middle of typing. */
    if (had_request)
        clear_inputs(req);
    set_inputs_sensitive(req, TRUE);
    req->has_error_hint = true;
    trigger_shake(req);
    set_hint(req, "Try Again", "mac-hint-warn");

    if (req->password_expanded)
        focus_entry(active_input_widget(req));

    if (!other->session)
        start_polkit_session(req);
}

/* ---------- User Actions ---------- */

static void
submit_response(AuthRequest *req)
{
    if (req->finished || req->gained_auth)
        return;

    GtkEditable *ed = req->request_echo_on
                          ? GTK_EDITABLE(req->echo_entry)
                          : GTK_EDITABLE(req->pw_entry);
    const char *text = gtk_editable_get_text(ed);

    /* pam_unix never asks when there is no password, so an empty one is a stray Return.
     * Sending it would only burn a pam_faillock attempt. */
    if ((!text || !*text) && !req->request_echo_on) {
        trigger_shake(req);
        focus_entry(GTK_WIDGET(ed));
        return;
    }

    if (g_demo_mode) {
        show_success(req, "Authenticated");
        return;
    }

    if (!req->main.session && !req->typed.session)
        return;

    if (warn_if_locked(req)) {
        trigger_shake(req);
        clear_inputs(req);
        focus_entry(GTK_WIDGET(ed));
        return;
    }

    char *pw = g_strdup(text);
    clear_inputs(req);
    set_inputs_sensitive(req, FALSE);

    if (req->main.awaiting_request) {
        answer_request(&req->main, pw);
    } else if (req->typed.awaiting_request) {
        answer_request(&req->typed, pw);
    } else {
        secure_free_string(&req->pending_password);
        req->pending_password = pw;
        req->has_error_hint = false;
        set_hint(req, "Authenticating…", NULL);
        /* If pam_fprintd has not claimed the sensor yet, on_session_show_info() or
         * on_session_request() picks the password up as soon as PAM gets that far. */
        start_typed_session_if_needed(req);
    }
}

static void
on_primary_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    AuthRequest *req = user_data;
    if (!req->password_expanded) {
        expand_password_entry(req, false);
        warn_password_budget(req);
        return;
    }
    submit_response(req);
}

static void
on_entry_activate(GtkWidget *entry, gpointer user_data)
{
    (void)entry;
    submit_response((AuthRequest *)user_data);
}

static void
on_cancel_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    AuthRequest *req = user_data;
    if (req->gained_auth)
        return;
    auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                        "Authentication dialog was dismissed by the user");
}

static gboolean
on_window_close_request(GtkWindow *win, gpointer user_data)
{
    (void)win;
    AuthRequest *req = user_data;
    if (req->gained_auth)
        return TRUE;
    auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                        "Authentication dialog was dismissed by the user");
    return TRUE;
}

static gboolean
on_key_pressed(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
               GdkModifierType state, gpointer user_data)
{
    (void)ctrl;
    (void)keycode;
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth)
        return TRUE;

    if (keyval == GDK_KEY_Escape) {
        auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                            "Authentication dialog was dismissed by the user");
        return TRUE;
    }

    /* Auto-reveal password entry if user starts typing in compact Touch ID view */
    if (!req->password_expanded &&
        !(state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK))) {
        gunichar ch = gdk_keyval_to_unicode(keyval);
        if (ch >= 0x20 && g_unichar_isprint(ch)) {
            expand_password_entry(req, false);
            warn_password_budget(req);
            char buf[8] = {0};
            g_unichar_to_utf8(ch, buf);
            gtk_editable_set_text(GTK_EDITABLE(req->pw_entry), buf);
            explicit_bzero(buf, sizeof buf);
            gtk_editable_set_position(GTK_EDITABLE(req->pw_entry), -1);
            return TRUE;
        }
    }
    return FALSE;
}

static void
on_identity_selected(GObject *dropdown, GParamSpec *pspec, gpointer user_data)
{
    (void)pspec;
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth)
        return;

    guint idx = gtk_drop_down_get_selected(GTK_DROP_DOWN(dropdown));
    PolkitIdentity *id = g_list_nth_data(req->identities, idx);
    if (!id || id == req->selected_identity)
        return;

    req->selected_identity = id;
    req->has_error_hint = false;
    clear_inputs(req);
    set_inputs_sensitive(req, TRUE);
    set_icon_file(req, "touchid-scan.svg");
    set_hint(req, "Touch ID or enter your password to allow this.", NULL);
    start_polkit_session(req);
}

/* Back from the lock screen, which takes the focus away. pam_fprintd's turn ended meanwhile,
 * so PAM waits for a password and Touch ID would be dead for the rest of this dialog: start
 * over. Not when that costs an attempt (see helper_survives_cancel()) or typed text. */
static void
set_active(AuthRequest *req, bool active)
{
    if (!active) {
        req->lost_focus = true;
        return;
    }
    /* A dialog that opened under the lock screen gets the focus for the first time now. */
    if (!req->lost_focus && g_get_monotonic_time() - req->main.start_us < 2 * G_USEC_PER_SEC)
        return;
    req->lost_focus = false;
    if (g_demo_mode || req->finished || req->gained_auth || req->touchid_used_up ||
        !req->main.awaiting_request || req->main.echo_on ||
        req->typed.session || req->pending_password || helper_survives_cancel() ||
        *gtk_editable_get_text(GTK_EDITABLE(req->pw_entry)))
        return;
    req->has_error_hint = false;
    start_polkit_session(req);
}

static void
on_window_active(GObject *win, GParamSpec *pspec, gpointer user_data)
{
    (void)pspec;
    set_active(user_data, gtk_window_is_active(GTK_WINDOW(win)));
}

/* ---------- Dialog Construction ---------- */

static void
build_dialog(AuthRequest *req)
{
    apply_theme();

    GtkWidget *win = gtk_application_window_new(g_gtk_app);
    req->window = GTK_WINDOW(win);
    gtk_window_set_title(req->window, "Authentication Required");
    gtk_window_set_decorated(req->window, FALSE);
    gtk_window_set_resizable(req->window, FALSE);
    gtk_window_set_default_size(req->window, 260, -1);
    gtk_widget_add_css_class(win, "touchid-sheet");
    g_signal_connect(win, "close-request", G_CALLBACK(on_window_close_request), req);
    g_signal_connect(win, "notify::is-active", G_CALLBACK(on_window_active), req);

    GtkEventController *keys = gtk_event_controller_key_new();
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_key_pressed), req);
    gtk_widget_add_controller(win, keys);
    install_key_guard(req->window);

    GtkWidget *card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    req->card_box = card;
    gtk_widget_add_css_class(card, "mac-alert");
    gtk_widget_set_size_request(card, 260, -1);
    gtk_window_set_child(req->window, card);

    /* Official 66x66 SF Symbol Touch ID icon */
    GtkWidget *icon = gtk_image_new();
    req->icon_img = GTK_IMAGE(icon);
    gtk_image_set_pixel_size(req->icon_img, 66);
    gtk_widget_set_size_request(icon, 66, 66);
    gtk_widget_set_halign(icon, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(icon, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(card), icon);
    set_icon_file(req, "touchid-scan.svg");

    /* Bold centered title */
    g_autofree char *title_text =
        req->program ? g_strdup_printf("“%s” wants to make changes.", req->program)
                     : g_strdup("Authentication Required");
    GtkWidget *title = gtk_label_new(title_text);
    req->title_lbl = GTK_LABEL(title);
    gtk_widget_add_css_class(title, "mac-title");
    setup_sheet_label(req->title_lbl, 28, 3);
    gtk_box_append(GTK_BOX(card), title);

    /* Semibold centered Polkit action message */
    const char *msg = (req->message && *req->message)
                          ? req->message
                          : "Authentication is required to perform this action.";
    GtkWidget *desc = gtk_label_new(msg);
    req->desc_lbl = GTK_LABEL(desc);
    gtk_widget_add_css_class(desc, "mac-subtitle");
    setup_sheet_label(req->desc_lbl, 31, 12);
    /* The whole command line if it was cut off, and polkit's name for the action. */
    g_autofree char *tip = req->action_id ? g_strdup_printf("%s\n\n%s", msg, req->action_id)
                                          : g_strdup(msg);
    gtk_widget_set_tooltip_text(desc, tip);
    gtk_box_append(GTK_BOX(card), desc);

    /* Multi-identity selector (only shown if more than 1 admin identity is offered) */
    guint n_ids = g_list_length(req->identities);
    if (n_ids > 1) {
        g_autoptr(GtkStringList) model = gtk_string_list_new(NULL);
        guint selected_idx = 0;
        guint idx = 0;
        for (GList *l = req->identities; l != NULL; l = l->next, idx++) {
            PolkitIdentity *id = POLKIT_IDENTITY(l->data);
            g_autofree char *label = identity_display_name(id);
            gtk_string_list_append(model, label);
            if (id == req->selected_identity)
                selected_idx = idx;
        }
        GtkWidget *dd = gtk_drop_down_new(G_LIST_MODEL(g_object_ref(model)), NULL);
        req->user_dropdown = GTK_DROP_DOWN(dd);
        gtk_widget_add_css_class(dd, "mac-user-select");
        gtk_drop_down_set_selected(req->user_dropdown, selected_idx);
        g_signal_connect(dd, "notify::selected", G_CALLBACK(on_identity_selected), req);
        gtk_box_append(GTK_BOX(card), dd);
    }

    /* Subtle centered Touch ID / error caption */
    GtkWidget *hint = gtk_label_new("");
    req->hint_lbl = GTK_LABEL(hint);
    gtk_widget_add_css_class(hint, "mac-hint");
    setup_sheet_label(req->hint_lbl, 32, 0);
    gtk_box_append(GTK_BOX(card), hint);
    set_hint(req, "Touch ID or enter your password to allow this.", NULL);

    /* Password entry (hidden in compact Touch ID view until "Use Password…" or PAM request) */
    GtkWidget *pw = gtk_password_entry_new();
    req->pw_entry = GTK_PASSWORD_ENTRY(pw);
    gtk_password_entry_set_show_peek_icon(req->pw_entry, TRUE);
    gtk_widget_add_css_class(pw, "mac-entry");
    g_object_set(pw, "placeholder-text", "Password", NULL);
    g_signal_connect(pw, "activate", G_CALLBACK(on_entry_activate), req);
    gtk_widget_set_visible(pw, FALSE);
    gtk_box_append(GTK_BOX(card), pw);

    /* Echo-on text entry (only shown if PAM requests echo_on == TRUE) */
    GtkWidget *echo_ed = gtk_entry_new();
    req->echo_entry = GTK_ENTRY(echo_ed);
    gtk_widget_add_css_class(echo_ed, "mac-entry");
    gtk_entry_set_placeholder_text(req->echo_entry, "Response");
    g_signal_connect(echo_ed, "activate", G_CALLBACK(on_entry_activate), req);
    gtk_widget_set_visible(echo_ed, FALSE);
    gtk_box_append(GTK_BOX(card), echo_ed);

    /* Stacked full-width AppKit NSAlert buttons (6px gap) */
    GtkWidget *btns = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    gtk_widget_set_margin_top(btns, 14);
    gtk_box_append(GTK_BOX(card), btns);

    GtkWidget *primary = gtk_button_new_with_label("Use Password…");
    req->primary_btn = GTK_BUTTON(primary);
    gtk_widget_add_css_class(primary, "mac-primary");
    gtk_widget_set_hexpand(primary, TRUE);
    g_signal_connect(primary, "clicked", G_CALLBACK(on_primary_clicked), req);
    gtk_box_append(GTK_BOX(btns), primary);

    GtkWidget *cancel = gtk_button_new_with_label("Cancel");
    req->cancel_btn = GTK_BUTTON(cancel);
    gtk_widget_add_css_class(cancel, "mac-secondary");
    gtk_widget_set_hexpand(cancel, TRUE);
    g_signal_connect(cancel, "clicked", G_CALLBACK(on_cancel_clicked), req);
    gtk_box_append(GTK_BOX(btns), cancel);

    if (g_demo_mode && g_demo_expanded) {
        expand_password_entry(req, false);
        set_hint(req, "Enter your password to allow this.", NULL);
    }

    gtk_window_present(req->window);
    if (req->password_expanded)
        focus_entry(active_input_widget(req));
    else
        gtk_widget_grab_focus(GTK_WIDGET(req->primary_btn));
}

/* ---------- Request Lifecycle & Queueing ---------- */

static void
auth_request_free(AuthRequest *req)
{
    if (!req)
        return;
    g_free(req->action_id);
    g_free(req->message);
    g_free(req->program);
    g_free(req->cookie);
    g_list_free_full(req->identities, g_object_unref);
    secure_free_string(&req->pending_password);
    g_clear_object(&req->cancellable);
    g_free(req);
}

static void
auth_request_start(AuthRequest *req)
{
    if (req->finished)
        return;
    build_dialog(req);
    start_polkit_session(req);
}

static void
auth_request_finish(AuthRequest *req,
                    bool         gained,
                    PolkitError  err_code,
                    const char  *err_msg)
{
    if (req->finished)
        return;
    req->finished = true;

    if (req->success_delay_id) {
        g_source_remove(req->success_delay_id);
        req->success_delay_id = 0;
    }

    forget_why(req);
    teardown_session(&req->typed, true);
    teardown_session(&req->main, true);
    secure_free_string(&req->pending_password);

    if (req->cancellable && req->cancel_handler_id) {
        g_cancellable_disconnect(req->cancellable, req->cancel_handler_id);
        req->cancel_handler_id = 0;
    }

    if (req->window) {
        g_signal_handlers_disconnect_by_data(req->window, req);
        clear_inputs(req);
        gtk_window_destroy(req->window);
        req->window = NULL;
    }

    if (req->task) {
        GTask *task = req->task;
        req->task = NULL;
        if (gained) {
            g_task_return_boolean(task, TRUE);
        } else {
            g_task_return_new_error(task, POLKIT_ERROR, (gint)err_code, "%s",
                                    (err_msg && *err_msg) ? err_msg : "Authentication cancelled");
        }
        g_object_unref(task);
    }

    MacosPolkitListener *listener = req->listener;
    if (listener) {
        if (listener->active_req == req) {
            listener->active_req = NULL;
            AuthRequest *next = g_queue_pop_head(listener->pending_queue);
            if (next) {
                listener->active_req = next;
                auth_request_start(next);
            }
        } else {
            g_queue_remove(listener->pending_queue, req);
        }
    }

    auth_request_free(req);

    if (g_demo_mode && g_gtk_app) {
        g_print("Demo polkit result: %s\n", gained ? "AUTHENTICATED" : "CANCELLED");
        g_application_quit(G_APPLICATION(g_gtk_app));
    }
}

static void
on_cancellable_cancelled(GCancellable *cancellable, gpointer user_data)
{
    (void)cancellable;
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth)
        return;
    /* We are inside this cancellable's own "cancelled" emission: calling
     * g_cancellable_disconnect() now would deadlock (see GLib docs), so make
     * auth_request_finish() skip it. The signal never fires twice. */
    req->cancel_handler_id = 0;
    auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                        "Authentication was cancelled");
}

static PolkitIdentity *
pick_default_identity(GList *identities)
{
    uid_t my_uid = getuid();
    for (GList *l = identities; l != NULL; l = l->next) {
        PolkitIdentity *id = POLKIT_IDENTITY(l->data);
        if (POLKIT_IS_UNIX_USER(id) &&
            (uid_t)polkit_unix_user_get_uid(POLKIT_UNIX_USER(id)) == my_uid) {
            return id;
        }
    }
    return identities ? POLKIT_IDENTITY(identities->data) : NULL;
}

/* ---------- PolkitAgentListener Virtual Methods ---------- */

static void
macos_polkit_listener_initiate_authentication(PolkitAgentListener *listener,
                                              const gchar         *action_id,
                                              const gchar         *message,
                                              const gchar         *icon_name,
                                              PolkitDetails       *details,
                                              const gchar         *cookie,
                                              GList               *identities,
                                              GCancellable        *cancellable,
                                              GAsyncReadyCallback  callback,
                                              gpointer             user_data)
{
    (void)icon_name;

    MacosPolkitListener *self = MACOS_POLKIT_LISTENER(listener);
    GTask *task = g_task_new(self, cancellable, callback, user_data);

    if (cancellable && g_cancellable_is_cancelled(cancellable)) {
        g_task_return_new_error(task, POLKIT_ERROR, POLKIT_ERROR_CANCELLED,
                                "Authentication was cancelled");
        g_object_unref(task);
        return;
    }

    if (!identities || !cookie) {
        g_task_return_new_error(task, POLKIT_ERROR, POLKIT_ERROR_FAILED,
                                "No authentication identities provided");
        g_object_unref(task);
        return;
    }

    AuthRequest *req = g_new0(AuthRequest, 1);
    req->listener  = self;
    req->task      = task;
    req->action_id = g_strdup(action_id);
    req->message   = g_strdup(message);
    req->cookie    = g_strdup(cookie);
    /* Now, not when a queued dialog opens: the process may be gone by then. */
    const char *pid = details ? polkit_details_lookup(details, "polkit.subject-pid") : NULL;
    req->program   = pid ? asking_program(atoi(pid)) : NULL;

    for (GList *l = identities; l != NULL; l = l->next)
        req->identities = g_list_append(req->identities, g_object_ref(l->data));
    req->selected_identity = pick_default_identity(req->identities);

    if (cancellable) {
        req->cancellable = g_object_ref(cancellable);
        req->cancel_handler_id = g_cancellable_connect(
            cancellable, G_CALLBACK(on_cancellable_cancelled), req, NULL);
    }

    if (!self->active_req) {
        self->active_req = req;
        auth_request_start(req);
    } else {
        g_queue_push_tail(self->pending_queue, req);
    }
}

static gboolean
macos_polkit_listener_initiate_authentication_finish(PolkitAgentListener  *listener,
                                                     GAsyncResult         *res,
                                                     GError              **error)
{
    g_return_val_if_fail(MACOS_IS_POLKIT_LISTENER(listener), FALSE);
    g_return_val_if_fail(g_task_is_valid(res, listener), FALSE);
    return g_task_propagate_boolean(G_TASK(res), error);
}

/* Every running request holds a reference to the listener (through its GTask), so this
 * has to be called explicitly at shutdown; dispose alone would never see any. */
static void
macos_polkit_listener_cancel_all(MacosPolkitListener *self)
{
    AuthRequest *req;
    while ((req = g_queue_peek_tail(self->pending_queue)))
        auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                            "Authentication agent shutting down");
    if (self->active_req)
        auth_request_finish(self->active_req, false, POLKIT_ERROR_CANCELLED,
                            "Authentication agent shutting down");
}

static void
macos_polkit_listener_finalize(GObject *obj)
{
    MacosPolkitListener *self = MACOS_POLKIT_LISTENER(obj);
    g_clear_pointer(&self->pending_queue, g_queue_free);
    G_OBJECT_CLASS(macos_polkit_listener_parent_class)->finalize(obj);
}

static void
macos_polkit_listener_init(MacosPolkitListener *self)
{
    self->pending_queue = g_queue_new();
}

static void
macos_polkit_listener_class_init(MacosPolkitListenerClass *klass)
{
    GObjectClass *oc = G_OBJECT_CLASS(klass);
    oc->finalize = macos_polkit_listener_finalize;

    PolkitAgentListenerClass *lc = POLKIT_AGENT_LISTENER_CLASS(klass);
    lc->initiate_authentication        = macos_polkit_listener_initiate_authentication;
    lc->initiate_authentication_finish = macos_polkit_listener_initiate_authentication_finish;
}

/* ---------- Daemon Startup & Signal Handling ---------- */

static MacosPolkitListener *g_listener = NULL;
static gpointer             g_reg_handle = NULL;
static PolkitSubject       *g_subject = NULL;
static int                  g_exit_status = 0;

/* Nothing restarts this agent, and without one every polkit action fails. So keep trying
 * for a while if polkitd is not up yet or the previous agent has not gone away. */
static gboolean
try_register(gpointer user_data)
{
    static int attempts = 0;
    g_autoptr(GError) err = NULL;
    g_reg_handle = polkit_agent_listener_register(
        POLKIT_AGENT_LISTENER(g_listener),
        POLKIT_AGENT_REGISTER_FLAGS_NONE,
        g_subject,
        AGENT_OBJECT_PATH,
        NULL,
        &err);
    if (g_reg_handle)
        return G_SOURCE_REMOVE;

    bool give_up = ++attempts >= REGISTER_RETRIES;
    if (attempts == 1 || give_up)
        g_printerr("macos-polkit-agent: failed to register Polkit agent listener%s: %s\n",
                   give_up ? "" : ", retrying", err ? err->message : "unknown");
    if (!give_up)
        return G_SOURCE_CONTINUE;
    g_exit_status = 1;
    g_application_quit(G_APPLICATION(user_data));
    return G_SOURCE_REMOVE;
}

static gboolean
on_unix_signal(gpointer user_data)
{
    GApplication *app = G_APPLICATION(user_data);
    g_application_quit(app);
    return G_SOURCE_REMOVE;
}

static void
on_startup(GApplication *app, gpointer user_data)
{
    (void)user_data;
    g_gtk_app = GTK_APPLICATION(app);
    apply_theme();

    g_unix_signal_add(SIGINT,  on_unix_signal, app);
    g_unix_signal_add(SIGTERM, on_unix_signal, app);

    if (g_demo_mode) {
        g_application_hold(app);
        AuthRequest *demo = g_new0(AuthRequest, 1);
        demo->message = g_strdup(
            "Authentication is required to run '/usr/bin/pacman' as the super user.");
        auth_request_start(demo);
        return;
    }

    g_autoptr(GError) err = NULL;
    g_autoptr(PolkitSubject) session = polkit_unix_session_new_for_process_sync(
        getpid(), NULL, &err);
    if (!session) {
        const char *sid = g_getenv("XDG_SESSION_ID");
        if (sid && *sid) {
            g_clear_error(&err);
            session = polkit_unix_session_new(sid);
        }
    }
    if (!session) {
        g_printerr("macos-polkit-agent: failed to resolve current session: %s\n",
                   err ? err->message : "unknown");
        g_exit_status = 1;
        g_application_quit(app);
        return;
    }

    g_listener = g_object_new(MACOS_TYPE_POLKIT_LISTENER, NULL);
    g_subject = g_steal_pointer(&session);
    g_application_hold(app);
    if (try_register(app))
        g_timeout_add_seconds(2, try_register, app);
}

static void
on_shutdown(GApplication *app, gpointer user_data)
{
    (void)app; (void)user_data;
    if (g_listener)
        macos_polkit_listener_cancel_all(g_listener);
}

static void
on_activate(GApplication *app, gpointer user_data)
{
    (void)app;
    (void)user_data;
}

int
main(int argc, char **argv)
{
    signal(SIGPIPE, SIG_IGN); /* a helper that dies early must not take the agent along */
    disable_core_dumps();

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--demo") == 0) {
            g_demo_mode = true;
        } else if (strcmp(argv[i], "--demo-password") == 0) {
            g_demo_mode = true;
            g_demo_expanded = true;
        } else if (strcmp(argv[i], "--light") == 0) {
            g_force_light = true;
        }
    }

    g_autoptr(AdwApplication) app = adw_application_new(
        g_demo_mode ? APP_ID_DEMO : APP_ID,
        G_APPLICATION_NON_UNIQUE);
    g_signal_connect(app, "startup",  G_CALLBACK(on_startup),  NULL);
    g_signal_connect(app, "activate", G_CALLBACK(on_activate), NULL);
    g_signal_connect(app, "shutdown", G_CALLBACK(on_shutdown), NULL);

    int status = g_application_run(G_APPLICATION(app), 1, argv);

    if (g_reg_handle) {
        polkit_agent_listener_unregister(g_reg_handle);
        g_reg_handle = NULL;
    }
    g_clear_object(&g_listener);
    g_clear_object(&g_subject);
    g_clear_object(&g_css_provider);

    return g_exit_status != 0 ? g_exit_status : status;
}

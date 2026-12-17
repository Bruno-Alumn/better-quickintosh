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

#define APP_ID            "org.quickintosh.PolkitAgent"
#define APP_ID_DEMO       "org.quickintosh.PolkitAgentDemo"
#define AGENT_OBJECT_PATH "/org/freedesktop/PolicyKit1/AuthenticationAgent"
/* pam_faillock's default is deny=3; stopping at 2 keeps one typo in reserve so a
 * mistyped dialog never locks sudo, login and the lock screen for 10 minutes. */
#define MAX_PASSWORD_ATTEMPTS 2

/* ---------- Authentic macOS Dark & Light Aqua AppKit CSS ---------- */

static const char *CSS_DARK =
"window.touchid-sheet {\n"
"  background-color: transparent;\n"
"}\n"
".mac-alert {\n"
"  background-color: rgba(42, 42, 45, 0.80);\n"
"  border: 1px solid rgba(255, 255, 255, 0.20);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.10);\n"
"  border-radius: 12px;\n"
"  padding: 22px 16px 16px 16px;\n"
"}\n"
".mac-title {\n"
"  font-family: 'SF Pro Text', 'SF Pro Display', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 700;\n"
"  color: rgba(255, 255, 255, 0.96);\n"
"  margin-top: 10px;\n"
"}\n"
".mac-subtitle {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.8px;\n"
"  font-weight: 600;\n"
"  color: rgba(255, 255, 255, 0.88);\n"
"  margin-top: 4px;\n"
"}\n"
".mac-hint {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.5px;\n"
"  font-weight: 400;\n"
"  color: rgba(255, 255, 255, 0.62);\n"
"  margin-top: 10px;\n"
"}\n"
".mac-hint-warn {\n"
"  color: #FF6961;\n"
"  font-weight: 600;\n"
"}\n"
".mac-hint-ok {\n"
"  color: #30D158;\n"
"  font-weight: 600;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry,\n"
"window.touchid-sheet entry.mac-entry {\n"
"  background-color: rgba(255, 255, 255, 0.08);\n"
"  border: 1px solid rgba(255, 255, 255, 0.18);\n"
"  border-radius: 6px;\n"
"  color: #ffffff;\n"
"  min-height: 26px;\n"
"  padding: 0 6px;\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text,\n"
"window.touchid-sheet entry.mac-entry text {\n"
"  color: #ffffff;\n"
"  caret-color: #0A84FF;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text placeholder,\n"
"window.touchid-sheet entry.mac-entry text placeholder {\n"
"  color: rgba(255, 255, 255, 0.45);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:focus-within,\n"
"window.touchid-sheet entry.mac-entry:focus-within {\n"
"  border-color: #0A84FF;\n"
"  box-shadow: 0 0 0 2.5px rgba(10, 132, 255, 0.35);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:disabled,\n"
"window.touchid-sheet entry.mac-entry:disabled {\n"
"  opacity: 0.55;\n"
"}\n"
"window.touchid-sheet dropdown.mac-user-select {\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet dropdown.mac-user-select > button {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 12px;\n"
"  border-radius: 6px;\n"
"  min-height: 25px;\n"
"  padding: 1px 8px;\n"
"  background-color: rgba(255, 255, 255, 0.10);\n"
"  color: rgba(255, 255, 255, 0.90);\n"
"  border: 0.5px solid rgba(255, 255, 255, 0.14);\n"
"}\n"
"window.touchid-sheet button.mac-primary {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 500;\n"
"  border-radius: 6px;\n"
"  min-height: 27px;\n"
"  padding: 2px 12px;\n"
"  background-image: linear-gradient(180deg, #1E8FFF 0%, #007AFF 100%);\n"
"  background-color: #007AFF;\n"
"  color: #FFFFFF;\n"
"  border: 0.5px solid rgba(255, 255, 255, 0.14);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.22);\n"
"}\n"
"window.touchid-sheet button.mac-primary:hover {\n"
"  background-image: linear-gradient(180deg, #339BFF 0%, #0A84FF 100%);\n"
"}\n"
"window.touchid-sheet button.mac-primary:active {\n"
"  background-image: linear-gradient(180deg, #0071EB 0%, #0062CC 100%);\n"
"}\n"
"window.touchid-sheet button.mac-primary:disabled {\n"
"  opacity: 0.55;\n"
"}\n"
"window.touchid-sheet button.mac-secondary {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 400;\n"
"  border-radius: 6px;\n"
"  min-height: 27px;\n"
"  padding: 2px 12px;\n"
"  background-image: none;\n"
"  background-color: rgba(255, 255, 255, 0.16);\n"
"  color: rgba(255, 255, 255, 0.92);\n"
"  border: 0.5px solid rgba(255, 255, 255, 0.08);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:hover {\n"
"  background-color: rgba(255, 255, 255, 0.22);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:active {\n"
"  background-color: rgba(255, 255, 255, 0.11);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:disabled {\n"
"  opacity: 0.55;\n"
"}\n";

static const char *CSS_LIGHT =
"window.touchid-sheet {\n"
"  background-color: transparent;\n"
"}\n"
".mac-alert {\n"
"  background-color: rgba(236, 236, 238, 0.84);\n"
"  border: 1px solid rgba(0, 0, 0, 0.14);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.65);\n"
"  border-radius: 12px;\n"
"  padding: 22px 16px 16px 16px;\n"
"}\n"
".mac-title {\n"
"  font-family: 'SF Pro Text', 'SF Pro Display', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 700;\n"
"  color: rgba(0, 0, 0, 0.90);\n"
"  margin-top: 10px;\n"
"}\n"
".mac-subtitle {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.8px;\n"
"  font-weight: 600;\n"
"  color: rgba(0, 0, 0, 0.82);\n"
"  margin-top: 4px;\n"
"}\n"
".mac-hint {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.5px;\n"
"  font-weight: 400;\n"
"  color: rgba(0, 0, 0, 0.56);\n"
"  margin-top: 10px;\n"
"}\n"
".mac-hint-warn {\n"
"  color: #D70015;\n"
"  font-weight: 600;\n"
"}\n"
".mac-hint-ok {\n"
"  color: #1A8F36;\n"
"  font-weight: 600;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry,\n"
"window.touchid-sheet entry.mac-entry {\n"
"  background-color: rgba(255, 255, 255, 0.88);\n"
"  border: 1px solid rgba(0, 0, 0, 0.18);\n"
"  border-radius: 6px;\n"
"  color: #111111;\n"
"  min-height: 26px;\n"
"  padding: 0 6px;\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text,\n"
"window.touchid-sheet entry.mac-entry text {\n"
"  color: #111111;\n"
"  caret-color: #007AFF;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text placeholder,\n"
"window.touchid-sheet entry.mac-entry text placeholder {\n"
"  color: rgba(0, 0, 0, 0.42);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:focus-within,\n"
"window.touchid-sheet entry.mac-entry:focus-within {\n"
"  border-color: #007AFF;\n"
"  box-shadow: 0 0 0 2.5px rgba(0, 122, 255, 0.30);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:disabled,\n"
"window.touchid-sheet entry.mac-entry:disabled {\n"
"  opacity: 0.55;\n"
"}\n"
"window.touchid-sheet dropdown.mac-user-select {\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet dropdown.mac-user-select > button {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 12px;\n"
"  border-radius: 6px;\n"
"  min-height: 25px;\n"
"  padding: 1px 8px;\n"
"  background-color: rgba(255, 255, 255, 0.72);\n"
"  color: rgba(0, 0, 0, 0.86);\n"
"  border: 0.5px solid rgba(0, 0, 0, 0.14);\n"
"}\n"
"window.touchid-sheet button.mac-primary {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 500;\n"
"  border-radius: 6px;\n"
"  min-height: 27px;\n"
"  padding: 2px 12px;\n"
"  background-image: linear-gradient(180deg, #2594FF 0%, #007AFF 100%);\n"
"  background-color: #007AFF;\n"
"  color: #FFFFFF;\n"
"  border: 0.5px solid rgba(0, 88, 208, 0.45);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.28);\n"
"}\n"
"window.touchid-sheet button.mac-primary:hover {\n"
"  background-image: linear-gradient(180deg, #3BA0FF 0%, #0A84FF 100%);\n"
"}\n"
"window.touchid-sheet button.mac-primary:active {\n"
"  background-image: linear-gradient(180deg, #0071EB 0%, #0062CC 100%);\n"
"}\n"
"window.touchid-sheet button.mac-primary:disabled {\n"
"  opacity: 0.55;\n"
"}\n"
"window.touchid-sheet button.mac-secondary {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 13px;\n"
"  font-weight: 400;\n"
"  border-radius: 6px;\n"
"  min-height: 27px;\n"
"  padding: 2px 12px;\n"
"  background-image: none;\n"
"  background-color: rgba(0, 0, 0, 0.10);\n"
"  color: rgba(0, 0, 0, 0.86);\n"
"  border: 0.5px solid rgba(0, 0, 0, 0.08);\n"
"  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.35);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:hover {\n"
"  background-color: rgba(0, 0, 0, 0.15);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:active {\n"
"  background-color: rgba(0, 0, 0, 0.20);\n"
"}\n"
"window.touchid-sheet button.mac-secondary:disabled {\n"
"  opacity: 0.55;\n"
"}\n";

/* ---------- Global Application State ---------- */

static GtkApplication *g_gtk_app = NULL;
static GtkCssProvider *g_css_provider = NULL;
static bool g_demo_mode = false;
static bool g_demo_expanded = false;
static bool g_force_light = false;

/* ---------- Helpers ---------- */

static bool
is_light_mode(void)
{
    g_autofree char *cfg_path = g_build_filename(
        g_get_user_config_dir(), "quickintosh", "shell-config.json", NULL);
    g_autofree char *raw = NULL;
    if (!g_file_get_contents(cfg_path, &raw, NULL, NULL) || !raw)
        return false;
    return strstr(raw, "\"mode\": \"light\"") != NULL ||
           strstr(raw, "\"mode\":\"light\"") != NULL;
}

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

static char *
get_icon_path(const char *filename)
{
    return g_build_filename(g_get_user_data_dir(), "quickintosh", "icons", filename, NULL);
}

static void
secure_free_string(char **ptr)
{
    if (ptr && *ptr) {
        size_t n = strlen(*ptr);
        if (n > 0)
            explicit_bzero(*ptr, n);
        g_free(*ptr);
        *ptr = NULL;
    }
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

struct _AuthRequest {
    MacosPolkitListener *listener;
    GTask               *task;
    GCancellable        *cancellable;
    gulong               cancel_handler_id;

    char                *action_id;
    char                *message;
    char                *cookie;
    GList               *identities;        /* element-type PolkitIdentity* */
    PolkitIdentity      *selected_identity; /* borrowed from identities */

    PolkitAgentSession  *session;
    bool                 active;
    bool                 finished;
    bool                 gained_auth;
    bool                 awaiting_request;
    bool                 request_echo_on;
    bool                 touchid_active;
    bool                 password_expanded;
    bool                 has_error_hint;
    bool                 received_any_request;
    gint64               session_start_us;
    int                  rapid_fail_count;
    int                  failed_attempts;   /* wrong-password count for this dialog */
    char                *pending_password;

    guint                success_delay_id;
    guint                shake_source_id;
    int                  shake_step;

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

static gboolean
on_shake_tick(gpointer user_data)
{
    AuthRequest *req = user_data;
    static const int offsets[] = { -8, 8, -6, 6, -3, 3, 0 };
    if (!req->icon_img || req->shake_step >= (int)(sizeof(offsets) / sizeof(offsets[0]))) {
        if (req->icon_img) {
            gtk_widget_set_margin_start(GTK_WIDGET(req->icon_img), 0);
            gtk_widget_set_margin_end(GTK_WIDGET(req->icon_img), 0);
        }
        req->shake_source_id = 0;
        return G_SOURCE_REMOVE;
    }
    int dx = offsets[req->shake_step++];
    gtk_widget_set_margin_start(GTK_WIDGET(req->icon_img), dx > 0 ? dx * 2 : 0);
    gtk_widget_set_margin_end(GTK_WIDGET(req->icon_img), dx < 0 ? (-dx) * 2 : 0);
    return G_SOURCE_CONTINUE;
}

static void
trigger_shake(AuthRequest *req)
{
    if (req->shake_source_id) {
        g_source_remove(req->shake_source_id);
        req->shake_source_id = 0;
    }
    req->shake_step = 0;
    req->shake_source_id = g_timeout_add(38, on_shake_tick, req);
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
    gtk_widget_grab_focus(active_input_widget(req));
}

/* ---------- PolkitAgentSession Lifecycle ---------- */

static void
teardown_session(AuthRequest *req, bool cancel)
{
    if (!req->session)
        return;

    PolkitAgentSession *sess = req->session;
    req->session = NULL;
    req->awaiting_request = false;
    req->touchid_active = false;

    g_signal_handlers_disconnect_by_data(sess, req);
    if (cancel)
        polkit_agent_session_cancel(sess);
    g_object_unref(sess);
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
on_session_show_info(PolkitAgentSession *session,
                     const gchar        *text,
                     gpointer            user_data)
{
    (void)session;
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth)
        return;

    if (str_contains_ci(text, "finger") ||
        str_contains_ci(text, "touch") ||
        str_contains_ci(text, "swipe")) {
        req->touchid_active = true;
        set_icon_file(req, "touchid-scan.svg");
        if (!req->has_error_hint && !req->pending_password)
            set_hint(req, "Touch ID or enter your password to allow this.", NULL);
    } else if (text && *text && !req->pending_password) {
        set_hint(req, text, NULL);
    }
}

static void
on_session_show_error(PolkitAgentSession *session,
                      const gchar        *text,
                      gpointer            user_data)
{
    (void)session;
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth)
        return;

    req->has_error_hint = true;
    trigger_shake(req);

    if (str_contains_ci(text, "match") ||
        str_contains_ci(text, "verification failed") ||
        str_contains_ci(text, "authentication failure")) {
        set_hint(req, "Try Again", "mac-hint-warn");
    } else if (str_contains_ci(text, "retry") ||
               str_contains_ci(text, "short") ||
               str_contains_ci(text, "center") ||
               str_contains_ci(text, "remove")) {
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
    AuthRequest *req = user_data;
    if (req->finished || req->gained_auth || session != req->session)
        return;

    req->awaiting_request = true;
    req->received_any_request = true;
    req->touchid_active = false;
    req->request_echo_on = echo_on ? true : false;

    /* If user already submitted password while pam_fprintd was winding down, send now */
    if (req->pending_password) {
        char *pw = req->pending_password;
        req->pending_password = NULL;
        req->awaiting_request = false;
        req->has_error_hint = false;
        set_hint(req, "Authenticating…", NULL);
        polkit_agent_session_response(session, pw);
        secure_free_string(&pw);
        return;
    }

    g_autofree char *ph = clean_prompt_placeholder(request);
    if (echo_on)
        gtk_entry_set_placeholder_text(req->echo_entry, ph);
    else
        g_object_set(req->pw_entry, "placeholder-text", ph, NULL);

    expand_password_entry(req, echo_on ? true : false);
    if (!req->has_error_hint)
        set_hint(req, "Enter your password to allow this.", NULL);
}

static void
on_session_completed(PolkitAgentSession *session,
                     gboolean            gained_authorization,
                     gpointer            user_data)
{
    AuthRequest *req = user_data;
    if (req->finished || session != req->session)
        return;

    bool via_touchid = req->touchid_active;
    gint64 elapsed_us = g_get_monotonic_time() - req->session_start_us;
    bool had_request = req->received_any_request;

    teardown_session(req, false);
    secure_free_string(&req->pending_password);

    if (gained_authorization) {
        req->gained_auth = true;
        if (req->cancellable && req->cancel_handler_id) {
            g_cancellable_disconnect(req->cancellable, req->cancel_handler_id);
            req->cancel_handler_id = 0;
        }
        set_inputs_sensitive(req, FALSE);
        if (req->cancel_btn)
            gtk_widget_set_sensitive(GTK_WIDGET(req->cancel_btn), FALSE);

        set_icon_file(req, "touchid-ok.svg");
        set_hint(req, via_touchid ? "Touch ID Verified" : "Authenticated", "mac-hint-ok");
        req->success_delay_id = g_timeout_add(140, on_success_delay_done, req);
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
     * each failed session counts against sudo/login/hyprlock as well. */
    if (had_request && ++req->failed_attempts >= MAX_PASSWORD_ATTEMPTS) {
        auth_request_finish(req, false, POLKIT_ERROR_FAILED,
                            "Too many failed attempts");
        return;
    }

    /* Authentication failed (e.g. wrong password) -> shake + retry fresh session */
    clear_inputs(req);
    set_inputs_sensitive(req, TRUE);
    req->has_error_hint = true;
    trigger_shake(req);
    set_hint(req, "Try Again", "mac-hint-warn");

    if (req->password_expanded)
        gtk_widget_grab_focus(active_input_widget(req));

    start_polkit_session(req);
}

static void
start_polkit_session(AuthRequest *req)
{
    teardown_session(req, true);
    secure_free_string(&req->pending_password);

    if (g_demo_mode)
        return;

    if (!req->selected_identity || !req->cookie) {
        auth_request_finish(req, false, POLKIT_ERROR_FAILED,
                            "Missing identity or cookie");
        return;
    }

    req->awaiting_request = false;
    req->received_any_request = false;
    req->session_start_us = g_get_monotonic_time();

    req->session = polkit_agent_session_new(req->selected_identity, req->cookie);
    g_signal_connect(req->session, "request",    G_CALLBACK(on_session_request),    req);
    g_signal_connect(req->session, "show-info",  G_CALLBACK(on_session_show_info),  req);
    g_signal_connect(req->session, "show-error", G_CALLBACK(on_session_show_error), req);
    g_signal_connect(req->session, "completed",  G_CALLBACK(on_session_completed),  req);

    polkit_agent_session_initiate(req->session);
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

    if (g_demo_mode) {
        if (!text || !*text) {
            trigger_shake(req);
            set_hint(req, "Try Again", "mac-hint-warn");
            gtk_widget_grab_focus(GTK_WIDGET(ed));
            return;
        }
        req->gained_auth = true;
        set_inputs_sensitive(req, FALSE);
        if (req->cancel_btn)
            gtk_widget_set_sensitive(GTK_WIDGET(req->cancel_btn), FALSE);
        set_icon_file(req, "touchid-ok.svg");
        set_hint(req, "Authenticated", "mac-hint-ok");
        req->success_delay_id = g_timeout_add(140, on_success_delay_done, req);
        return;
    }

    if (!req->session)
        return;

    char *pw = g_strdup(text ? text : "");
    clear_inputs(req);
    set_inputs_sensitive(req, FALSE);

    if (req->awaiting_request) {
        req->awaiting_request = false;
        req->has_error_hint = false;
        set_hint(req, "Authenticating…", NULL);
        polkit_agent_session_response(req->session, pw);
        secure_free_string(&pw);
    } else {
        /* pam_fprintd is still waiting for sensor/timeout; queue for instant submission on request */
        secure_free_string(&req->pending_password);
        req->pending_password = pw;
        set_hint(req, "Waiting for password prompt…", NULL);
    }
}

static void
on_primary_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    AuthRequest *req = user_data;
    if (!req->password_expanded) {
        expand_password_entry(req, false);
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
            char buf[8] = {0};
            g_unichar_to_utf8(ch, buf);
            gtk_editable_set_text(GTK_EDITABLE(req->pw_entry), buf);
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

    GtkEventController *keys = gtk_event_controller_key_new();
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_key_pressed), req);
    gtk_widget_add_controller(win, keys);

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
    GtkWidget *title = gtk_label_new("Authentication Required");
    req->title_lbl = GTK_LABEL(title);
    gtk_widget_add_css_class(title, "mac-title");
    gtk_label_set_wrap(req->title_lbl, TRUE);
    gtk_label_set_max_width_chars(req->title_lbl, 28);
    gtk_label_set_justify(req->title_lbl, GTK_JUSTIFY_CENTER);
    gtk_box_append(GTK_BOX(card), title);

    /* Semibold centered Polkit action message */
    const char *msg = (req->message && *req->message)
                          ? req->message
                          : "Authentication is required to perform this action.";
    GtkWidget *desc = gtk_label_new(msg);
    req->desc_lbl = GTK_LABEL(desc);
    gtk_widget_add_css_class(desc, "mac-subtitle");
    gtk_label_set_wrap(req->desc_lbl, TRUE);
    gtk_label_set_max_width_chars(req->desc_lbl, 31);
    gtk_label_set_justify(req->desc_lbl, GTK_JUSTIFY_CENTER);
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
    gtk_label_set_wrap(req->hint_lbl, TRUE);
    gtk_label_set_max_width_chars(req->hint_lbl, 32);
    gtk_label_set_justify(req->hint_lbl, GTK_JUSTIFY_CENTER);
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
        gtk_widget_grab_focus(active_input_widget(req));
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
    req->active = true;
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
    if (req->shake_source_id) {
        g_source_remove(req->shake_source_id);
        req->shake_source_id = 0;
    }

    teardown_session(req, !gained);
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
    (void)details;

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

static void
macos_polkit_listener_dispose(GObject *obj)
{
    MacosPolkitListener *self = MACOS_POLKIT_LISTENER(obj);

    if (self->pending_queue) {
        while (!g_queue_is_empty(self->pending_queue)) {
            AuthRequest *req = g_queue_peek_head(self->pending_queue);
            auth_request_finish(req, false, POLKIT_ERROR_CANCELLED,
                                "Authentication agent shutting down");
        }
    }
    if (self->active_req) {
        auth_request_finish(self->active_req, false, POLKIT_ERROR_CANCELLED,
                            "Authentication agent shutting down");
    }

    G_OBJECT_CLASS(macos_polkit_listener_parent_class)->dispose(obj);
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
    oc->dispose  = macos_polkit_listener_dispose;
    oc->finalize = macos_polkit_listener_finalize;

    PolkitAgentListenerClass *lc = POLKIT_AGENT_LISTENER_CLASS(klass);
    lc->initiate_authentication        = macos_polkit_listener_initiate_authentication;
    lc->initiate_authentication_finish = macos_polkit_listener_initiate_authentication_finish;
}

/* ---------- Daemon Startup & Signal Handling ---------- */

static MacosPolkitListener *g_listener = NULL;
static gpointer             g_reg_handle = NULL;
static int                  g_exit_status = 0;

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
    g_reg_handle = polkit_agent_listener_register(
        POLKIT_AGENT_LISTENER(g_listener),
        POLKIT_AGENT_REGISTER_FLAGS_NONE,
        session,
        AGENT_OBJECT_PATH,
        NULL,
        &err);
    if (!g_reg_handle) {
        g_printerr("macos-polkit-agent: failed to register Polkit agent listener: %s\n",
                   err ? err->message : "unknown");
        g_clear_object(&g_listener);
        g_exit_status = 1;
        g_application_quit(app);
        return;
    }

    g_application_hold(app);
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

    int status = g_application_run(G_APPLICATION(app), 1, argv);

    if (g_reg_handle) {
        polkit_agent_listener_unregister(g_reg_handle);
        g_reg_handle = NULL;
    }
    g_clear_object(&g_listener);
    g_clear_object(&g_css_provider);

    return g_exit_status != 0 ? g_exit_status : status;
}

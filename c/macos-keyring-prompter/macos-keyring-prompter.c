/*
 * macos-keyring-prompter — Authentic macOS LocalAuthentication / Touch ID
 * org.gnome.keyring.SystemPrompter implementation (gcr-4 + gtk4 + libadwaita).
 *
 * Uses the official Apple SF Symbol touchid.svg + macOS Keychain badge,
 * exact macOS NSAlert vertical proportions (260px, 12px radius, AppKit gradient
 * stacked buttons), Light/Dark mode sync from Quickintosh shell-config.json,
 * horizontal macOS shake on Touch ID mismatch, and systemd-creds --user sealing.
 */

#define _GNU_SOURCE
#define GCR_API_SUBJECT_TO_CHANGE
#include <adwaita.h>
#include <gcr/gcr.h>
#include <gio/gio.h>
#include <gtk/gtk.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#define APP_ID            "org.quickintosh.KeyringPrompter"
#define CRED_NAME         "touchid-keyring"
#define IDLE_QUIT_SECONDS 15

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
"window.touchid-sheet passwordentry.mac-entry {\n"
"  background-color: rgba(255, 255, 255, 0.08);\n"
"  border: 1px solid rgba(255, 255, 255, 0.18);\n"
"  border-radius: 6px;\n"
"  color: #ffffff;\n"
"  min-height: 26px;\n"
"  padding: 0 6px;\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text {\n"
"  color: #ffffff;\n"
"  caret-color: #0A84FF;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text placeholder {\n"
"  color: rgba(255, 255, 255, 0.45);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:focus-within {\n"
"  border-color: #0A84FF;\n"
"  box-shadow: 0 0 0 2.5px rgba(10, 132, 255, 0.35);\n"
"}\n"
"window.touchid-sheet checkbutton.mac-check {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.5px;\n"
"  color: rgba(255, 255, 255, 0.78);\n"
"  margin-top: 4px;\n"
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
"window.touchid-sheet passwordentry.mac-entry {\n"
"  background-color: rgba(255, 255, 255, 0.88);\n"
"  border: 1px solid rgba(0, 0, 0, 0.18);\n"
"  border-radius: 6px;\n"
"  color: #111111;\n"
"  min-height: 26px;\n"
"  padding: 0 6px;\n"
"  margin-top: 8px;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text {\n"
"  color: #111111;\n"
"  caret-color: #007AFF;\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry text placeholder {\n"
"  color: rgba(0, 0, 0, 0.42);\n"
"}\n"
"window.touchid-sheet passwordentry.mac-entry:focus-within {\n"
"  border-color: #007AFF;\n"
"  box-shadow: 0 0 0 2.5px rgba(0, 122, 255, 0.30);\n"
"}\n"
"window.touchid-sheet checkbutton.mac-check {\n"
"  font-family: 'SF Pro Text', 'Inter', sans-serif;\n"
"  font-size: 11.5px;\n"
"  color: rgba(0, 0, 0, 0.76);\n"
"  margin-top: 4px;\n"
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
"}\n";

/* ---------- Theme & Credential Sealing Helpers ---------- */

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

static char *
get_icon_path(const char *filename)
{
    return g_build_filename(g_get_user_data_dir(), "quickintosh", "icons", filename, NULL);
}

static char *
get_cred_path(void)
{
    return g_build_filename(g_get_user_data_dir(), "quickintosh", "touchid-keyring.cred", NULL);
}

static bool
cred_file_exists(void)
{
    g_autofree char *path = get_cred_path();
    struct stat st;
    return stat(path, &st) == 0 && st.st_size > 0;
}

static void
cred_file_delete(void)
{
    g_autofree char *path = get_cred_path();
    unlink(path);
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

/* True if `password` is this user's login (PAM/shadow) password.
 *
 * The sealed credential can be decrypted by any process running as this user
 * (`systemd-creds --user decrypt` needs no fingerprint). That is acceptable for
 * a keyring-only password -- such a process can already read the unlocked
 * keyring over D-Bus -- but not for the login password, which also unlocks
 * sudo. So we refuse to store the login password. unix_chkpwd is the setgid
 * shadow helper PAM itself uses; it only verifies the calling user. */
static bool
is_login_password(const char *password)
{
    if (!password || !*password)
        return false;
    const char *user = g_get_user_name();
    g_autoptr(GError) err = NULL;
    g_autoptr(GSubprocess) proc = g_subprocess_new(
        G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDOUT_SILENCE |
            G_SUBPROCESS_FLAGS_STDERR_SILENCE,
        &err, "/usr/bin/unix_chkpwd", user, "nullok", NULL);
    if (!proc)
        return true; /* cannot tell: fail closed (don't store) */
    /* unix_chkpwd reads a NUL-terminated password from stdin */
    g_autoptr(GBytes) in = g_bytes_new(password, strlen(password) + 1);
    if (!g_subprocess_communicate(proc, in, NULL, NULL, NULL, &err))
        return true;
    return g_subprocess_get_if_exited(proc) && g_subprocess_get_exit_status(proc) == 0;
}

static bool
cred_seal_password(const char *password)
{
    if (!password || !*password)
        return false;
    if (is_login_password(password)) {
        g_message("not pairing Touch ID: keyring password equals the login password");
        return false;
    }

    g_autofree char *path = get_cred_path();
    g_autofree char *dir = g_path_get_dirname(path);
    g_mkdir_with_parents(dir, 0700);
    g_autofree char *tmp = g_strconcat(path, ".tmp", NULL);

    g_autoptr(GError) err = NULL;
    g_autoptr(GSubprocess) proc = g_subprocess_new(
        G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDERR_PIPE,
        &err,
        "/usr/bin/systemd-creds", "--user", "encrypt",
        "--name=" CRED_NAME, "-", tmp, NULL);
    if (!proc)
        return false;

    g_autoptr(GBytes) in_bytes = g_bytes_new(password, strlen(password));
    g_autoptr(GBytes) out_stderr = NULL;
    if (!g_subprocess_communicate(proc, in_bytes, NULL, NULL, &out_stderr, &err) ||
        !g_subprocess_get_successful(proc)) {
        unlink(tmp);
        return false;
    }

    chmod(tmp, 0600);
    if (rename(tmp, path) != 0) {
        unlink(tmp);
        return false;
    }
    chmod(path, 0600);
    return true;
}

static char *
cred_unseal_password(void)
{
    g_autofree char *path = get_cred_path();
    g_autoptr(GError) err = NULL;
    g_autoptr(GSubprocess) proc = g_subprocess_new(
        G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_PIPE,
        &err,
        "/usr/bin/systemd-creds", "--user", "decrypt",
        "--name=" CRED_NAME, path, "-", NULL);
    if (!proc)
        return NULL;

    g_autoptr(GBytes) out_stdout = NULL;
    g_autoptr(GBytes) out_stderr = NULL;
    if (!g_subprocess_communicate(proc, NULL, NULL, &out_stdout, &out_stderr, &err) ||
        !g_subprocess_get_successful(proc) || !out_stdout)
        return NULL;

    gsize len = 0;
    const char *raw = g_bytes_get_data(out_stdout, &len);
    if (!raw || len == 0)
        return NULL;

    return g_strndup(raw, len);
}

static bool
str_contains_ci(const char *haystack, const char *needle)
{
    if (!haystack || !needle)
        return false;
    return strcasestr(haystack, needle) != NULL;
}

/* ---------- Custom GcrPrompt GObject ---------- */

#define MACOS_TYPE_PROMPT (macos_prompt_get_type())
G_DECLARE_FINAL_TYPE(MacosPrompt, macos_prompt, MACOS, PROMPT, GObject)

enum {
    PROP_0,
    PROP_TITLE,
    PROP_MESSAGE,
    PROP_DESCRIPTION,
    PROP_WARNING,
    PROP_PASSWORD_NEW,
    PROP_PASSWORD_STRENGTH,
    PROP_CHOICE_LABEL,
    PROP_CHOICE_CHOSEN,
    PROP_CALLER_WINDOW,
    PROP_CONTINUE_LABEL,
    PROP_CANCEL_LABEL,
    N_PROPS
};

struct _MacosPrompt {
    GObject parent_instance;

    /* GcrPrompt properties */
    char    *title;
    char    *message;
    char    *description;
    char    *warning;
    gboolean password_new;
    int      password_strength;
    char    *choice_label;
    gboolean choice_chosen;
    char    *caller_window;
    char    *continue_label;
    char    *cancel_label;

    /* Active async operation */
    GTask          *active_task;
    bool            is_password_mode;
    bool            password_expanded;
    GCancellable   *cancellable;
    gulong          cancel_handler_id;
    char           *result_password;
    GcrPromptReply  result_reply;

    /* Touch ID state */
    GSubprocess      *fprint_proc;
    GDataInputStream *fprint_stream;
    GCancellable     *fprint_cancel;
    guint             match_delay_id;
    guint             shake_source_id;
    int               shake_step;
    bool              touchid_eligible;
    bool              used_touchid;
    char             *pending_seal_pw;

    /* GTK4 UI widgets */
    GtkWindow        *window;
    GtkWidget        *card_box;
    GtkImage         *icon_img;
    GtkLabel         *title_lbl;
    GtkLabel         *desc_lbl;
    GtkLabel         *hint_lbl;
    GtkPasswordEntry *pw_entry;
    GtkPasswordEntry *pw_confirm;
    GtkCheckButton   *choice_check;
    GtkCheckButton   *enroll_check;
    GtkButton        *primary_btn;
    GtkButton        *cancel_btn;
};

static GtkApplication *g_gtk_app = NULL;
static bool g_demo_mode = false;
static bool g_demo_expanded = false;
static bool g_force_light = false;

static void macos_prompt_iface_init(GcrPromptInterface *iface);

G_DEFINE_TYPE_WITH_CODE(MacosPrompt, macos_prompt, G_TYPE_OBJECT,
                        G_IMPLEMENT_INTERFACE(GCR_TYPE_PROMPT, macos_prompt_iface_init))

static void stop_fprint(MacosPrompt *self);
static void start_fprint(MacosPrompt *self);
static void finish_active_task(MacosPrompt *self, bool ok, const char *password, GcrPromptReply reply);
static void expand_password_entry(MacosPrompt *self, bool show_enroll);

static bool
is_keyring_unlock_prompt(MacosPrompt *self)
{
    if (self->password_new)
        return false;
    return str_contains_ci(self->description, "keyring") ||
           str_contains_ci(self->message, "keyring") ||
           str_contains_ci(self->title, "keyring");
}

static void
set_icon_file(MacosPrompt *self, const char *filename)
{
    if (!self->icon_img || !filename)
        return;
    g_autofree char *path = get_icon_path(filename);
    g_autoptr(GError) err = NULL;
    g_autoptr(GdkTexture) tex = gdk_texture_new_from_filename(path, &err);
    if (tex)
        gtk_image_set_from_paintable(self->icon_img, GDK_PAINTABLE(tex));
}

static void
set_hint(MacosPrompt *self, const char *text, const char *css_class)
{
    if (!self->hint_lbl)
        return;
    gtk_widget_remove_css_class(GTK_WIDGET(self->hint_lbl), "mac-hint-warn");
    gtk_widget_remove_css_class(GTK_WIDGET(self->hint_lbl), "mac-hint-ok");
    if (css_class && *css_class)
        gtk_widget_add_css_class(GTK_WIDGET(self->hint_lbl), css_class);
    if (text && *text) {
        gtk_label_set_text(self->hint_lbl, text);
        gtk_widget_set_visible(GTK_WIDGET(self->hint_lbl), TRUE);
    } else {
        gtk_widget_set_visible(GTK_WIDGET(self->hint_lbl), FALSE);
    }
}

/* Authentic macOS horizontal shake animation on failed Touch ID / wrong password */
static gboolean
on_shake_tick(gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    static const int offsets[] = { -8, 8, -6, 6, -3, 3, 0 };
    if (!self->icon_img || self->shake_step >= (int)(sizeof(offsets) / sizeof(offsets[0]))) {
        if (self->icon_img) {
            gtk_widget_set_margin_start(GTK_WIDGET(self->icon_img), 0);
            gtk_widget_set_margin_end(GTK_WIDGET(self->icon_img), 0);
        }
        self->shake_source_id = 0;
        return G_SOURCE_REMOVE;
    }
    int dx = offsets[self->shake_step++];
    gtk_widget_set_margin_start(GTK_WIDGET(self->icon_img), dx > 0 ? dx * 2 : 0);
    gtk_widget_set_margin_end(GTK_WIDGET(self->icon_img), dx < 0 ? (-dx) * 2 : 0);
    return G_SOURCE_CONTINUE;
}

static void
trigger_shake(MacosPrompt *self)
{
    if (self->shake_source_id) {
        g_source_remove(self->shake_source_id);
        self->shake_source_id = 0;
    }
    self->shake_step = 0;
    self->shake_source_id = g_timeout_add(38, on_shake_tick, self);
}

static void
stop_fprint(MacosPrompt *self)
{
    if (self->match_delay_id) {
        g_source_remove(self->match_delay_id);
        self->match_delay_id = 0;
    }
    if (self->shake_source_id) {
        g_source_remove(self->shake_source_id);
        self->shake_source_id = 0;
    }
    if (self->fprint_cancel) {
        g_cancellable_cancel(self->fprint_cancel);
        g_clear_object(&self->fprint_cancel);
    }
    g_clear_object(&self->fprint_stream);
    if (self->fprint_proc) {
        g_subprocess_send_signal(self->fprint_proc, SIGTERM);
        g_subprocess_force_exit(self->fprint_proc);
        g_clear_object(&self->fprint_proc);
    }
}

static gboolean
on_touchid_complete_delay(gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    self->match_delay_id = 0;

    if (!self->active_task)
        return G_SOURCE_REMOVE;

    if (g_demo_mode) {
        finish_active_task(self, true, "demo-ok", GCR_PROMPT_REPLY_CONTINUE);
        return G_SOURCE_REMOVE;
    }

    char *pw = cred_unseal_password();
    if (!pw) {
        /* Keep the file: a transient systemd-creds failure must not unpair. */
        expand_password_entry(self, false);
        set_hint(self, "Touch ID unavailable. Enter your keyring password.", "mac-hint-warn");
        return G_SOURCE_REMOVE;
    }
    if (is_login_password(pw)) {
        /* Legacy pairing that stored the login password: drop it. */
        secure_free_string(&pw);
        cred_file_delete();
        expand_password_entry(self, false);
        set_hint(self, "Touch ID needs a keyring password different from your login password.",
                 "mac-hint-warn");
        return G_SOURCE_REMOVE;
    }

    self->used_touchid = true;
    finish_active_task(self, true, pw, GCR_PROMPT_REPLY_CONTINUE);
    secure_free_string(&pw);
    return G_SOURCE_REMOVE;
}

static void read_next_fprint_line(MacosPrompt *self);

static void on_fprint_line_impl(MacosPrompt *self, GObject *source, GAsyncResult *res);

/* read_next_fprint_line() hands us a strong ref so `self` stays valid even if
 * the prompt is disposed while a read is pending (cancelled reads still call
 * back). Drop it after handling. */
static void
on_fprint_line(GObject *source, GAsyncResult *res, gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    on_fprint_line_impl(self, source, res);
    g_object_unref(self);
}

static void
on_fprint_line_impl(MacosPrompt *self, GObject *source, GAsyncResult *res)
{
    g_autoptr(GError) err = NULL;
    gsize len = 0;
    g_autofree char *line = g_data_input_stream_read_line_finish_utf8(
        G_DATA_INPUT_STREAM(source), res, &len, &err);

    if (err)
        return;

    if (!line) {
        g_clear_object(&self->fprint_stream);
        g_clear_object(&self->fprint_proc);
        if (self->active_task && !self->match_delay_id) {
            expand_password_entry(self, false);
            set_hint(self, "Touch ID requires your password.", "mac-hint-warn");
        }
        return;
    }

    if (strstr(line, "AlreadyInUse") || strstr(line, "ClaimDevice")) {
        /* Previous caller is still releasing the Synaptics sensor; wait briefly */
        read_next_fprint_line(self);
        return;
    }

    if (strstr(line, "verify-match")) {
        stop_fprint(self);
        set_icon_file(self, "touchid-ok.svg");
        set_hint(self, "Touch ID Verified", "mac-hint-ok");
        self->match_delay_id = g_timeout_add(160, on_touchid_complete_delay, self);
        return;
    } else if (strstr(line, "verify-no-match")) {
        trigger_shake(self);
        set_hint(self, "Try Again", "mac-hint-warn");
    } else if (strstr(line, "verify-retry-scan") ||
               strstr(line, "verify-finger-not-centered") ||
               strstr(line, "verify-swipe-too-short") ||
               strstr(line, "verify-remove-and-retry")) {
        set_hint(self, "Place finger firmly on Touch ID.", "mac-hint-warn");
    } else if (strstr(line, "verify-disconnected") || strstr(line, "verify-unknown-error")) {
        expand_password_entry(self, false);
        set_hint(self, "Touch ID unavailable. Enter your password.", "mac-hint-warn");
    }

    read_next_fprint_line(self);
}

static void
read_next_fprint_line(MacosPrompt *self)
{
    if (!self->fprint_stream || !self->fprint_cancel)
        return;
    g_data_input_stream_read_line_async(self->fprint_stream,
                                        G_PRIORITY_DEFAULT,
                                        self->fprint_cancel,
                                        on_fprint_line,
                                        g_object_ref(self));
}

static void
start_fprint(MacosPrompt *self)
{
    stop_fprint(self);

    g_autoptr(GError) err = NULL;
    self->fprint_proc = g_subprocess_new(
        G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_MERGE,
        &err,
        "/usr/bin/fprintd-verify", NULL);
    if (!self->fprint_proc) {
        expand_password_entry(self, false);
        set_hint(self, "Enter your password to allow this.", NULL);
        return;
    }

    GInputStream *stdout_pipe = g_subprocess_get_stdout_pipe(self->fprint_proc);
    self->fprint_stream = g_data_input_stream_new(stdout_pipe);
    self->fprint_cancel = g_cancellable_new();

    set_icon_file(self, "touchid-scan.svg");
    set_hint(self, "Touch ID or enter your password to allow this.", NULL);
    read_next_fprint_line(self);
}

/* ---------- UI Transitions & Task Completion ---------- */

static void
expand_password_entry(MacosPrompt *self, bool show_enroll)
{
    self->password_expanded = true;
    gtk_widget_set_visible(GTK_WIDGET(self->pw_entry), TRUE);
    gtk_widget_set_visible(GTK_WIDGET(self->pw_confirm), self->password_new);
    gtk_widget_set_visible(GTK_WIDGET(self->enroll_check), show_enroll);
    if (show_enroll)
        gtk_check_button_set_active(self->enroll_check, TRUE);

    const char *ok_lbl = (self->continue_label && *self->continue_label)
                             ? self->continue_label
                             : "Unlock";
    gtk_button_set_label(self->primary_btn, ok_lbl);
    gtk_widget_grab_focus(GTK_WIDGET(self->pw_entry));
}

static void
finish_active_task(MacosPrompt *self, bool ok, const char *password, GcrPromptReply reply)
{
    stop_fprint(self);

    if (self->cancellable && self->cancel_handler_id) {
        g_cancellable_disconnect(self->cancellable, self->cancel_handler_id);
        self->cancel_handler_id = 0;
    }
    g_clear_object(&self->cancellable);

    GTask *task = self->active_task;
    self->active_task = NULL;
    if (!task)
        return;

    secure_free_string(&self->result_password);
    if (ok && self->is_password_mode && password) {
        self->result_password = g_strdup(password);
        self->result_reply = GCR_PROMPT_REPLY_CONTINUE;
    } else {
        self->result_reply = ok ? reply : GCR_PROMPT_REPLY_CANCEL;
    }

    if (self->pw_entry)
        gtk_editable_set_text(GTK_EDITABLE(self->pw_entry), "");
    if (self->pw_confirm)
        gtk_editable_set_text(GTK_EDITABLE(self->pw_confirm), "");

    g_task_return_boolean(task, TRUE);
    g_object_unref(task);
}

static void
submit_password(MacosPrompt *self)
{
    if (!self->active_task)
        return;

    if (!self->is_password_mode) {
        finish_active_task(self, true, NULL, GCR_PROMPT_REPLY_CONTINUE);
        return;
    }

    const char *pw = gtk_editable_get_text(GTK_EDITABLE(self->pw_entry));
    if (self->password_new && self->pw_confirm) {
        const char *pw2 = gtk_editable_get_text(GTK_EDITABLE(self->pw_confirm));
        if (g_strcmp0(pw, pw2) != 0) {
            trigger_shake(self);
            set_hint(self, "Passwords do not match.", "mac-hint-warn");
            return;
        }
    }

    self->used_touchid = false;
    secure_free_string(&self->pending_seal_pw);
    if (self->touchid_eligible && pw && *pw &&
        self->enroll_check && gtk_widget_get_visible(GTK_WIDGET(self->enroll_check)) &&
        gtk_check_button_get_active(self->enroll_check)) {
        self->pending_seal_pw = g_strdup(pw);
    }

    finish_active_task(self, true, pw, GCR_PROMPT_REPLY_CONTINUE);
}

static void
on_primary_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    if (self->is_password_mode && !self->password_expanded) {
        expand_password_entry(self, !cred_file_exists() && !g_demo_mode);
        return;
    }
    submit_password(self);
}

static void
on_entry_activate(GtkPasswordEntry *entry, gpointer user_data)
{
    (void)entry;
    submit_password(MACOS_PROMPT(user_data));
}

static void
on_cancel_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    secure_free_string(&self->pending_seal_pw);
    finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
}

static gboolean
on_window_close_request(GtkWindow *win, gpointer user_data)
{
    (void)win;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    secure_free_string(&self->pending_seal_pw);
    finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
    return TRUE;
}

static gboolean
on_key_pressed(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
               GdkModifierType state, gpointer user_data)
{
    (void)ctrl; (void)keycode;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    if (keyval == GDK_KEY_Escape) {
        secure_free_string(&self->pending_seal_pw);
        finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
        return TRUE;
    }
    /* If user starts typing while in compact Touch ID view, auto-reveal password input */
    if (self->is_password_mode && !self->password_expanded &&
        !(state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK))) {
        gunichar ch = gdk_keyval_to_unicode(keyval);
        if (ch >= 0x20 && g_unichar_isprint(ch)) {
            expand_password_entry(self, !cred_file_exists() && !g_demo_mode);
            char buf[8] = {0};
            g_unichar_to_utf8(ch, buf);
            gtk_editable_set_text(GTK_EDITABLE(self->pw_entry), buf);
            gtk_editable_set_position(GTK_EDITABLE(self->pw_entry), -1);
            return TRUE;
        }
    }
    return FALSE;
}

static void
on_choice_toggled(GtkCheckButton *btn, gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    self->choice_chosen = gtk_check_button_get_active(btn);
    g_object_notify(G_OBJECT(self), "choice-chosen");
}

static void
ensure_window(MacosPrompt *self)
{
    if (self->window)
        return;

    GtkWidget *win = gtk_application_window_new(g_gtk_app);
    self->window = GTK_WINDOW(win);
    gtk_window_set_title(self->window, "Login Keyring");
    gtk_window_set_decorated(self->window, FALSE);
    gtk_window_set_resizable(self->window, FALSE);
    gtk_window_set_default_size(self->window, 260, -1);
    gtk_widget_add_css_class(win, "touchid-sheet");
    g_signal_connect(win, "close-request", G_CALLBACK(on_window_close_request), self);

    GtkEventController *keys = gtk_event_controller_key_new();
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_key_pressed), self);
    gtk_widget_add_controller(win, keys);

    GtkWidget *card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    self->card_box = card;
    gtk_widget_add_css_class(card, "mac-alert");
    gtk_widget_set_size_request(card, 260, -1);
    gtk_window_set_child(self->window, card);

    /* Authentic 66x66 official SF Symbol Touch ID + Keychain badge */
    GtkWidget *icon = gtk_image_new();
    self->icon_img = GTK_IMAGE(icon);
    gtk_image_set_pixel_size(self->icon_img, 66);
    gtk_widget_set_size_request(icon, 66, 66);
    gtk_widget_set_halign(icon, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(icon, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(card), icon);

    /* Bold centered title */
    GtkWidget *title = gtk_label_new("Login Keyring");
    self->title_lbl = GTK_LABEL(title);
    gtk_widget_add_css_class(title, "mac-title");
    gtk_label_set_wrap(self->title_lbl, TRUE);
    gtk_label_set_max_width_chars(self->title_lbl, 28);
    gtk_label_set_justify(self->title_lbl, GTK_JUSTIFY_CENTER);
    gtk_box_append(GTK_BOX(card), title);

    /* Semibold centered reason */
    GtkWidget *desc = gtk_label_new("");
    self->desc_lbl = GTK_LABEL(desc);
    gtk_widget_add_css_class(desc, "mac-subtitle");
    gtk_label_set_wrap(self->desc_lbl, TRUE);
    gtk_label_set_max_width_chars(self->desc_lbl, 31);
    gtk_label_set_justify(self->desc_lbl, GTK_JUSTIFY_CENTER);
    gtk_box_append(GTK_BOX(card), desc);

    /* Subtle centered Touch ID / error caption */
    GtkWidget *hint = gtk_label_new("");
    self->hint_lbl = GTK_LABEL(hint);
    gtk_widget_add_css_class(hint, "mac-hint");
    gtk_label_set_wrap(self->hint_lbl, TRUE);
    gtk_label_set_max_width_chars(self->hint_lbl, 32);
    gtk_label_set_justify(self->hint_lbl, GTK_JUSTIFY_CENTER);
    gtk_box_append(GTK_BOX(card), hint);

    /* Password entry (hidden in Touch ID mode until "Use Password..." or typing) */
    GtkWidget *pw = gtk_password_entry_new();
    self->pw_entry = GTK_PASSWORD_ENTRY(pw);
    gtk_password_entry_set_show_peek_icon(self->pw_entry, TRUE);
    gtk_widget_add_css_class(pw, "mac-entry");
    g_object_set(pw, "placeholder-text", "Password", NULL);
    g_signal_connect(pw, "activate", G_CALLBACK(on_entry_activate), self);
    gtk_widget_set_visible(pw, FALSE);
    gtk_box_append(GTK_BOX(card), pw);

    /* Confirm password entry (only for password_new) */
    GtkWidget *pw2 = gtk_password_entry_new();
    self->pw_confirm = GTK_PASSWORD_ENTRY(pw2);
    gtk_password_entry_set_show_peek_icon(self->pw_confirm, TRUE);
    gtk_widget_add_css_class(pw2, "mac-entry");
    g_object_set(pw2, "placeholder-text", "Confirm Password", NULL);
    g_signal_connect(pw2, "activate", G_CALLBACK(on_entry_activate), self);
    gtk_widget_set_visible(pw2, FALSE);
    gtk_box_append(GTK_BOX(card), pw2);

    /* Optional Gcr choice checkbox */
    GtkWidget *choice = gtk_check_button_new();
    self->choice_check = GTK_CHECK_BUTTON(choice);
    gtk_widget_add_css_class(choice, "mac-check");
    gtk_widget_set_visible(choice, FALSE);
    g_signal_connect(choice, "toggled", G_CALLBACK(on_choice_toggled), self);
    gtk_box_append(GTK_BOX(card), choice);

    /* First-time Touch ID pairing checkbox */
    GtkWidget *enroll = gtk_check_button_new_with_label("Enable Touch ID");
    self->enroll_check = GTK_CHECK_BUTTON(enroll);
    gtk_widget_add_css_class(enroll, "mac-check");
    gtk_check_button_set_active(self->enroll_check, TRUE);
    gtk_widget_set_visible(enroll, FALSE);
    gtk_box_append(GTK_BOX(card), enroll);

    /* Stacked full-width AppKit NSAlert buttons (6px gap) */
    GtkWidget *btns = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    gtk_widget_set_margin_top(btns, 14);
    gtk_box_append(GTK_BOX(card), btns);

    GtkWidget *primary = gtk_button_new_with_label("Use Password…");
    self->primary_btn = GTK_BUTTON(primary);
    gtk_widget_add_css_class(primary, "mac-primary");
    gtk_widget_set_hexpand(primary, TRUE);
    g_signal_connect(primary, "clicked", G_CALLBACK(on_primary_clicked), self);
    gtk_box_append(GTK_BOX(btns), primary);

    GtkWidget *cancel = gtk_button_new_with_label("Cancel");
    self->cancel_btn = GTK_BUTTON(cancel);
    gtk_widget_add_css_class(cancel, "mac-secondary");
    gtk_widget_set_hexpand(cancel, TRUE);
    g_signal_connect(cancel, "clicked", G_CALLBACK(on_cancel_clicked), self);
    gtk_box_append(GTK_BOX(btns), cancel);
}

static void
populate_and_show(MacosPrompt *self, bool password_mode)
{
    ensure_window(self);

    self->touchid_eligible = password_mode && is_keyring_unlock_prompt(self);

    const char *title_txt = self->touchid_eligible
                                ? "Login Keyring"
                                : ((self->message && *self->message) ? self->message
                                   : ((self->title && *self->title) ? self->title : "Authentication Required"));
    gtk_label_set_text(self->title_lbl, title_txt);

    if (self->description && *self->description) {
        gtk_label_set_text(self->desc_lbl, self->description);
        gtk_widget_set_visible(GTK_WIDGET(self->desc_lbl), TRUE);
    } else {
        gtk_widget_set_visible(GTK_WIDGET(self->desc_lbl), FALSE);
    }

    if (self->choice_label && *self->choice_label) {
        gtk_check_button_set_label(self->choice_check, self->choice_label);
        gtk_check_button_set_active(self->choice_check, self->choice_chosen);
        gtk_widget_set_visible(GTK_WIDGET(self->choice_check), TRUE);
    } else {
        gtk_widget_set_visible(GTK_WIDGET(self->choice_check), FALSE);
    }

    gtk_button_set_label(self->cancel_btn,
                         (self->cancel_label && *self->cancel_label) ? self->cancel_label : "Cancel");

    self->password_expanded = false;
    gtk_widget_set_visible(GTK_WIDGET(self->pw_entry), FALSE);
    gtk_widget_set_visible(GTK_WIDGET(self->pw_confirm), FALSE);
    gtk_widget_set_visible(GTK_WIDGET(self->enroll_check), FALSE);

    bool had_warning = (self->warning && *self->warning);
    bool touchid_failed = false;
    if (had_warning) {
        secure_free_string(&self->pending_seal_pw);
        if (self->used_touchid) {
            self->used_touchid = false;
            touchid_failed = true;
            /* Keep sealed credential intact so unlocking a non-login keyring
             * never destroys the user's Login Keyring Touch ID pairing. */
        }
    }

    if (!password_mode) {
        stop_fprint(self);
        set_icon_file(self, "keychain-app.png");
        set_hint(self, had_warning ? self->warning : NULL, had_warning ? "mac-hint-warn" : NULL);
        gtk_button_set_label(self->primary_btn,
                             (self->continue_label && *self->continue_label) ? self->continue_label : "Continue");
    } else if (self->touchid_eligible && (cred_file_exists() || g_demo_mode) && !had_warning && !g_demo_expanded) {
        gtk_button_set_label(self->primary_btn, "Use Password…");
        start_fprint(self);
    } else {
        stop_fprint(self);
        set_icon_file(self, self->touchid_eligible ? "touchid-scan.svg" : "keychain-app.png");
        bool offer_enroll = self->touchid_eligible && !cred_file_exists() && !g_demo_mode;
        expand_password_entry(self, offer_enroll);
        if (touchid_failed) {
            set_hint(self, "Touch ID password didn't match this keyring. Enter its password.", "mac-hint-warn");
        } else if (had_warning) {
            set_hint(self, self->warning, "mac-hint-warn");
        } else if (offer_enroll) {
            set_hint(self, "Enter your password once to unlock and enable Touch ID.", NULL);
        } else {
            set_hint(self, "Enter your password to allow this.", NULL);
        }
    }

    if (had_warning)
        trigger_shake(self);

    gtk_window_present(self->window);
    if (self->password_expanded)
        gtk_widget_grab_focus(GTK_WIDGET(self->pw_entry));
    else
        gtk_widget_grab_focus(GTK_WIDGET(self->primary_btn));
}

static void
on_cancellable_cancelled(GCancellable *c, gpointer user_data)
{
    (void)c;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    secure_free_string(&self->pending_seal_pw);
    /* Inside the cancellable's own emission: g_cancellable_disconnect() here
     * would deadlock, so make finish_active_task() skip it. */
    self->cancel_handler_id = 0;
    finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
}

/* ---------- GcrPromptInterface Methods ---------- */

static void
macos_prompt_password_async(GcrPrompt           *prompt,
                            GCancellable        *cancellable,
                            GAsyncReadyCallback  callback,
                            gpointer             user_data)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);
    if (self->active_task)
        finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);

    self->is_password_mode = true;
    self->active_task = g_task_new(self, cancellable, callback, user_data);
    if (cancellable) {
        self->cancellable = g_object_ref(cancellable);
        self->cancel_handler_id = g_cancellable_connect(
            cancellable, G_CALLBACK(on_cancellable_cancelled), self, NULL);
    }

    populate_and_show(self, true);
}

static const gchar *
macos_prompt_password_finish(GcrPrompt     *prompt,
                             GAsyncResult  *result,
                             GError       **error)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);
    if (!g_task_propagate_boolean(G_TASK(result), error))
        return NULL;
    return self->result_password;
}

static void
macos_prompt_confirm_async(GcrPrompt           *prompt,
                           GCancellable        *cancellable,
                           GAsyncReadyCallback  callback,
                           gpointer             user_data)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);
    if (self->active_task)
        finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);

    self->is_password_mode = false;
    self->active_task = g_task_new(self, cancellable, callback, user_data);
    if (cancellable) {
        self->cancellable = g_object_ref(cancellable);
        self->cancel_handler_id = g_cancellable_connect(
            cancellable, G_CALLBACK(on_cancellable_cancelled), self, NULL);
    }

    populate_and_show(self, false);
}

static GcrPromptReply
macos_prompt_confirm_finish(GcrPrompt     *prompt,
                            GAsyncResult  *result,
                            GError       **error)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);
    if (!g_task_propagate_boolean(G_TASK(result), error))
        return GCR_PROMPT_REPLY_CANCEL;
    return self->result_reply;
}

static void
macos_prompt_close(GcrPrompt *prompt)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);
    stop_fprint(self);

    if (self->pending_seal_pw && *self->pending_seal_pw &&
        self->result_reply == GCR_PROMPT_REPLY_CONTINUE) {
        cred_seal_password(self->pending_seal_pw);
    }
    secure_free_string(&self->pending_seal_pw);

    if (self->active_task)
        finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);

    if (self->window) {
        gtk_window_destroy(self->window);
        self->window = NULL;
    }
}

static void
macos_prompt_iface_init(GcrPromptInterface *iface)
{
    iface->prompt_password_async  = macos_prompt_password_async;
    iface->prompt_password_finish = macos_prompt_password_finish;
    iface->prompt_confirm_async   = macos_prompt_confirm_async;
    iface->prompt_confirm_finish  = macos_prompt_confirm_finish;
    iface->prompt_close           = macos_prompt_close;
}

/* ---------- GObject Boilerplate ---------- */

static void
macos_prompt_get_property(GObject *obj, guint prop_id, GValue *value, GParamSpec *pspec)
{
    MacosPrompt *self = MACOS_PROMPT(obj);
    switch (prop_id) {
    case PROP_TITLE:             g_value_set_string(value, self->title); break;
    case PROP_MESSAGE:           g_value_set_string(value, self->message); break;
    case PROP_DESCRIPTION:       g_value_set_string(value, self->description); break;
    case PROP_WARNING:           g_value_set_string(value, self->warning); break;
    case PROP_PASSWORD_NEW:      g_value_set_boolean(value, self->password_new); break;
    case PROP_PASSWORD_STRENGTH: g_value_set_int(value, self->password_strength); break;
    case PROP_CHOICE_LABEL:      g_value_set_string(value, self->choice_label); break;
    case PROP_CHOICE_CHOSEN:     g_value_set_boolean(value, self->choice_chosen); break;
    case PROP_CALLER_WINDOW:     g_value_set_string(value, self->caller_window); break;
    case PROP_CONTINUE_LABEL:    g_value_set_string(value, self->continue_label); break;
    case PROP_CANCEL_LABEL:      g_value_set_string(value, self->cancel_label); break;
    default: G_OBJECT_WARN_INVALID_PROPERTY_ID(obj, prop_id, pspec); break;
    }
}

static void
macos_prompt_set_property(GObject *obj, guint prop_id, const GValue *value, GParamSpec *pspec)
{
    MacosPrompt *self = MACOS_PROMPT(obj);
    switch (prop_id) {
    case PROP_TITLE:          g_free(self->title);          self->title = g_value_dup_string(value); break;
    case PROP_MESSAGE:        g_free(self->message);        self->message = g_value_dup_string(value); break;
    case PROP_DESCRIPTION:    g_free(self->description);    self->description = g_value_dup_string(value); break;
    case PROP_WARNING:        g_free(self->warning);        self->warning = g_value_dup_string(value); break;
    case PROP_PASSWORD_NEW:   self->password_new = g_value_get_boolean(value); break;
    case PROP_CHOICE_LABEL:   g_free(self->choice_label);   self->choice_label = g_value_dup_string(value); break;
    case PROP_CHOICE_CHOSEN:  self->choice_chosen = g_value_get_boolean(value); break;
    case PROP_CALLER_WINDOW:  g_free(self->caller_window);  self->caller_window = g_value_dup_string(value); break;
    case PROP_CONTINUE_LABEL: g_free(self->continue_label); self->continue_label = g_value_dup_string(value); break;
    case PROP_CANCEL_LABEL:   g_free(self->cancel_label);   self->cancel_label = g_value_dup_string(value); break;
    default: G_OBJECT_WARN_INVALID_PROPERTY_ID(obj, prop_id, pspec); break;
    }
}

static void
macos_prompt_dispose(GObject *obj)
{
    MacosPrompt *self = MACOS_PROMPT(obj);
    stop_fprint(self);
    if (self->window) {
        gtk_window_destroy(self->window);
        self->window = NULL;
    }
    G_OBJECT_CLASS(macos_prompt_parent_class)->dispose(obj);
}

static void
macos_prompt_finalize(GObject *obj)
{
    MacosPrompt *self = MACOS_PROMPT(obj);
    g_free(self->title);
    g_free(self->message);
    g_free(self->description);
    g_free(self->warning);
    g_free(self->choice_label);
    g_free(self->caller_window);
    g_free(self->continue_label);
    g_free(self->cancel_label);
    secure_free_string(&self->result_password);
    secure_free_string(&self->pending_seal_pw);
    G_OBJECT_CLASS(macos_prompt_parent_class)->finalize(obj);
}

static void
macos_prompt_init(MacosPrompt *self)
{
    (void)self;
}

static void
macos_prompt_class_init(MacosPromptClass *klass)
{
    GObjectClass *oc = G_OBJECT_CLASS(klass);
    oc->get_property = macos_prompt_get_property;
    oc->set_property = macos_prompt_set_property;
    oc->dispose      = macos_prompt_dispose;
    oc->finalize     = macos_prompt_finalize;

    g_object_class_override_property(oc, PROP_TITLE,             "title");
    g_object_class_override_property(oc, PROP_MESSAGE,           "message");
    g_object_class_override_property(oc, PROP_DESCRIPTION,       "description");
    g_object_class_override_property(oc, PROP_WARNING,           "warning");
    g_object_class_override_property(oc, PROP_PASSWORD_NEW,      "password-new");
    g_object_class_override_property(oc, PROP_PASSWORD_STRENGTH, "password-strength");
    g_object_class_override_property(oc, PROP_CHOICE_LABEL,      "choice-label");
    g_object_class_override_property(oc, PROP_CHOICE_CHOSEN,     "choice-chosen");
    g_object_class_override_property(oc, PROP_CALLER_WINDOW,     "caller-window");
    g_object_class_override_property(oc, PROP_CONTINUE_LABEL,    "continue-label");
    g_object_class_override_property(oc, PROP_CANCEL_LABEL,      "cancel-label");
}

/* ---------- Service Lifecycle & Idle Quit ---------- */

static GcrSystemPrompter *g_prompter = NULL;
static guint g_idle_quit_id = 0;
static guint g_bus_own_sys_id = 0;
static guint g_bus_own_priv_id = 0;

static gboolean
on_idle_timeout(gpointer user_data)
{
    GApplication *app = G_APPLICATION(user_data);
    g_idle_quit_id = 0;
    if (g_prompter && gcr_system_prompter_get_prompting(g_prompter))
        return G_SOURCE_REMOVE;
    g_application_quit(app);
    return G_SOURCE_REMOVE;
}

static void
reset_idle_timer(GApplication *app)
{
    if (g_idle_quit_id) {
        g_source_remove(g_idle_quit_id);
        g_idle_quit_id = 0;
    }
    if (!g_prompter || !gcr_system_prompter_get_prompting(g_prompter))
        g_idle_quit_id = g_timeout_add_seconds(IDLE_QUIT_SECONDS, on_idle_timeout, app);
}

static void
on_prompting_changed(GObject *obj, GParamSpec *pspec, gpointer user_data)
{
    (void)obj; (void)pspec;
    reset_idle_timer(G_APPLICATION(user_data));
}

static void
on_demo_done(GObject *source, GAsyncResult *res, gpointer user_data)
{
    GApplication *app = G_APPLICATION(user_data);
    GcrPrompt *prompt = GCR_PROMPT(source);
    const char *pw = gcr_prompt_password_finish(prompt, res, NULL);
    g_print("Demo prompt result: %s\n", pw ? "UNLOCKED" : "CANCELLED");
    gcr_prompt_close(prompt);
    g_object_unref(prompt);
    g_application_quit(app);
}

static void
load_css(void)
{
    bool light = g_force_light || is_light_mode();
    AdwStyleManager *sm = adw_style_manager_get_default();
    adw_style_manager_set_color_scheme(
        sm, light ? ADW_COLOR_SCHEME_FORCE_LIGHT : ADW_COLOR_SCHEME_FORCE_DARK);

    g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
    gtk_css_provider_load_from_string(css, light ? CSS_LIGHT : CSS_DARK);
    gtk_style_context_add_provider_for_display(
        gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css),
        GTK_STYLE_PROVIDER_PRIORITY_USER);
}

static void
on_startup(GApplication *app, gpointer user_data)
{
    (void)user_data;
    g_gtk_app = GTK_APPLICATION(app);
    load_css();

    if (g_demo_mode) {
        g_application_hold(app);
        MacosPrompt *p = g_object_new(MACOS_TYPE_PROMPT, NULL);
        gcr_prompt_set_message(GCR_PROMPT(p), "Authentication required");
        gcr_prompt_set_description(GCR_PROMPT(p),
            "The login keyring did not get unlocked when you logged into your computer.");
        gcr_prompt_set_continue_label(GCR_PROMPT(p), "Unlock");
        gcr_prompt_set_cancel_label(GCR_PROMPT(p), "Cancel");
        gcr_prompt_password_async(GCR_PROMPT(p), NULL, on_demo_done, app);
        return;
    }

    g_application_hold(app);
    g_autoptr(GError) err = NULL;
    GDBusConnection *conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
    if (!conn) {
        g_printerr("touchid-keyring: failed to connect to session bus: %s\n",
                   err ? err->message : "unknown");
        g_application_quit(app);
        return;
    }

    g_prompter = gcr_system_prompter_new(GCR_SYSTEM_PROMPTER_SINGLE, MACOS_TYPE_PROMPT);
    gcr_system_prompter_register(g_prompter, conn);
    g_signal_connect(g_prompter, "notify::prompting", G_CALLBACK(on_prompting_changed), app);

    g_bus_own_sys_id = g_bus_own_name_on_connection(
        conn,
        "org.gnome.keyring.SystemPrompter",
        G_BUS_NAME_OWNER_FLAGS_ALLOW_REPLACEMENT | G_BUS_NAME_OWNER_FLAGS_REPLACE,
        NULL, NULL, NULL, NULL);
    g_bus_own_priv_id = g_bus_own_name_on_connection(
        conn,
        "org.gnome.keyring.PrivatePrompter",
        G_BUS_NAME_OWNER_FLAGS_ALLOW_REPLACEMENT | G_BUS_NAME_OWNER_FLAGS_REPLACE,
        NULL, NULL, NULL, NULL);
    g_object_unref(conn);

    reset_idle_timer(app);
}

static void
on_activate(GApplication *app, gpointer user_data)
{
    (void)app; (void)user_data;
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
        } else if (strcmp(argv[i], "--reset-touchid") == 0) {
            cred_file_delete();
            g_print("Cleared saved Touch ID keyring credential.\n");
            return 0;
        } else if (strcmp(argv[i], "--status") == 0) {
            g_print("Touch ID keyring paired: %s\n", cred_file_exists() ? "yes" : "no");
            return 0;
        }
    }

    g_autoptr(AdwApplication) app = adw_application_new(
        g_demo_mode ? "org.quickintosh.KeyringPrompterDemo" : APP_ID,
        G_APPLICATION_NON_UNIQUE);
    g_signal_connect(app, "startup",  G_CALLBACK(on_startup),  NULL);
    g_signal_connect(app, "activate", G_CALLBACK(on_activate), NULL);

    int status = g_application_run(G_APPLICATION(app), 1, argv);

    if (g_idle_quit_id) {
        g_source_remove(g_idle_quit_id);
        g_idle_quit_id = 0;
    }
    if (g_bus_own_sys_id) {
        g_bus_unown_name(g_bus_own_sys_id);
        g_bus_own_sys_id = 0;
    }
    if (g_bus_own_priv_id) {
        g_bus_unown_name(g_bus_own_priv_id);
        g_bus_own_priv_id = 0;
    }
    if (g_prompter) {
        gcr_system_prompter_unregister(g_prompter, FALSE);
        g_clear_object(&g_prompter);
    }
    return status;
}

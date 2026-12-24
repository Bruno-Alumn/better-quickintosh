/*
 * macos-keyring-prompter — Authentic macOS LocalAuthentication / Touch ID
 * org.gnome.keyring.SystemPrompter implementation (gcr-4 + gtk4 + libadwaita).
 *
 * Uses the official Apple SF Symbol touchid.svg + macOS Keychain badge,
 * exact macOS NSAlert vertical proportions (260px, 12px radius, AppKit gradient
 * stacked buttons), Light/Dark mode sync from Quickintosh shell-config.json,
 * horizontal macOS shake on Touch ID mismatch, and systemd-creds --user sealing.
 *
 * Nothing on the GTK main thread waits for a child process: unix_chkpwd and
 * systemd-creds run in worker threads (see "Credential Sealing").
 */

#define _GNU_SOURCE
#define GCR_API_SUBJECT_TO_CHANGE
#include <adwaita.h>
#include <gcr/gcr.h>
#include <gio/gio.h>
#include <gtk/gtk.h>
#include <libintl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "../common/bq-auth.h"
#include "../common/mac-alert.h"

#define APP_ID            "org.quickintosh.KeyringPrompter"
#define CRED_NAME         "touchid-keyring"
#define IDLE_QUIT_SECONDS 15
#define CRED_OP_SECONDS   10   /* give up on a stuck systemd-creds / unix_chkpwd */
#define MATCH_SHOW_US     (160 * 1000) /* how long "Touch ID Verified" stays visible */
#ifndef HELPER_DIR /* overridden by tests */
#define HELPER_DIR        "/usr/bin"
#endif
#ifndef KEYRING_TR /* overridden by tests */
#define KEYRING_TR(text)  dgettext("gnome-keyring", text)
#endif

/* ---------- Credential Sealing ---------- */

/* Each keyring has its own sealed password: the login keyring keeps the original
 * touchid-keyring.cred, any other one gets a file named after a hash of its name. Next to
 * it, "<cred>.check" remembers the result of comparing the password with the login
 * password: "ok <stamp>" or "login <stamp>". */

static char *
get_cred_dir(void)
{
    return g_build_filename(g_get_user_data_dir(), "quickintosh", NULL);
}

static char *
get_cred_path(const char *keyring)
{
    g_autofree char *dir = get_cred_dir();
    if (!keyring)
        return g_build_filename(dir, CRED_NAME ".cred", NULL);
    g_autofree char *hash = g_compute_checksum_for_string(G_CHECKSUM_SHA256, keyring, -1);
    g_autofree char *file = g_strdup_printf(CRED_NAME "-%.16s.cred", hash);
    return g_build_filename(dir, file, NULL);
}

static bool
cred_file_exists(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0 && st.st_size > 0;
}

static int
cred_delete_all(void)
{
    g_autofree char *dir_path = get_cred_dir();
    g_autoptr(GDir) dir = g_dir_open(dir_path, 0, NULL);
    int n = 0;
    const char *name;
    while (dir && (name = g_dir_read_name(dir))) {
        if (!g_str_has_prefix(name, CRED_NAME) || !strstr(name, ".cred"))
            continue;
        g_autofree char *path = g_build_filename(dir_path, name, NULL);
        if (unlink(path) == 0)
            n++;
    }
    return n;
}

/* Changes whenever the login password may have (passwd replaces /etc/shadow; stat needs
 * no read permission) or the sealed credential is replaced. NULL if unavailable. Without a
 * credential (`cred_path` NULL or missing) it covers the login password alone. */
static char *
check_stamp(const char *cred_path)
{
    struct stat sh, cr;
    if (stat("/etc/shadow", &sh) != 0)
        return NULL;
    if (!cred_path || stat(cred_path, &cr) != 0)
        memset(&cr, 0, sizeof cr);
    return g_strdup_printf("%lu.%ld.%09ld-%lu.%ld.%09ld",
                           (unsigned long)sh.st_ino, (long)sh.st_ctim.tv_sec, sh.st_ctim.tv_nsec,
                           (unsigned long)cr.st_ino, (long)cr.st_ctim.tv_sec, cr.st_ctim.tv_nsec);
}

static bool
check_result_is(const char *cred_path, const char *verdict)
{
    g_autofree char *file = g_strconcat(cred_path, ".check", NULL);
    g_autofree char *raw = NULL;
    g_autofree char *stamp = check_stamp(cred_path);
    if (!stamp || !g_file_get_contents(file, &raw, NULL, NULL))
        return false;
    g_autofree char *want = g_strdup_printf("%s %s", verdict, stamp);
    return strcmp(raw, want) == 0;
}

/* `stamp` must have been taken before the password check it vouches for. */
static void
check_result_save(const char *cred_path, const char *verdict, const char *stamp)
{
    if (!stamp)
        return;
    g_autofree char *file = g_strconcat(cred_path, ".check", NULL);
    g_autofree char *line = g_strdup_printf("%s %s", verdict, stamp);
    g_file_set_contents_full(file, line, -1, G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL);
}

static void
check_result_forget(const char *cred_path)
{
    g_autofree char *file = g_strconcat(cred_path, ".check", NULL);
    unlink(file);
}

/* Run a helper with a secret on stdin and/or a secret coming back on stdout. Blocks:
 * worker threads only. Reads and writes the pipes directly, so no GLib buffer keeps an
 * unwiped copy. Returns the exit status, or -1 if it could not run, was killed or was
 * cancelled. */
static int
run_with_secret(const char *const *argv, const char *in, gsize in_len,
                char *out, gsize out_cap, gsize *out_len, GCancellable *cancel)
{
    g_autoptr(GSubprocess) proc = g_subprocess_newv(
        argv,
        (in ? G_SUBPROCESS_FLAGS_STDIN_PIPE : G_SUBPROCESS_FLAGS_NONE) |
            (out ? G_SUBPROCESS_FLAGS_STDOUT_PIPE : G_SUBPROCESS_FLAGS_STDOUT_SILENCE),
        NULL);
    if (!proc)
        return -1;

    bool ok = true;
    if (in) {
        GOutputStream *pipe = g_subprocess_get_stdin_pipe(proc);
        /* The helper may exit without reading everything; its status decides. */
        (void)g_output_stream_write_all(pipe, in, in_len, NULL, cancel, NULL);
        (void)g_output_stream_close(pipe, NULL, NULL);
    }
    if (out)
        ok = g_input_stream_read_all(g_subprocess_get_stdout_pipe(proc), out, out_cap,
                                     out_len, cancel, NULL) &&
             *out_len < out_cap;
    if (!ok || !g_subprocess_wait(proc, cancel, NULL)) {
        g_subprocess_force_exit(proc);
        return -1;
    }
    return g_subprocess_get_if_exited(proc) ? g_subprocess_get_exit_status(proc) : -1;
}

/* Is `password` this user's login (PAM/shadow) password?
 *
 * The sealed credential can be decrypted by any process running as this user
 * (`systemd-creds --user decrypt` needs no fingerprint). That is acceptable for
 * a keyring-only password -- such a process can already read the unlocked
 * keyring over D-Bus -- but not for the login password, which also unlocks
 * sudo. So we refuse to store the login password. unix_chkpwd is the setgid
 * shadow helper PAM itself uses; it only verifies the calling user. */
static enum bq_login_check
check_login_password(const char *password, GCancellable *cancel)
{
    const char *argv[] = { HELPER_DIR "/unix_chkpwd", g_get_user_name(), "nullok", NULL };
    /* unix_chkpwd reads a NUL-terminated password from stdin */
    return bq_login_check_from_status(
        run_with_secret(argv, password, strlen(password) + 1, NULL, 0, NULL, cancel));
}

typedef struct {
    char *path;
    char *password;   /* seal only */
} CredJob;

static void
cred_job_free(gpointer data)
{
    CredJob *job = data;
    g_free(job->path);
    secure_free_string(&job->password);
    g_free(job);
}

/* Worker: store job->password unless it is the login password. Returns whether Touch ID
 * is now paired; G_IO_ERROR_PERMISSION_DENIED means it was the login password. */
static void
seal_thread(GTask *task, gpointer source, gpointer task_data, GCancellable *cancel)
{
    (void)source;
    CredJob *job = task_data;
    if (!bq_can_seal(job->password)) {
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT,
                                "keyring password is too long");
        return;
    }
    g_autofree char *dir = g_path_get_dirname(job->path);
    g_mkdir_with_parents(dir, 0700);

    g_autofree char *stamp = check_stamp(NULL);
    enum bq_login_check check = check_login_password(job->password, cancel);
    if (check == BQ_LOGIN_YES) {
        unlink(job->path); /* it holds an outdated password at best */
        check_result_save(job->path, "login", stamp);
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED,
                                "keyring password equals the login password");
        return;
    }
    if (check != BQ_LOGIN_NO) {
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                                "could not compare it with the login password");
        return;
    }

    /* Unique per operation: an earlier seal may still be running. */
    static gint seq = 0;
    g_autofree char *tmp = g_strdup_printf("%s.%d-%d.tmp", job->path, (int)getpid(),
                                           g_atomic_int_add(&seq, 1));
    const char *argv[] = { HELPER_DIR "/systemd-creds", "--user", "encrypt",
                           "--name=" CRED_NAME, "-", tmp, NULL };
    unlink(tmp);
    int status = run_with_secret(argv, job->password, strlen(job->password), NULL, 0, NULL, cancel);
    if (status != 0 || chmod(tmp, 0600) != 0 || rename(tmp, job->path) != 0) {
        unlink(tmp);
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                                "systemd-creds encrypt failed (status %d)", status);
        return;
    }
    /* No "ok" stamp yet: the first Touch ID unlock checks against the login password once
     * more, which also covers a password change racing with this. */
    g_task_return_boolean(task, TRUE);
}

/* Worker: decrypt the sealed password. Before releasing it, make sure it is still not the
 * login password. unix_chkpwd logs an authentication failure whenever the answer is the
 * normal "no", so the answer is reused until /etc/shadow or the credential changes. */
static void
unseal_thread(GTask *task, gpointer source, gpointer task_data, GCancellable *cancel)
{
    (void)source;
    CredJob *job = task_data;
    g_autofree char *stamp = check_stamp(job->path);
    g_autofree char *login_stamp = check_stamp(NULL);
    char *buf = g_malloc0(BQ_MAX_SECRET + 1);
    gsize len = 0;
    const char *argv[] = { HELPER_DIR "/systemd-creds", "--user", "decrypt",
                           "--name=" CRED_NAME, job->path, "-", NULL };
    if (run_with_secret(argv, NULL, 0, buf, BQ_MAX_SECRET, &len, cancel) != 0 ||
        len == 0 || strlen(buf) != len) {
        /* Keep the file: a transient systemd-creds failure must not unpair. */
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED, "systemd-creds decrypt failed");
        goto out;
    }

    if (!check_result_is(job->path, "ok")) {
        enum bq_login_check check = check_login_password(buf, cancel);
        if (check == BQ_LOGIN_YES) {
            unlink(job->path);
            check_result_save(job->path, "login", login_stamp);
            g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED,
                                    "stored password is the login password");
            goto out;
        }
        if (check != BQ_LOGIN_NO) {
            g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                                    "could not compare it with the login password");
            goto out;
        }
        check_result_save(job->path, "ok", stamp);
    }
    g_task_return_pointer(task, g_strndup(buf, len), secure_free);
out:
    explicit_bzero(buf, BQ_MAX_SECRET + 1);
    g_free(buf);
}

static gboolean
on_cred_op_timeout(gpointer user_data)
{
    g_cancellable_cancel(G_CANCELLABLE(user_data));
    return G_SOURCE_REMOVE;
}

/* Runs `worker` in a thread. Takes ownership of `password`. Returns a new reference to the
 * operation's cancellable, which also fires by itself after CRED_OP_SECONDS.
 *
 * The task deliberately has no source object: the worker thread may drop the last reference
 * to the task, and with it the last one to a prompt, whose dispose uses GTK. Pass a
 * reference as `user_data` instead and drop it in `done`, which runs on the main thread. */
static GCancellable *
cred_op_start(const char *path, char *password, GTaskThreadFunc worker,
              GAsyncReadyCallback done, gpointer user_data)
{
    GCancellable *cancel = g_cancellable_new();
    g_autoptr(GTask) task = g_task_new(NULL, cancel, done, user_data);
    CredJob *job = g_new0(CredJob, 1);
    job->path = g_strdup(path);
    job->password = password;
    g_task_set_task_data(task, job, cred_job_free);
    g_timeout_add_seconds_full(G_PRIORITY_DEFAULT, CRED_OP_SECONDS, on_cred_op_timeout,
                               g_object_ref(cancel), g_object_unref);
    g_task_run_in_thread(task, worker);
    return cancel;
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
    guint             fprint_retry_id;
    enum bq_fp_end    fprint_last;     /* why the running fprintd-verify will have ended */
    int               fprint_mismatches;
    int               fprint_busy;
    enum bq_fp_why    fprint_why;      /* what fprintd-verify said about it */
    guint             fprint_watch_id; /* is fprintd on the bus? Only during a scan */
    bool              fprint_owned;    /* it is */
    bool              fprint_lost;     /* it was, and has gone away since */
    bool              fprint_started;  /* waiting for a finger now */
    bool              fprint_wanted;   /* this prompt can still be answered by Touch ID */
    bool              fprint_paused;   /* wanted, but not while another window has the focus */
    GCancellable     *unseal_cancel;   /* identifies the current unseal, if any */
    char             *unsealed_pw;
    gint64            match_us;
    guint             match_delay_id;
    char             *cred_path;       /* sealed password of the keyring being unlocked */
    bool              touchid_eligible;
    bool              offer_enroll;
    bool              used_touchid;
    char             *pending_seal_pw;
    char             *pending_seal_path; /* cred_path may have moved on by then */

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
static void spawn_fprint(MacosPrompt *self);
static void cred_op_hold(void);
static void cred_op_release(void);
static void finish_active_task(MacosPrompt *self, bool ok, const char *password, GcrPromptReply reply);
static void expand_password_entry(MacosPrompt *self);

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

static void
trigger_shake(MacosPrompt *self)
{
    if (self->icon_img)
        shake_widget(GTK_WIDGET(self->icon_img));
}

/* Let go of the running fprintd-verify. fprintd releases the sensor when it disappears. */
static void
reap_fprint(MacosPrompt *self)
{
    g_clear_handle_id(&self->fprint_watch_id, g_bus_unwatch_name);
    self->fprint_owned = self->fprint_lost = self->fprint_started = false;
    if (self->fprint_cancel) {
        g_cancellable_cancel(self->fprint_cancel);
        g_clear_object(&self->fprint_cancel);
    }
    g_clear_object(&self->fprint_stream);
    if (self->fprint_proc) {
        g_subprocess_force_exit(self->fprint_proc);
        g_clear_object(&self->fprint_proc);
    }
}

/* Stop everything Touch ID is doing: scanning, waiting to retry, and unsealing. */
static void
stop_fprint(MacosPrompt *self)
{
    g_clear_handle_id(&self->match_delay_id, g_source_remove);
    g_clear_handle_id(&self->fprint_retry_id, g_source_remove);
    if (self->unseal_cancel) {
        g_cancellable_cancel(self->unseal_cancel);
        g_clear_object(&self->unseal_cancel);
    }
    secure_free_string(&self->unsealed_pw);
    self->fprint_wanted = self->fprint_paused = false;
    reap_fprint(self);
}

static gboolean
on_touchid_complete_delay(gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    self->match_delay_id = 0;
    if (!self->active_task)
        return G_SOURCE_REMOVE;

    char *pw = g_demo_mode ? g_strdup("demo-ok") : g_steal_pointer(&self->unsealed_pw);
    self->used_touchid = true;
    finish_active_task(self, true, pw, GCR_PROMPT_REPLY_CONTINUE);
    secure_free_string(&pw);
    return G_SOURCE_REMOVE;
}

static void
finish_after_match(MacosPrompt *self)
{
    gint64 left_us = self->match_us + MATCH_SHOW_US - g_get_monotonic_time();
    self->match_delay_id = g_timeout_add(left_us > 0 ? (guint)(left_us / 1000) : 0,
                                         on_touchid_complete_delay, self);
}

static void
on_unsealed(GObject *source, GAsyncResult *res, gpointer user_data)
{
    (void)source;
    g_autoptr(MacosPrompt) self = MACOS_PROMPT(user_data);
    g_autoptr(GError) err = NULL;
    char *pw = g_task_propagate_pointer(G_TASK(res), &err);

    if (g_task_get_cancellable(G_TASK(res)) != self->unseal_cancel) {
        secure_free_string(&pw); /* the prompt moved on without us */
        return;
    }
    g_clear_object(&self->unseal_cancel);

    if (pw) {
        self->unsealed_pw = pw;
        finish_after_match(self);
        return;
    }

    g_message("Touch ID unlock: %s", err->message);
    bool was_login = g_error_matches(err, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED);
    expand_password_entry(self);
    set_hint(self,
             was_login ? "Touch ID needs a keyring password different from your login password."
                       : "Touch ID unavailable. Enter your keyring password.",
             "mac-hint-warn");
}

static void
on_fingerprint_match(MacosPrompt *self)
{
    stop_fprint(self);
    set_icon_file(self, "touchid-ok.svg");
    set_hint(self, "Touch ID Verified", "mac-hint-ok");
    self->match_us = g_get_monotonic_time();
    if (g_demo_mode) {
        finish_after_match(self);
        return;
    }
    /* Decrypt while the checkmark is showing. */
    self->unseal_cancel =
        cred_op_start(self->cred_path, NULL, unseal_thread, on_unsealed, g_object_ref(self));
}

static gboolean
on_fprint_retry(gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    self->fprint_retry_id = 0;
    if (self->active_task)
        spawn_fprint(self);
    return G_SOURCE_REMOVE;
}

/* fprintd-verify exited without a match. */
static void
on_fprint_ended(MacosPrompt *self)
{
    reap_fprint(self);
    if (!self->active_task)
        return;

    int delay = bq_fp_retry_delay(self->fprint_last, self->fprint_mismatches, self->fprint_busy);
    if (delay >= 0) {
        self->fprint_retry_id = g_timeout_add((guint)delay, on_fprint_retry, self);
        return;
    }
    if (self->fprint_last == BQ_FP_END_MISMATCH)
        self->fprint_wanted = false; /* too many: not even after a while */
    expand_password_entry(self);
    set_hint(self, self->fprint_last == BQ_FP_END_MISMATCH ? "Touch ID requires your password."
                                                           : bq_fp_why_hint(self->fprint_why),
             "mac-hint-warn");
}

/* fprintd died or was restarted. fprintd-verify does not notice: it would wait for a result
 * for ever. Before the scan has started it does, because its next call fails. */
static void
check_fprint_lost(MacosPrompt *self)
{
    if (!self->fprint_lost || !self->fprint_started)
        return;
    self->fprint_last = BQ_FP_END_OTHER;
    self->fprint_why = BQ_FP_WHY_STOPPED;
    on_fprint_ended(self);
}

static void
on_fprintd_appeared(GDBusConnection *conn, const char *name, const char *owner, gpointer user_data)
{
    (void)conn; (void)name; (void)owner;
    MacosPrompt *self = user_data;
    self->fprint_owned = true;
    /* An idle fprintd quits by itself; the scan that is about to start woke a new one. Once
     * the scan runs, a new fprintd knows nothing of it. */
    if (!self->fprint_started)
        self->fprint_lost = false;
}

static void
on_fprintd_vanished(GDBusConnection *conn, const char *name, gpointer user_data)
{
    (void)conn; (void)name;
    MacosPrompt *self = user_data;
    if (!self->fprint_owned)
        return; /* not started yet */
    self->fprint_owned = false;
    self->fprint_lost = true;
    check_fprint_lost(self);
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

    /* A read that belongs to an fprintd-verify we already let go of. */
    if (G_DATA_INPUT_STREAM(source) != self->fprint_stream ||
        g_error_matches(err, G_IO_ERROR, G_IO_ERROR_CANCELLED))
        return;

    if (!line) {
        on_fprint_ended(self);
        return;
    }

    if (strstr(line, "Verify started!")) {
        self->fprint_started = true;
        check_fprint_lost(self); /* may drop this scan; read_next_fprint_line() copes */
    } else if (strstr(line, "verify-match")) {
        on_fingerprint_match(self);
        return;
    } else if (strstr(line, "AlreadyInUse")) {
        /* The previous caller is still releasing the Synaptics sensor. */
        self->fprint_last = BQ_FP_END_BUSY;
        self->fprint_busy++;
    } else if (strstr(line, "verify-no-match")) {
        self->fprint_last = BQ_FP_END_MISMATCH;
        self->fprint_mismatches++;
        trigger_shake(self);
        set_hint(self, "Try Again", "mac-hint-warn");
    } else if (strstr(line, "verify-retry-scan") ||
               strstr(line, "verify-finger-not-centered") ||
               strstr(line, "verify-swipe-too-short") ||
               strstr(line, "verify-remove-and-retry")) {
        set_hint(self, "Place finger firmly on Touch ID.", "mac-hint-warn");
    }
    enum bq_fp_why why = bq_fp_why_from_text(line);
    if (why != BQ_FP_WHY_UNKNOWN)
        self->fprint_why = why;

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

/* Child, between fork and exec. If the prompter dies without cleaning up, a left-over
 * fprintd-verify would keep the sensor from everyone until someone touches it. */
static void
die_with_parent(gpointer parent)
{
    prctl(PR_SET_PDEATHSIG, SIGKILL);
    if (getppid() != GPOINTER_TO_INT(parent))
        _exit(1); /* it was already gone */
}

static void
spawn_fprint(MacosPrompt *self)
{
    reap_fprint(self);
    self->fprint_last = BQ_FP_END_OTHER;
    self->fprint_why = BQ_FP_WHY_UNKNOWN;
    g_autoptr(GSubprocessLauncher) launcher = g_subprocess_launcher_new(
        G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_MERGE);
    g_subprocess_launcher_set_child_setup(launcher, die_with_parent,
                                          GINT_TO_POINTER((int)getpid()), NULL);
    /* Any enrolled finger, as pam_fprintd does for the polkit dialog. Without -f,
     * fprintd-verify tries only the first one. */
    self->fprint_proc = g_subprocess_launcher_spawn(launcher, NULL,
                                                    HELPER_DIR "/fprintd-verify",
                                                    "-f", "any", NULL);
    if (!self->fprint_proc) {
        expand_password_entry(self);
        set_hint(self, "Enter your password to allow this.", NULL);
        return;
    }

    GInputStream *stdout_pipe = g_subprocess_get_stdout_pipe(self->fprint_proc);
    self->fprint_stream = g_data_input_stream_new(stdout_pipe);
    self->fprint_cancel = g_cancellable_new();
    read_next_fprint_line(self);
    /* Cleared by reap_fprint(), before `self` can go away. */
    self->fprint_watch_id = g_bus_watch_name(G_BUS_TYPE_SYSTEM, "net.reactivated.Fprint",
                                             G_BUS_NAME_WATCHER_FLAGS_NONE,
                                             on_fprintd_appeared, on_fprintd_vanished, self, NULL);
}

/* The sensor serves one client at a time, and fprintd-verify holds it until a finger comes.
 * So scan only while this sheet has the focus: the lock screen takes it away, needs the
 * sensor itself, and gives the focus back when the session is unlocked. That is also a new
 * chance for a scan that ended because the sensor was asleep or in use. */
static void
set_active(MacosPrompt *self, bool active)
{
    if (!self->active_task || !self->fprint_wanted || active == !self->fprint_paused)
        return;
    self->fprint_paused = !active;
    g_clear_handle_id(&self->fprint_retry_id, g_source_remove);
    if (!active) {
        reap_fprint(self);
        return;
    }
    self->fprint_busy = 0;
    set_hint(self, "Touch ID or enter your password to allow this.", NULL);
    spawn_fprint(self);
}

static void
on_window_active(GObject *win, GParamSpec *pspec, gpointer user_data)
{
    (void)pspec;
    set_active(MACOS_PROMPT(user_data), gtk_window_is_active(GTK_WINDOW(win)));
}

static void
start_fprint(MacosPrompt *self)
{
    stop_fprint(self);
    self->fprint_mismatches = 0;
    self->fprint_busy = 0;
    set_icon_file(self, "touchid-scan.svg");
    set_hint(self, "Touch ID or enter your password to allow this.", NULL);
    self->fprint_wanted = true;
    /* A new sheet gets the focus as soon as it is on the screen, unless that is locked. */
    self->fprint_paused = !gtk_window_is_active(self->window);
    if (!self->fprint_paused)
        spawn_fprint(self);
}

/* ---------- UI Transitions & Task Completion ---------- */

static void
expand_password_entry(MacosPrompt *self)
{
    if (!self->password_expanded) {
        self->password_expanded = true;
        gtk_widget_set_visible(GTK_WIDGET(self->pw_entry), TRUE);
        gtk_widget_set_visible(GTK_WIDGET(self->pw_confirm), self->password_new);
        gtk_widget_set_visible(GTK_WIDGET(self->enroll_check), self->offer_enroll);
        gtk_check_button_set_active(self->enroll_check, self->offer_enroll);
        gtk_button_set_label(self->primary_btn,
                             (self->continue_label && *self->continue_label)
                                 ? self->continue_label
                                 : "Unlock");
    }
    if (!gtk_widget_get_focus_child(GTK_WIDGET(self->pw_confirm)))
        focus_entry(GTK_WIDGET(self->pw_entry));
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

    if (self->window) {
        gtk_editable_set_text(GTK_EDITABLE(self->pw_entry), "");
        gtk_editable_set_text(GTK_EDITABLE(self->pw_confirm), "");
    }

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
            gtk_editable_set_text(GTK_EDITABLE(self->pw_confirm), "");
            focus_entry(GTK_WIDGET(self->pw_confirm));
            return;
        }
    } else if (self->touchid_eligible && !*pw) {
        /* A keyring without a password never prompts, so this is a stray Return. */
        trigger_shake(self);
        focus_entry(GTK_WIDGET(self->pw_entry));
        return;
    }

    self->used_touchid = false;
    secure_free_string(&self->pending_seal_pw);
    if (self->offer_enroll && *pw && gtk_check_button_get_active(self->enroll_check)) {
        self->pending_seal_pw = g_strdup(pw);
        g_free(self->pending_seal_path);
        self->pending_seal_path = g_strdup(self->cred_path);
    }
    /* "This is the login password" was said about the keyring's old password. */
    if (self->password_new && !g_demo_mode)
        check_result_forget(self->cred_path);

    finish_active_task(self, true, pw, GCR_PROMPT_REPLY_CONTINUE);
}

static void
on_primary_clicked(GtkButton *btn, gpointer user_data)
{
    (void)btn;
    MacosPrompt *self = MACOS_PROMPT(user_data);
    if (self->is_password_mode && !self->password_expanded) {
        expand_password_entry(self);
        return;
    }
    submit_password(self);
}

static void
on_entry_activate(GtkPasswordEntry *entry, gpointer user_data)
{
    MacosPrompt *self = MACOS_PROMPT(user_data);
    /* Return in the first of two fields moves on to "Confirm Password". */
    if (self->password_new && entry == self->pw_entry &&
        !*gtk_editable_get_text(GTK_EDITABLE(self->pw_confirm)) &&
        *gtk_editable_get_text(GTK_EDITABLE(entry))) {
        focus_entry(GTK_WIDGET(self->pw_confirm));
        return;
    }
    submit_password(self);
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
            expand_password_entry(self);
            char buf[8] = {0};
            g_unichar_to_utf8(ch, buf);
            gtk_editable_set_text(GTK_EDITABLE(self->pw_entry), buf);
            explicit_bzero(buf, sizeof buf);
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
    g_signal_connect(win, "notify::is-active", G_CALLBACK(on_window_active), self);

    GtkEventController *keys = gtk_event_controller_key_new();
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_key_pressed), self);
    gtk_widget_add_controller(win, keys);
    install_key_guard(self->window);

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
    setup_sheet_label(self->title_lbl, 28, 3);
    gtk_box_append(GTK_BOX(card), title);

    /* Semibold centered reason */
    GtkWidget *desc = gtk_label_new("");
    self->desc_lbl = GTK_LABEL(desc);
    gtk_widget_add_css_class(desc, "mac-subtitle");
    setup_sheet_label(self->desc_lbl, 31, 12);
    gtk_box_append(GTK_BOX(card), desc);

    /* Subtle centered Touch ID / error caption */
    GtkWidget *hint = gtk_label_new("");
    self->hint_lbl = GTK_LABEL(hint);
    gtk_widget_add_css_class(hint, "mac-hint");
    setup_sheet_label(self->hint_lbl, 32, 0);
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
    GtkWidget *enroll = gtk_check_button_new_with_label("");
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
    gtk_button_set_use_underline(self->primary_btn, TRUE); /* callers send "_OK" */
    g_signal_connect(primary, "clicked", G_CALLBACK(on_primary_clicked), self);
    gtk_box_append(GTK_BOX(btns), primary);

    GtkWidget *cancel = gtk_button_new_with_label("Cancel");
    self->cancel_btn = GTK_BUTTON(cancel);
    gtk_widget_add_css_class(cancel, "mac-secondary");
    gtk_widget_set_hexpand(cancel, TRUE);
    gtk_button_set_use_underline(self->cancel_btn, TRUE);
    g_signal_connect(cancel, "clicked", G_CALLBACK(on_cancel_clicked), self);
    gtk_box_append(GTK_BOX(btns), cancel);
}

/* The widget pointers die with the window; the helpers above skip NULL ones. */
static void
destroy_window(MacosPrompt *self)
{
    if (!self->window)
        return;
    GtkWindow *win = self->window;
    self->window = NULL;
    self->card_box = NULL;
    self->icon_img = NULL;
    self->title_lbl = self->desc_lbl = self->hint_lbl = NULL;
    self->pw_entry = self->pw_confirm = NULL;
    self->choice_check = self->enroll_check = NULL;
    self->primary_btn = self->cancel_btn = NULL;
    g_signal_handlers_disconnect_by_data(win, self);
    gtk_window_destroy(win);
}

/* gnome-keyring escapes the keyring's name in some descriptions ("Bob &amp; Co") but not in
 * others. Undo it, so that it reads right and always names the same credential. */
static char *
unescape_text(const char *text)
{
    char *plain = NULL;
    if (text && strchr(text, '&') && !strchr(text, '<') &&
        pango_parse_markup(text, -1, 0, NULL, &plain, NULL, NULL))
        return plain;
    return g_strdup(text);
}

/* Is `text` one of gnome-keyring's own sentences about unlocking a keyring, in the language
 * of this session? If it names a keyring other than the login one, copy that to `other`.
 * Untranslated text is left to is_keyring_unlock_prompt() and bq_other_keyring_name(). */
static bool
match_translated(const char *text, char *other, size_t cap, bool *is_other)
{
    static const char *const about_login[] = {
        "The login keyring did not get unlocked when you logged into your computer.",
        "The password you use to log in to your computer no longer matches that of your login keyring.",
    };
    static const char *const about_named[] = {
        "An application wants access to the keyring “%s”, but it is locked",
        "Enter the old password for the “%s” keyring",
        "Choose a new password for the “%s” keyring",
        "An application wants to change the password for the “%s” keyring. Enter the old password for it.",
        "An application wants to change the password for the “%s” keyring. Choose the new password you want to use for it.",
    };
    for (gsize i = 0; text && i < G_N_ELEMENTS(about_login); i++) {
        const char *tr = KEYRING_TR(about_login[i]);
        if (strcmp(tr, about_login[i]) != 0 && strcmp(tr, text) == 0)
            return true;
    }
    for (gsize i = 0; text && i < G_N_ELEMENTS(about_named); i++) {
        const char *tr = KEYRING_TR(about_named[i]);
        if (strcmp(tr, about_named[i]) == 0 || !bq_match_format(tr, text, other, cap))
            continue;
        *is_other = strcasecmp(other, "login") != 0 && strcmp(other, KEYRING_TR("Login")) != 0;
        return true;
    }
    return false;
}

static void
populate_and_show(MacosPrompt *self, bool password_mode)
{
    ensure_window(self);

    g_autofree char *description = unescape_text(self->description);
    char other[256];
    bool is_other = bq_other_keyring_name(description, other, sizeof other) ||
                    bq_other_keyring_name(self->message, other, sizeof other);
    bool translated = match_translated(description, other, sizeof other, &is_other) ||
                      match_translated(self->message, other, sizeof other, &is_other);
    self->touchid_eligible = password_mode && (is_keyring_unlock_prompt(self) ||
                                               (translated && !self->password_new));
    g_free(self->cred_path);
    self->cred_path = get_cred_path(is_other ? other : NULL);

    const char *title_txt = self->touchid_eligible
                                ? (is_other ? other : "Login Keyring")
                                : ((self->message && *self->message) ? self->message
                                   : ((self->title && *self->title) ? self->title : "Authentication Required"));
    gtk_label_set_text(self->title_lbl, title_txt);

    if (description && *description) {
        gtk_label_set_text(self->desc_lbl, description);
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
            /* Keep the sealed credential until the right password replaces it. */
        }
    }

    bool paired = g_demo_mode || cred_file_exists(self->cred_path);
    /* Offer pairing when there is none, or when the stored password turned out to be
     * outdated; not when it was already refused for being the login password. */
    self->offer_enroll = self->touchid_eligible && !g_demo_mode &&
                         (!paired || touchid_failed) &&
                         !check_result_is(self->cred_path, "login");
    gtk_check_button_set_label(self->enroll_check,
                               touchid_failed ? "Update Touch ID" : "Enable Touch ID");

    if (!password_mode) {
        stop_fprint(self);
        set_icon_file(self, "keychain-app.png");
        set_hint(self, had_warning ? self->warning : NULL, had_warning ? "mac-hint-warn" : NULL);
        gtk_button_set_label(self->primary_btn,
                             (self->continue_label && *self->continue_label) ? self->continue_label : "Continue");
    } else if (self->touchid_eligible && paired && !had_warning && !g_demo_expanded) {
        gtk_button_set_label(self->primary_btn, "Use Password…");
        start_fprint(self);
    } else {
        stop_fprint(self);
        set_icon_file(self, self->touchid_eligible ? "touchid-scan.svg" : "keychain-app.png");
        expand_password_entry(self);
        if (touchid_failed) {
            set_hint(self, "Touch ID password didn't match this keyring. Enter its password.", "mac-hint-warn");
        } else if (had_warning) {
            set_hint(self, self->warning, "mac-hint-warn");
        } else if (self->password_new) {
            set_hint(self, "Choose a password and enter it twice.", NULL);
        } else if (self->offer_enroll) {
            set_hint(self, "Enter your password once to unlock and enable Touch ID.", NULL);
        } else {
            set_hint(self, "Enter your password to allow this.", NULL);
        }
    }

    if (had_warning)
        trigger_shake(self);

    gtk_window_present(self->window);
    if (self->password_expanded)
        focus_entry(GTK_WIDGET(self->pw_entry));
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
begin_prompt(MacosPrompt *self, bool password_mode, GCancellable *cancellable,
             GAsyncReadyCallback callback, gpointer user_data)
{
    if (self->active_task)
        finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);

    self->is_password_mode = password_mode;
    self->active_task = g_task_new(self, cancellable, callback, user_data);
    if (cancellable) {
        /* Connecting to an already cancelled cancellable would run the handler on the
         * spot, and we would go on to show a sheet nobody is waiting for. */
        if (g_cancellable_is_cancelled(cancellable)) {
            finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
            return;
        }
        self->cancellable = g_object_ref(cancellable);
        self->cancel_handler_id = g_cancellable_connect(
            cancellable, G_CALLBACK(on_cancellable_cancelled), self, NULL);
    }
    populate_and_show(self, password_mode);
}

static void
macos_prompt_password_async(GcrPrompt           *prompt,
                            GCancellable        *cancellable,
                            GAsyncReadyCallback  callback,
                            gpointer             user_data)
{
    begin_prompt(MACOS_PROMPT(prompt), true, cancellable, callback, user_data);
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
    begin_prompt(MACOS_PROMPT(prompt), false, cancellable, callback, user_data);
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
on_sealed(GObject *source, GAsyncResult *res, gpointer user_data)
{
    (void)source; (void)user_data;
    g_autoptr(GError) err = NULL;
    if (!g_task_propagate_boolean(G_TASK(res), &err)) {
        g_message("not pairing Touch ID: %s", err->message);
        if (g_error_matches(err, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED)) {
            /* The sheet is gone, but the user ticked "Enable Touch ID": say why not. */
            g_autoptr(GNotification) n = g_notification_new("Touch ID Not Enabled");
            g_notification_set_body(n, "This keyring uses your login password. Give it a "
                                       "different password to unlock it with Touch ID.");
            g_application_send_notification(G_APPLICATION(g_gtk_app), "touchid-refused", n);
        }
    }
    cred_op_release();
}

static void
macos_prompt_close(GcrPrompt *prompt)
{
    MacosPrompt *self = MACOS_PROMPT(prompt);

    /* gnome-keyring closes the prompt without another warning once the password worked. */
    if (self->pending_seal_pw && self->result_reply == GCR_PROMPT_REPLY_CONTINUE) {
        cred_op_hold();
        g_autoptr(GCancellable) cancel =
            cred_op_start(self->pending_seal_path, g_steal_pointer(&self->pending_seal_pw),
                          seal_thread, on_sealed, NULL);
    }
    secure_free_string(&self->pending_seal_pw);

    finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
    secure_free_string(&self->result_password);
    destroy_window(self);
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
    finish_active_task(self, false, NULL, GCR_PROMPT_REPLY_CANCEL);
    destroy_window(self);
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
    g_free(self->cred_path);
    g_free(self->pending_seal_path);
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
static guint g_cred_ops = 0;     /* background seals; don't quit under them */
static guint g_bus_own_sys_id = 0;
static guint g_bus_own_priv_id = 0;

static gboolean
on_idle_timeout(gpointer user_data)
{
    GApplication *app = G_APPLICATION(user_data);
    g_idle_quit_id = 0;
    if (g_cred_ops > 0 || (g_prompter && gcr_system_prompter_get_prompting(g_prompter)))
        return G_SOURCE_REMOVE; /* re-armed when that ends */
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
cred_op_hold(void)
{
    g_cred_ops++;
}

static void
cred_op_release(void)
{
    if (--g_cred_ops == 0 && !g_demo_mode)
        reset_idle_timer(G_APPLICATION(g_gtk_app));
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
    bind_textdomain_codeset("gnome-keyring", "UTF-8");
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
    signal(SIGPIPE, SIG_IGN); /* a helper that exits early must not kill the prompt */
    disable_core_dumps();

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--demo") == 0) {
            g_demo_mode = true;
        } else if (strcmp(argv[i], "--demo-password") == 0) {
            g_demo_mode = true;
            g_demo_expanded = true;
        } else if (strcmp(argv[i], "--light") == 0) {
            g_force_light = true;
        } else if (strcmp(argv[i], "--reset-touchid") == 0) {
            g_print("Cleared saved Touch ID keyring credentials (%d files).\n", cred_delete_all());
            return 0;
        } else if (strcmp(argv[i], "--status") == 0) {
            g_autofree char *path = get_cred_path(NULL);
            g_print("Touch ID keyring paired: %s\n", cred_file_exists(path) ? "yes" : "no");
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

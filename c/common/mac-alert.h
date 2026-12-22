/* mac-alert.h - the look and small UI helpers shared by macos-polkit-agent and
 * macos-keyring-prompter: AppKit CSS, light/dark detection, icon lookup, password
 * wiping, the "wrong password" shake and entry focusing. Include after gtk.h. */
#ifndef BQ_MAC_ALERT_H
#define BQ_MAC_ALERT_H

#include <adwaita.h>
#include <gtk/gtk.h>
#include <math.h>
#include <stdbool.h>
#include <string.h>
#include <sys/resource.h>

/* ---------- Authentic macOS Dark & Light Aqua AppKit CSS ---------- */

static const char *const CSS_DARK =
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

static const char *const CSS_LIGHT =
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

/* ---------- Environment ---------- */

static inline bool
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

static inline char *
get_icon_path(const char *filename)
{
    return g_build_filename(g_get_user_data_dir(), "quickintosh", "icons", filename, NULL);
}

/* No core files: a crash must not write a typed password to disk.
 * (systemd-coredump honours RLIMIT_CORE too. PR_SET_DUMPABLE=0 would be stronger, but it
 * hides /proc/self/root from xdg-desktop-portal, which GTK needs for its settings.) */
static inline void
disable_core_dumps(void)
{
    const struct rlimit none = { 0, 0 };
    (void)setrlimit(RLIMIT_CORE, &none);
}

/* ---------- Secrets ---------- */

/* GDestroyNotify for NUL-terminated secrets. */
static inline void
secure_free(gpointer secret)
{
    if (!secret)
        return;
    explicit_bzero(secret, strlen(secret));
    g_free(secret);
}

static inline void
secure_free_string(char **ptr)
{
    if (ptr)
        g_clear_pointer(ptr, secure_free);
}

/* ---------- Widgets ---------- */

/* Focus an entry without selecting its text. gtk_widget_grab_focus() selects
 * everything, so re-focusing while the user is mid-password (e.g. when Touch ID times
 * out) would make the next key replace what they already typed. */
static inline void
focus_entry(GtkWidget *entry)
{
    GtkEditable *delegate = gtk_editable_get_delegate(GTK_EDITABLE(entry));
    if (!GTK_IS_TEXT(delegate)) {
        gtk_widget_grab_focus(entry);
        return;
    }
    if (gtk_widget_has_focus(GTK_WIDGET(delegate)))
        return;
    gtk_text_grab_focus_without_selecting(GTK_TEXT(delegate));
    gtk_editable_set_position(GTK_EDITABLE(entry), -1);
}

/* Wrapped, centered label that never makes the 260px sheet wider or taller than the
 * screen: long paths break anywhere, very long text is ellipsized (full text on hover). */
static inline void
setup_sheet_label(GtkLabel *lbl, int max_chars, int max_lines)
{
    gtk_label_set_wrap(lbl, TRUE);
    gtk_label_set_wrap_mode(lbl, PANGO_WRAP_WORD_CHAR);
    gtk_label_set_max_width_chars(lbl, max_chars);
    gtk_label_set_justify(lbl, GTK_JUSTIFY_CENTER);
    if (max_lines > 0) {
        gtk_label_set_lines(lbl, max_lines);
        gtk_label_set_ellipsize(lbl, PANGO_ELLIPSIZE_END);
    }
}

#define SHAKE_SECONDS 0.42

static inline gboolean
on_shake_frame(GtkWidget *widget, GdkFrameClock *clock, gpointer user_data)
{
    gint64 *start_us = user_data;
    gint64 now = gdk_frame_clock_get_frame_time(clock);
    if (*start_us == 0)
        *start_us = now;
    double t = (double)(now - *start_us) / G_USEC_PER_SEC;
    bool done = t >= SHAKE_SECONDS;
    int dx = done ? 0 : (int)lround(9.0 * exp(-5.0 * t) * sin(2.0 * G_PI * 8.0 * t));
    /* Centered widget: a one-sided margin of 2*dx moves it by dx. */
    gtk_widget_set_margin_start(widget, dx > 0 ? 2 * dx : 0);
    gtk_widget_set_margin_end(widget, dx < 0 ? -2 * dx : 0);
    if (done)
        g_object_set_data(G_OBJECT(widget), "bq-shake", NULL);
    return done ? G_SOURCE_REMOVE : G_SOURCE_CONTINUE;
}

/* macOS "wrong password" shake, driven by the frame clock (smooth at 40 and 60 Hz).
 * The callback belongs to the widget, so it can never outlive the dialog. */
static inline void
shake_widget(GtkWidget *widget)
{
    gboolean animate = TRUE;
    g_object_get(gtk_widget_get_settings(widget), "gtk-enable-animations", &animate, NULL);
    if (!animate)
        return;
    guint id = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(widget), "bq-shake"));
    if (id)
        gtk_widget_remove_tick_callback(widget, id);
    id = gtk_widget_add_tick_callback(widget, on_shake_frame, g_new0(gint64, 1), g_free);
    g_object_set_data(G_OBJECT(widget), "bq-shake", GUINT_TO_POINTER(id));
}

/* ---------- Stray keystroke guard ---------- */

/* These sheets take keyboard focus the moment they appear. Someone typing in another
 * window would otherwise have their next keys (and Enter) submitted as a password, which
 * counts against pam_faillock. Swallow keys, except Escape, for a moment after the sheet
 * first gets focus; nobody can react to it that fast. */
#define KEY_GUARD_US (350 * 1000)

static inline void
on_guard_active(GObject *win, GParamSpec *pspec, gpointer user_data)
{
    (void)pspec;
    gint64 *since = user_data;
    if (*since == 0 && gtk_window_is_active(GTK_WINDOW(win)))
        *since = g_get_monotonic_time();
}

static inline gboolean
on_guard_key(GtkEventControllerKey *ctrl, guint keyval, guint keycode,
             GdkModifierType state, gpointer user_data)
{
    (void)ctrl; (void)keycode; (void)state;
    const gint64 *since = user_data;
    return keyval != GDK_KEY_Escape && *since != 0 &&
           g_get_monotonic_time() - *since < KEY_GUARD_US;
}

static inline void
install_key_guard(GtkWindow *win)
{
    gint64 *since = g_new0(gint64, 1);
    g_object_set_data_full(G_OBJECT(win), "bq-key-guard", since, g_free);
    g_signal_connect(win, "notify::is-active", G_CALLBACK(on_guard_active), since);
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_guard_key), since);
    gtk_widget_add_controller(GTK_WIDGET(win), keys);
}

#endif

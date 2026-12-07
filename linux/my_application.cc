// #include <bitsdojo_window_linux/bitsdojo_window_plugin.h>
#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "global_hotkeys.h"
#include "taskbar_badge.h"
#include "tray_host.h"
// #include <webview_cef/webview_cef_plugin.h>

struct _MyApplication
{
  GtkApplication parent_instance;
  char **dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gboolean use_multi_instance()
{
  const gchar *value = g_getenv("DACCORD_MULTI_INSTANCE");
  return value != nullptr && value[0] != '\0' && g_strcmp0(value, "0") != 0;
}

static const gchar *resolve_application_id()
{
  const gchar *flatpak_id = g_getenv("FLATPAK_ID");
  if (flatpak_id != nullptr && g_application_id_is_valid(flatpak_id))
  {
    return flatpak_id;
  }
  return APPLICATION_ID;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication *application)
{
  MyApplication *self = MY_APPLICATION(application);

  // Single-instance mode: unhide (if in the system tray), unminimise, and
  // focus the existing window instead of spawning a second window (which would
  // collide on Hive storage locks).
  GList *windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr)
  {
    GtkWindow *existing = GTK_WINDOW(windows->data);
    gtk_widget_show(GTK_WIDGET(existing));
    gtk_window_deiconify(existing);
    gtk_window_present(existing);
    return;
  }

  GtkWindow *window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen *screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen))
  {
    const gchar *wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0)
    {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar)
  {
    gtk_window_set_decorated(window, TRUE);
    gtk_window_set_titlebar(window, NULL); // disables CSD
    gtk_window_set_title(window, "Daccord");
  }
  else
  {
    gtk_window_set_title(window, "Daccord");
  }

  // auto bdw = bitsdojo_window_from(window); // <--- add this line
  // bdw->setCustomFrame(true);               // <-- add this line
  gtk_window_set_default_size(window, 1280, 720); // <-- comment this line
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_enable_impeller(project, FALSE);
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView *view = fl_view_new(project);
  // g_signal_connect(view, "key_press_event", G_CALLBACK(processKeyEventForCEF), nullptr);
  // g_signal_connect(view, "key_release_event", G_CALLBACK(processKeyEventForCEF), nullptr);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Unread taskbar/dock badge over the Unity Launcher API. Lives in the runner
  // rather than a plugin because it needs nothing but the session bus.
  taskbar_badge_register(view);

  // System-wide voice hotkeys (X11 XQueryKeymap + Wayland GlobalShortcuts).
  global_hotkeys_register(view);

  // StatusNotifierWatcher D-Bus probe so close-to-tray degrades gracefully
  // when the desktop environment has no tray host.
  tray_host_register(view);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication *application, gchar ***arguments, int *exit_status)
{
  MyApplication *self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error))
  {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  // Return FALSE when handling command lines so GApplication forwards remote
  // launches (e.g. daccord:// invite links) via GApplication::command-line to
  // the primary instance's gtk/app_links listener and exits cleanly.
  const GApplicationFlags flags = g_application_get_flags(application);
  return (flags & G_APPLICATION_HANDLES_COMMAND_LINE) == 0;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication *application)
{
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication *application)
{
  global_hotkeys_shutdown();

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject *object)
{
  MyApplication *self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass *klass)
{
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication *self) {}

MyApplication *my_application_new()
{
  const GApplicationFlags flags = use_multi_instance()
      ? G_APPLICATION_NON_UNIQUE
      : static_cast<GApplicationFlags>(
            G_APPLICATION_HANDLES_COMMAND_LINE | G_APPLICATION_HANDLES_OPEN);
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", resolve_application_id(),
                                     "flags", flags,
                                     nullptr));
}

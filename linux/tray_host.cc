#include "tray_host.h"

#include <gio/gio.h>

// Probes the Linux session D-Bus for an active StatusNotifierWatcher host so
// Daccord never hides its window to an unreachable tray on desktop environments
// without AppIndicator / StatusNotifier support (e.g. vanilla GNOME or Xvfb).

namespace {

constexpr char kChannelName[] = "com.daccord.app/desktop_tray";
constexpr char kDbusName[] = "org.freedesktop.DBus";
constexpr char kDbusPath[] = "/org/freedesktop/DBus";
constexpr char kDbusInterface[] = "org.freedesktop.DBus";
constexpr char kPropertiesInterface[] = "org.freedesktop.DBus.Properties";
constexpr char kWatcherPath[] = "/StatusNotifierWatcher";
constexpr gint kProbeTimeoutMs = 500;

constexpr const char* kWatcherBusNames[] = {
    "org.kde.StatusNotifierWatcher",
    "org.freedesktop.StatusNotifierWatcher",
};

gboolean has_bus_owner(GDBusConnection* bus, const char* bus_name) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, kDbusName, kDbusPath, kDbusInterface, "NameHasOwner",
      g_variant_new("(s)", bus_name), G_VARIANT_TYPE("(b)"),
      G_DBUS_CALL_FLAGS_NONE, kProbeTimeoutMs, nullptr, &error);
  if (reply == nullptr) {
    return FALSE;
  }
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned;
}

gboolean watcher_has_registered_host(GDBusConnection* bus,
                                     const char* bus_name) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, bus_name, kWatcherPath, kPropertiesInterface, "Get",
      g_variant_new("(ss)", bus_name, "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, kProbeTimeoutMs, nullptr,
      &error);
  if (reply == nullptr) {
    // Watcher owns the bus name; assume usable if the property query fails.
    return TRUE;
  }
  g_autoptr(GVariant) inner = nullptr;
  g_variant_get(reply, "(v)", &inner);
  if (inner != nullptr && g_variant_is_of_type(inner, G_VARIANT_TYPE_BOOLEAN)) {
    return g_variant_get_boolean(inner);
  }
  return TRUE;
}

gboolean is_tray_host_available() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    return FALSE;
  }
  for (const char* bus_name : kWatcherBusNames) {
    if (has_bus_owner(bus, bus_name) &&
        watcher_has_registered_host(bus, bus_name)) {
      return TRUE;
    }
  }
  return FALSE;
}

void handle_method_call(FlMethodChannel* channel,
                        FlMethodCall* method_call,
                        gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(method_call), "isTrayHostAvailable") ==
      0) {
    g_autoptr(FlValue) result = fl_value_new_bool(is_tray_host_available());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

void tray_host_register(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // Intentionally leaked: the channel must outlive this call and lives as long
  // as the engine does.
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), kChannelName,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle_method_call,
                                            nullptr, nullptr);
}

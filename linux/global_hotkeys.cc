#include "global_hotkeys.h"

#include <dlfcn.h>
#include <gio/gio.h>

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

namespace {

constexpr char kChannelName[] = "com.daccord.app/global_hotkeys";

// XDG Desktop Portal D-Bus coordinates for Wayland global shortcuts.
constexpr char kPortalBusName[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalObjectPath[] = "/org/freedesktop/portal/desktop";
constexpr char kGlobalShortcutsIface[] =
    "org.freedesktop.portal.GlobalShortcuts";
constexpr char kRequestIface[] = "org.freedesktop.portal.Request";
constexpr char kSessionIface[] = "org.freedesktop.portal.Session";

// Standard XKB (evdev + 8) modifier keycodes matching Flutter's
// `kLinuxToPhysicalKey`.
constexpr int kX11ControlLeft = 0x25;
constexpr int kX11ControlRight = 0x69;
constexpr int kX11ShiftLeft = 0x32;
constexpr int kX11ShiftRight = 0x3E;
constexpr int kX11AltLeft = 0x40;
constexpr int kX11AltRight = 0x6C;
constexpr int kX11MetaLeft = 0x85;
constexpr int kX11MetaRight = 0x86;

constexpr guint kX11PollIntervalMs = 15;

struct X11Chord {
  std::string action;
  int keycode;
  bool control;
  bool shift;
  bool alt;
  bool meta;
  bool held;
};

struct PortalShortcut {
  std::string id;
  std::string description;
  std::string trigger;
};

using XOpenDisplayFn = void* (*)(const char*);
using XCloseDisplayFn = int (*)(void*);
using XQueryKeymapFn = int (*)(void*, char[32]);

struct GlobalHotkeysState {
  FlMethodChannel* channel = nullptr;

  // Dynamic libX11 handles (loaded lazily on X11 sessions).
  bool x11_load_attempted = false;
  void* x11_lib = nullptr;
  XOpenDisplayFn x_open_display = nullptr;
  XCloseDisplayFn x_close_display = nullptr;
  XQueryKeymapFn x_query_keymap = nullptr;

  // Active X11 watcher state (only populated during an active voice call).
  void* x11_display = nullptr;
  guint x11_timer_id = 0;
  int x11_ptt_keycode = 0;
  bool x11_ptt_down = false;
  std::vector<X11Chord> x11_chords;

  // D-Bus session bus (opened lazily).
  GDBusConnection* bus = nullptr;
  bool bus_failed = false;

  // Active Wayland portal GlobalShortcuts state.
  uint64_t portal_generation = 0;
  guint create_request_sub_id = 0;
  guint activated_sub_id = 0;
  guint deactivated_sub_id = 0;
  std::string portal_session_handle;
  std::vector<PortalShortcut> portal_shortcuts;
};

GlobalHotkeysState g_state;

// ── Shared helpers ───────────────────────────────────────────────────────────

bool is_wayland_session() {
  const gchar* wayland_display = g_getenv("WAYLAND_DISPLAY");
  if (wayland_display != nullptr && wayland_display[0] != '\0') {
    return true;
  }
  const gchar* session_type = g_getenv("XDG_SESSION_TYPE");
  return session_type != nullptr && g_strcmp0(session_type, "wayland") == 0;
}

void emit_hotkey_event(const char* action, bool pressed) {
  if (g_state.channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "action", fl_value_new_string(action));
  fl_value_set_string_take(payload, "pressed", fl_value_new_bool(pressed));
  fl_method_channel_invoke_method(g_state.channel, "onHotkeyEvent", payload,
                                  nullptr, nullptr, nullptr);
}

GDBusConnection* get_session_bus() {
  if (g_state.bus != nullptr || g_state.bus_failed) {
    return g_state.bus;
  }
  g_autoptr(GError) error = nullptr;
  g_state.bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (g_state.bus == nullptr) {
    g_state.bus_failed = true;
    g_warning("global hotkeys: no D-Bus session bus: %s",
              error != nullptr ? error->message : "unknown error");
  }
  return g_state.bus;
}

// ── X11 backend (libX11 via dlopen + XQueryKeymap polling) ──────────────────

bool ensure_x11_loaded() {
  if (g_state.x11_load_attempted) {
    return g_state.x_open_display != nullptr &&
           g_state.x_close_display != nullptr &&
           g_state.x_query_keymap != nullptr;
  }
  g_state.x11_load_attempted = true;
  g_state.x11_lib = dlopen("libX11.so.6", RTLD_LAZY);
  if (g_state.x11_lib == nullptr) {
    return false;
  }
  g_state.x_open_display = reinterpret_cast<XOpenDisplayFn>(
      dlsym(g_state.x11_lib, "XOpenDisplay"));
  g_state.x_close_display = reinterpret_cast<XCloseDisplayFn>(
      dlsym(g_state.x11_lib, "XCloseDisplay"));
  g_state.x_query_keymap = reinterpret_cast<XQueryKeymapFn>(
      dlsym(g_state.x11_lib, "XQueryKeymap"));
  return g_state.x_open_display != nullptr &&
         g_state.x_close_display != nullptr &&
         g_state.x_query_keymap != nullptr;
}

bool x11_is_available() {
  const gchar* display_env = g_getenv("DISPLAY");
  if (display_env == nullptr || display_env[0] == '\0') {
    return false;
  }
  if (!ensure_x11_loaded()) {
    return false;
  }
  void* probe = g_state.x_open_display(nullptr);
  if (probe == nullptr) {
    return false;
  }
  g_state.x_close_display(probe);
  return true;
}

bool is_x11_keycode_down(const char keys[32], int keycode) {
  if (keycode <= 0 || keycode >= 256) {
    return false;
  }
  const unsigned char byte = static_cast<unsigned char>(keys[keycode >> 3]);
  return (byte & static_cast<unsigned char>(1u << (keycode & 7))) != 0;
}

gboolean on_x11_poll(gpointer /*user_data*/) {
  if (g_state.x11_display == nullptr || g_state.x_query_keymap == nullptr) {
    g_state.x11_timer_id = 0;
    return G_SOURCE_REMOVE;
  }

  char keys[32];
  std::memset(keys, 0, sizeof(keys));
  g_state.x_query_keymap(g_state.x11_display, keys);

  if (g_state.x11_ptt_keycode > 0) {
    const bool down = is_x11_keycode_down(keys, g_state.x11_ptt_keycode);
    if (down != g_state.x11_ptt_down) {
      g_state.x11_ptt_down = down;
      emit_hotkey_event("pushToTalk", down);
    }
  }

  if (!g_state.x11_chords.empty()) {
    const bool control = is_x11_keycode_down(keys, kX11ControlLeft) ||
                         is_x11_keycode_down(keys, kX11ControlRight);
    const bool shift = is_x11_keycode_down(keys, kX11ShiftLeft) ||
                       is_x11_keycode_down(keys, kX11ShiftRight);
    const bool alt = is_x11_keycode_down(keys, kX11AltLeft) ||
                     is_x11_keycode_down(keys, kX11AltRight);
    const bool meta = is_x11_keycode_down(keys, kX11MetaLeft) ||
                      is_x11_keycode_down(keys, kX11MetaRight);

    for (auto& chord : g_state.x11_chords) {
      const bool down = is_x11_keycode_down(keys, chord.keycode) &&
                        chord.control == control && chord.shift == shift &&
                        chord.alt == alt && chord.meta == meta;
      if (!down) {
        chord.held = false;
      } else if (!chord.held) {
        chord.held = true;
        emit_hotkey_event(chord.action.c_str(), true);
      }
    }
  }

  return G_SOURCE_CONTINUE;
}

void x11_stop() {
  if (g_state.x11_timer_id != 0) {
    g_source_remove(g_state.x11_timer_id);
    g_state.x11_timer_id = 0;
  }
  if (g_state.x11_display != nullptr && g_state.x_close_display != nullptr) {
    g_state.x_close_display(g_state.x11_display);
    g_state.x11_display = nullptr;
  }
  g_state.x11_ptt_keycode = 0;
  g_state.x11_ptt_down = false;
  g_state.x11_chords.clear();
}

bool x11_start(int ptt_keycode, const std::vector<X11Chord>& chords) {
  x11_stop();
  if (ptt_keycode <= 0 && chords.empty()) {
    return false;
  }
  if (!ensure_x11_loaded()) {
    return false;
  }
  g_state.x11_display = g_state.x_open_display(nullptr);
  if (g_state.x11_display == nullptr) {
    return false;
  }
  g_state.x11_ptt_keycode = ptt_keycode;
  g_state.x11_ptt_down = false;
  g_state.x11_chords = chords;
  g_state.x11_timer_id = g_timeout_add(kX11PollIntervalMs, on_x11_poll, nullptr);
  return true;
}

// ── Wayland backend (org.freedesktop.portal.GlobalShortcuts) ────────────────

bool wayland_portal_available() {
  GDBusConnection* bus = get_session_bus();
  if (bus == nullptr) {
    return false;
  }
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, kPortalBusName, kPortalObjectPath, "org.freedesktop.DBus.Properties",
      "Get", g_variant_new("(ss)", kGlobalShortcutsIface, "version"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 500, nullptr, &error);
  if (reply == nullptr) {
    return false;
  }
  g_autoptr(GVariant) inner = nullptr;
  g_variant_get(reply, "(v)", &inner);
  if (inner == nullptr || !g_variant_is_of_type(inner, G_VARIANT_TYPE_UINT32)) {
    return false;
  }
  return g_variant_get_uint32(inner) >= 1;
}

std::string build_portal_request_path(GDBusConnection* bus,
                                      const std::string& token) {
  const gchar* unique = g_dbus_connection_get_unique_name(bus);
  std::string sender = unique != nullptr ? unique : "";
  if (!sender.empty() && sender[0] == ':') {
    sender.erase(0, 1);
  }
  for (char& ch : sender) {
    if (ch == '.') {
      ch = '_';
    }
  }
  return "/org/freedesktop/portal/desktop/request/" + sender + "/" + token;
}

void wayland_stop() {
  g_state.portal_generation++;
  if (g_state.bus != nullptr) {
    if (g_state.create_request_sub_id != 0) {
      g_dbus_connection_signal_unsubscribe(g_state.bus,
                                           g_state.create_request_sub_id);
      g_state.create_request_sub_id = 0;
    }
    if (g_state.activated_sub_id != 0) {
      g_dbus_connection_signal_unsubscribe(g_state.bus,
                                           g_state.activated_sub_id);
      g_state.activated_sub_id = 0;
    }
    if (g_state.deactivated_sub_id != 0) {
      g_dbus_connection_signal_unsubscribe(g_state.bus,
                                           g_state.deactivated_sub_id);
      g_state.deactivated_sub_id = 0;
    }
    if (!g_state.portal_session_handle.empty() &&
        g_variant_is_object_path(g_state.portal_session_handle.c_str())) {
      g_dbus_connection_call(
          g_state.bus, kPortalBusName, g_state.portal_session_handle.c_str(),
          kSessionIface, "Close", nullptr, nullptr, G_DBUS_CALL_FLAGS_NONE,
          1000, nullptr, nullptr, nullptr);
    }
  }
  g_state.portal_session_handle.clear();
  g_state.portal_shortcuts.clear();
}

void on_portal_shortcut_signal(GDBusConnection* /*connection*/,
                               const gchar* /*sender_name*/,
                               const gchar* /*object_path*/,
                               const gchar* /*interface_name*/,
                               const gchar* signal_name,
                               GVariant* parameters,
                               gpointer /*user_data*/) {
  if (g_state.portal_session_handle.empty() || parameters == nullptr) {
    return;
  }
  const gchar* session_path = nullptr;
  const gchar* shortcut_id = nullptr;
  guint64 timestamp = 0;
  g_autoptr(GVariant) options = nullptr;
  g_variant_get(parameters, "(&o&st@a{sv})", &session_path, &shortcut_id,
                &timestamp, &options);
  (void)timestamp;

  if (session_path == nullptr || shortcut_id == nullptr ||
      g_state.portal_session_handle != session_path) {
    return;
  }

  const bool activated = g_strcmp0(signal_name, "Activated") == 0;
  if (g_strcmp0(shortcut_id, "push_to_talk") == 0) {
    emit_hotkey_event("pushToTalk", activated);
  } else if (activated && g_strcmp0(shortcut_id, "toggle_mute") == 0) {
    emit_hotkey_event("toggleMute", true);
  } else if (activated && g_strcmp0(shortcut_id, "toggle_deafen") == 0) {
    emit_hotkey_event("toggleDeafen", true);
  }
}

void portal_bind_shortcuts(uint64_t generation) {
  if (generation != g_state.portal_generation || g_state.bus == nullptr ||
      g_state.portal_session_handle.empty() ||
      !g_variant_is_object_path(g_state.portal_session_handle.c_str()) ||
      g_state.portal_shortcuts.empty()) {
    return;
  }

  GVariantBuilder shortcuts_builder;
  g_variant_builder_init(&shortcuts_builder, G_VARIANT_TYPE("a(sa{sv})"));
  for (const auto& sc : g_state.portal_shortcuts) {
    GVariantBuilder props;
    g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&props, "{sv}", "description",
                          g_variant_new_string(sc.description.c_str()));
    if (!sc.trigger.empty()) {
      g_variant_builder_add(&props, "{sv}", "preferred_trigger",
                            g_variant_new_string(sc.trigger.c_str()));
    }
    g_variant_builder_add(&shortcuts_builder, "(sa{sv})", sc.id.c_str(),
                          &props);
  }

  const std::string bind_token =
      "daccord_gs_bind_" + std::to_string(generation);
  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(bind_token.c_str()));

  g_dbus_connection_call(
      g_state.bus, kPortalBusName, kPortalObjectPath, kGlobalShortcutsIface,
      "BindShortcuts",
      g_variant_new("(oa(sa{sv})sa{sv})", g_state.portal_session_handle.c_str(),
                    &shortcuts_builder, "", &options),
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 10000, nullptr, nullptr,
      nullptr);
}

void on_create_session_response(GDBusConnection* /*connection*/,
                                const gchar* /*sender_name*/,
                                const gchar* /*object_path*/,
                                const gchar* /*interface_name*/,
                                const gchar* /*signal_name*/,
                                GVariant* parameters,
                                gpointer user_data) {
  const uint64_t generation =
      static_cast<uint64_t>(reinterpret_cast<uintptr_t>(user_data));
  if (generation != g_state.portal_generation) {
    return;
  }
  if (g_state.bus != nullptr && g_state.create_request_sub_id != 0) {
    g_dbus_connection_signal_unsubscribe(g_state.bus,
                                         g_state.create_request_sub_id);
    g_state.create_request_sub_id = 0;
  }
  if (parameters == nullptr) {
    return;
  }

  guint32 response_code = 2;
  g_autoptr(GVariant) results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response_code, &results);
  if (response_code != 0 || results == nullptr) {
    return;
  }

  g_autoptr(GVariant) handle_var =
      g_variant_lookup_value(results, "session_handle", G_VARIANT_TYPE_STRING);
  if (handle_var == nullptr) {
    handle_var = g_variant_lookup_value(results, "session_handle",
                                        G_VARIANT_TYPE_OBJECT_PATH);
  }
  if (handle_var == nullptr) {
    return;
  }
  const gchar* handle_str = g_variant_get_string(handle_var, nullptr);
  if (handle_str == nullptr || !g_variant_is_object_path(handle_str)) {
    return;
  }
  g_state.portal_session_handle = handle_str;
  portal_bind_shortcuts(generation);
}

bool wayland_start(const std::vector<PortalShortcut>& shortcuts) {
  wayland_stop();
  if (shortcuts.empty() || !wayland_portal_available()) {
    return false;
  }
  GDBusConnection* bus = get_session_bus();
  if (bus == nullptr) {
    return false;
  }

  g_state.portal_generation++;
  const uint64_t generation = g_state.portal_generation;
  g_state.portal_shortcuts = shortcuts;

  const std::string req_token = "daccord_gs_req_" + std::to_string(generation);
  const std::string sess_token =
      "daccord_gs_sess_" + std::to_string(generation);
  const std::string req_path = build_portal_request_path(bus, req_token);

  g_state.create_request_sub_id = g_dbus_connection_signal_subscribe(
      bus, kPortalBusName, kRequestIface, "Response", req_path.c_str(), nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_create_session_response,
      reinterpret_cast<gpointer>(static_cast<uintptr_t>(generation)), nullptr);

  g_state.activated_sub_id = g_dbus_connection_signal_subscribe(
      bus, kPortalBusName, kGlobalShortcutsIface, "Activated",
      kPortalObjectPath, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      on_portal_shortcut_signal, nullptr, nullptr);

  g_state.deactivated_sub_id = g_dbus_connection_signal_subscribe(
      bus, kPortalBusName, kGlobalShortcutsIface, "Deactivated",
      kPortalObjectPath, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      on_portal_shortcut_signal, nullptr, nullptr);

  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(req_token.c_str()));
  g_variant_builder_add(&options, "{sv}", "session_handle_token",
                        g_variant_new_string(sess_token.c_str()));

  g_dbus_connection_call(bus, kPortalBusName, kPortalObjectPath,
                         kGlobalShortcutsIface, "CreateSession",
                         g_variant_new("(a{sv})", &options),
                         G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 5000,
                         nullptr, nullptr, nullptr);
  return true;
}

// ── MethodChannel handlers ───────────────────────────────────────────────────

FlValue* make_status_map(const char* backend,
                         const char* availability,
                         const char* detail) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "backend", fl_value_new_string(backend));
  fl_value_set_string_take(map, "availability",
                           fl_value_new_string(availability));
  if (detail != nullptr) {
    fl_value_set_string_take(map, "detail", fl_value_new_string(detail));
  }
  return map;
}

FlValue* handle_check_status() {
  if (is_wayland_session()) {
    if (wayland_portal_available()) {
      return make_status_map(
          "linuxWaylandPortal", "available",
          "Using org.freedesktop.portal.GlobalShortcuts on Wayland.");
    }
    return make_status_map(
        "linuxWaylandPortal", "portalUnavailable",
        "Your Wayland compositor does not expose the "
        "org.freedesktop.portal.GlobalShortcuts portal. Voice hotkeys will "
        "work while Daccord is focused.");
  }

  if (x11_is_available()) {
    return make_status_map("linuxX11", "available",
                           "Using X11 global key monitoring.");
  }

  return make_status_map("noop", "unsupported",
                         "No supported X11 display or Wayland GlobalShortcuts "
                         "portal was detected.");
}

FlValue* handle_start(FlValue* args) {
  x11_stop();
  wayland_stop();

  int ptt_keycode = 0;
  std::vector<X11Chord> x11_chords;
  std::vector<PortalShortcut> portal_shortcuts;
  bool has_portal_ptt = false;
  bool has_portal_chord = false;

  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* ptt = fl_value_lookup_string(args, "pushToTalk");
    if (ptt != nullptr && fl_value_get_type(ptt) == FL_VALUE_TYPE_MAP) {
      FlValue* kc = fl_value_lookup_string(ptt, "x11KeyCode");
      if (kc != nullptr && fl_value_get_type(kc) == FL_VALUE_TYPE_INT) {
        ptt_keycode = static_cast<int>(fl_value_get_int(kc));
      }
      FlValue* trig = fl_value_lookup_string(ptt, "trigger");
      FlValue* desc = fl_value_lookup_string(ptt, "description");
      std::string trigger =
          (trig != nullptr && fl_value_get_type(trig) == FL_VALUE_TYPE_STRING)
              ? fl_value_get_string(trig)
              : "";
      std::string description =
          (desc != nullptr && fl_value_get_type(desc) == FL_VALUE_TYPE_STRING)
              ? fl_value_get_string(desc)
              : "Push to Talk (Daccord)";
      portal_shortcuts.push_back({"push_to_talk", description, trigger});
      has_portal_ptt = true;
    }

    FlValue* chords = fl_value_lookup_string(args, "chords");
    if (chords != nullptr && fl_value_get_type(chords) == FL_VALUE_TYPE_LIST) {
      const size_t count = fl_value_get_length(chords);
      for (size_t i = 0; i < count; ++i) {
        FlValue* item = fl_value_get_list_value(chords, i);
        if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_MAP) {
          continue;
        }
        FlValue* act = fl_value_lookup_string(item, "action");
        if (act == nullptr || fl_value_get_type(act) != FL_VALUE_TYPE_STRING) {
          continue;
        }
        const std::string action = fl_value_get_string(act);

        FlValue* kc = fl_value_lookup_string(item, "x11KeyCode");
        if (kc != nullptr && fl_value_get_type(kc) == FL_VALUE_TYPE_INT) {
          const int keycode = static_cast<int>(fl_value_get_int(kc));
          if (keycode > 0) {
            FlValue* ctrl = fl_value_lookup_string(item, "control");
            FlValue* sh = fl_value_lookup_string(item, "shift");
            FlValue* al = fl_value_lookup_string(item, "alt");
            FlValue* me = fl_value_lookup_string(item, "meta");
            x11_chords.push_back({
                action,
                keycode,
                ctrl != nullptr && fl_value_get_type(ctrl) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(ctrl),
                sh != nullptr && fl_value_get_type(sh) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(sh),
                al != nullptr && fl_value_get_type(al) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(al),
                me != nullptr && fl_value_get_type(me) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(me),
                false,
            });
          }
        }

        const std::string portal_id =
            action == "toggleMute"
                ? "toggle_mute"
                : (action == "toggleDeafen" ? "toggle_deafen" : "");
        if (!portal_id.empty()) {
          FlValue* trig = fl_value_lookup_string(item, "trigger");
          FlValue* desc = fl_value_lookup_string(item, "description");
          std::string trigger =
              (trig != nullptr &&
               fl_value_get_type(trig) == FL_VALUE_TYPE_STRING)
                  ? fl_value_get_string(trig)
                  : "";
          std::string description =
              (desc != nullptr &&
               fl_value_get_type(desc) == FL_VALUE_TYPE_STRING)
                  ? fl_value_get_string(desc)
                  : action;
          portal_shortcuts.push_back({portal_id, description, trigger});
          has_portal_chord = true;
        }
      }
    }
  }

  if (is_wayland_session()) {
    if (wayland_start(portal_shortcuts)) {
      FlValue* map = make_status_map(
          "linuxWaylandPortal", "available",
          "Using org.freedesktop.portal.GlobalShortcuts on Wayland.");
      fl_value_set_string_take(map, "started", fl_value_new_bool(true));
      fl_value_set_string_take(map, "watchesPushToTalk",
                               fl_value_new_bool(has_portal_ptt));
      fl_value_set_string_take(map, "watchesVoiceChords",
                               fl_value_new_bool(has_portal_chord));
      return map;
    }
    FlValue* map = make_status_map(
        "linuxWaylandPortal", "portalUnavailable",
        "Your Wayland compositor does not expose the "
        "org.freedesktop.portal.GlobalShortcuts portal. Voice hotkeys will "
        "work while Daccord is focused.");
    fl_value_set_string_take(map, "started", fl_value_new_bool(false));
    fl_value_set_string_take(map, "watchesPushToTalk",
                             fl_value_new_bool(false));
    fl_value_set_string_take(map, "watchesVoiceChords",
                             fl_value_new_bool(false));
    return map;
  }

  if (x11_start(ptt_keycode, x11_chords)) {
    FlValue* map = make_status_map("linuxX11", "available",
                                   "Using X11 global key monitoring.");
    fl_value_set_string_take(map, "started", fl_value_new_bool(true));
    fl_value_set_string_take(map, "watchesPushToTalk",
                             fl_value_new_bool(ptt_keycode > 0));
    fl_value_set_string_take(map, "watchesVoiceChords",
                             fl_value_new_bool(!x11_chords.empty()));
    return map;
  }

  FlValue* map = make_status_map("noop", "unsupported",
                                 "No supported X11 display or Wayland "
                                 "GlobalShortcuts portal was detected.");
  fl_value_set_string_take(map, "started", fl_value_new_bool(false));
  fl_value_set_string_take(map, "watchesPushToTalk", fl_value_new_bool(false));
  fl_value_set_string_take(map, "watchesVoiceChords", fl_value_new_bool(false));
  return map;
}

void handle_method_call(FlMethodChannel* /*channel*/,
                        FlMethodCall* method_call,
                        gpointer /*user_data*/) {
  const gchar* method = fl_method_call_get_name(method_call);

  if (g_strcmp0(method, "checkStatus") == 0) {
    g_autoptr(FlValue) result = handle_check_status();
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }

  if (g_strcmp0(method, "start") == 0) {
    g_autoptr(FlValue) result =
        handle_start(fl_method_call_get_args(method_call));
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }

  if (g_strcmp0(method, "stop") == 0) {
    x11_stop();
    wayland_stop();
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }

  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

void global_hotkeys_register(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // Intentionally retained for the engine's lifetime (like taskbar_badge).
  g_state.channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), kChannelName,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      g_state.channel, handle_method_call, nullptr, nullptr);
}

void global_hotkeys_shutdown() {
  x11_stop();
  wayland_stop();
}

import 'dart:math' as math;

import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/e2em/models/e2em_preferences.dart';
import 'package:bonfire/features/spaces/models/space_folder.dart';
import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/utils/afk_logic.dart';
import 'package:bonfire/features/voice/utils/hotkey_keycode_map.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/theme/app_theme.dart';

/// User-facing client preferences, persisted in the `accord-settings` Hive box.
/// Distinct from server/account state ([AccordSession]); these are local-only.
class AccordSettings {
  /// Default master-server directory URL (matches the reference client).
  static const String defaultMasterServerUrl = 'https://master.daccord.gg';

  /// Per-participant (and per-stream) volume when the user hasn't set one
  /// (unity).
  static const int defaultUserVolume = 100;

  /// Highest per-participant (and per-stream) volume the slider offers on
  /// native platforms (200 % = 2× gain).
  static const int maxUserVolume = 200;

  /// Default push-to-talk key: the one left of "1" (` on QWERTY, ² on
  /// AZERTY), as a USB HID usage (`PhysicalKeyboardKey.backquote`).
  static const int defaultPushToTalkKey = 0x00070035;
  static const String defaultPushToTalkKeyLabel = '`';

  /// Per-channel notification levels — `channel_id → 'all' | 'mentions' |
  /// 'nothing'`. Missing entries fall back to the global default ("mentions").
  /// Mirrors the reference client's `Config.set_channel_notification_level`.
  static const String channelNotifAll = 'all';
  static const String channelNotifMentions = 'mentions';
  static const String channelNotifNothing = 'nothing';

  /// Camera capture resolution labels, indexed by [videoResolution]. Mirrors the
  /// reference client's `config_voice.gd` `RESOLUTION_LABELS`.
  static const List<String> videoResolutionLabels = ['480p', '720p', '1080p'];

  /// Selectable camera frame rates, matching `config_voice.gd` `FPS_OPTIONS`.
  static const List<int> videoFpsOptions = [15, 30, 60];

  /// Screen-share capture resolution labels, indexed by [screenShareResolution].
  /// 480p is available for weak uplinks; shared text is harder to read at it.
  static const List<String> screenShareResolutionLabels = [
    '480p',
    '720p',
    '1080p',
    '1440p',
    '2160p (4K)',
  ];

  /// Selectable screen-share frame rates.
  static const List<int> screenShareFpsOptions = [15, 30, 60];

  /// Default screen-share resolution index (720p): roughly half the pixel rate
  /// of 1080p60, so most machines and links can sustain it at 60 fps.
  static const int defaultScreenShareResolution = 1;

  /// Default screen-share frame rate; see [screenShareFps].
  static const int defaultScreenShareFps = 60;

  /// Default port for the local Client MCP server. Mirrors the reference
  /// client's `config_developer.gd` `mcp_port` (39101).
  static const int defaultMcpPort = 39101;

  /// Tool groups the local MCP server may expose. Mirrors the reference
  /// client's groups, minus the Godot-specific `screenshot` group.
  static const List<String> mcpToolGroups = [
    'read',
    'navigate',
    'message',
    'moderate',
    'manage',
    'space_management',
    'voice',
  ];

  /// Tool groups enabled by default when MCP is first turned on.
  static const List<String> defaultMcpAllowedGroups = ['read', 'navigate'];

  const AccordSettings({
    this.themePreset = AppThemePreset.dark,
    this.accentColor,
    this.notificationsEnabled = true,
    this.suppressEveryone = false,
    this.backgroundConnection = false,
    this.soundsEnabled = true,
    this.sfxVolume = 1.0,
    this.videoResolution = 1,
    this.videoFps = 30,
    this.screenShareResolution = defaultScreenShareResolution,
    this.screenShareFps = defaultScreenShareFps,
    this.screenShareMotionPriority = true,
    this.audioInputDeviceId = '',
    this.audioOutputDeviceId = '',
    this.videoInputDeviceId = '',
    this.inputVolume = 100,
    this.outputVolume = 100,
    this.inputSensitivity = 50,
    this.voiceAfkTimeoutMinutes = defaultAfkTimeoutMinutes,
    this.voiceAfkAutoMove = true,
    this.voiceRelayOnly = false,
    this.pushToTalk = false,
    this.pushToTalkKey = defaultPushToTalkKey,
    this.pushToTalkKeyLabel = defaultPushToTalkKeyLabel,
    this.muteHotkey,
    this.deafenHotkey,
    this.screenShareAudio = true,
    this.voiceNoiseSuppression = true,
    this.voiceEchoCancellation = true,
    this.voiceAutoGainControl = true,
    this.voiceHighQualityAudio = false,
    this.recentEmoji = const [],
    this.masterServerUrl = defaultMasterServerUrl,
    this.channelNotifications = const <String, String>{},
    this.userVolumes = const <String, int>{},
    this.locallyMutedUsers = const <String>[],
    this.acceptedRuleSpaces = const <String>[],
    this.seenWelcomeScreens = const <String>[],
    this.acknowledgedNsfwChannels = const <String>[],
    this.collapsedCategories = const <String, List<String>>{},
    this.drafts = const <String, String>{},
    this.developerMode = false,
    this.mcpEnabled = false,
    this.mcpPort = defaultMcpPort,
    this.mcpToken = '',
    this.mcpAllowedGroups = defaultMcpAllowedGroups,
    this.autoUpdateCheck = true,
    this.skippedUpdateVersion = '',
    this.lastUpdateCheckMs = 0,
    this.lastSpaceId = '',
    this.lastChannelId = '',
    this.compactMode = false,
    this.e2em = const E2emPreferences(),
    this.showEmbeds = true,
    this.closeToTray = true,
    this.convertEmoticons = true,
    this.streamerMode = false,
    this.emojiSkinTone = 0,
    this.reducedMotion = false,
    this.uiSaturation = 1.0,
    this.disabledSounds = const <String>[],
    this.uiScale = 1.0,
    this.spaceOrder = const <String>[],
    this.spaceFolders = const <SpaceFolder>[],
    this.keybinds = const <CustomKeybind>[],
    this.disabledDefaultKeybinds = const <String>[],
    this.mutedSpaces = const <String>[],
    this.hiddenSpaces = const <String>[],
    this.channelListWidth = defaultChannelListWidth,
  });

  /// Minimum / maximum UI text scale, matching the reference's `ui_scale` range.
  static const double minUiScale = 0.8;
  static const double maxUiScale = 1.4;

  /// Default / clamp range for the resizable channel-list column (desktop).
  static const double defaultChannelListWidth = 220;
  static const double minChannelListWidth = 180;
  static const double maxChannelListWidth = 420;

  final AppThemePreset themePreset;

  /// Optional accent (primary) override as an ARGB int; null = preset default.
  final int? accentColor;

  /// Whether to show local notifications for mentions.
  final bool notificationsEnabled;

  /// When true, `@everyone` mentions never raise a notification.
  final bool suppressEveryone;

  /// Android only: run a foreground service while backgrounded so the gateway
  /// connection (and with it message delivery + notifications) survives the
  /// OS freezing the app. Off by default — it shows a persistent notification
  /// and costs battery.
  final bool backgroundConnection;

  /// Whether to play SFX (message sent/received, mentions).
  final bool soundsEnabled;

  /// SFX playback volume, 0.0–1.0.
  final double sfxVolume;

  /// Camera capture resolution index into [videoResolutionLabels]
  /// (0 = 480p, 1 = 720p, 2 = 1080p).
  final int videoResolution;

  /// Camera capture frame rate (one of [videoFpsOptions]).
  final int videoFps;

  /// Screen-share capture resolution index into [screenShareResolutionLabels]
  /// (0 = 480p, 1 = 720p, 2 = 1080p, 3 = 1440p, 4 = 2160p), independent of
  /// [videoResolution].
  final int screenShareResolution;

  /// Screen-share capture frame rate (one of [screenShareFpsOptions]).
  /// Defaults to 60: screen share is mostly games and video.
  final int screenShareFps;

  /// Whether the screen-share encoder protects frame rate over resolution when
  /// short of CPU or bandwidth (WebRTC `maintainFramerate`, plus a single
  /// non-simulcast layer). Off keeps pixels sharp for mostly-static content.
  final bool screenShareMotionPriority;

  /// Selected microphone device ID (empty = system default). Applied to the
  /// LiveKit audio capture options. Mirrors `config_voice.gd` `input_device`.
  final String audioInputDeviceId;

  /// Selected speaker/output device ID (empty = system default). Only offered
  /// where the platform can honour it — see `canPickAudioOutputDevice`.
  /// Mirrors `config_voice.gd` `output_device`.
  final String audioOutputDeviceId;

  /// Selected camera device ID (empty = system default). Mirrors
  /// `config_voice.gd` `video_device`.
  final String videoInputDeviceId;

  /// Microphone input volume as a percentage, 0–200 (100 = unity). Mirrors
  /// `config_voice.gd` `input_volume`.
  final int inputVolume;

  /// Remote-audio output volume as a percentage, 0–200 (100 = unity). Mirrors
  /// `config_voice.gd` `output_volume`.
  final int outputVolume;

  /// Voice-activity sensitivity, 0–100. Higher = more sensitive (lower
  /// threshold). Mirrors `config_voice.gd` `input_sensitivity`.
  final int inputSensitivity;

  /// Minutes of inactivity (no keyboard/pointer input, no mic activity, app
  /// unfocused) before we mark ourselves AFK while connected to a voice
  /// channel. `0` turns AFK detection off. See
  /// `lib/features/voice/utils/afk_logic.dart`.
  final int voiceAfkTimeoutMinutes;

  /// Whether going AFK moves us into the space's designated AFK channel
  /// (`AccordSpace.afkChannelId`), when it defines one. The move is performed
  /// client-side by re-joining that channel — the Accord server has no
  /// move-participant route and never enforces `afk_channel_id` itself.
  final bool voiceAfkAutoMove;

  /// Require TURN relay candidates for all voice/video media connections.
  final bool voiceRelayOnly;

  /// Push-to-talk: the mic transmits only while [pushToTalkKey] is held (or
  /// the hold-to-talk button is pressed).
  final bool pushToTalk;

  /// The push-to-talk key as a physical-key USB HID usage, so the binding
  /// follows the key's position whatever the keyboard layout.
  final int pushToTalkKey;

  /// How [pushToTalkKey] is shown (its label on the layout used to bind it).
  final String pushToTalkKeyLabel;

  /// Custom Toggle Mute hotkey chord. `null` uses the platform default
  /// (`Ctrl+Shift+M` on Windows/Linux, `⌘⇧M` on macOS); [GlobalHotkeyChord.unbound]
  /// explicitly disables the hotkey.
  final GlobalHotkeyChord? muteHotkey;

  /// Custom Toggle Deafen hotkey chord. `null` uses the platform default
  /// (`Ctrl+Shift+D` on Windows/Linux, `⌘⇧D` on macOS); [GlobalHotkeyChord.unbound]
  /// explicitly disables the hotkey.
  final GlobalHotkeyChord? deafenHotkey;

  /// Share the shared browser tab or screen's audio alongside the video where
  /// the platform supports capturing it (desktop browsers).
  final bool screenShareAudio;

  /// Ask the platform to filter background noise from the microphone.
  final bool voiceNoiseSuppression;

  /// Ask the platform to cancel speaker echo picked up by the microphone.
  final bool voiceEchoCancellation;

  /// Ask the platform to level the microphone volume automatically.
  final bool voiceAutoGainControl;

  /// Publish the microphone at 128 kbps mono Opus instead of 96 kbps
  /// (music, instruments).
  final bool voiceHighQualityAudio;

  /// Most-recently-used emoji tokens (unicode chars or `name:id` custom refs),
  /// most-recent first.
  final List<String> recentEmoji;

  /// Master-server directory URL used to browse public spaces (unauthenticated).
  final String masterServerUrl;

  /// Per-channel notification overrides keyed by channel ID. A missing entry
  /// means "use the global default" (mention-only).
  final Map<String, String> channelNotifications;

  /// Per-participant voice (and per-stream) volume (0–200 %), keyed by
  /// server-qualified user ID (or `streamVolumeId(userId)` for screen-share
  /// audio). Local only: scales how loud that source sounds to us. A missing
  /// entry means 100 %.
  final Map<String, int> userVolumes;

  /// Server-qualified user or stream IDs muted for us only ("Mute for me" /
  /// "Mute stream"). Kept apart from [userVolumes] so unmuting restores the
  /// chosen volume.
  final List<String> locallyMutedUsers;

  /// Space IDs whose rules interstitial the user has accepted. Persisted so the
  /// dialog isn't reshown on every join/restart. Mirrors the reference client's
  /// `Config.set_rules_accepted` / `has_rules_accepted`.
  final List<String> acceptedRuleSpaces;

  /// Encoded `(server, space)` keys whose welcome screen has been dismissed.
  final List<String> seenWelcomeScreens;

  /// Channel IDs whose age-restricted (NSFW) gate the user has confirmed.
  /// Mirrors the reference client's persisted `nsfw_ack`.
  final List<String> acknowledgedNsfwChannels;

  /// Collapsed channel categories per space — `space_id → [category_id, ...]`.
  /// Mirrors the reference client's `Config.set_category_collapsed`.
  final Map<String, List<String>> collapsedCategories;

  /// Unsent message drafts keyed by channel ID. Mirrors the reference client's
  /// `Config.set_draft_text` / `get_draft_text`.
  final Map<String, String> drafts;

  /// Whether Developer Mode is enabled (gates the local MCP server UI). Mirrors
  /// the reference client's `config_developer.gd` `developer/enabled`.
  final bool developerMode;

  /// Whether the local Client MCP server is enabled. Requires [developerMode].
  /// Mirrors `config_developer.gd` `mcp_enabled`.
  final bool mcpEnabled;

  /// TCP port the local MCP server binds on loopback. Mirrors `mcp_port`.
  final int mcpPort;

  /// Bearer token required by MCP clients. Generated locally, never sent to the
  /// Accord server. Mirrors `mcp_token`.
  final String mcpToken;

  /// Tool groups the MCP server exposes (subset of [mcpToolGroups]). Mirrors
  /// `mcp_allowed_groups`.
  final List<String> mcpAllowedGroups;

  /// Whether the app checks for new releases on startup. Mirrors the reference
  /// client's `Config.get_auto_update_check`.
  final bool autoUpdateCheck;

  /// The release version the user permanently skipped (Skip this version).
  final String skippedUpdateVersion;

  /// Unix-millis of the last successful update check, used to throttle passive
  /// checks. Mirrors `Config.get_last_update_check` (which stores seconds).
  final int lastUpdateCheckMs;

  /// The space the user last had selected, restored on launch. Empty until a
  /// selection is made. Mirrors the reference's `Config` `last_space_id`.
  final String lastSpaceId;

  /// The channel the user last had selected, restored on launch (within
  /// [lastSpaceId]). Mirrors the reference's `last_channel_id`.
  final String lastChannelId;

  /// Compact message layout (tighter spacing, smaller avatars) vs the default
  /// cozy density. Mirrors the reference's layout-density setting.
  final bool compactMode;

  /// Profile-owned outgoing text rules, without runtime credentials.
  final E2emPreferences e2em;

  /// Local display preference, independent of message suppression flags.
  final bool showEmbeds;

  /// Desktop (Windows, macOS, Linux): closing the window hides Daccord to the
  /// system tray / menu bar instead of quitting. Ignored on mobile and web.
  final bool closeToTray;

  /// Whether text emoticons (`:)`, `<3`, `xD`, …) are replaced with the
  /// matching emoji when a message is sent or edited. On by default, matching
  /// Discord; see `applyEmoticons` in the messaging feature.
  final bool convertEmoticons;

  /// Streamer mode: hides private details (notes, invite codes) and silences
  /// notifications and message chimes while streaming or sharing the screen.
  final bool streamerMode;

  /// Default skin tone for the emoji picker and `:shortcode:` suggestions:
  /// 0 = none (yellow), 1–5 = light → dark.
  final int emojiSkinTone;

  /// Reduces/disables UI animations (route transitions etc.). Mirrors
  /// `accessibility.reduced_motion`.
  final bool reducedMotion;

  /// Colour saturation of the whole UI, 0.0 (greyscale) – 1.0 (normal).
  final double uiSaturation;

  /// Sound names (see `SoundManager.userSounds`) the user switched off one by
  /// one, while sounds as a whole stay on.
  final List<String> disabledSounds;

  /// App-wide text scale factor, clamped to [minUiScale]–[maxUiScale]. Mirrors
  /// `accessibility.ui_scale`.
  final double uiScale;

  /// Manual ordering of space icons in the rail, as an ordered list of space
  /// ids (across all servers). Spaces not listed render after, in server order.
  /// Mirrors the reference's `space_order`.
  final List<String> spaceOrder;

  /// User-defined rail folders. Mirrors the reference's `folders`.
  final List<SpaceFolder> spaceFolders;

  /// Keybinds recorded on the Keybinds settings page. They win over the
  /// built-in chords of `homeShortcutBindings` when the two clash.
  final List<CustomKeybind> keybinds;

  /// `HomeShortcut.name`s whose built-in chord the user removed or replaced
  /// on the Keybinds page.
  final List<String> disabledDefaultKeybinds;

  /// Space IDs the user has muted (per-space notification suppression). Stored
  /// client-side: accordkit exposes no server-synced notification settings.
  final List<String> mutedSpaces;

  /// Space IDs hidden from the rail *without leaving membership* — the local
  /// "Remove Server" action. The space stays joined on the server; it just isn't
  /// rendered until unhidden. Stored client-side like [spaceFolders].
  final List<String> hiddenSpaces;

  /// Width of the channel-list column on desktop, in logical pixels. Clamped to
  /// [minChannelListWidth]–[maxChannelListWidth]; persisted across restarts.
  final double channelListWidth;

  AccordSettings copyWith({
    AppThemePreset? themePreset,
    int? accentColor,
    bool clearAccentColor = false,
    bool? notificationsEnabled,
    bool? suppressEveryone,
    bool? backgroundConnection,
    bool? soundsEnabled,
    double? sfxVolume,
    int? videoResolution,
    int? videoFps,
    int? screenShareResolution,
    int? screenShareFps,
    bool? screenShareMotionPriority,
    String? audioInputDeviceId,
    String? audioOutputDeviceId,
    String? videoInputDeviceId,
    int? inputVolume,
    int? outputVolume,
    int? inputSensitivity,
    int? voiceAfkTimeoutMinutes,
    bool? voiceAfkAutoMove,
    bool? voiceRelayOnly,
    bool? pushToTalk,
    int? pushToTalkKey,
    String? pushToTalkKeyLabel,
    GlobalHotkeyChord? muteHotkey,
    bool clearMuteHotkey = false,
    GlobalHotkeyChord? deafenHotkey,
    bool clearDeafenHotkey = false,
    bool? screenShareAudio,
    bool? voiceNoiseSuppression,
    bool? voiceEchoCancellation,
    bool? voiceAutoGainControl,
    bool? voiceHighQualityAudio,
    List<String>? recentEmoji,
    String? masterServerUrl,
    Map<String, String>? channelNotifications,
    Map<String, int>? userVolumes,
    List<String>? locallyMutedUsers,
    List<String>? acceptedRuleSpaces,
    List<String>? seenWelcomeScreens,
    List<String>? acknowledgedNsfwChannels,
    Map<String, List<String>>? collapsedCategories,
    Map<String, String>? drafts,
    bool? developerMode,
    bool? mcpEnabled,
    int? mcpPort,
    String? mcpToken,
    List<String>? mcpAllowedGroups,
    bool? autoUpdateCheck,
    String? skippedUpdateVersion,
    int? lastUpdateCheckMs,
    String? lastSpaceId,
    String? lastChannelId,
    bool? compactMode,
    E2emPreferences? e2em,
    bool? showEmbeds,
    bool? closeToTray,
    bool? convertEmoticons,
    bool? streamerMode,
    int? emojiSkinTone,
    bool? reducedMotion,
    double? uiSaturation,
    List<String>? disabledSounds,
    double? uiScale,
    List<String>? spaceOrder,
    List<SpaceFolder>? spaceFolders,
    List<CustomKeybind>? keybinds,
    List<String>? disabledDefaultKeybinds,
    List<String>? mutedSpaces,
    List<String>? hiddenSpaces,
    double? channelListWidth,
  }) {
    return AccordSettings(
      themePreset: themePreset ?? this.themePreset,
      accentColor: clearAccentColor ? null : (accentColor ?? this.accentColor),
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      suppressEveryone: suppressEveryone ?? this.suppressEveryone,
      backgroundConnection: backgroundConnection ?? this.backgroundConnection,
      soundsEnabled: soundsEnabled ?? this.soundsEnabled,
      sfxVolume: sfxVolume ?? this.sfxVolume,
      videoResolution: videoResolution ?? this.videoResolution,
      videoFps: videoFps ?? this.videoFps,
      screenShareResolution:
          screenShareResolution ?? this.screenShareResolution,
      screenShareFps: screenShareFps ?? this.screenShareFps,
      screenShareMotionPriority:
          screenShareMotionPriority ?? this.screenShareMotionPriority,
      audioInputDeviceId: audioInputDeviceId ?? this.audioInputDeviceId,
      audioOutputDeviceId: audioOutputDeviceId ?? this.audioOutputDeviceId,
      videoInputDeviceId: videoInputDeviceId ?? this.videoInputDeviceId,
      inputVolume: inputVolume ?? this.inputVolume,
      outputVolume: outputVolume ?? this.outputVolume,
      inputSensitivity: inputSensitivity ?? this.inputSensitivity,
      voiceAfkTimeoutMinutes:
          voiceAfkTimeoutMinutes ?? this.voiceAfkTimeoutMinutes,
      voiceAfkAutoMove: voiceAfkAutoMove ?? this.voiceAfkAutoMove,
      voiceRelayOnly: voiceRelayOnly ?? this.voiceRelayOnly,
      pushToTalk: pushToTalk ?? this.pushToTalk,
      pushToTalkKey: pushToTalkKey ?? this.pushToTalkKey,
      pushToTalkKeyLabel: pushToTalkKeyLabel ?? this.pushToTalkKeyLabel,
      muteHotkey: clearMuteHotkey ? null : (muteHotkey ?? this.muteHotkey),
      deafenHotkey: clearDeafenHotkey
          ? null
          : (deafenHotkey ?? this.deafenHotkey),
      screenShareAudio: screenShareAudio ?? this.screenShareAudio,
      voiceNoiseSuppression:
          voiceNoiseSuppression ?? this.voiceNoiseSuppression,
      voiceEchoCancellation:
          voiceEchoCancellation ?? this.voiceEchoCancellation,
      voiceAutoGainControl: voiceAutoGainControl ?? this.voiceAutoGainControl,
      voiceHighQualityAudio:
          voiceHighQualityAudio ?? this.voiceHighQualityAudio,
      recentEmoji: recentEmoji ?? this.recentEmoji,
      masterServerUrl: masterServerUrl ?? this.masterServerUrl,
      channelNotifications: channelNotifications ?? this.channelNotifications,
      userVolumes: userVolumes ?? this.userVolumes,
      locallyMutedUsers: locallyMutedUsers ?? this.locallyMutedUsers,
      acceptedRuleSpaces: acceptedRuleSpaces ?? this.acceptedRuleSpaces,
      seenWelcomeScreens: seenWelcomeScreens ?? this.seenWelcomeScreens,
      acknowledgedNsfwChannels:
          acknowledgedNsfwChannels ?? this.acknowledgedNsfwChannels,
      collapsedCategories: collapsedCategories ?? this.collapsedCategories,
      drafts: drafts ?? this.drafts,
      developerMode: developerMode ?? this.developerMode,
      mcpEnabled: mcpEnabled ?? this.mcpEnabled,
      mcpPort: mcpPort ?? this.mcpPort,
      mcpToken: mcpToken ?? this.mcpToken,
      mcpAllowedGroups: mcpAllowedGroups ?? this.mcpAllowedGroups,
      autoUpdateCheck: autoUpdateCheck ?? this.autoUpdateCheck,
      skippedUpdateVersion: skippedUpdateVersion ?? this.skippedUpdateVersion,
      lastUpdateCheckMs: lastUpdateCheckMs ?? this.lastUpdateCheckMs,
      lastSpaceId: lastSpaceId ?? this.lastSpaceId,
      lastChannelId: lastChannelId ?? this.lastChannelId,
      compactMode: compactMode ?? this.compactMode,
      e2em: e2em ?? this.e2em,
      showEmbeds: showEmbeds ?? this.showEmbeds,
      closeToTray: closeToTray ?? this.closeToTray,
      convertEmoticons: convertEmoticons ?? this.convertEmoticons,
      streamerMode: streamerMode ?? this.streamerMode,
      emojiSkinTone: emojiSkinTone ?? this.emojiSkinTone,
      reducedMotion: reducedMotion ?? this.reducedMotion,
      uiSaturation: uiSaturation ?? this.uiSaturation,
      disabledSounds: disabledSounds ?? this.disabledSounds,
      uiScale: uiScale ?? this.uiScale,
      spaceOrder: spaceOrder ?? this.spaceOrder,
      spaceFolders: spaceFolders ?? this.spaceFolders,
      keybinds: keybinds ?? this.keybinds,
      disabledDefaultKeybinds:
          disabledDefaultKeybinds ?? this.disabledDefaultKeybinds,
      mutedSpaces: mutedSpaces ?? this.mutedSpaces,
      hiddenSpaces: hiddenSpaces ?? this.hiddenSpaces,
      channelListWidth: channelListWidth ?? this.channelListWidth,
    );
  }

  /// Resolves the active Toggle Mute hotkey for the current platform, or null
  /// when explicitly unbound.
  GlobalHotkeyChord? effectiveMuteHotkey({bool macOS = false}) {
    final custom = muteHotkey;
    if (custom == null) return defaultMuteHotkey(macOS: macOS);
    return custom.isUnbound ? null : custom;
  }

  /// Resolves the active Toggle Deafen hotkey for the current platform, or null
  /// when explicitly unbound.
  GlobalHotkeyChord? effectiveDeafenHotkey({bool macOS = false}) {
    final custom = deafenHotkey;
    if (custom == null) return defaultDeafenHotkey(macOS: macOS);
    return custom.isUnbound ? null : custom;
  }

  /// Whether the named sound (see `SoundManager.userSounds`) is enabled
  /// individually (independent of the master [soundsEnabled] toggle).
  bool isSoundEnabled(String name) => !disabledSounds.contains(name);

  /// Whether [spaceId]'s notifications are muted.
  bool isSpaceMuted(String serverKey, String spaceId) =>
      mutedSpaces.contains(ServerEntityKey(serverKey, spaceId).encoded);

  /// Whether [spaceId]'s welcome screen has been dismissed on [serverKey].
  bool isWelcomeSeen(String serverKey, String spaceId) =>
      seenWelcomeScreens.contains(ServerEntityKey(serverKey, spaceId).encoded);

  /// Whether the rules interstitial for [spaceId] has been accepted.
  bool isRulesAccepted(String serverKey, String spaceId) =>
      acceptedRuleSpaces.contains(ServerEntityKey(serverKey, spaceId).encoded);

  /// Whether the NSFW gate for [channelId] has been acknowledged.
  bool isNsfwAcknowledged(String serverKey, String channelId) =>
      acknowledgedNsfwChannels.contains(
        ServerEntityKey(serverKey, channelId).encoded,
      );

  /// Whether [categoryId] is collapsed in [spaceId]'s channel list.
  bool isCategoryCollapsed(
    String serverKey,
    String spaceId,
    String categoryId,
  ) =>
      collapsedCategories[ServerEntityKey(serverKey, spaceId).encoded]
          ?.contains(ServerEntityKey(serverKey, categoryId).encoded) ??
      false;

  /// The saved draft for [channelId], or empty string when none.
  String draftFor(String serverKey, String channelId) =>
      drafts[ServerEntityKey(serverKey, channelId).encoded] ?? '';

  /// Our local volume for [userId] on [serverKey], 0–200 % (default 100).
  int userVolume(String serverKey, String userId) =>
      userVolumes[ServerEntityKey(serverKey, userId).encoded] ??
      defaultUserVolume;

  /// Whether [userId] on [serverKey] is muted for us only.
  bool isUserLocallyMuted(String serverKey, String userId) =>
      locallyMutedUsers.contains(ServerEntityKey(serverKey, userId).encoded);

  /// Per-user and per-stream volume overrides for one server, keyed by local
  /// entity ID. Muted entries map to 0; entries without an override are absent
  /// (100 %).
  Map<String, int> userVolumesFor(String serverKey) => {
    for (final entry in userVolumes.entries)
      if (ServerEntityKey.tryDecode(entry.key) case final key?
          when key.serverKey == serverKey)
        key.entityId: entry.value,
    for (final encoded in locallyMutedUsers)
      if (ServerEntityKey.tryDecode(encoded) case final key?
          when key.serverKey == serverKey)
        key.entityId: 0,
  };

  /// Camera capture dimensions (width, height) for the selected
  /// [videoResolution].
  (int, int) get videoDimensions {
    switch (videoResolution) {
      case 0:
        return (854, 480);
      case 2:
        return (1920, 1080);
      default:
        return (1280, 720);
    }
  }

  /// Screen-share capture dimensions (width, height) for the selected
  /// [screenShareResolution].
  (int, int) get screenShareDimensions {
    switch (screenShareResolution) {
      case 0:
        return (854, 480);
      case 2:
        return (1920, 1080);
      case 3:
        return (2560, 1440);
      case 4:
        return (3840, 2160);
      default:
        return (1280, 720);
    }
  }

  /// Voice-activity speaking threshold (0–1, compared against the LiveKit
  /// audio level) derived from [inputSensitivity]. Logarithmic mapping matching
  /// `config_voice.gd`: 0% → 0.1, 50% → ~0.003, 100% → 0.0001.
  double get speakingThreshold =>
      math.pow(10.0, -1.0 - 3.0 * inputSensitivity / 100.0).toDouble();

  /// Suggested max bitrate (bits/sec) for the selected [videoResolution],
  /// matching LiveKit's 16:9 capture presets.
  int get videoBitrate {
    switch (videoResolution) {
      case 0:
        return 500000;
      case 2:
        return 3000000;
      default:
        return 1700000;
    }
  }

  /// Suggested max send bitrate (bits/sec) for the current screen-share
  /// resolution + frame rate.
  ///
  /// Far above [videoBitrate]: LiveKit's camera presets (and its slide-oriented
  /// screen-share presets) turn full-frame gameplay into a blocky smear. The
  /// 60 fps values sit at the low end of Twitch/YouTube high-motion guidance,
  /// since WebRTC encodes live and the SFU relays to every viewer. Lower frame
  /// rates scale sub-linearly: less-correlated frames each cost more.
  int get screenShareBitrate {
    final base = switch (screenShareResolution) {
      0 => 1500000, // 480p60
      2 => 6000000, // 1080p60
      3 => 9000000, // 1440p60
      4 => 16000000, // 2160p60
      _ => 3000000, // 720p60
    };
    final scale = screenShareFps <= 15
        ? 0.5
        : screenShareFps <= 30
        ? 0.7
        : 1.0;
    return (base * scale).round();
  }

  /// Returns the level set for [channelId], or null when the user hasn't
  /// overridden it (callers fall back to the default mention-only behaviour).
  String? channelNotificationLevel(String serverKey, String channelId) =>
      channelNotifications[ServerEntityKey(serverKey, channelId).encoded];

  /// Notification overrides for one server, keyed by the channels' local IDs.
  Map<String, String> channelNotificationsFor(String serverKey) => {
    for (final entry in channelNotifications.entries)
      if (ServerEntityKey.tryDecode(entry.key) case final key?
          when key.serverKey == serverKey)
        key.entityId: entry.value,
  };

  String lastSpaceFor(String serverKey) {
    final key = ServerEntityKey.tryDecode(lastSpaceId);
    return key?.serverKey == serverKey ? key!.entityId : '';
  }

  String lastChannelFor(String serverKey) {
    final key = ServerEntityKey.tryDecode(lastChannelId);
    return key?.serverKey == serverKey ? key!.entityId : '';
  }

  Map<String, dynamic> toJson() => {
    'themePreset': themePreset.name,
    'accentColor': accentColor,
    'notificationsEnabled': notificationsEnabled,
    'suppressEveryone': suppressEveryone,
    'backgroundConnection': backgroundConnection,
    'soundsEnabled': soundsEnabled,
    'sfxVolume': sfxVolume,
    'videoResolution': videoResolution,
    'videoFps': videoFps,
    'screenShareQuality': screenShareResolution,
    'screenShareFps': screenShareFps,
    'screenShareMotionPriority': screenShareMotionPriority,
    'audioInputDeviceId': audioInputDeviceId,
    'audioOutputDeviceId': audioOutputDeviceId,
    'videoInputDeviceId': videoInputDeviceId,
    'inputVolume': inputVolume,
    'outputVolume': outputVolume,
    'inputSensitivity': inputSensitivity,
    'voiceAfkTimeoutMinutes': voiceAfkTimeoutMinutes,
    'voiceAfkAutoMove': voiceAfkAutoMove,
    'voiceRelayOnly': voiceRelayOnly,
    'pushToTalk': pushToTalk,
    'pushToTalkKey': pushToTalkKey,
    'pushToTalkKeyLabel': pushToTalkKeyLabel,
    'muteHotkey': muteHotkey?.toJson(),
    'deafenHotkey': deafenHotkey?.toJson(),
    'screenShareAudio': screenShareAudio,
    'voiceNoiseSuppression': voiceNoiseSuppression,
    'voiceEchoCancellation': voiceEchoCancellation,
    'voiceAutoGainControl': voiceAutoGainControl,
    'voiceHighQualityAudio': voiceHighQualityAudio,
    'recentEmoji': recentEmoji,
    'masterServerUrl': masterServerUrl,
    'channelNotifications': channelNotifications,
    'userVolumes': userVolumes,
    'locallyMutedUsers': locallyMutedUsers,
    'acceptedRuleSpaces': acceptedRuleSpaces,
    'seenWelcomeScreens': seenWelcomeScreens,
    'acknowledgedNsfwChannels': acknowledgedNsfwChannels,
    'collapsedCategories': collapsedCategories,
    'drafts': drafts,
    'developerMode': developerMode,
    'mcpEnabled': mcpEnabled,
    'mcpPort': mcpPort,
    'mcpToken': mcpToken,
    'mcpAllowedGroups': mcpAllowedGroups,
    'autoUpdateCheck': autoUpdateCheck,
    'skippedUpdateVersion': skippedUpdateVersion,
    'lastUpdateCheckMs': lastUpdateCheckMs,
    'lastSpaceId': lastSpaceId,
    'lastChannelId': lastChannelId,
    'compactMode': compactMode,
    'e2em': e2em.toJson(),
    'showEmbeds': showEmbeds,
    'closeToTray': closeToTray,
    'convertEmoticons': convertEmoticons,
    'streamerMode': streamerMode,
    'emojiSkinTone': emojiSkinTone,
    'reducedMotion': reducedMotion,
    'uiSaturation': uiSaturation,
    'disabledSounds': disabledSounds,
    'uiScale': uiScale,
    'spaceOrder': spaceOrder,
    'spaceFolders': [for (final f in spaceFolders) f.toJson()],
    'keybinds': [for (final k in keybinds) k.toJson()],
    'disabledDefaultKeybinds': disabledDefaultKeybinds,
    'mutedSpaces': mutedSpaces,
    'hiddenSpaces': hiddenSpaces,
    'channelListWidth': channelListWidth,
  };

  factory AccordSettings.fromJson(Map<dynamic, dynamic> json) {
    final master = (json['masterServerUrl'] as String?)?.trim();
    final pttLabel = (json['pushToTalkKeyLabel'] as String?)?.trim();
    return AccordSettings(
      themePreset: AppThemePreset.fromName(json['themePreset'] as String?),
      accentColor: (json['accentColor'] as num?)?.toInt(),
      notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
      suppressEveryone: json['suppressEveryone'] as bool? ?? false,
      backgroundConnection: json['backgroundConnection'] as bool? ?? false,
      soundsEnabled: json['soundsEnabled'] as bool? ?? true,
      sfxVolume: (json['sfxVolume'] as num?)?.toDouble() ?? 1.0,
      videoResolution: (json['videoResolution'] as num?)?.toInt() ?? 1,
      videoFps: (json['videoFps'] as num?)?.toInt() ?? 30,
      // Missing screen-share keys use the motion-friendly defaults, not the
      // camera values.
      screenShareResolution: _screenShareQualityFrom(json),
      screenShareFps:
          screenShareFpsOptions.contains(
            (json['screenShareFps'] as num?)?.toInt(),
          )
          ? (json['screenShareFps'] as num).toInt()
          : defaultScreenShareFps,
      screenShareMotionPriority:
          json['screenShareMotionPriority'] as bool? ?? true,
      audioInputDeviceId: (json['audioInputDeviceId'] as String?) ?? '',
      audioOutputDeviceId: (json['audioOutputDeviceId'] as String?) ?? '',
      videoInputDeviceId: (json['videoInputDeviceId'] as String?) ?? '',
      inputVolume: (json['inputVolume'] as num?)?.toInt() ?? 100,
      outputVolume: (json['outputVolume'] as num?)?.toInt() ?? 100,
      inputSensitivity: (json['inputSensitivity'] as num?)?.toInt() ?? 50,
      voiceAfkTimeoutMinutes:
          (json['voiceAfkTimeoutMinutes'] as num?)?.toInt() ??
          defaultAfkTimeoutMinutes,
      voiceAfkAutoMove: json['voiceAfkAutoMove'] as bool? ?? true,
      voiceRelayOnly: json['voiceRelayOnly'] as bool? ?? false,
      pushToTalk: json['pushToTalk'] as bool? ?? false,
      pushToTalkKey:
          (json['pushToTalkKey'] as num?)?.toInt() ?? defaultPushToTalkKey,
      pushToTalkKeyLabel: (pttLabel == null || pttLabel.isEmpty)
          ? defaultPushToTalkKeyLabel
          : pttLabel,
      muteHotkey: GlobalHotkeyChord.fromJson(json['muteHotkey']),
      deafenHotkey: GlobalHotkeyChord.fromJson(json['deafenHotkey']),
      screenShareAudio: json['screenShareAudio'] as bool? ?? true,
      voiceNoiseSuppression: json['voiceNoiseSuppression'] as bool? ?? true,
      voiceEchoCancellation: json['voiceEchoCancellation'] as bool? ?? true,
      voiceAutoGainControl: json['voiceAutoGainControl'] as bool? ?? true,
      voiceHighQualityAudio: json['voiceHighQualityAudio'] as bool? ?? false,
      recentEmoji: [
        for (final e in (json['recentEmoji'] as List? ?? const []))
          e.toString(),
      ],
      masterServerUrl: (master == null || master.isEmpty)
          ? defaultMasterServerUrl
          : master,
      channelNotifications: {
        for (final entry
            in (json['channelNotifications'] as Map? ?? const {}).entries)
          entry.key.toString(): entry.value.toString(),
      },
      userVolumes: {
        for (final entry in (json['userVolumes'] as Map? ?? const {}).entries)
          if (entry.value is num)
            entry.key.toString(): (entry.value as num).toInt().clamp(
              0,
              maxUserVolume,
            ),
      },
      locallyMutedUsers: [
        for (final e in (json['locallyMutedUsers'] as List? ?? const []))
          e.toString(),
      ],
      acceptedRuleSpaces: [
        for (final e in (json['acceptedRuleSpaces'] as List? ?? const []))
          e.toString(),
      ],
      seenWelcomeScreens: [
        for (final e in (json['seenWelcomeScreens'] as List? ?? const []))
          e.toString(),
      ],
      acknowledgedNsfwChannels: [
        for (final e in (json['acknowledgedNsfwChannels'] as List? ?? const []))
          e.toString(),
      ],
      collapsedCategories: {
        for (final entry
            in (json['collapsedCategories'] as Map? ?? const {}).entries)
          entry.key.toString(): [
            for (final c in (entry.value as List? ?? const [])) c.toString(),
          ],
      },
      drafts: {
        for (final entry in (json['drafts'] as Map? ?? const {}).entries)
          entry.key.toString(): entry.value.toString(),
      },
      developerMode: json['developerMode'] as bool? ?? false,
      mcpEnabled: json['mcpEnabled'] as bool? ?? false,
      mcpPort: (json['mcpPort'] as num?)?.toInt() ?? defaultMcpPort,
      mcpToken: (json['mcpToken'] as String?) ?? '',
      mcpAllowedGroups: json.containsKey('mcpAllowedGroups')
          ? [
              for (final g in (json['mcpAllowedGroups'] as List? ?? const []))
                g.toString(),
            ]
          : defaultMcpAllowedGroups,
      autoUpdateCheck: json['autoUpdateCheck'] as bool? ?? true,
      skippedUpdateVersion: (json['skippedUpdateVersion'] as String?) ?? '',
      lastUpdateCheckMs: (json['lastUpdateCheckMs'] as num?)?.toInt() ?? 0,
      lastSpaceId: (json['lastSpaceId'] as String?) ?? '',
      lastChannelId: (json['lastChannelId'] as String?) ?? '',
      compactMode: json['compactMode'] as bool? ?? false,
      e2em: E2emPreferences.fromJson(json['e2em']),
      showEmbeds: json['showEmbeds'] as bool? ?? true,
      closeToTray: json['closeToTray'] as bool? ?? true,
      convertEmoticons: json['convertEmoticons'] as bool? ?? true,
      streamerMode: json['streamerMode'] as bool? ?? false,
      emojiSkinTone: ((json['emojiSkinTone'] as num?)?.toInt() ?? 0).clamp(
        0,
        5,
      ),
      reducedMotion: json['reducedMotion'] as bool? ?? false,
      uiSaturation:
          (json['uiSaturation'] as num?)?.toDouble().clamp(0.0, 1.0) ?? 1.0,
      disabledSounds: [
        for (final v in json['disabledSounds'] as List? ?? const [])
          if (v is String) v,
      ],
      uiScale:
          (json['uiScale'] as num?)?.toDouble().clamp(minUiScale, maxUiScale) ??
          1.0,
      spaceOrder: [
        for (final s in (json['spaceOrder'] as List? ?? const [])) s.toString(),
      ],
      spaceFolders: [
        for (final f in (json['spaceFolders'] as List? ?? const []))
          if (f is Map) SpaceFolder.fromJson(f),
      ],
      keybinds: [
        for (final k in (json['keybinds'] as List? ?? const []))
          if (k is Map) CustomKeybind.fromJson(k),
      ],
      disabledDefaultKeybinds: [
        for (final s in (json['disabledDefaultKeybinds'] as List? ?? const []))
          s.toString(),
      ],
      mutedSpaces: [
        for (final s in (json['mutedSpaces'] as List? ?? const []))
          s.toString(),
      ],
      hiddenSpaces: [
        for (final s in (json['hiddenSpaces'] as List? ?? const []))
          s.toString(),
      ],
      channelListWidth:
          (json['channelListWidth'] as num?)?.toDouble().clamp(
            minChannelListWidth,
            maxChannelListWidth,
          ) ??
          defaultChannelListWidth,
    );
  }
}

/// Decodes the saved screen-share quality. `screenShareQuality` indexes the
/// ladder with 480p at 0; the older `screenShareResolution` started at 720p,
/// one step up. Out-of-range values are clamped; nothing saved uses the
/// default.
int _screenShareQualityFrom(Map<dynamic, dynamic> json) {
  final current = (json['screenShareQuality'] as num?)?.toInt();
  final legacy = (json['screenShareResolution'] as num?)?.toInt();
  final index = current ?? (legacy == null ? null : legacy + 1);
  if (index == null) return AccordSettings.defaultScreenShareResolution;
  return index.clamp(0, AccordSettings.screenShareResolutionLabels.length - 1);
}

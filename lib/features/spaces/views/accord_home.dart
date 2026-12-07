import 'dart:async';
import 'package:bonfire/features/experiences/views/arcade_activity_badge.dart';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:collection/collection.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/authentication/utils/confirm_logout.dart';
import 'package:bonfire/features/embed/embed_mode.dart';
import 'package:bonfire/features/channels/views/channel_context_menu.dart';
import 'package:bonfire/features/channels/views/channel_management.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:bonfire/features/channels/models/open_tab.dart';
import 'package:bonfire/features/channels/utils/channel_reorder.dart';
import 'package:bonfire/features/channels/utils/mark_channel_read.dart';
import 'package:bonfire/features/channels/utils/channel_sort.dart';
import 'package:bonfire/features/developer/services/mcp_home_bridge.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/views/accord_member_list.dart';
import 'package:bonfire/features/member/views/accord_member_popout.dart';
import 'package:bonfire/features/member/views/profile_extras.dart'
    show StreamerModeBar;
import 'package:bonfire/features/member/views/remote_origin_badge.dart';
import 'package:bonfire/features/onboarding/models/onboarding_step.dart';
import 'package:bonfire/features/onboarding/views/onboarding_anchors.dart';
import 'package:bonfire/features/messaging/views/thread_view.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/message_jump.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/server/views/add_server_dialog.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/controllers/role_preview.dart';
import 'package:bonfire/features/spaces/models/home_layout.dart';
import 'package:bonfire/features/spaces/models/space_folder.dart';
import 'package:bonfire/features/spaces/services/create_space.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:bonfire/features/spaces/utils/leave_space.dart';
import 'package:bonfire/features/spaces/utils/space_display.dart';
import 'package:bonfire/features/spaces/utils/web_channel_url.dart';
import 'package:bonfire/features/spaces/views/keyboard_shortcuts_dialog.dart';
import 'package:bonfire/features/spaces/views/quick_switcher.dart';
import 'package:bonfire/features/spaces/views/role_preview_banner.dart';
import 'package:bonfire/features/spaces/views/accord_discovery.dart';
import 'package:bonfire/features/spaces/views/accord_gates.dart';
import 'package:bonfire/features/spaces/views/accord_channel_reorder.dart';
import 'package:bonfire/features/spaces/views/accord_invites.dart';
import 'package:bonfire/features/spaces/views/accord_search.dart';
import 'package:bonfire/features/spaces/views/space_events.dart';
import 'package:bonfire/features/spaces/views/welcome_screen.dart'
    show WelcomeScreenGate;
import 'package:bonfire/features/spaces/views/rail_draggable.dart';
import 'package:bonfire/features/user/views/self_status_button.dart';
import 'package:bonfire/features/user/views/user_panel.dart';
import 'package:bonfire/features/user/views/accord_direct_messages.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings.dart';
import 'package:bonfire/features/updates/controllers/update_controller.dart';
import 'package:bonfire/features/updates/views/update_banner.dart';
import 'package:bonfire/features/updates/views/web_update_prompt.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/events/services/accord_event_handler.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/components/color_swatch_chip.dart';
import 'package:bonfire/shared/components/context_menu.dart';
import 'package:bonfire/shared/components/drawer_swipe_area.dart';
import 'package:bonfire/shared/components/horizontal_wheel_scroll.dart';
import 'package:bonfire/shared/components/server_unreachable.dart';
import 'package:bonfire/shared/app_info.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/pointer_anchor.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/text_prompt_dialog.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show isVoiceChannelFull, isVoiceDoubleTap, voiceOccupancyLabel;
import 'package:bonfire/features/voice/views/voice_bar.dart';
import 'package:bonfire/features/voice/views/voice_moderation_menu.dart'
    show VoiceMoveDrag, moveVoiceParticipant;
import 'package:bonfire/features/voice/views/voice_participants.dart';
import 'package:bonfire/features/voice/views/voice_pip_overlay.dart';
import 'package:bonfire/features/voice/views/voice_view.dart'
    show setVoiceViewExpanded, voiceViewExpanded;
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

part 'accord_home_rail.dart';
part 'accord_home_rail_tiles.dart';
part 'accord_home_rail_folders.dart';
part 'accord_home_space_actions.dart';
part 'accord_home_tabs.dart';
part 'accord_home_channels.dart';
part 'accord_home_channel_rows.dart';
part 'accord_home_channel_drag.dart';

/// The primary Accord screen: a three-pane view (space rail → channel list →
/// message history) wired to the Accord controllers.
class AccordHomeScreen extends ConsumerStatefulWidget {
  const AccordHomeScreen({
    super.key,
    this.initialSpaceId,
    this.initialChannelId,
    this.initialChannelName,
    this.initialMessageId,
  });

  /// A space to focus as soon as the screen mounts (e.g. when arriving from the
  /// admin panel's "Open"). Takes precedence over the restored last selection.
  final String? initialSpaceId;
  final String? initialChannelId;
  final String? initialChannelName;
  final String? initialMessageId;

  @override
  ConsumerState<AccordHomeScreen> createState() => _AccordHomeScreenState();
}

class _AccordHomeScreenState extends ConsumerState<AccordHomeScreen> {
  // A space navigated to from the rail whose default channel should auto-open as
  // a tab once its channels load. Cleared as soon as a tab is opened/activated.
  String? _pendingOpenSpaceId;
  String? _pendingChannelId;
  String? _pendingChannelName;
  String? _pendingMessageId;
  String? _deepLinkChannelInFlight;
  bool _deepLinkFailureScheduled = false;
  // The channel id currently being auto-opened in a post-frame callback, used to
  // avoid scheduling the same open twice while the gateway round-trips.
  String? _autoOpenInFlight;
  // The space we've already run the rules interstitial check for this session.
  String? _rulesCheckedSpaceId;
  // Member-list visibility, toggled by the user and by the MCP `navigate` group.
  bool _memberListVisible = true;

  /// The layout in force when the voice view went full screen, kept while it
  /// stays so: the screen getting wider must not switch layouts, which would
  /// rebuild the voice view (and its video renderers) from scratch.
  HomeLayout? _expandedLayout;

  // Live channel-list width while the user drags the divider; null when not
  // dragging (the persisted [AccordSettings.channelListWidth] is used instead).
  // Kept local so each drag frame doesn't write to Hive — the final width is
  // persisted on drag end.
  double? _dragChannelWidth;

  /// Scaffold for the narrow (mobile) layout, so the channel-list drawer and
  /// member-list end-drawer can be opened/closed programmatically.
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _pendingOpenSpaceId = widget.initialSpaceId;
    _pendingChannelId = widget.initialChannelId;
    _pendingChannelName = widget.initialChannelName;
    _pendingMessageId = widget.initialMessageId;
    mcpHomeBridge.registerAll(_mcpNavHandlers());
    trackMemberPopoutAnchor();
    trackPointerAnchor();
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    // Landing here directly — a web reload or a shared `/spaces?channel=…`
    // link — skips the sign-in screen, which is where the saved session is
    // normally restored. Restore it here, or hand over to sign-in; the auth
    // listener in [build] only reacts to *changes*, so an initial logged-out
    // state would otherwise leave an empty shell saying the server is
    // unreachable.
    if (ref.read(accordAuthProvider) is! AccordAuthLoggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreOrRedirect());
    }
    // Passive, throttled startup update check (gated on the setting).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(updateControllerProvider.notifier).maybeCheckOnStartup();
      }
    });
  }

  @override
  void didUpdateWidget(AccordHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSpaceId != widget.initialSpaceId ||
        oldWidget.initialChannelId != widget.initialChannelId ||
        oldWidget.initialChannelName != widget.initialChannelName ||
        oldWidget.initialMessageId != widget.initialMessageId) {
      _pendingOpenSpaceId = widget.initialSpaceId;
      _pendingChannelId = widget.initialChannelId;
      _pendingChannelName = widget.initialChannelName;
      _pendingMessageId = widget.initialMessageId;
      _deepLinkChannelInFlight = null;
      _deepLinkFailureScheduled = false;
    }
  }

  @override
  void dispose() {
    threadPanelHost.attached = false;
    threadPanelHost.close();
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    mcpHomeBridge.clear();
    accordVisibleChannel = null;
    super.dispose();
  }

  /// App-wide shortcuts (Ctrl+K / ⌘+K, Alt+↑/↓, Ctrl+Shift+M, …). Uses a
  /// hardware-level handler rather than a `Shortcuts` widget so chords work
  /// regardless of focus, including when nothing is focused after clicking the
  /// channel list. Active only while the home screen is the current route so
  /// dialogs and pushed pages keep their own keys.
  bool _onGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    final mods = HardwareKeyboard.instance;
    final hasChordModifier =
        mods.isControlPressed || mods.isMetaPressed || mods.isAltPressed;
    if (!hasChordModifier &&
        !isFunctionKey(event.logicalKey) &&
        _isTextInputFocused()) {
      return false;
    }
    final settings = ref.read(settingsControllerProvider);
    final shortcut = matchHomeShortcutEvent(
      event,
      keyboard: mods,
      custom: settings.keybinds,
      disabledDefaults: settings.disabledDefaultKeybinds,
    );
    if (shortcut == null) return false;
    unawaited(_runShortcut(shortcut));
    return true;
  }

  bool _isTextInputFocused() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    return focusContext.widget is EditableText ||
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  Future<void> _runShortcut(HomeShortcut shortcut) async {
    final shown = mcpHomeBridge.state;
    final activeKey = ref.read(connectionsControllerProvider).activeKey;
    switch (shortcut) {
      case HomeShortcut.quickSwitcher:
        final target = await showQuickSwitcher(context);
        if (target == null || !mounted || activeKey == null) return;
        _selectSpace(activeKey, target.spaceId);
        await _openChannel(target.channelId, spaceId: target.spaceId);
      case HomeShortcut.previousChannel:
      case HomeShortcut.nextChannel:
        final spaceId = shown.spaceId;
        if (spaceId == null || activeKey == null) return;
        final channels =
            ref.read(accordChannelsControllerProvider(activeKey, spaceId)) ??
            const <AccordChannel>[];
        final next = adjacentId(
          orderedNavigableChannelIds(channels),
          shown.channelId,
          forward: shortcut == HomeShortcut.nextChannel,
        );
        if (next != null && next != shown.channelId) {
          await _openChannel(next, spaceId: spaceId);
        }
      case HomeShortcut.previousSpace:
      case HomeShortcut.nextSpace:
        if (ref.read(embedModeProvider)) return;
        final current = activeKey == null || shown.spaceId == null
            ? null
            : ServerEntityKey(activeKey, shown.spaceId!).encoded;
        final next = adjacentId(
          _railSpaceKeys(),
          current,
          forward: shortcut == HomeShortcut.nextSpace,
        );
        if (next == null || next == current) return;
        final target = ServerEntityKey.tryDecode(next);
        if (target != null) _selectSpace(target.serverKey, target.entityId);
      case HomeShortcut.toggleMute:
        ref.read(voiceControllerProvider.notifier).toggleMute();
      case HomeShortcut.toggleDeafen:
        ref.read(voiceControllerProvider.notifier).toggleDeafen();
      case HomeShortcut.toggleMembers:
        final scaffold = _scaffoldKey.currentState;
        if (scaffold != null && scaffold.hasEndDrawer) {
          if (scaffold.isEndDrawerOpen) {
            scaffold.closeEndDrawer();
          } else {
            scaffold.openEndDrawer();
          }
        } else {
          setState(() => _memberListVisible = !_memberListVisible);
        }
      case HomeShortcut.openSettings:
        context.push('/settings');
      case HomeShortcut.showShortcuts:
        await showKeyboardShortcutsDialog(context);
    }
  }

  /// The rail's spaces (every connection, minus hidden ones) as encoded
  /// entity keys, in the order the rail draws them.
  List<String> _railSpaceKeys() {
    final connections = ref.read(connectionsControllerProvider);
    final settings = ref.read(settingsControllerProvider);
    final live = ref.read(spacesControllerProvider);
    final keys = <String>[];
    for (final conn in connections.connections) {
      final spaces = conn.key == connections.activeKey
          ? (live ?? conn.spaces)
          : conn.spaces;
      for (final space in spaces) {
        final key = ServerEntityKey(conn.key, space.id).encoded;
        if (!settings.hiddenSpaces.contains(key)) keys.add(key);
      }
    }
    return orderBySavedOrder(keys, settings.spaceOrder);
  }

  /// Restores a saved session when landing directly on `/spaces` without an
  /// active login, or sends the user to sign-in when nothing can be restored.
  Future<void> _restoreOrRedirect() async {
    if (!mounted) return;
    final notifier = ref.read(accordAuthProvider.notifier);
    AccordAuthState restored;
    try {
      restored = await notifier.restoreSession();
    } catch (e, st) {
      debugPrint('Session restore from /spaces failed: $e\n$st');
      restored = ref.read(accordAuthProvider);
    }
    if (!mounted) return;
    if (restored is! AccordAuthLoggedIn &&
        ref.read(accordAuthProvider) is! AccordAuthLoggedIn) {
      _goToSignInIfOnAppRoute();
    }
  }

  /// Navigates to `/` unless the router has already moved onto a sign-in route
  /// (e.g. a `?connect=` web entry link routing straight to `/login`).
  void _goToSignInIfOnAppRoute() {
    if (!mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final path = router.routeInformationProvider.value.uri.path;
    if (path == '/' || path == '/login' || path == '/register') return;
    router.go('/');
  }

  /// Navigation handlers the local MCP server's `navigate` tools delegate to.
  /// Each receives the argument map already resolved by the tools layer and
  /// returns an MCP result map.
  Map<String, McpNavHandler> _mcpNavHandlers() => {
    'select_space': (args) async {
      _selectSpace(args['server_key'] as String, args['space_id'] as String);
      return {'ok': true};
    },
    'select_channel': (args) async {
      await _openChannel(
        args['channel_id'] as String,
        spaceId: args['space_id'] as String,
      );
      return {'ok': true};
    },
    'open_dm': (args) async {
      if (!mounted) return _mcpUnmounted;
      showAccordDirectMessages(context);
      return {'ok': true};
    },
    'open_settings': (args) async {
      if (!mounted) return _mcpUnmounted;
      context.push('/settings');
      return {'ok': true};
    },
    'open_discovery': (args) async {
      if (!mounted) return _mcpUnmounted;
      showAccordDiscovery(context);
      return {'ok': true};
    },
    'open_thread': (args) async {
      if (!mounted) return _mcpUnmounted;
      final channelId = args['channel_id'] as String;
      final messageId = args['message_id'] as String;
      final root = ref
          .read(
            accordMessagesControllerProvider(
              ref.readActiveServerKey() ?? '',
              channelId,
            ),
          )
          ?.firstWhereOrNull((m) => m.id == messageId);
      if (root == null) return {'error': 'Message not loaded'};
      showAccordThread(context, channelId: channelId, root: root);
      return {'ok': true};
    },
    // Reveals the *current* call's channel; it never joins one (matching the
    // rest of the app after #202 — navigation is never a connect). It stays an
    // error when nothing is connected rather than silently joining something:
    // `select_channel` already opens any voice channel's lobby.
    'open_voice_view': (args) async {
      if (!mounted) return _mcpUnmounted;
      final voice = ref.read(voiceControllerProvider);
      if (!voice.isConnected) {
        return {'error': 'Not connected to a voice channel'};
      }
      await _openChannel(voice.channelId!, spaceId: voice.spaceId!);
      return {'ok': true};
    },
    'toggle_member_list': (args) async {
      if (!mounted) return _mcpUnmounted;
      setState(() => _memberListVisible = !_memberListVisible);
      return {'ok': true, 'visible': _memberListVisible};
    },
    'toggle_search': (args) async {
      if (!mounted) return _mcpUnmounted;
      final spaceId = mcpHomeBridge.state.spaceId;
      if (spaceId == null || spaceId.isEmpty) {
        return {'error': 'No space selected'};
      }
      final selection = await showAccordSearch(context, spaceId: spaceId);
      if (mounted && selection != null) _openSearchSelection(selection);
      return {'ok': true};
    },
  };

  static const Map<String, dynamic> _mcpUnmounted = {
    'error': 'Home screen not mounted',
  };

  /// Selects [spaceId] on connection [serverKey] from the rail. Flips the active
  /// connection when it differs, then either re-activates the most recent open
  /// tab for that space or, when none exists, auto-opens its default channel
  /// (mirrors the reference client jumping to a server's last/first channel).
  void _selectSpace(String serverKey, String spaceId) {
    final connections = ref.read(connectionsControllerProvider);
    if (serverKey != connections.activeKey) {
      ref.read(accordAuthProvider.notifier).setActiveServer(serverKey);
    }
    final existing = ref
        .read(openTabsControllerProvider)
        .tabs
        .lastWhereOrNull(
          (t) => t.serverKey == serverKey && t.spaceId == spaceId,
        );
    if (existing != null) {
      ref.read(openTabsControllerProvider.notifier).activate(existing.key);
      setState(() => _pendingOpenSpaceId = null);
      markChannelRead(ref, existing.channelId);
      syncWebChannelUrl(
        spaceId: existing.spaceId,
        channelId: existing.channelId,
      );
    } else {
      setState(() => _pendingOpenSpaceId = spaceId);
    }
  }

  /// Activates an already-open [tab] (from the tab strip), flipping the active
  /// server when the tab lives on a different connection.
  void _selectTab(OpenTab tab) {
    final connections = ref.read(connectionsControllerProvider);
    if (tab.serverKey != connections.activeKey) {
      ref.read(accordAuthProvider.notifier).setActiveServer(tab.serverKey);
    }
    ref.read(openTabsControllerProvider.notifier).activate(tab.key);
    setState(() => _pendingOpenSpaceId = null);
    markChannelRead(ref, tab.channelId);
    ref
        .read(settingsControllerProvider.notifier)
        .setLastSelection(tab.serverKey, tab.spaceId, tab.channelId);
    syncWebChannelUrl(spaceId: tab.spaceId, channelId: tab.channelId);
  }

  /// Opens (or switches to) a tab for [channelId] in [spaceId] on the active
  /// server. Preserves the NSFW gate and voice-join behaviour the single
  /// selection used to carry.
  Future<bool> _openChannel(String channelId, {required String spaceId}) async {
    final activeKey = ref.read(connectionsControllerProvider).activeKey;
    if (activeKey == null) return false;
    final channel = ref
        .read(accordChannelsControllerProvider(activeKey, spaceId))
        ?.firstWhereOrNull((c) => c.id == channelId);
    if (channel != null && channel.nsfw) {
      final ok = await confirmNsfwGate(
        context,
        ref,
        channelId: channelId,
        channelName: channel.name ?? 'channel',
      );
      if (!ok || !mounted) return false;
    }
    // Opening a voice channel never connects: the message pane renders the voice
    // view, which shows the lobby (participants + chat + a "Join Voice" button)
    // until the user explicitly joins. An accidental click used to be an
    // unmuted, audible join — see issue #202. The explicit join affordances are
    // the lobby button, the channel row's hover button / double-click, and the
    // row's context menu.
    ref
        .read(openTabsControllerProvider.notifier)
        .open(
          OpenTab(
            channelId: channelId,
            spaceId: spaceId,
            serverKey: activeKey,
            name: channel?.name ?? channelId,
          ),
        );
    // Voice channels carry a text chat and so carry unread state like any other
    // channel; opening one clears it exactly the same way (the ack matters most
    // here — a voice channel's messages are rarely cached, so without the
    // `last_message_id` fallback the badge would come back on every connect).
    markChannelRead(ref, channelId, fallbackMessageId: channel?.lastMessageId);
    setState(() => _pendingOpenSpaceId = null);
    ref
        .read(settingsControllerProvider.notifier)
        .setLastSelection(activeKey, spaceId, channelId);
    syncWebChannelUrl(spaceId: spaceId, channelId: channelId);
    return true;
  }

  /// Opens an exact channel destination once its cache is available, then
  /// fetches and opens a shared thread/message root. The direct fetch means a
  /// link still works when the target is older than the initial history page.
  void _scheduleDeepLinkOpen(AccordChannel channel, String spaceId) {
    final serverKey = ref.readActiveServerKey();
    if (serverKey == null) return;
    final channelKey = ServerEntityKey(serverKey, channel.id).encoded;
    if (_deepLinkChannelInFlight == channelKey) return;
    _deepLinkChannelInFlight = channelKey;
    final messageId = _pendingMessageId;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || ref.readActiveServerKey() != serverKey) return;
      final opened = await _openChannel(channel.id, spaceId: spaceId);
      if (!mounted || ref.readActiveServerKey() != serverKey) return;
      _deepLinkChannelInFlight = null;
      if (!opened) return;

      setState(() {
        _pendingChannelId = null;
        _pendingChannelName = null;
        _pendingMessageId = null;
      });
      if (messageId == null || messageId.isEmpty) return;

      // Standard text channels jump directly in the message pane (loading
      // older history if needed and highlighting the target row). Non-timeline
      // channel types (forum/voice/arcade) keep the direct thread-panel fallback.
      if (channel.type != 'forum' &&
          channel.type != 'voice' &&
          channel.type != 'arcade') {
        ref
            .read(messageJumpProvider.notifier)
            .request(channel.id, messageId, serverKey: serverKey);
        return;
      }

      final cached = ref
          .read(accordMessagesControllerProvider(serverKey, channel.id))
          ?.firstWhereOrNull((message) => message.id == messageId);
      var root = cached;
      if (root == null) {
        final client = ref.accordClient;
        final result = client == null
            ? null
            : await client.messages.fetch(channel.id, messageId);
        if (result?.data case final AccordMessage message) root = message;
      }
      if (!mounted || ref.readActiveServerKey() != serverKey) return;
      if (root == null) {
        showInfoSnack(context, 'The linked message is unavailable.');
        return;
      }
      showAccordThread(
        context,
        channelId: channel.id,
        root: root,
        spaceId: spaceId,
      );
    });
  }

  void _openSearchSelection(AccordSearchSelection selection) {
    setState(() {
      _pendingChannelId = selection.channelId;
      _pendingChannelName = null;
      _pendingMessageId = selection.messageId;
    });
  }

  void _scheduleDeepLinkFailure() {
    if (_deepLinkFailureScheduled) return;
    _deepLinkFailureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _pendingChannelId = null;
        _pendingChannelName = null;
        _pendingMessageId = null;
      });
      showInfoSnack(context, 'The linked channel is unavailable.');
    });
  }

  /// Auto-opens [channel] as a tab once its space's channels have loaded (used
  /// for the fresh-login default and rail navigation to a space with no tab).
  void _scheduleAutoOpen(AccordChannel channel, String spaceId) {
    if (_autoOpenInFlight == channel.id) return;
    _autoOpenInFlight = channel.id;
    final activeKey = ref.read(connectionsControllerProvider).activeKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoOpenInFlight = null;
      if (!mounted || activeKey == null) return;
      ref
          .read(openTabsControllerProvider.notifier)
          .open(
            OpenTab(
              channelId: channel.id,
              spaceId: spaceId,
              serverKey: activeKey,
              name: channel.name ?? channel.id,
            ),
          );
      markChannelRead(
        ref,
        channel.id,
        fallbackMessageId: channel.lastMessageId,
      );
      ref
          .read(settingsControllerProvider.notifier)
          .setLastSelection(activeKey, spaceId, channel.id);
      syncWebChannelUrl(spaceId: spaceId, channelId: channel.id, replace: true);
      if (_pendingOpenSpaceId != null) {
        setState(() => _pendingOpenSpaceId = null);
      }
    });
  }

  /// Shows the rules interstitial once when a space with a rules channel is
  /// first opened this session.
  void _maybeCheckRules(AccordSpace? space) {
    if (space == null || space.id == _rulesCheckedSpaceId) return;
    _rulesCheckedSpaceId = space.id;
    if (space.rulesChannelId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowRulesInterstitial(context, ref, space: space);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accordAuthProvider, (previous, next) {
      if (next is! AccordAuthLoggedIn) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _goToSignInIfOnAppRoute(),
        );
      }
    });

    // Keep the active connection in step with the active tab — closing a tab can
    // hand focus to one on a different server, which must become active for its
    // panes to load.
    ref.listen(openTabsControllerProvider.select((s) => s.activeTab), (
      previous,
      next,
    ) {
      if (next == null) return;
      final activeKey = ref.read(connectionsControllerProvider).activeKey;
      if (next.serverKey != activeKey) {
        ref.read(accordAuthProvider.notifier).setActiveServer(next.serverKey);
      }
    });

    // Prune tabs belonging to a server that was logged out / removed.
    ref.listen(
      connectionsControllerProvider.select(
        (s) => s.connections.map((c) => c.key).toSet(),
      ),
      (previous, next) {
        if (previous == null) return;
        final removed = previous.difference(next);
        if (removed.isEmpty) return;
        final notifier = ref.read(openTabsControllerProvider.notifier);
        for (final key in removed) {
          notifier.removeForServer(key);
        }
      },
    );

    final colors = BonfireThemeExtension.of(context);
    final auth = ref.watch(accordAuthProvider);
    if (auth is! AccordAuthLoggedIn) {
      return ColoredBox(
        color: colors.background,
        child: const LoadingView(),
      );
    }

    final spaces = ref.watch(spacesControllerProvider);
    final activeKey = ref.watch(
      connectionsControllerProvider.select((s) => s.activeKey),
    );
    final activeTab = ref.watch(
      openTabsControllerProvider.select((s) => s.activeTab),
    );

    // Resolve which space drives the channel list / member pane.
    String? effectiveSpaceId;
    if (_pendingOpenSpaceId != null &&
        (spaces?.any((s) => s.id == _pendingOpenSpaceId) ?? false)) {
      effectiveSpaceId = _pendingOpenSpaceId;
    } else if (activeTab != null &&
        activeTab.serverKey == activeKey &&
        (spaces?.any((s) => s.id == activeTab.spaceId) ?? false)) {
      effectiveSpaceId = activeTab.spaceId;
    } else if (spaces != null && spaces.isNotEmpty) {
      // No pending/active selection (e.g. a fresh launch with no open tabs):
      // restore the last selected space when it still exists, else default to
      // the first. Mirrors the reference's `last_space_id` restore.
      final lastSpaceId = ref
          .read(settingsControllerProvider)
          .lastSpaceFor(activeKey ?? '');
      effectiveSpaceId =
          lastSpaceId.isNotEmpty && spaces.any((s) => s.id == lastSpaceId)
          ? lastSpaceId
          : spaces.first.id;
    }

    _maybeCheckRules(spaces?.firstWhereOrNull((s) => s.id == effectiveSpaceId));

    final channels = effectiveSpaceId == null
        ? null
        : ref.watch(
            accordChannelsControllerProvider(
              ref.readActiveServerKey() ?? '',
              effectiveSpaceId,
            ),
          );

    final firstText = channels?.where((c) => c.type == 'text').firstOrNull;

    // The channel shown in the message pane: the active tab when it lives in the
    // shown space, otherwise the space's default channel (auto-opened as a tab).
    String? shownChannelId;
    final activeTabHere =
        activeTab != null &&
        activeTab.serverKey == activeKey &&
        (channels?.any((c) => c.id == activeTab.channelId) ?? false);
    final requestedChannel = channels == null
        ? null
        : resolveDeepLinkChannel(
            channels,
            channelId: _pendingChannelId,
            channelName: _pendingChannelName,
          );
    final hasPendingChannel =
        _pendingChannelId != null || _pendingChannelName != null;
    if (requestedChannel != null && effectiveSpaceId != null) {
      shownChannelId = requestedChannel.id;
      _scheduleDeepLinkOpen(requestedChannel, effectiveSpaceId);
    } else if (hasPendingChannel && channels != null) {
      _scheduleDeepLinkFailure();
    } else if (activeTabHere) {
      shownChannelId = activeTab.channelId;
    } else if (effectiveSpaceId != null && channels != null) {
      // Restore the last selected channel within the restored space when it
      // still exists; otherwise fall back to the space's first text channel.
      // Routed through [_scheduleAutoOpen] (not [_openChannel]) so restoring a
      // voice channel shows its lobby instead of auto-rejoining the call.
      final settings = ref.read(settingsControllerProvider);
      final lastSpaceId = settings.lastSpaceFor(activeKey ?? '');
      final lastChannelId = settings.lastChannelFor(activeKey ?? '');
      final lastChannel =
          lastSpaceId == effectiveSpaceId && lastChannelId.isNotEmpty
          ? channels.firstWhereOrNull((c) => c.id == lastChannelId)
          : null;
      final restore = lastChannel ?? firstText;
      if (restore != null) {
        shownChannelId = restore.id;
        _scheduleAutoOpen(restore, effectiveSpaceId);
      }
    }

    // Let the notification layer skip the channel that's on screen.
    if (ModalRoute.of(context)?.isCurrent != false) {
      accordVisibleChannel = activeKey == null || shownChannelId == null
          ? null
          : (serverKey: activeKey, channelId: shownChannelId);
    }

    mcpHomeBridge.setStateReader(
      () => (
        spaceId: effectiveSpaceId,
        channelId: shownChannelId,
        memberListVisible: _memberListVisible,
      ),
    );

    final shownSpaceId = effectiveSpaceId;

    void switchAccount() => context.push('/switcher');
    void openSettings() => context.push('/settings');
    Future<void> logout() async {
      if (!await confirmLogout(context)) return;
      if (!context.mounted) return;
      ref.read(accordAuthProvider.notifier).logout();
    }

    // Embedded on another site (lib/features/embed/embed_mode.dart): one space,
    // so the space list, DMs, discovery and account switching give way to a
    // compact account column.
    final embed = ref.watch(embedModeProvider);
    final rail = embed
        ? _EmbedRail(onOpenSettings: openSettings, onLogout: logout)
        : OnboardingAnchor(
            anchor: OnboardingAnchorId.spaceRail,
            child: _SpaceRail(
              selectedSpaceId: effectiveSpaceId,
              onSelect: _selectSpace,
              onAddServer: () => showAddServerDialog(context),
            ),
          );

    Widget channelListBody({required bool inDrawer}) => OnboardingAnchor(
      anchor: OnboardingAnchorId.channelList,
      child: _ChannelList(
        spaceId: effectiveSpaceId,
        spaceName: spaces
            ?.firstWhereOrNull((s) => s.id == effectiveSpaceId)
            ?.name,
        channels: channels,
        selectedChannelId: shownChannelId,
        showVoiceAudioControls: embed,
        onSearchSelect: (selection) {
          _openSearchSelection(selection);
          if (inDrawer) _scaffoldKey.currentState?.closeDrawer();
        },
        onSelect: shownSpaceId == null
            ? (_) {}
            : (channelId) {
                _openChannel(channelId, spaceId: shownSpaceId);
                // On narrow layouts the list is a drawer — close it so the
                // freshly-opened channel is visible.
                if (inDrawer) _scaffoldKey.currentState?.closeDrawer();
              },
      ),
    );

    Widget channelList({required bool inDrawer}) => embed
        ? channelListBody(inDrawer: inDrawer)
        : Column(
            children: [
              Expanded(child: channelListBody(inDrawer: inDrawer)),
              UserPanel(
                onOpenSettings: openSettings,
                onSwitchAccount: switchAccount,
                onLogout: logout,
              ),
            ],
          );

    // [membersButton] is the escape hatch for the medium layout, where the
    // roster has been pushed into the end drawer to keep the message column
    // readable; the wide layout keeps it inline and passes false.
    Widget messageArea({required bool membersButton, bool expanded = false}) =>
        Column(
          children: [
            if (expanded)
              const SizedBox.shrink()
            else
              Row(
                children: [
                  Expanded(child: _TabStrip(onSelect: _selectTab)),
                  if (membersButton)
                    IconButton(
                      tooltip: 'Members',
                      icon: Icon(
                        Icons.people_alt_outlined,
                        color: colors.dirtyWhite,
                      ),
                      onPressed: () =>
                          _scaffoldKey.currentState?.openEndDrawer(),
                    ),
                ],
              ),
            Expanded(
              key: const ValueKey('home-message-pane'),
              child: MessagePane(
                channel: channels?.firstWhereOrNull(
                  (c) => c.id == shownChannelId,
                ),
                channelId: shownChannelId,
                spaceId: effectiveSpaceId,
              ),
            ),
          ],
        );

    final pip = VoicePipOverlay(
      shownChannelId: shownChannelId,
      onOpen: (channelId, spaceId) async {
        await _openChannel(channelId, spaceId: spaceId);
      },
    );

    final hasMembers = effectiveSpaceId != null;

    Widget? memberEndDrawer() => hasMembers
        ? Drawer(
            width: 260,
            backgroundColor: colors.background,
            child: SafeArea(child: AccordMemberList(spaceId: effectiveSpaceId)),
          )
        : null;

    final savedWidth = ref.watch(
      settingsControllerProvider.select((s) => s.channelListWidth),
    );

    final body = ValueListenableBuilder<bool>(
      valueListenable: voiceViewExpanded,
      builder: (context, expanded, _) => LayoutBuilder(
        builder: (context, constraints) {
          // Panes are kept or dropped by the width they'd leave the message
          // column, not by a device breakpoint — see [resolveHomeLayout].
          final resolved = resolveHomeLayout(
            width: constraints.maxWidth,
            preferredChannelListWidth: _dragChannelWidth ?? savedWidth,
          );
          // Full-screen voice: freeze the layout and hide everything around
          // the message pane, keeping every widget in its place.
          if (expanded) {
            _expandedLayout ??= resolved;
          } else {
            _expandedLayout = null;
          }
          final layout = _expandedLayout ?? resolved;
          // Threads open beside the channel only on desktop layouts with enough
          // horizontal room to keep the message column readable.
          final threadPanelWidth =
              !expanded &&
                  layout.showsSidebarInline &&
                  shouldUseDesktopLayout(context)
              ? resolveThreadPanelWidth(
                  width: constraints.maxWidth,
                  channelListWidth: layout.channelListWidth,
                )
              : null;
          threadPanelHost.attached = threadPanelWidth != null;
          if (layout.showsSidebarInline) {
            final channelWidth = layout.channelListWidth;
            final panes = Stack(
              children: [
                Row(
                  children: [
                    if (expanded) const SizedBox.shrink() else rail,
                    SizedBox(
                      width: expanded ? 0 : channelWidth,
                      child: expanded
                          ? const SizedBox.shrink()
                          : channelList(inDrawer: false),
                    ),
                    if (expanded)
                      const SizedBox.shrink()
                    else
                      _ChannelListResizeHandle(
                        onDragDelta: (dx) => setState(() {
                          _dragChannelWidth = (channelWidth + dx).clamp(
                            AccordSettings.minChannelListWidth,
                            AccordSettings.maxChannelListWidth,
                          );
                        }),
                        onDragEnd: () {
                          final width = _dragChannelWidth;
                          if (width != null) {
                            ref
                                .read(settingsControllerProvider.notifier)
                                .setChannelListWidth(width);
                          }
                          setState(() => _dragChannelWidth = null);
                        },
                      ),
                    // Keyed: going full screen swaps the panes on both sides,
                    // and an unkeyed child between changed siblings is
                    // rebuilt — disposing the voice view, which leaves full
                    // screen again.
                    Expanded(
                      key: const ValueKey('home-message-area'),
                      child: messageArea(
                        membersButton:
                            hasMembers && !layout.showsMemberListInline,
                        expanded: expanded,
                      ),
                    ),
                    if (!expanded)
                      ValueListenableBuilder<ThreadPanelRequest?>(
                        valueListenable: threadPanelHost,
                        builder: (context, thread, _) {
                          // An open thread for the active channel takes the
                          // member list's place on wide desktop layouts.
                          if (threadPanelWidth != null &&
                              thread != null &&
                              thread.channelId == shownChannelId) {
                            return _ThreadSidePanel(
                              request: thread,
                              width: threadPanelWidth,
                            );
                          }
                          if (layout.showsMemberListInline &&
                              hasMembers &&
                              _memberListVisible) {
                            return AccordMemberList(spaceId: effectiveSpaceId);
                          }
                          return const SizedBox.shrink();
                        },
                      ),
                  ],
                ),
                pip,
              ],
            );
            if (layout.showsMemberListInline) return panes;
            // Medium: the roster is an end drawer, so this half of the tree
            // needs its own Scaffold to host it.
            return Scaffold(
              key: _scaffoldKey,
              backgroundColor: colors.background,
              endDrawer: memberEndDrawer(),
              body: panes,
            );
          }
          // Narrow: rail + channel list move into a drawer, members into an
          // end-drawer, so the message pane keeps full width instead of
          // overflowing.
          //
          // Wrap in [PopScope] so Android's left-edge back swipe (which shares
          // the same edge as the swipe-to-open-sidebar gesture) steps through
          // / opens the drawers instead of popping the route (#125).
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (voiceViewExpanded.value) {
                unawaited(setVoiceViewExpanded(false));
                return;
              }
              final scaffold = _scaffoldKey.currentState;
              if (scaffold == null) return;
              if (scaffold.isEndDrawerOpen) {
                scaffold.closeEndDrawer();
              } else if (scaffold.isDrawerOpen) {
                scaffold.closeDrawer();
              } else {
                scaffold.openDrawer();
              }
            },
            child: Scaffold(
              key: _scaffoldKey,
              backgroundColor: colors.background,
              drawerEdgeDragWidth: 48,
              drawer: Drawer(
                width: 292,
                backgroundColor: colors.background,
                child: SafeArea(
                  child: Row(
                    children: [
                      rail,
                      Expanded(child: channelList(inDrawer: true)),
                    ],
                  ),
                ),
              ),
              endDrawer: memberEndDrawer(),
              body: Stack(
                children: [
                  // Inset the mobile chrome below the OS status bar / nav bar.
                  // The pip overlay stays outside so it can use the full
                  // screen.
                  //
                  // [DrawerSwipeArea] extends swipe-to-open past the edge
                  // strip `drawerEdgeDragWidth` covers, without stealing
                  // horizontal drags from the tab strip or the voice rails
                  // (#125).
                  DrawerSwipeArea(
                    scaffoldKey: _scaffoldKey,
                    child: SafeArea(
                      child: Column(
                        children: [
                          if (expanded)
                            const SizedBox.shrink()
                          else
                            Row(
                              children: [
                                OnboardingAnchor(
                                  anchor: OnboardingAnchorId.navMenu,
                                  child: IconButton(
                                    tooltip: 'Channels',
                                    icon: Icon(
                                      Icons.menu,
                                      color: colors.dirtyWhite,
                                    ),
                                    onPressed: () =>
                                        _scaffoldKey.currentState?.openDrawer(),
                                  ),
                                ),
                                Expanded(child: _TabStrip(onSelect: _selectTab)),
                                if (hasMembers)
                                  IconButton(
                                    tooltip: 'Members',
                                    icon: Icon(
                                      Icons.people_alt_outlined,
                                      color: colors.dirtyWhite,
                                    ),
                                    onPressed: () => _scaffoldKey.currentState
                                        ?.openEndDrawer(),
                                  ),
                              ],
                            ),
                          Expanded(
                            key: const ValueKey('home-message-pane'),
                            child: MessagePane(
                              channel: channels?.firstWhereOrNull(
                                (c) => c.id == shownChannelId,
                              ),
                              channelId: shownChannelId,
                              spaceId: effectiveSpaceId,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  pip,
                ],
              ),
            ),
          );
        },
      ),
    );

    return Column(
      children: [
        if (effectiveSpaceId != null)
          WelcomeScreenGate(
            spaceId: effectiveSpaceId,
            onOpenChannel: (channelId) =>
                _openChannel(channelId, spaceId: effectiveSpaceId!),
          ),
        const UpdateBanner(),
        const WebUpdatePrompt(),
        const RolePreviewBanner(),
        const StreamerModeBar(safeTop: true),
        Expanded(child: body),
      ],
    );
  }
}

/// Returns the unique channel selected by an ID or share-link name. Names are
/// deliberately fail-closed when duplicated; a link must not silently open a
/// different channel with the same display name.
@visibleForTesting
AccordChannel? resolveDeepLinkChannel(
  List<AccordChannel> channels, {
  String? channelId,
  String? channelName,
}) {
  if (channelId != null && channelId.isNotEmpty) {
    return channels.firstWhereOrNull((channel) => channel.id == channelId);
  }
  if (channelName == null || channelName.isEmpty) return null;
  final matches = channels.where((channel) => channel.name == channelName);
  return matches.length == 1 ? matches.single : null;
}

/// A thread shown beside the active channel on desktop layouts, filling a
/// responsive column with a divider along its left edge.
class _ThreadSidePanel extends StatelessWidget {
  const _ThreadSidePanel({required this.request, required this.width});

  final ThreadPanelRequest request;
  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Container(
      key: ValueKey('thread-panel-${request.root.id}'),
      width: width,
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(left: BorderSide(color: colors.foreground)),
      ),
      child: AccordThreadPane(
        key: ValueKey(request.root.id),
        channelId: request.channelId,
        spaceId: request.spaceId,
        root: request.root,
        canManageMessages: request.canManageMessages,
        onUserTap: request.onUserTap,
        onUserContextMenu: request.onUserContextMenu,
        panel: true,
        onClose: threadPanelHost.close,
      ),
    );
  }
}

import 'dart:async';

import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/authentication/utils/credential_validation.dart';
import 'package:bonfire/features/authentication/utils/tos_gate.dart';
import 'package:bonfire/features/authentication/views/auth_form.dart';
import 'package:bonfire/features/authentication/views/password_reset_form.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/server/models/accord_server_limits.dart';
import 'package:bonfire/features/server/services/deep_link_navigation.dart';
import 'package:bonfire/features/server/utils/server_uri.dart';
import 'package:bonfire/features/server/services/federation_join.dart';
import 'package:bonfire/features/spaces/services/create_space.dart';
import 'package:bonfire/features/spaces/views/accord_discovery.dart';
import 'package:bonfire/shared/components/dialog_title_bar.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Opens the in-app "Add a Server" dialog. Mirrors the reference client's
/// add-server flow: an **Enter URL** tab (paste a server URL or `daccord://`
/// link and authenticate without leaving the app) and a **Browse** tab (the
/// public-space directory). [initialUrl] pre-fills the URL field — used when a
/// `daccord://` deep link is opened while already signed in. [joinSpaceId], when
/// set, is joined on the new connection once authentication succeeds — used when
/// the discovery browser sends the user here to sign in before joining a public
/// space. [createSpace] opens the **Create** tab, which makes a space owned by
/// the active account on its current server.
///
/// Authentication here goes through the multi-connection add-server methods on
/// [AccordAuth], which keep the current connection active until the new one
/// succeeds (so the home screen is never bounced to login mid-flow).
Future<void> showAddServerDialog(
  BuildContext context, {
  String? initialUrl,
  String? joinSpaceId,
  bool autoConnect = false,
  bool createSpace = false,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _AddServerDialog(
      initialUrl: initialUrl,
      joinSpaceId: joinSpaceId,
      autoConnect: autoConnect,
      createSpace: createSpace,
    ),
  );
}

enum _UrlStep { url, credentials, mfa, passwordReset }

class _AddServerDialog extends ConsumerStatefulWidget {
  const _AddServerDialog({
    this.initialUrl,
    this.joinSpaceId,
    this.autoConnect = false,
    this.createSpace = false,
  });

  final String? initialUrl;
  final String? joinSpaceId;
  final bool autoConnect;
  final bool createSpace;

  @override
  ConsumerState<_AddServerDialog> createState() => _AddServerDialogState();
}

class _AddServerDialogState extends ConsumerState<_AddServerDialog>
    with TickerProviderStateMixin {
  static const _createTabIndex = 3;

  TabController? _tabs;
  final List<TabController> _retiredTabs = [];

  TabController _ensureTabController(bool showCreateTab) {
    final length = showCreateTab ? 4 : 3;
    final existing = _tabs;
    if (existing != null && existing.length == length) return existing;
    final initialIndex = existing == null
        ? (widget.createSpace && showCreateTab ? _createTabIndex : 0)
        : existing.index.clamp(0, length - 1);
    if (existing != null) {
      _retiredTabs.add(existing);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_retiredTabs.remove(existing)) existing.dispose();
      });
    }
    final controller = TabController(
      length: length,
      initialIndex: initialIndex,
      vsync: this,
    );
    _tabs = controller;
    return controller;
  }

  /// Hides the Create tab when the active server restricts space creation to
  /// administrators and the signed-in account is not one.
  static bool _shouldShowCreateTab(
    AccordAuthState auth,
    AccordServerLimits limits,
  ) {
    if (limits.allowUserSpaceCreation) return true;
    return auth is AccordAuthLoggedIn && auth.session.isAdmin;
  }

  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _displayCtrl = TextEditingController();
  final _inviteCtrl = TextEditingController();
  final _inviteFocusNode = FocusNode();
  final _mfaCtrl = TextEditingController();
  final _oldPasswordCtrl = TextEditingController();
  final _newPasswordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  final _fedCtrl = TextEditingController();
  final _createCtrl = TextEditingController();

  // "Create a space" tab state.
  bool _createBusy = false;
  String? _createError;

  // "Join federated space" tab state (independent of the URL flow above).
  bool _fedBusy = false;
  String? _fedError;

  _UrlStep _step = _UrlStep.url;
  AuthMode _credMode = AuthMode.signIn;
  AccordServer? _server;
  String? _mfaTicket;
  AccordSession? _passwordResetSession;
  String? _error;
  bool _busy = false;

  // Terms-of-Service & registration policy, fetched per server for Register.
  TosConfig _tos = tosNotFetched;
  bool _tosAccepted = false;
  String? _tosFetchedServer;
  String? _registrationPolicy;
  String? _policyFetchedServer;
  bool _inviteFieldRevealed = false;

  /// Space to join on the new connection once auth succeeds (from a discovery
  /// listing). Set at construction or by the embedded Browse tab.
  String? _pendingJoinSpaceId;

  /// Invite code to redeem once connected (from an `invite/` deep link or a
  /// `?invite=` URL). Redeemed via `invites.accept` in [_finishAfterConnect].
  String? _pendingInviteCode;
  PendingDeepLinkDestination? _pendingDeepLinkDestination;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialUrl;
    if (initial != null && initial.isNotEmpty) {
      _urlCtrl.text = initial;
      _pendingInviteCode = ServerUri.parseServerUrl(initial)?.invite;
      if (_pendingInviteCode != null) {
        _inviteCtrl.text = _pendingInviteCode!;
      }
    }
    _pendingJoinSpaceId = widget.joinSpaceId;
    if (widget.autoConnect) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _continueFromUrl();
      });
    }
  }

  @override
  void dispose() {
    _tabs?.dispose();
    for (final old in _retiredTabs) {
      old.dispose();
    }
    _retiredTabs.clear();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _displayCtrl.dispose();
    _inviteCtrl.dispose();
    _inviteFocusNode.dispose();
    _mfaCtrl.dispose();
    _oldPasswordCtrl.dispose();
    _newPasswordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _fedCtrl.dispose();
    _createCtrl.dispose();
    super.dispose();
  }

  AccordAuth get _auth => ref.read(accordAuthProvider.notifier);

  void _fail(String message) => setState(() {
    _busy = false;
    _error = message;
  });

  /// Connection succeeded (and is now the active one). Joins a pending discovery
  /// space if any, then closes the dialog.
  Future<void> _finishAfterConnect({String? connectionKey}) async {
    final server = _server;
    final key =
        connectionKey ??
        (server == null ? null : _auth.keyForBaseUrl(server.baseUrl));
    if (key == null) {
      _fail('Connection unavailable');
      return;
    }
    final auth = _auth;
    final outcome = await auth.joinOnConnection(
      key,
      spaceId: _pendingJoinSpaceId ?? _pendingDeepLinkDestination?.spaceName,
      invite: _pendingInviteCode,
    );
    if (!mounted) return;
    if (outcome.error != null) {
      setState(() => _step = _UrlStep.url);
      _fail(outcome.error!);
      return;
    }
    final destination = outcome.spaceId == null
        ? _pendingDeepLinkDestination
        : PendingDeepLinkDestination(
            serverBaseUrl: server!.baseUrl,
            spaceId: outcome.spaceId,
            spaceName: _pendingDeepLinkDestination?.spaceName,
            channelId:
                outcome.channelId ?? _pendingDeepLinkDestination?.channelId,
            channelName: _pendingDeepLinkDestination?.channelName,
          );
    if (destination != null) {
      ref.read(pendingDeepLinkProvider.notifier).hold(destination);
    }
    auth.setActiveServer(key);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _continueFromUrl() async {
    final parsed = ServerUri.parseServerUrl(_urlCtrl.text);
    final server = parsed?.server;
    if (parsed == null || server == null) {
      _fail('Enter a valid server URL');
      return;
    }
    // A pasted invite URL carries its code here too.
    _pendingInviteCode = parsed.invite;
    _inviteCtrl.text = parsed.invite ?? '';
    _inviteFieldRevealed = false;
    if (_policyFetchedServer != server.baseUrl) {
      _policyFetchedServer = null;
      _registrationPolicy = null;
    }
    final destination = PendingDeepLinkDestination.fromParsed(parsed);
    _pendingDeepLinkDestination =
        parsed.spaceName != null || parsed.channelName != null
        ? destination
        : null;

    setState(() {
      _server = server;
      _passwordResetSession = null;
      _error = null;
      _busy = true;
    });

    try {
      final existing = await _auth.ensureConnectionForBaseUrl(server.baseUrl);
      if (!mounted) return;
      if (existing != null) {
        await _finishAfterConnect(connectionKey: existing);
        return;
      }
    } catch (error) {
      if (mounted) _fail('Could not use the saved account: $error');
      return;
    }

    // A link that carries a token can authenticate directly.
    final token = parsed.token;
    if (token != null && token.isNotEmpty) {
      final error = await _auth.addServerWithToken(
        server: server,
        token: token,
      );
      if (!mounted) return;
      if (error == null) {
        await _finishAfterConnect();
      } else {
        _fail(error);
      }
      return;
    }

    // Otherwise collect credentials for this server.
    setState(() {
      _busy = false;
      _step = _UrlStep.credentials;
    });
    unawaited(_fetchRegistrationPolicy());
  }

  void _setCredMode(AuthMode mode) {
    setState(() {
      _credMode = mode;
      _error = null;
    });
    if (mode == AuthMode.register) {
      _fetchTos();
      unawaited(_fetchRegistrationPolicy());
    }
  }

  void _generatePassword() {
    _passCtrl.text = generateAuthPassword();
  }

  bool get _showInviteCodeField =>
      _inviteFieldRevealed ||
      _registrationPolicy == 'invite_only' ||
      _inviteCtrl.text.trim().isNotEmpty;

  void _revealInviteCodeField() {
    setState(() => _inviteFieldRevealed = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inviteFocusNode.requestFocus();
    });
  }

  Future<void> _fetchRegistrationPolicy() async {
    final server = _server;
    if (server == null || _policyFetchedServer == server.baseUrl) return;
    final policy = await _auth.fetchRegistrationPolicy(server);
    if (!mounted || _server?.baseUrl != server.baseUrl) return;
    setState(() {
      _policyFetchedServer = server.baseUrl;
      _registrationPolicy = policy;
      if (policy == 'closed' && _credMode == AuthMode.register) {
        _credMode = AuthMode.signIn;
      }
    });
  }

  /// Fetches the target server's ToS config the first time Register is shown,
  /// so registration can gate on acceptance like the main login screen.
  Future<void> _fetchTos() async {
    final server = _server;
    if (server == null || _tosFetchedServer == server.baseUrl) return;
    final tos = await fetchTosConfig(_auth, server);
    if (!mounted) return;
    setState(() {
      _tosFetchedServer = server.baseUrl;
      _tos = tos;
      _tosAccepted = false;
    });
  }

  Future<void> _submitCredentials() async {
    final server = _server;
    if (server == null) return;
    final username = _userCtrl.text.trim();
    final password = _passCtrl.text;
    if (username.isEmpty || password.isEmpty) return;

    final isRegister = _credMode == AuthMode.register;
    String? resolvedInvite;
    if (isRegister) {
      final validationError = validateRegistrationCredentials(
        username: username,
        password: password,
        tosRequired: _tos.availability == TosAvailability.advertised,
        tosAccepted: _tosAccepted,
      );
      if (validationError != null) {
        _fail(validationError);
        return;
      }
      resolvedInvite = ServerUri.extractInviteCode(_inviteCtrl.text);
      _pendingInviteCode = resolvedInvite;
      if (resolvedInvite != null && _inviteCtrl.text.trim() != resolvedInvite) {
        _inviteCtrl.text = resolvedInvite;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = isRegister
        ? await _auth.addServerWithRegister(
            server: server,
            username: username,
            password: password,
            displayName: _displayCtrl.text.trim(),
            inviteCode: resolvedInvite,
          )
        : await _auth.addServerWithCredentials(
            server: server,
            username: username,
            password: password,
          );
    if (!mounted) return;
    await _handleAuthOutcome(
      outcome,
      fallbackError: isRegister ? 'Registration failed' : 'Login failed',
    );
  }

  Future<void> _handleAuthOutcome(
    AddServerOutcome outcome, {
    required String fallbackError,
  }) async {
    if (outcome.ok) {
      await _finishAfterConnect();
    } else if (outcome.needsMfa) {
      setState(() {
        _busy = false;
        _mfaTicket = outcome.mfaTicket;
        _step = _UrlStep.mfa;
      });
    } else if (outcome.needsPasswordReset) {
      setState(() {
        _busy = false;
        _passwordResetSession = outcome.passwordResetSession;
        _error = outcome.error;
        _step = _UrlStep.passwordReset;
      });
    } else {
      final message = outcome.error ?? fallbackError;
      if (_credMode == AuthMode.register &&
          isInviteRegistrationError(message)) {
        setState(() {
          _busy = false;
          _error = message;
          _inviteFieldRevealed = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _inviteFocusNode.requestFocus();
        });
      } else {
        _fail(message);
      }
    }
  }

  Future<void> _submitMfa() async {
    final server = _server;
    final ticket = _mfaTicket;
    if (server == null || ticket == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await _auth.addServerSubmitMfa(
      server,
      ticket,
      _mfaCtrl.text.trim(),
    );
    if (!mounted) return;
    await _handleAuthOutcome(outcome, fallbackError: 'Invalid two-factor code');
  }

  Future<void> _submitPasswordChange() async {
    final pending = _passwordResetSession;
    if (pending == null) return;
    final oldPassword = _oldPasswordCtrl.text;
    final newPassword = _newPasswordCtrl.text;
    final validationError = validatePasswordChangeCredentials(
      oldPassword: oldPassword,
      newPassword: newPassword,
      confirmation: _confirmPasswordCtrl.text,
    );
    if (validationError != null) {
      _fail(validationError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await _auth.addServerSubmitPasswordChange(
      pending: pending,
      oldPassword: oldPassword,
      newPassword: newPassword,
    );
    if (!mounted) return;
    await _handleAuthOutcome(outcome, fallbackError: 'Password change failed');
  }

  void _cancelPasswordReset() => setState(() {
    _passwordResetSession = null;
    _oldPasswordCtrl.clear();
    _newPasswordCtrl.clear();
    _confirmPasswordCtrl.clear();
    _step = _UrlStep.url;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final auth = ref.watch(accordAuthProvider);
    final limits = ref.watch(serverLimitsControllerProvider);
    final showCreateTab = _shouldShowCreateTab(auth, limits);
    final tabs = _ensureTabController(showCreateTab);
    return Dialog(
      backgroundColor: colors.foreground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 600),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: DialogTitleBar('Add a Server', icon: Icons.dns_outlined),
            ),
            TabBar(
              controller: tabs,
              tabs: [
                const Tab(text: 'Enter URL'),
                const Tab(text: 'Browse'),
                const Tab(text: 'Federated'),
                if (showCreateTab) const Tab(text: 'Create'),
              ],
            ),
            Flexible(
              child: TabBarView(
                controller: tabs,
                children: [
                  _urlTab(theme, colors),
                  AccordDiscoveryBody(
                    // Connect-by-URL is the tab next door, not another dialog.
                    onManualConnect: () => tabs.animateTo(0),
                    onJoinRequiresAuth: (serverUrl, spaceId) {
                      // Stay in this dialog: pre-fill the URL tab for the
                      // listing's instance and join that space once signed in.
                      setState(() {
                        _urlCtrl.text = serverUrl;
                        _pendingJoinSpaceId = spaceId;
                        _step = _UrlStep.url;
                        _server = null;
                        _mfaTicket = null;
                        _passwordResetSession = null;
                        _error = null;
                        _busy = false;
                      });
                      tabs.animateTo(0);
                    },
                  ),
                  _federatedTab(theme, colors),
                  if (showCreateTab) _createTab(theme, colors, auth, limits),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _urlTab(ThemeData theme, BonfireThemeExtension colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_step == _UrlStep.url) ...[
            Text('Server URL', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            TextField(
              controller: _urlCtrl,
              autofocus: true,
              enabled: !_busy,
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'chat.example.com  or  daccord://connect/...',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _busy ? null : _continueFromUrl(),
            ),
          ] else ...[
            Text(
              'Connect to ${_server?.name ?? _server?.baseUrl ?? 'server'}',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 12),
            if (_step == _UrlStep.credentials) ...[
              AuthCredentialsFields(
                mode: _credMode,
                onModeChanged: _setCredMode,
                usernameController: _userCtrl,
                passwordController: _passCtrl,
                displayNameController: _displayCtrl,
                inviteCodeController: _inviteCtrl,
                inviteCodeFocusNode: _inviteFocusNode,
                showInviteCodeField: _showInviteCodeField,
                inviteCodeRequired: _registrationPolicy == 'invite_only',
                onRevealInviteCode: _revealInviteCodeField,
                registrationClosed: _registrationPolicy == 'closed',
                tosAvailability: _tos.availability,
                tosAccepted: _tosAccepted,
                onTosChanged: (v) => setState(() => _tosAccepted = v),
                onTosLinkTap: () => openTos(context, _tos),
                onGeneratePassword: _generatePassword,
                onSubmit: _submitCredentials,
                enabled: !_busy,
              ),
            ] else if (_step == _UrlStep.mfa) ...[
              TextField(
                controller: _mfaCtrl,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Two-factor code',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _busy ? null : _submitMfa(),
              ),
            ] else ...[
              PasswordResetForm(
                oldController: _oldPasswordCtrl,
                newController: _newPasswordCtrl,
                confirmController: _confirmPasswordCtrl,
                onSubmit: _submitPasswordChange,
                onCancel: _cancelPasswordReset,
                error: _error,
                enabled: !_busy,
              ),
            ],
          ],
          if (_error != null && _step != _UrlStep.passwordReset) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (_step != _UrlStep.passwordReset) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_step != _UrlStep.url && !_busy)
                  TextButton(
                    onPressed: () => setState(() {
                      _step = _UrlStep.url;
                      _error = null;
                    }),
                    child: const Text('Back'),
                  ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _primaryAction,
                  child: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_primaryLabel),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String get _primaryLabel {
    switch (_step) {
      case _UrlStep.url:
        return 'Connect';
      case _UrlStep.credentials:
        return _credMode == AuthMode.register ? 'Register' : 'Sign in';
      case _UrlStep.mfa:
        return 'Verify';
      case _UrlStep.passwordReset:
        return 'Change Password';
    }
  }

  void _primaryAction() {
    switch (_step) {
      case _UrlStep.url:
        _continueFromUrl();
        break;
      case _UrlStep.credentials:
        _submitCredentials();
        break;
      case _UrlStep.mfa:
        _submitMfa();
        break;
      case _UrlStep.passwordReset:
        _submitPasswordChange();
        break;
    }
  }

  /// The "Join a federated space" tab: enter a remote space address
  /// (`spaceId@domain`) and join it through the currently active connection.
  /// Federation is server-to-server, so no new login is needed — the active
  /// server runs the handshake on the user's behalf.
  Widget _federatedTab(ThemeData theme, BonfireThemeExtension colors) {
    final connected = _auth.client != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Join a federated space', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Text(
            'Enter a space hosted on another Daccord server. Your current '
            'server connects to it on your behalf.',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.gray),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _fedCtrl,
            enabled: connected && !_fedBusy,
            autofocus: true,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Space address',
              hintText: 'spaceId@server.example',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) =>
                connected && !_fedBusy ? _submitFederatedJoin() : null,
          ),
          if (!connected) ...[
            const SizedBox(height: 12),
            Text(
              'Connect to a server first, then join a federated space from it.',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.gray),
            ),
          ],
          if (_fedError != null) ...[
            const SizedBox(height: 12),
            Text(
              _fedError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton(
                onPressed: connected && !_fedBusy ? _submitFederatedJoin : null,
                child: _fedBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Join'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _submitFederatedJoin() async {
    final client = _auth.client;
    if (client == null) return;
    final addr = parseFederatedAddress(_fedCtrl.text);
    if (addr == null) {
      setState(() => _fedError = 'Enter a space as spaceId@server.example');
      return;
    }
    setState(() {
      _fedBusy = true;
      _fedError = null;
    });
    final outcome = await joinFederatedSpace(
      ref,
      client,
      addr.domain,
      addr.spaceId,
    );
    if (!mounted) return;
    if (outcome.error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _fedBusy = false;
        _fedError = outcome.error;
      });
    }
  }

  /// The "Create a space" tab: signed-in accounts can create a space on the
  /// active server when allowed (or always when an instance admin) and become
  /// its owner.
  Widget _createTab(
    ThemeData theme,
    BonfireThemeExtension colors,
    AccordAuthState auth,
    AccordServerLimits limits,
  ) {
    final allowed = canCreateSpaces(
      auth,
      allowUserSpaceCreation: limits.allowUserSpaceCreation,
    );
    final enabled = allowed && !_createBusy;
    final server = auth is AccordAuthLoggedIn ? auth.session.server : null;
    final serverName = server?.name ?? server?.baseUrl ?? 'this server';
    final unavailable = auth is AccordAuthLoggedIn && auth.session.isGuest
        ? 'Guests can’t create spaces. Sign in with an account first.'
        : 'Connect to a server first, then create a space on it.';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Create your own space', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Text(
            allowed
                ? 'Make a space on $serverName. You’ll own it: set up its '
                      'channels, roles and emoji, then invite people with a link.'
                : unavailable,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.gray),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _createCtrl,
            enabled: enabled,
            autofocus: allowed,
            maxLength: maxSpaceNameLength,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Space name',
              hintText: 'My space',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => enabled ? _submitCreateSpace() : null,
          ),
          if (_createError != null) ...[
            const SizedBox(height: 12),
            Text(
              _createError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton(
                onPressed: enabled ? _submitCreateSpace : null,
                child: _createBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Create'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _submitCreateSpace() async {
    setState(() {
      _createBusy = true;
      _createError = null;
    });
    final outcome = await createOwnedSpace(ref, _createCtrl.text);
    if (!mounted) return;
    final space = outcome.space;
    if (space == null) {
      setState(() {
        _createBusy = false;
        _createError = outcome.error;
      });
      return;
    }
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go('/spaces?space=${Uri.encodeComponent(space.id)}');
  }
}

import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';

/// Displays cross-platform availability and permission status for global voice
/// hotkeys (Push-to-Talk, Mute, Deafen).
///
/// Surfaces:
///  * Active backend confirmation on Windows, macOS (granted), Linux X11, and
///    Wayland `org.freedesktop.portal.GlobalShortcuts`.
///  * Actionable Input Monitoring permission prompt on macOS linking directly
///    to *System Settings → Privacy & Security → Input Monitoring*.
///  * Clear focus-only fallback notice on Wayland compositors without
///    GlobalShortcuts portal support and on Web/unsupported platforms.
class GlobalHotkeyStatusBanner extends StatelessWidget {
  const GlobalHotkeyStatusBanner({
    super.key,
    required this.status,
    this.onOpenPermissionSettings,
    this.onRecheckStatus,
  });

  final GlobalHotkeyStatus status;
  final VoidCallback? onOpenPermissionSettings;
  final VoidCallback? onRecheckStatus;

  static String backendDisplayName(GlobalHotkeyBackendKind kind) =>
      switch (kind) {
        GlobalHotkeyBackendKind.windows => 'Windows',
        GlobalHotkeyBackendKind.macos => 'macOS',
        GlobalHotkeyBackendKind.linuxX11 => 'Linux X11',
        GlobalHotkeyBackendKind.linuxWaylandPortal => 'Wayland GlobalShortcuts',
        GlobalHotkeyBackendKind.noop => 'Focus-only',
      };

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);

    final (
      IconData icon,
      Color accent,
      String title,
      String body,
    ) = switch (status.availability) {
      GlobalHotkeyAvailability.available => (
        Icons.keyboard_alt_outlined,
        colors.green,
        'Global hotkeys available (${backendDisplayName(status.backend)})',
        'Push-to-Talk, Mute, and Deafen work while another app has focus '
            'during an active voice call.',
      ),
      GlobalHotkeyAvailability.permissionRequired => (
        Icons.lock_open_outlined,
        colors.yellow,
        'Input Monitoring permission required',
        status.detail ??
            'Allow Daccord in System Settings → Privacy & Security → Input '
                'Monitoring so voice hotkeys work while another app has focus. '
                'Shortcuts still work while Daccord is focused.',
      ),
      GlobalHotkeyAvailability.portalUnavailable => (
        Icons.info_outline,
        colors.yellow,
        'Wayland GlobalShortcuts portal unavailable',
        status.detail ??
            'Your Wayland compositor does not expose '
                'org.freedesktop.portal.GlobalShortcuts. Voice hotkeys will '
                'fall back to working only while Daccord is focused.',
      ),
      GlobalHotkeyAvailability.unsupported => (
        Icons.keyboard_outlined,
        colors.gray,
        'Focus-only voice hotkeys',
        status.detail ??
            'Global hotkeys are available in the Windows, macOS, and Linux '
                'desktop apps. Here, voice hotkeys work while Daccord is '
                'focused.',
      ),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        key: const Key('global-hotkey-status-banner'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.labelLarge!.copyWith(
                          color: colors.dirtyWhite,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: colors.gray,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (status.needsPermission &&
                (onOpenPermissionSettings != null ||
                    onRecheckStatus != null)) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (onOpenPermissionSettings != null)
                    OutlinedButton.icon(
                      key: const Key('open-input-monitoring-button'),
                      onPressed: onOpenPermissionSettings,
                      icon: const Icon(Icons.settings_outlined, size: 16),
                      label: const Text('Open Input Monitoring Settings'),
                    ),
                  if (onRecheckStatus != null)
                    TextButton.icon(
                      key: const Key('recheck-hotkey-permission-button'),
                      onPressed: onRecheckStatus,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Recheck'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

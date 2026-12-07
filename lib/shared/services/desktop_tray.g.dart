// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'desktop_tray.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Keeps [desktopTrayService] synchronized with `AccordSettings.closeToTray`
/// and the active [VoiceConnection] so close-to-tray behavior and voice
/// quick-toggles stay live across settings edits and profile switches.
/// Kept alive by a `ref.watch` in `MainWindow`.

@ProviderFor(DesktopTrayController)
final desktopTrayControllerProvider = DesktopTrayControllerProvider._();

/// Keeps [desktopTrayService] synchronized with `AccordSettings.closeToTray`
/// and the active [VoiceConnection] so close-to-tray behavior and voice
/// quick-toggles stay live across settings edits and profile switches.
/// Kept alive by a `ref.watch` in `MainWindow`.
final class DesktopTrayControllerProvider
    extends $NotifierProvider<DesktopTrayController, void> {
  /// Keeps [desktopTrayService] synchronized with `AccordSettings.closeToTray`
  /// and the active [VoiceConnection] so close-to-tray behavior and voice
  /// quick-toggles stay live across settings edits and profile switches.
  /// Kept alive by a `ref.watch` in `MainWindow`.
  DesktopTrayControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopTrayControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopTrayControllerHash();

  @$internal
  @override
  DesktopTrayController create() => DesktopTrayController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$desktopTrayControllerHash() =>
    r'7258dc7797b9713f87e371c69a62f9f436f498f9';

/// Keeps [desktopTrayService] synchronized with `AccordSettings.closeToTray`
/// and the active [VoiceConnection] so close-to-tray behavior and voice
/// quick-toggles stay live across settings edits and profile switches.
/// Kept alive by a `ref.watch` in `MainWindow`.

abstract class _$DesktopTrayController extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

# iOS ReplayKit Broadcast Upload Extension

This directory contains the ReplayKit Broadcast Upload Extension (`SampleHandler`,
`SocketConnection`, `DarwinNotificationCenter`, `Info.plist`, and entitlements)
that streams iOS system screen frames to `flutter_webrtc` (`FlutterBroadcastScreenCapturer`)
over the shared App Group Unix domain socket (`rtc_SSFD`).

## Enabling in Xcode & App Store Signing

The main app (`Runner/Info.plist`) and Dart voice stack (`VoiceSession` +
`MobileCallBridge`) are already wired to:

- App Group ID: `group.com.cattrall.daccord` (`RTCAppGroupIdentifier`)
- Extension bundle ID: `com.cattrall.daccord.BroadcastExtension` (`RTCScreenSharingExtension`)
- Darwin IPC notifications: `iOS_BroadcastStarted`, `iOS_BroadcastStopped`, `iOS_BroadcastRequestStop`

Adding an embedded `.appex` target and `com.apple.security.application-groups`
to `Runner/Release.entitlements` requires matching Apple Developer Portal
provisioning before `fastlane ios appstore` can sign a release:

1. In Apple Developer Portal, create App Group `group.com.cattrall.daccord`.
2. Enable **App Groups** (`group.com.cattrall.daccord`) on `com.cattrall.daccord`.
3. Register App ID `com.cattrall.daccord.BroadcastExtension` with **App Groups**
   (`group.com.cattrall.daccord`) and generate its App Store provisioning profile.
4. In Xcode (`ios/Runner.xcworkspace`), add the **Broadcast Upload Extension**
   target pointing at `ios/BroadcastExtension/`, add `group.com.cattrall.daccord`
   to `Runner/DebugProfile.entitlements` and `Runner/Release.entitlements`, and
   map `com.cattrall.daccord.BroadcastExtension` in `fastlane/Fastfile`'s
   `export_options[:provisioningProfiles]`.

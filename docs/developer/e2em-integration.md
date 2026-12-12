---
title: E2EM integration
description: Local outgoing text assessment, setup, policy composition, and remaining integration work.
order: 40
section: developer
---

# E2EM integration

This branch implements personal outgoing text checks for [Daccord #414](https://github.com/DaccordProject/daccord/issues/414).

The desktop client can assess outgoing text with the installed E2EM runtime.
Enable it in **Settings → Privacy & Safety → E2EM → Personal content rules** on desktop,
or the E2EM section of the narrow settings layout. It is off on existing profiles
until enabled. Personal category selection, custom rules, sensitivity, and
warning/hold behaviour are saved with the profile and included in settings backups.
Runtime credentials stay in E2EM's installer-managed storage.

## Local setup

Install [E2EM 0.1.3](https://github.com/E2EMorg/e2em/releases/tag/v0.1.3)
and choose **Open E2EM Setup**. Once setup shows **Ready**, return to Daccord
and choose **Check connection and rules**. The SDK registers Daccord automatically
on first use. Personal checks remain off until you turn on **Check outgoing text**.
A successful connection validates the rule configuration. Each draft must still
receive a complete assessment.

The Dart package is pinned to upstream revision
`5243a961235954ec502afa8e13aedec67f3a98fc` in `sdk/dart`. This SDK supports
authenticated desktop IPC on Linux, macOS, and Windows. Mobile uses an explicit
unsupported adapter; web excludes the native SDK with a conditional import.
Saved enabled checks hold text sends on unsupported devices until the user
revises their own preference or support becomes available.

## Send boundary

Authenticated Accord clients install `MessagesApi.sendGuard`, covering message
creation, editing, forwards, thread replies, forum titles and bodies, MCP
callers and multipart attachment captions. Poll creation uses the same guard.
A post's title and body, or a poll's caption, question and answer texts, form
one assessment in display order with a newline between nonempty fields.
The API detaches the caller's JSON payload before awaiting the guard. The guard
sees an immutable snapshot of final transformed text, before encryption or upload.
The composer hands off that snapshot and accepts subsequent input as a new draft.

A complete, current `allow` can proceed. E2EM treats `warn` as advisory.
Daccord's personal warning preference adds its own confirmation showing the
exact checked draft. `review`, incomplete coverage, timeout, cancellation,
unsupported rules, and malformed responses hold the operation. The API rechecks
settings/session validity after asynchronous encryption and immediately before
each network write, including the one permitted retry when a private
message is rejected because recipient keys changed. A stale check stops the retry.
Rate-limited writes return to the caller.
Normal composer failure handling restores held text and attachments.

The runtime connection is reused, closed with its provider, and disconnected on
assessment failures. A subsequent explicit user action may reconnect; an error
never automatically reassesses and sends. Message content and runtime credentials
are not logged by this integration. Outgoing embeds are held while checks are
enabled because assessing only `content` would omit their additional text.

## Policies and remaining scope

`composeE2emPolicy` retains personal and space requirements as separate rules
with source namespaces, thresholds, and actions. Supplying a mandatory space
layer forces platform authority and forbids user overrides, even if personal
checks are off. Exceeding the provider's rule limit fails rather than dropping
requirements. The current runtime rejects platform authority, so this composition
is tested preparation for the space API; it is not connected to an invented
server field or presented as working enforcement.

This slice does not assess incoming content, files, images, audio/video, or fetched
link destinations, and does not supply conversation history to the model. Longer
messages can therefore be held for incomplete model coverage. The remaining #414
work includes server-authorised versioned space policies and federation, runtime
platform authority, incoming presentation/notification gates, contextual history,
and mobile/browser adapters. Model accuracy and language coverage remain separate
from successful configuration validation; no safe-space guarantee is implied.

## Validation

Use the Flutter toolchain pinned in `.fvmrc`. From the app root, run

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub test/features/e2em test/features/settings test/features/messaging/private_chat_devices_test.dart test/features/messaging/private_chat_encryption_test.dart
(cd packages/accordkit && dart pub get && dart test)
```

With the local desktop runtime set up, run

```sh
dart run tool/e2em_smoke.dart
flutter test --no-pub tool/e2em_live_test.dart
dart run tool/e2em_benchmark.dart
```

The smoke test checks the email detector and validates the standard and custom
policies. The live test combines the desktop adapter, send guard and AccordKit
with an in-memory encrypted chat server. It checks that declining a warning stops
a create, edit and attachment upload before HTTP, confirms an encrypted edit,
and verifies strict holds on text, a forum title and a poll choice.

The benchmark uses the four standard categories. It times the first assessment
separately, then reports nearest-rank p50 and p95 for 20 fixed benign English
messages, action counts, model, runtime and policy identity. Times include Dart
SDK processing and local IPC. First-call timing depends on whether the model
was already loaded. Compare runs on the same hardware and settings. These
synthetic examples cannot establish real-world false-positive rates or recall.
All three commands use synthetic data and send nothing to a real chat server.

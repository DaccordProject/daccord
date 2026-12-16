import 'dart:convert';

import 'accord_error.dart';
import 'rest_result.dart';

/// The application owns local assessment and any warning confirmation.
typedef MessageSendGuard = Future<MessageSendCheck> Function(
    String channelId, Map<String, dynamic> snapshot);

/// Permission for precisely one immutable outgoing snapshot. Rechecked after
/// asynchronous encryption, immediately before the network write.
class MessageSendCheck {
  const MessageSendCheck.allow({this.isCurrent}) : error = null;
  const MessageSendCheck.hold(this.error) : isCurrent = null;

  final AccordError? error;
  final bool Function()? isCurrent;

  // Detach nested caller data before the first await. The guard and the
  // sender use the same frozen JSON, including forum titles and poll options.
  static Map<String, dynamic> snapshot(Map<String, dynamic> data) =>
      _freeze(jsonDecode(jsonEncode(data))) as Map<String, dynamic>;

  static Object? _freeze(Object? value) => value is Map
      ? Map<String, dynamic>.unmodifiable({
          for (final entry in value.entries)
            entry.key as String: _freeze(entry.value),
        })
      : value is List
          ? List<Object?>.unmodifiable(value.map(_freeze))
          : value;

  static AccordError _failed() => AccordError(
      code: 'message_check_failed',
      message: 'Message checks failed. Your message was held; try again.');

  static Future<MessageSendCheck> run(MessageSendGuard? guard, String channelId,
      Map<String, dynamic> snapshot) async {
    if (guard == null) return const MessageSendCheck.allow();
    try {
      return await guard(channelId, snapshot);
    } catch (_) {
      return MessageSendCheck.hold(_failed());
    }
  }

  RestResult? get heldResult {
    try {
      final reason = failure;
      return reason == null ? null : RestResult.failure(0, reason);
    } catch (_) {
      return RestResult.failure(0, _failed());
    }
  }

  AccordError? get failure =>
      error ??
      (isCurrent?.call() == false
          ? AccordError(
              code: 'message_check_stale',
              message: 'Message checks changed. Please try sending again.')
          : null);
}

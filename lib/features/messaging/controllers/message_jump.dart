import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A request to scroll a channel's message pane to one message (from search,
/// deep links, etc.). The pane for [channelId] consumes it and clears the
/// provider; a pane that mounts or switches channels after the request was
/// made picks it up on its next frame.
class MessageJump {
  const MessageJump(
    this.channelId,
    this.messageId,
    this.nonce, {
    this.serverKey,
  });

  final String channelId;
  final String messageId;

  /// Optional server connection key for multi-server disambiguation. When null,
  /// the active server's pane for [channelId] consumes the request.
  final String? serverKey;

  /// Strictly monotonic counter so two back-to-back requests for the same
  /// message are still distinct and notify listeners.
  final int nonce;
}

class MessageJumpNotifier extends Notifier<MessageJump?> {
  int _nextNonce = 0;

  @override
  MessageJump? build() => null;

  void request(String channelId, String messageId, {String? serverKey}) {
    state = MessageJump(
      channelId,
      messageId,
      ++_nextNonce,
      serverKey: serverKey,
    );
  }

  void clear() => state = null;
}

final messageJumpProvider = NotifierProvider<MessageJumpNotifier, MessageJump?>(
  MessageJumpNotifier.new,
);

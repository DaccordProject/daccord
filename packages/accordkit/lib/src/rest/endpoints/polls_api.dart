import '../../models/message.dart';
import '../endpoint_base.dart';
import '../rest_result.dart';

/// Channel poll operations: create, vote, withdraw a vote, and expire early.
class PollsApi extends EndpointBase {
  PollsApi(super.rest);

  /// Posts a message carrying a poll ([data]: `question`, `answers` as
  /// `{text, emoji?}` maps, `allow_multiselect`, `duration_hours`, optional
  /// `content`). Space channels only.
  ///
  /// Not retried on 429: channel slowmode applies to poll creation, and
  /// creating a poll is not idempotent.
  Future<RestResult> create(
    String channelId,
    Map<String, dynamic> data,
  ) async {
    final result = await rest.makeRequest(
      'POST',
      '/channels/$channelId/polls',
      body: data,
      retryOnRateLimit: false,
    );
    return result.deserialize(AccordMessage.fromJson);
  }

  /// Votes for [answerId] in the poll on [messageId] (a single-choice poll
  /// replaces any previous vote); on success [RestResult.data] is the updated
  /// [AccordMessage].
  Future<RestResult> vote(
    String channelId,
    String messageId,
    int answerId,
  ) async {
    final result = await rest.makeRequest(
      'PUT',
      '/channels/$channelId/polls/$messageId/answers/$answerId/@me',
    );
    return result.deserialize(AccordMessage.fromJson);
  }

  /// Withdraws the current user's vote for [answerId]; on success
  /// [RestResult.data] is the updated [AccordMessage].
  Future<RestResult> unvote(
    String channelId,
    String messageId,
    int answerId,
  ) async {
    final result = await rest.makeRequest(
      'DELETE',
      '/channels/$channelId/polls/$messageId/answers/$answerId/@me',
    );
    return result.deserialize(AccordMessage.fromJson);
  }

  /// Ends the poll on [messageId] immediately (author or `manage_messages`);
  /// on success [RestResult.data] is the updated [AccordMessage].
  Future<RestResult> expire(String channelId, String messageId) async {
    final result = await rest.makeRequest(
      'POST',
      '/channels/$channelId/polls/$messageId/expire',
      retryOnRateLimit: false,
    );
    return result.deserialize(AccordMessage.fromJson);
  }
}

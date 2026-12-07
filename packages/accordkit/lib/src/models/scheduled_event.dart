import '../utils/json_utils.dart';

/// A space's scheduled event, hosted in a voice or stage channel
/// ([entityType] `voice`) or externally (`external`, with a [location]).
class AccordScheduledEvent {
  AccordScheduledEvent({
    required this.id,
    required this.spaceId,
    required this.name,
    required this.entityType,
    required this.status,
    required this.startTime,
    this.channelId,
    this.creatorId,
    this.description,
    this.location,
    this.endTime,
    this.image,
    this.createdAt,
    this.userCount = 0,
    this.interested,
  });

  final String id;
  final String spaceId;
  final String name;

  /// `voice` or `external`.
  final String entityType;

  /// `scheduled`, `active`, `completed` or `canceled`.
  final String status;

  /// RFC 3339, UTC.
  final String startTime;
  final String? endTime;
  final String? channelId;
  final String? creatorId;
  final String? description;
  final String? location;

  /// CDN path of the cover image.
  final String? image;
  final String? createdAt;
  final int userCount;

  /// Whether the signed-in member is interested; `null` when the payload
  /// (such as a gateway broadcast) omits per-user state.
  final bool? interested;

  bool get isActive => status == 'active';
  bool get isScheduled => status == 'scheduled';
  bool get isVoice => entityType == 'voice';
  bool get isExternal => entityType == 'external';

  DateTime? get start => DateTime.tryParse(startTime);
  DateTime? get end => endTime == null ? null : DateTime.tryParse(endTime!);

  AccordScheduledEvent copyWith({
    String? status,
    int? userCount,
    bool? interested,
  }) =>
      AccordScheduledEvent(
        id: id,
        spaceId: spaceId,
        name: name,
        entityType: entityType,
        status: status ?? this.status,
        startTime: startTime,
        channelId: channelId,
        creatorId: creatorId,
        description: description,
        location: location,
        endTime: endTime,
        image: image,
        createdAt: createdAt,
        userCount: userCount ?? this.userCount,
        interested: interested ?? this.interested,
      );

  factory AccordScheduledEvent.fromJson(Map<String, dynamic> d) =>
      AccordScheduledEvent(
        id: asString(d['id']),
        spaceId: asString(d['space_id']),
        name: asString(d['name']),
        entityType: asString(d['entity_type'], 'voice'),
        status: asString(d['status'], 'scheduled'),
        startTime: asString(d['start_time']),
        endTime: asStringOrNull(d['end_time']),
        channelId: asStringOrNull(d['channel_id']),
        creatorId: asStringOrNull(d['creator_id']),
        description: asStringOrNull(d['description']),
        location: asStringOrNull(d['location']),
        image: asStringOrNull(d['image']),
        createdAt: asStringOrNull(d['created_at']),
        userCount: asInt(d['user_count']),
        interested: d['interested'] is bool ? d['interested'] as bool : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'space_id': spaceId,
        'name': name,
        'entity_type': entityType,
        'status': status,
        'start_time': startTime,
        'end_time': endTime,
        'channel_id': channelId,
        'creator_id': creatorId,
        'description': description,
        'location': location,
        'image': image,
        if (createdAt != null) 'created_at': createdAt,
        'user_count': userCount,
        if (interested != null) 'interested': interested,
      };
}

// Freezed forwards parameter annotations to generated fields.
// ignore_for_file: invalid_annotation_target
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:raven23/models/in_app_message_payload.dart';

part 'announcement.freezed.dart';
part 'announcement.g.dart';

String _announcementId(Object? value) {
  final id = '$value'.trim();
  final numeric = int.tryParse(id);
  if (numeric != null && numeric > 0) return id;
  final uuidPattern = RegExp(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
  );
  if (uuidPattern.hasMatch(id)) return id.toLowerCase();
  throw const FormatException('Invalid announcement id');
}
@freezed
class Announcement with _$Announcement {
  const Announcement._();
  const factory Announcement({
    @JsonKey(fromJson: _announcementId) required String id,
    required String title,
    @Default('') String body,
    @JsonKey(name: 'image_url') String? imageUrl,
    @JsonKey(name: 'action_url') String? actionUrl,
    @JsonKey(name: 'button_text') String? buttonText,
    @JsonKey(name: 'display_type') @Default('modal') String displayType,
    @JsonKey(name: 'starts_at') DateTime? startsAt,
    @JsonKey(name: 'ends_at') DateTime? endsAt,
  }) = _Announcement;
  factory Announcement.fromJson(Map<String, dynamic> json) =>
      _$AnnouncementFromJson({
        ...json,
        'body': json['body'] ?? '',
        'image_url': json['image_url'] ?? json['imageUrl'],
        'action_url': json['action_url'] ?? json['actionUrl'],
        'button_text': json['button_text'] ?? json['buttonText'],
        'display_type': json['display_type'] ?? json['displayType'] ?? 'modal',
      });
  bool isActive(DateTime now) =>
      (startsAt == null || !now.isBefore(startsAt!)) &&
      (endsAt == null || !now.isAfter(endsAt!));
  InAppMessagePayload toPayload() => InAppMessagePayload(
        id: id,
        title: title,
        body: body,
        imageUrl: imageUrl,
        actionUrl: actionUrl,
        buttonText: buttonText,
        displayType: displayType.toLowerCase(),
        startsAt: startsAt,
        endsAt: endsAt,
        isAnnouncement: true,
      );
}
,
  ).hasMatch(id)) {
    return id.toLowerCase();
  }
  throw const FormatException('Invalid announcement id');
}

@freezed
class Announcement with _$Announcement {
  const Announcement._();
  const factory Announcement({
    @JsonKey(fromJson: _announcementId) required String id,
    required String title,
    @Default('') String body,
    @JsonKey(name: 'image_url') String? imageUrl,
    @JsonKey(name: 'action_url') String? actionUrl,
    @JsonKey(name: 'button_text') String? buttonText,
    @JsonKey(name: 'display_type') @Default('modal') String displayType,
    @JsonKey(name: 'starts_at') DateTime? startsAt,
    @JsonKey(name: 'ends_at') DateTime? endsAt,
  }) = _Announcement;
  factory Announcement.fromJson(Map<String, dynamic> json) =>
      _$AnnouncementFromJson({
        ...json,
        'body': json['body'] ?? '',
        'image_url': json['image_url'] ?? json['imageUrl'],
        'action_url': json['action_url'] ?? json['actionUrl'],
        'button_text': json['button_text'] ?? json['buttonText'],
        'display_type': json['display_type'] ?? json['displayType'] ?? 'modal',
      });
  bool isActive(DateTime now) =>
      (startsAt == null || !now.isBefore(startsAt!)) &&
      (endsAt == null || !now.isAfter(endsAt!));
  InAppMessagePayload toPayload() => InAppMessagePayload(
        id: id,
        title: title,
        body: body,
        imageUrl: imageUrl,
        actionUrl: actionUrl,
        buttonText: buttonText,
        displayType: displayType.toLowerCase(),
        startsAt: startsAt,
        endsAt: endsAt,
      );
}

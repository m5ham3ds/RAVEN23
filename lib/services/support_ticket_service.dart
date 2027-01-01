import '../data/sources/laravel_api.dart';

/// Explicit user-initiated support requests. This service never attaches
/// playback diagnostics, device details or account telemetry.
class SupportTicketService {
  const SupportTicketService(this._api);

  final LaravelApi _api;

  Future<Map<String, dynamic>> list({int page = 1, int perPage = 20}) async {
    final response = await _api.request(
      'support/tickets',
      query: <String, dynamic>{
        'page': page,
        'per_page': perPage.clamp(1, 50),
      },
    );
    return _data(response);
  }

  Future<Map<String, dynamic>> create({
    required String category,
    required String subject,
    required String message,
  }) async {
    final normalizedSubject = subject.trim();
    final normalizedMessage = message.trim();
    if (normalizedSubject.length < 5 || normalizedSubject.length > 120) {
      throw const FormatException('The subject must contain 5–120 characters.');
    }
    if (normalizedMessage.length < 10 || normalizedMessage.length > 4000) {
      throw const FormatException('The message must contain 10–4000 characters.');
    }
    return _data(await _api.request(
      'support/tickets',
      method: 'POST',
      data: <String, dynamic>{
        'category': category,
        'subject': normalizedSubject,
        'message': normalizedMessage,
      },
    ));
  }

  Future<Map<String, dynamic>> detail(String ticketId, {int messagePage = 1}) async {
    if (ticketId.trim().isEmpty) {
      throw const FormatException('A ticket ID is required.');
    }
    return _data(await _api.request(
      'support/tickets/$ticketId',
      query: <String, dynamic>{'message_page': messagePage},
    ));
  }

  Future<Map<String, dynamic>> reply({
    required String ticketId,
    required String message,
  }) async {
    final normalized = message.trim();
    if (ticketId.trim().isEmpty || normalized.length < 2 || normalized.length > 4000) {
      throw const FormatException('The reply must contain 2–4000 characters.');
    }
    return _data(await _api.request(
      'support/tickets/$ticketId/messages',
      method: 'POST',
      data: <String, dynamic>{'message': normalized},
    ));
  }

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is! Map) {
      throw const FormatException('The support server returned an invalid response.');
    }
    return Map<String, dynamic>.from(data);
  }
}

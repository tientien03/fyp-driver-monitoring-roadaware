/// One warning the app tried to deliver during a session (database v16).
/// Test alerts from Settings are never stored.
class AlertRecord {
  const AlertRecord({
    this.id,
    required this.sessionId,
    required this.alertedAt,
    required this.category,
    required this.eventType,
    required this.urgent,
    required this.soundPlayed,
    required this.vibrationPlayed,
  });

  final int? id;
  final int sessionId;
  final DateTime alertedAt;

  /// 'fatigue' or 'distraction'.
  final String category;
  final String eventType;
  final bool urgent;
  final bool soundPlayed, vibrationPlayed;

  /// At least one output actually played.
  bool get delivered => soundPlayed || vibrationPlayed;

  Map<String, Object?> toMap() => {
    'session_id': sessionId,
    'alerted_at': alertedAt.toIso8601String(),
    'category': category,
    'event_type': eventType,
    'urgent': urgent ? 1 : 0,
    'sound_played': soundPlayed ? 1 : 0,
    'vibration_played': vibrationPlayed ? 1 : 0,
  };

  factory AlertRecord.fromMap(Map<String, Object?> map) => AlertRecord(
    id: map['id'] as int?,
    sessionId: map['session_id'] as int,
    alertedAt: DateTime.parse(map['alerted_at'] as String),
    category: map['category'] as String,
    eventType: map['event_type'] as String,
    urgent: map['urgent'] == 1,
    soundPlayed: map['sound_played'] == 1,
    vibrationPlayed: map['vibration_played'] == 1,
  );
}

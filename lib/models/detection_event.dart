class DetectionEvent {
  final int? id;
  final int sessionId;
  final String eventType;
  final DateTime detectedAt;
  final double confidence;
  final String reviewStatus;

  /// End − start of the episode in milliseconds. Null while the episode is
  /// still running, or for events saved before database v14. Model-only
  /// episodes are accurate to about one second (one inference per second).
  final int? durationMs;

  /// Visible-passenger context when the event started: 'none', 'present' or
  /// 'unknown' (database v20). Null for older events and model-only sessions.
  final String? passengerContext;

  const DetectionEvent({
    this.id,
    required this.sessionId,
    required this.eventType,
    required this.detectedAt,
    required this.confidence,
    this.reviewStatus = 'pending',
    this.durationMs,
    this.passengerContext,
  }) : assert(confidence >= 0 && confidence <= 1),
       assert(durationMs == null || durationMs >= 0);

  Map<String, Object?> toMap() {
    return {
      'session_id': sessionId,
      'event_type': eventType,
      'detected_at': detectedAt.toIso8601String(),
      'confidence': confidence,
      'review_status': reviewStatus,
      'duration_ms': durationMs,
      'passenger_context': passengerContext,
    };
  }

  factory DetectionEvent.fromMap(Map<String, Object?> map) {
    return DetectionEvent(
      id: map['id'] as int,
      sessionId: map['session_id'] as int,
      eventType: map['event_type'] as String,
      detectedAt: DateTime.parse(map['detected_at'] as String),
      confidence: (map['confidence'] as num).toDouble(),
      reviewStatus: map['review_status'] as String,
      durationMs: map['duration_ms'] as int?,
      passengerContext: map['passenger_context'] as String?,
    );
  }
}

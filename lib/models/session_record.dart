class SessionRecord {
  final int? id;
  final String title;
  final DateTime startedAt;
  final int durationMinutes;

  /// Exact monitored time. Null for sessions saved before database v11,
  /// which stored whole minutes only.
  final int? durationSeconds;
  final int coveragePercent;
  final String summary;
  final String? riskLevelAtEnd;
  final int? riskScoreAtEnd;

  /// False when the session ran with face analysis (ML Kit) switched off:
  /// model-only detection, no calibration (database v19). Older sessions
  /// always used face analysis.
  final bool faceAnalysis;

  /// Working status when the session started (database v21): true working,
  /// false not working, null for older sessions (unknown).
  final bool? working;

  /// How working was started: 'manual' or 'simulated_grab'. Null when not
  /// working or unknown.
  final String? workingSource;

  const SessionRecord({
    this.id,
    required this.title,
    required this.startedAt,
    required this.durationMinutes,
    this.durationSeconds,
    required this.coveragePercent,
    required this.summary,
    this.riskLevelAtEnd,
    this.riskScoreAtEnd,
    this.faceAnalysis = true,
    this.working,
    this.workingSource,
  });

  /// Monitored seconds, falling back to whole minutes for older records.
  int get elapsedSeconds => durationSeconds ?? durationMinutes * 60;

  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'title': title,
      'started_at': startedAt.toIso8601String(),
      'duration_minutes': durationMinutes,
      'duration_seconds': durationSeconds,
      'coverage_percent': coveragePercent,
      'summary': summary,
      'risk_level_at_end': riskLevelAtEnd,
      'risk_score_at_end': riskScoreAtEnd,
      'face_analysis': faceAnalysis ? 1 : 0,
      'working': working == null ? null : (working! ? 1 : 0),
      'working_source': workingSource,
    };
  }

  factory SessionRecord.fromMap(Map<String, Object?> map) {
    return SessionRecord(
      id: map['id'] as int?,
      title: map['title'] as String,
      startedAt: DateTime.parse(map['started_at'] as String),
      durationMinutes: map['duration_minutes'] as int,
      durationSeconds: map['duration_seconds'] as int?,
      coveragePercent: map['coverage_percent'] as int,
      summary: map['summary'] as String,
      riskLevelAtEnd: map['risk_level_at_end'] as String?,
      riskScoreAtEnd: map['risk_score_at_end'] as int?,
      faceAnalysis: (map['face_analysis'] as int?) != 0,
      working: switch (map['working'] as int?) {
        null => null,
        final v => v == 1,
      },
      workingSource: map['working_source'] as String?,
    );
  }
}

class SessionRecord {
  final int? id;
  final String title;
  final DateTime startedAt;
  final int durationMinutes;

  final int? durationSeconds;
  final int coveragePercent;
  final String summary;
  final String? riskLevelAtEnd;
  final int? riskScoreAtEnd;

  final bool faceAnalysis;

  final bool? working;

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

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../features/behaviour_analytics.dart';
import '../features/detection.dart';
import '../features/driver_tracking.dart';
import '../features/working_status.dart';
import '../features/risk_rules.dart';
import '../models/analytics_records.dart';
import '../models/detection_event.dart';
import '../models/session_record.dart';
import 'csv_export.dart';

// Local SQLite database (roadaware.db, v21). Everything stays on the phone.
// 1 Open & upgrade · 2 Create tables · 3 Sessions · 4 Detection events
// 5 Score breakdown · 6 Analytics (warnings, datasets)
// 7 Model performance · 8 Settings · 9 Clear all
class SessionDatabase implements WorkingStatusStore {
  SessionDatabase._() : _databaseName = 'roadaware.db';

  SessionDatabase.forDatabase(this._databaseName);

  static final SessionDatabase instance = SessionDatabase._();

  final String _databaseName;
  Database? _database;

  // 1. Open & upgrade
  Future<Database> get database async {
    if (_database != null) {
      return _database!;
    }

    final databasePath = join(await getDatabasesPath(), _databaseName);
    _database = await openDatabase(
      databasePath,
      version: 22,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            started_at TEXT NOT NULL,
            duration_minutes INTEGER NOT NULL,
            duration_seconds INTEGER,
            coverage_percent INTEGER NOT NULL,
            summary TEXT NOT NULL,
            risk_level_at_end TEXT,
            risk_score_at_end INTEGER,
            face_analysis INTEGER,
            working INTEGER,
            working_source TEXT
          )
        ''');

        await _createDetectionEventsTable(db);
        await _createModelPerformanceTables(db);
        await _createScoreBreakdownTable(db);
        await _createAnalyticsTables(db);
        await _createContextTables(db);
        await _createWorkTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createDetectionEventsTable(db);
        }
        if (oldVersion < 6) {
          await _addColumnIfMissing(
            db,
            'sessions',
            'risk_level_at_end',
            'TEXT',
          );
        }
        if (oldVersion < 7) {
          await _addColumnIfMissing(
            db,
            'sessions',
            'risk_score_at_end',
            'INTEGER',
          );
        }
        if (oldVersion < 8) await _createModelPerformanceTables(db);
        if (oldVersion < 9) {
          await _addColumnIfMissing(
            db,
            'model_performance',
            'mean_forward_ms',
            'REAL',
          );
        }
        if (oldVersion < 11) {
          // Whole minutes lost sub-minute time (a 45 s session showed 00:00).
          await _addColumnIfMissing(
            db,
            'sessions',
            'duration_seconds',
            'INTEGER',
          );
        }
        if (oldVersion < 12) {
          // v3–v11 kept a legacy face_baseline table that the app no longer
          // writes or reads; calibration now lives in memory per session.
          await db.execute('DROP TABLE IF EXISTS face_baseline');
        }
        if (oldVersion < 13) {
          // Score breakdown per session, so Session Details can show it.
          // Sessions saved before v13 have no row.
          await _createScoreBreakdownTable(db);
        }
        if (oldVersion < 14) {
          // Event duration (end − start) in milliseconds; null for events
          // saved earlier or still open when the app stopped.
          await _addColumnIfMissing(
            db,
            'detection_events',
            'duration_ms',
            'INTEGER',
          );
          // New 4-penalty safety score (19 Nov 2026). Breakdowns from the earlier formula are dropped (driver's decision); those sessions
          // keep their saved score and show "breakdown not recorded".
          await db.execute('DROP TABLE IF EXISTS score_breakdown');
          await _createScoreBreakdownTable(db);
        }
        if (oldVersion < 15) {
          // Time-aware score (19 Nov 2026): per-minute windows and a
          // behaviour-episode penalty. v14 breakdown rows used a different
          // formula and are dropped, as at v14; sessions keep their score.
          await db.execute('DROP TABLE IF EXISTS score_breakdown');
          await _createScoreBreakdownTable(db);
        }
        if (oldVersion < 16) {
          // Analytics (20 Nov 2026): warning records. Existing rows are
          // untouched; older sessions simply have none. (v16 also created
          // rest_breaks and forecast_records; dropped at v17 and v18.)
          await _createAnalyticsTables(db);
        }
        if (oldVersion < 17) {
          // Rest-break recording was removed (20 Nov 2026, driver's
          // decision). The table was never shown or exported; drop it.
          await db.execute('DROP TABLE IF EXISTS rest_breaks');
        }
        if (oldVersion < 18) {
          // Forecasting was removed (23 Nov 2026, driver's decision); its
          // records and index are dropped. Other tables are unchanged.
          await db.execute('DROP TABLE IF EXISTS forecast_records');
        }
        if (oldVersion < 19) {
          // Face analysis (ML Kit) switch (24 Nov 2026): 1 on, 0 model only.
          // Older sessions stay null and read as on.
          await _addColumnIfMissing(db, 'sessions', 'face_analysis', 'INTEGER');
        }
        if (oldVersion < 20) {
          // Driver tracking and visible passengers (24 Nov 2026): context
          // segments and the passenger context of each event. Additive only;
          // older rows stay as they are (no context).
          await _createContextTables(db);
        }
        if (oldVersion < 21) {
          // Working status, simulated ride-hailing prompt (24 Nov 2026).
          // Additive: older sessions keep working = null (unknown).
          await _createWorkTables(db);
        }
        if (oldVersion < 22) {
          // "Classified as drowsy" penalty (26 Nov 2026). Additive: older
          // minutes read as 0 (no drowsy penalty under the old formula).
          for (final (table, column, type) in const [
            ('score_minutes', 'drowsy_warnings', 'INTEGER NOT NULL DEFAULT 0'),
            ('score_minutes', 'drowsy_penalty', 'INTEGER NOT NULL DEFAULT 0'),
            ('score_breakdown', 'drowsy_penalty', 'REAL NOT NULL DEFAULT 0'),
            ('score_breakdown', 'drowsy_minutes', 'INTEGER NOT NULL DEFAULT 0'),
          ]) {
            await _addColumnIfMissing(db, table, column, type);
          }
        }
      },
    );

    return _database!;
  }

  //  2. Create tables
  Future<void> _createDetectionEventsTable(Database db) async {
    await db.execute('''
      CREATE TABLE detection_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        event_type TEXT NOT NULL,
        detected_at TEXT NOT NULL,
        confidence REAL NOT NULL,
        review_status TEXT NOT NULL DEFAULT 'pending',
        duration_ms INTEGER,
        passenger_context TEXT,
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String type,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
    }
  }

  Future<void> _createModelPerformanceTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS model_performance (
        session_id INTEGER PRIMARY KEY,
        model_id TEXT NOT NULL,
        inference_count INTEGER NOT NULL,
        mean_ms REAL NOT NULL,
        p50_ms REAL NOT NULL,
        p95_ms REAL NOT NULL,
        min_ms REAL NOT NULL,
        max_ms REAL NOT NULL,
        mean_encode_ms REAL NOT NULL,
        mean_forward_ms REAL,
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createScoreBreakdownTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS score_breakdown (
        session_id INTEGER PRIMARY KEY,
        score INTEGER NOT NULL,
        observed_ms INTEGER NOT NULL,
        valid_inferences INTEGER NOT NULL,
        fatigue_ratio REAL NOT NULL,
        distraction_ratio REAL NOT NULL,
        blink_count INTEGER NOT NULL,
        yawn_count INTEGER NOT NULL,
        texting_episodes INTEGER NOT NULL,
        turning_episodes INTEGER NOT NULL,
        talking_episodes INTEGER NOT NULL,
        fatigue_duration_ms INTEGER NOT NULL,
        distraction_duration_ms INTEGER NOT NULL,
        fatigue_penalty REAL NOT NULL,
        distraction_penalty REAL NOT NULL,
        blink_penalty REAL NOT NULL,
        yawn_penalty REAL NOT NULL,
        behavior_penalty REAL NOT NULL,
        drowsy_penalty REAL NOT NULL DEFAULT 0,
        drowsy_minutes INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS score_minutes (
        session_id INTEGER NOT NULL,
        minute_index INTEGER NOT NULL,
        observed_ms INTEGER NOT NULL,
        valid_inferences INTEGER NOT NULL,
        fatigue_inferences INTEGER NOT NULL,
        distraction_inferences INTEGER NOT NULL,
        blink_count INTEGER NOT NULL,
        yawn_count INTEGER NOT NULL,
        fatigue_events INTEGER NOT NULL,
        distraction_events INTEGER NOT NULL,
        behavior_episodes INTEGER NOT NULL,
        fatigue_duration_ms INTEGER NOT NULL,
        distraction_duration_ms INTEGER NOT NULL,
        fatigue_penalty INTEGER NOT NULL,
        distraction_penalty INTEGER NOT NULL,
        blink_penalty INTEGER NOT NULL,
        yawn_penalty INTEGER NOT NULL,
        behavior_penalty INTEGER NOT NULL,
        drowsy_warnings INTEGER NOT NULL DEFAULT 0,
        drowsy_penalty INTEGER NOT NULL DEFAULT 0,
        score INTEGER NOT NULL,
        PRIMARY KEY (session_id, minute_index),
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _createAnalyticsTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS alert_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        alerted_at TEXT NOT NULL,
        category TEXT NOT NULL,
        event_type TEXT NOT NULL,
        urgent INTEGER NOT NULL,
        sound_played INTEGER NOT NULL,
        vibration_played INTEGER NOT NULL,
        UNIQUE (session_id, alerted_at, event_type),
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_alert_events_session '
      'ON alert_events (session_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_detection_events_session '
      'ON detection_events (session_id)',
    );
  }

  Future<void> _createContextTables(Database db) async {
    await _addColumnIfMissing(
      db,
      'detection_events',
      'passenger_context',
      'TEXT',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS context_segments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        started_at TEXT NOT NULL,
        ended_at TEXT NOT NULL,
        passenger_status TEXT NOT NULL,
        visible_passengers INTEGER,
        driver_tracking TEXT NOT NULL,
        calibration_status TEXT NOT NULL,
        valid_ms INTEGER NOT NULL,
        FOREIGN KEY (session_id)
          REFERENCES sessions (id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_context_segments_session '
      'ON context_segments (session_id)',
    );
  }

  Future<void> _createWorkTables(Database db) async {
    await _addColumnIfMissing(db, 'sessions', 'working', 'INTEGER');
    await _addColumnIfMissing(db, 'sessions', 'working_source', 'TEXT');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS work_periods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at TEXT NOT NULL,
        ended_at TEXT,
        source TEXT NOT NULL
      )
    ''');
  }

  // ── 3. Sessions ────────────────────────────────────────────────────────────
  Future<int> insertSession(SessionRecord session) async {
    final db = await database;

    return db.insert(
      'sessions',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> updateSession(SessionRecord session) async {
    final id = session.id;
    if (id == null) throw ArgumentError('A saved session id is required.');
    final db = await database;
    return db.update(
      'sessions',
      session.toMap(),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<SessionRecord>> getSessions() async {
    final db = await database;
    final rows = await db.query('sessions', orderBy: 'started_at DESC');

    return rows.map(SessionRecord.fromMap).toList();
  }

  Future<SessionRecord?> getSession(int id) async {
    final db = await database;
    final rows = await db.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : SessionRecord.fromMap(rows.single);
  }

  Future<int> deleteSession(int id) async {
    final db = await database;

    return db.delete('sessions', where: 'id = ?', whereArgs: [id]);
  }

  //  4. Detection events
  Future<int> insertDetectionEvent(DetectionEvent event) async {
    final db = await database;

    return db.insert('detection_events', event.toMap());
  }

  /// Sets the duration of an event once its episode has ended.
  Future<void> updateEventDuration(int eventId, int durationMs) async {
    final db = await database;
    await db.update(
      'detection_events',
      {'duration_ms': durationMs},
      where: 'id = ?',
      whereArgs: [eventId],
    );
  }

  Future<List<DetectionEvent>> getEventsForSession(int sessionId) async {
    final db = await database;
    final rows = await db.query(
      'detection_events',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'detected_at ASC',
    );

    return rows.map(DetectionEvent.fromMap).toList();
  }

  /// Event counts per session and event type, for cross-session analytics.
  Future<List<({int sessionId, String eventType, int count})>>
  getEventTypeCounts() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT session_id, event_type, COUNT(*) AS event_count
      FROM detection_events
      GROUP BY session_id, event_type
    ''');

    return rows
        .map(
          (row) => (
            sessionId: row['session_id'] as int,
            eventType: row['event_type'] as String,
            count: row['event_count'] as int,
          ),
        )
        .toList();
  }

  /// Saves a new context segment; returns its row id.
  Future<int> insertContextSegment(ContextSegment segment) async {
    final db = await database;
    return db.insert('context_segments', segment.toMap());
  }

  /// Updates the end time and valid time of a saved segment.
  Future<void> updateContextSegment(ContextSegment segment) async {
    final id = segment.id;
    if (id == null) return;
    final db = await database;
    await db.update(
      'context_segments',
      segment.toMap(),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  //  5. Score breakdown
  /// Saves the session breakdown and its minute rows together.
  Future<void> saveScoreBreakdown(int sessionId, SessionRiskScore score) async {
    final db = await database;
    await _createScoreBreakdownTable(db);
    await db.transaction((txn) async {
      await txn.insert(
        'score_breakdown',
        score.toMap(sessionId),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete(
        'score_minutes',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      for (final minute in score.minutes) {
        await txn.insert('score_minutes', minute.toMap(sessionId));
      }
    });
  }

  Future<SessionRiskScore?> getScoreBreakdown(int sessionId) async {
    final db = await database;
    await _createScoreBreakdownTable(db);
    final rows = await db.query(
      'score_breakdown',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final minutes = await db.query(
      'score_minutes',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'minute_index ASC',
    );
    return SessionRiskScore.fromMap(
      rows.single,
      minutes: minutes.map(MinuteScore.fromMap).toList(),
    );
  }

  // 6. Analytics: warnings, datasets
  /// A warning the app tried to deliver; duplicates are ignored.
  Future<void> insertAlert(AlertRecord alert) async {
    final db = await database;
    await db.insert(
      'alert_events',
      alert.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<AlertRecord>> getAlerts() async {
    final db = await database;
    final rows = await db.query('alert_events', orderBy: 'alerted_at ASC');
    return rows.map(AlertRecord.fromMap).toList();
  }

  /// Every session with its events, minute rows and warnings, oldest first.
  Future<List<SessionDataset>> loadDatasets() async {
    final db = await database;
    await _createScoreBreakdownTable(db);
    final sessions = (await getSessions()).reversed.toList();
    final events = <int, List<DetectionEvent>>{};
    for (final row in await db.query(
      'detection_events',
      orderBy: 'detected_at ASC',
    )) {
      final e = DetectionEvent.fromMap(row);
      events.putIfAbsent(e.sessionId, () => []).add(e);
    }
    final minutes = <int, List<MinuteScore>>{};
    for (final row in await db.query(
      'score_minutes',
      orderBy: 'minute_index ASC',
    )) {
      minutes
          .putIfAbsent(row['session_id'] as int, () => [])
          .add(MinuteScore.fromMap(row));
    }
    final alerts = <int, List<AlertRecord>>{};
    for (final a in await getAlerts()) {
      alerts.putIfAbsent(a.sessionId, () => []).add(a);
    }
    final contexts = <int, List<ContextSegment>>{};
    for (final row in await db.query(
      'context_segments',
      orderBy: 'started_at ASC',
    )) {
      final c = ContextSegment.fromMap(row);
      contexts.putIfAbsent(c.sessionId, () => []).add(c);
    }
    return [
      for (final s in sessions)
        SessionDataset(
          session: s,
          events: events[s.id] ?? const [],
          minutes: minutes[s.id] ?? const [],
          alerts: alerts[s.id] ?? const [],
          contexts: contexts[s.id] ?? const [],
        ),
    ];
  }

  /// Every saved session with all its rows, oldest first, for CSV export.
  Future<List<ExportSession>> loadExportSessions() async {
    return [
      for (final d in await loadDatasets())
        if (d.session.id case final id?)
          ExportSession(
            id: id,
            label: d.session.title,
            record: d.session,
            events: d.events,
            alerts: d.alerts,
            contexts: d.contexts,
            score: await getScoreBreakdown(id),
            performance: await getModelPerformance(id),
          ),
    ];
  }

  // Working status (WorkingStatusStore)
  static const _promptDismissedKey = 'working_prompt_dismissed_at';

  @override
  Future<WorkPeriod?> openWorkPeriod() async {
    final db = await database;
    final rows = await db.query(
      'work_periods',
      where: 'ended_at IS NULL',
      orderBy: 'started_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : WorkPeriod.fromMap(rows.single);
  }

  @override
  Future<int> insertWorkPeriod(WorkPeriod period) async {
    final db = await database;
    return db.insert('work_periods', period.toMap());
  }

  @override
  Future<void> endWorkPeriod(int id, DateTime endedAt) async {
    final db = await database;
    await db.update(
      'work_periods',
      {'ended_at': endedAt.toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<WorkPeriod>> getWorkPeriods() async {
    final db = await database;
    final rows = await db.query('work_periods', orderBy: 'started_at ASC');
    return rows.map(WorkPeriod.fromMap).toList();
  }

  @override
  Future<DateTime?> promptDismissedAt() async {
    final value = await getSetting(_promptDismissedKey);
    return value == null ? null : DateTime.tryParse(value);
  }

  @override
  Future<void> setPromptDismissedAt(DateTime at) =>
      setSetting(_promptDismissedKey, at.toIso8601String());

  //  7. Model performance
  Future<void> saveModelPerformance(
    int sessionId,
    InferencePerformanceSummary summary,
  ) async {
    final db = await database;
    await db.insert(
      'model_performance',
      summary.toMap(sessionId),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<InferencePerformanceSummary?> getModelPerformance(
    int sessionId,
  ) async {
    final db = await database;
    final rows = await db.query(
      'model_performance',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : InferencePerformanceSummary.fromMap(rows.single);
  }

  Future<List<InferencePerformanceSummary>> getAllModelPerformance() async {
    final db = await database;
    final rows = await db.query('model_performance');
    return rows.map(InferencePerformanceSummary.fromMap).toList();
  }

  //  8. Settings
  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert('app_settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  //  9. Clear all
  Future<void> clearLocalPrototypeData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('alert_events');
      await txn.delete('context_segments');
      await txn.delete('work_periods');
      await txn.delete('detection_events');
      await txn.delete('model_performance');
      await txn.delete('score_breakdown');
      await txn.delete('score_minutes');
      await txn.delete('sessions');
    });
  }
}

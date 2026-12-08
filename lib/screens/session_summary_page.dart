part of '../app_shell.dart';

// Session Summary: score, breakdown, analytics, events and tips for one session.

// ── Page ─────────────────────────────────────────────────────────────────────
class SummaryPage extends StatefulWidget {
  const SummaryPage({
    super.key,
    required this.sessionId,
    required this.durationSeconds,
    required this.fatigueEventCount,
    required this.distractionEventCount,
    required this.sessionSaved,
    required this.finalRiskScore,
    required this.riskBreakdown,
    required this.performance,
    required this.onBack,
    required this.onDone,
    required this.onHistory,
    this.fromHistory = false,
    this.onOpenHelp,
  });

  final int? sessionId;
  final int durationSeconds;
  final int fatigueEventCount;
  final int distractionEventCount;
  final bool sessionSaved;
  final int? finalRiskScore;

  /// Penalty components; only available for the session that just ended.
  final SessionRiskScore? riskBreakdown;

  /// Inference latency for the session that just ended; saved sessions load
  /// theirs from local storage.
  final InferencePerformanceSummary? performance;
  final VoidCallback onBack;
  final VoidCallback onDone;
  final VoidCallback onHistory;

  /// True when a saved session is reopened from SCR-006.
  final bool fromHistory;

  /// Opens the Help & Safety Guide ("How is this calculated?").
  final VoidCallback? onOpenHelp;

  @override
  State<SummaryPage> createState() => _SummaryPageState();
}

class _SummaryPageState extends State<SummaryPage> {
  List<DetectionEvent> _events = const [];
  SessionRecord? _session;
  bool _loading = true;
  String? _loadError;
  List<RecentSessionStats> _recentSessions = const [];
  InferencePerformanceSummary? _storedPerformance;

  /// This session with its minutes and warnings, and all sessions (for the
  /// personal baseline).
  SessionDataset? _dataset;
  List<SessionDataset> _allData = const [];

  InferencePerformanceSummary? get _performance =>
      widget.performance ?? _storedPerformance;
  SessionRiskScore? _storedBreakdown;

  /// In memory right after a session; loaded from the database in Session
  /// Details. Sessions saved before database v13 have none.
  SessionRiskScore? get _breakdown => widget.riskBreakdown ?? _storedBreakdown;
  final RecommendationController _recommendations = RecommendationController();

  bool get _useInMemoryCounts => _loading || _loadError != null;

  int get _fatigueCount =>
      _useInMemoryCounts
          ? widget.fatigueEventCount
          : _events.where((event) => _isFatigueEvent(event.eventType)).length;

  int get _distractionCount =>
      _useInMemoryCounts
          ? widget.distractionEventCount
          : _events.where((event) => !_isFatigueEvent(event.eventType)).length;

  Duration get _sessionDuration => Duration(seconds: widget.durationSeconds);

  @override
  void initState() {
    super.initState();
    _loadSessionDetails();
  }

  @override
  void dispose() {
    _recommendations.dispose();
    super.dispose();
  }

  void _updateRecommendations() {
    final session = _session;
    final split =
        session == null
            ? (firstHalf: 0, secondHalf: 0)
            : SessionAnalytics.fatigueSplit(
              startedAt: session.startedAt,
              duration: _sessionDuration,
              events: _events,
            );
    final breakdown = _breakdown;
    _recommendations.update(
      RecommendationRequest(
        durationSeconds: widget.durationSeconds,
        safetyScore: widget.finalRiskScore,
        fatigueCount: _fatigueCount,
        distractionCount: _distractionCount,
        eventsByType: {
          for (final count in SessionAnalytics.behaviourCounts(_events))
            count.eventType: count.count,
        },
        fatigueFirstHalf: split.firstHalf,
        fatigueSecondHalf: split.secondHalf,
        penalties:
            breakdown == null
                ? null
                : {
                  'fatigue': breakdown.fatiguePenalty.round(),
                  'drowsiness_warning': breakdown.drowsyPenalty.round(),
                  'distraction': breakdown.distractionPenalty.round(),
                  'risky_behaviour': breakdown.behaviorPenalty.round(),
                  'blinks': breakdown.blinkPenalty.round(),
                  'yawns': breakdown.yawnPenalty.round(),
                },
        recentSessions: _recentSessions,
        findings: [
          if (_dataset case final d?)
            for (final i in _analytics.sessionInsights(d, _allData))
              (title: i.title, detail: i.detail, evidence: i.evidence),
        ],
      ),
    );
  }

  Future<List<RecentSessionStats>> _loadRecentSessions(
    SessionRecord current,
  ) async {
    final trends = SessionAnalytics.trends(
      sessions: await SessionDatabase.instance.getSessions(),
      eventCounts: await SessionDatabase.instance.getEventTypeCounts(),
    );
    return trends.points.reversed
        .where(
          (point) =>
              point.session.id != current.id &&
              point.session.startedAt.isBefore(current.startedAt),
        )
        .take(5)
        .map(
          (point) => RecentSessionStats(
            safetyScore: point.safetyScore,
            durationMinutes: point.session.elapsedSeconds ~/ 60,
            fatigueCount: point.fatigueCount,
            distractionCount: point.distractionCount,
          ),
        )
        .toList(growable: false);
  }

  Future<void> _loadSessionDetails() async {
    final id = widget.sessionId;
    if (id == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = 'Local session details are unavailable.';
        });
        _updateRecommendations();
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final session = await SessionDatabase.instance.getSession(id);
      final events = await SessionDatabase.instance.getEventsForSession(id);
      final performance =
          widget.performance ??
          await SessionDatabase.instance.getModelPerformance(id);
      SessionRiskScore? breakdown = widget.riskBreakdown;
      if (breakdown == null) {
        try {
          breakdown = await SessionDatabase.instance.getScoreBreakdown(id);
        } catch (error) {
          debugPrint('Score breakdown could not be loaded: $error');
        }
      }
      final recent =
          session == null
              ? const <RecentSessionStats>[]
              : await _loadRecentSessions(session);
      List<SessionDataset> all = const [];
      try {
        all = await SessionDatabase.instance.loadDatasets();
      } catch (error) {
        debugPrint('Session analytics could not be loaded: $error');
      }
      if (!mounted) return;
      setState(() {
        _allData = all;
        _dataset = all.where((d) => d.session.id == id).firstOrNull;
        _session = session;
        _events = events;
        _recentSessions = recent;
        _storedPerformance = performance;
        _storedBreakdown = breakdown;
        _loading = false;
        _loadError =
            session == null ? 'Saved session record was not found.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Saved event details could not be loaded.';
      });
    }
    if (mounted) _updateRecommendations();
  }

  /// Coverage, rates, durations, risk time, warnings and baseline.
  List<Widget> _sessionAnalytics(SessionDataset d) {
    final overview = _analytics.overview([d]);
    final coverage = d.coverage;
    return [
      _ChartCard(
        title: 'Monitoring coverage',
        trailing: 'VALID TIME',
        child:
            coverage == null
                ? const _Insufficient(
                  'Not recorded for this session (saved before per-minute '
                  'data existed).',
                )
                : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StatLine(
                      'Observed / monitored',
                      _pct(coverage),
                      note:
                          '${_minutes(d.observedMs!)} of ${_minutes(d.monitoredMs)}',
                    ),
                    _StatLine(
                      'Fatigue events / observed h',
                      _rate(overview.fatiguePerHour),
                    ),
                    _StatLine(
                      'Distraction events / observed h',
                      _rate(overview.distractionPerHour),
                    ),
                    if (coverage < _analytics.config.lowCoverage)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: _Insufficient(
                          'Insufficient coverage: unobserved time is unknown, '
                          'not safe.',
                        ),
                      ),
                    if (overview.fatiguePerHour == null)
                      const Text(
                        'Per-hour rates need at least 10 observed minutes.',
                        style: TextStyle(fontSize: 11, color: _Palette.muted),
                      ),
                  ],
                ),
      ),
      const SizedBox(height: 12),
      if (d.hasMinuteData) ...[
        _RiskDistributionCard(distribution: _analytics.riskDistribution([d])),
        const SizedBox(height: 12),
      ],
      if (d.events.isNotEmpty) ...[
        _BehaviourBreakdownCard(
          overview: overview,
          durations: _analytics.durations([d]),
        ),
        const SizedBox(height: 12),
      ],
      if (d.alerts.isNotEmpty) ...[
        _WarningResponseCard(response: _analytics.warningResponse([d])),
        const SizedBox(height: 12),
      ],
      _BaselineCard(
        title: 'Compared with your usual',
        comparisons: _analytics.baseline(d, _allData),
      ),
      const SizedBox(height: 12),
      _InsightsCard(
        title: 'Findings for this session',
        insights: _analytics.sessionInsights(d, _allData),
      ),
      const SizedBox(height: 12),
    ];
  }

  bool _isFatigueEvent(String eventType) =>
      tryCategoryForEventType(eventType) == DetectionEventCategory.fatigue;

  String get _riskLabel =>
      widget.finalRiskScore == null
          ? 'Unknown'
          : SessionRiskScoreMapping.levelForSafetyScore(widget.finalRiskScore);

  Color get _riskColor => switch (_riskLabel) {
    'Low' => _Palette.lowRisk,
    'Medium' => _Palette.amber,
    'High' => _Palette.highRisk,
    _ => _Palette.muted,
  };

  String get _duration =>
      '${(widget.durationSeconds ~/ 60).toString().padLeft(2, '0')}:${(widget.durationSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => _PageSurface(
    child: Column(
      children: [
        _TopBar(
          title: widget.fromHistory ? 'Session Details' : 'Session Summary',
          onBack: widget.onBack,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              // No badge when the session saved normally; a warning stays
              // when local saving failed, so the driver is not misled.
              if (!widget.sessionSaved) ...[
                const Center(
                  child: CircleAvatar(
                    radius: 30,
                    backgroundColor: _Palette.lightAmber,
                    child: Icon(
                      Icons.warning_amber_rounded,
                      color: _Palette.amber,
                      size: 34,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Center(
                  child: _StatusPill(
                    text: 'NOT FULLY SAVED',
                    color: _Palette.amber,
                    pale: true,
                  ),
                ),
              ],
              if (_session != null) ...[
                if (!widget.sessionSaved) const SizedBox(height: 5),
                Text(
                  'Started ${_session!.startedAt.toLocal().toString().substring(0, 16)}'
                  '${_session!.faceAnalysis ? '' : ' · Model only (face analysis off)'}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _Palette.muted, fontSize: 12),
                ),
              ],
              const SizedBox(height: 18),
              _DurationPanel(duration: _duration),
              const SizedBox(height: 12),
              _RiskSummaryCard(
                label: _riskLabel,
                color: _riskColor,
                score: widget.finalRiskScore,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.visibility_outlined,
                      value: '$_fatigueCount',
                      label: 'Fatigue Episodes',
                      tint: _Palette.fatigueSeries.withValues(alpha: .10),
                      accent: _Palette.fatigueSeries,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.phone_iphone,
                      value: '$_distractionCount',
                      label: 'Distraction Episodes',
                      tint: _Palette.distractionSeries.withValues(alpha: .10),
                      accent: _Palette.distractionSeries,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!_loading && _loadError == null && _session != null) ...[
                _ChartCard(
                  title: 'Event frequency',
                  trailing: 'OVER TIME',
                  child:
                      _events.isEmpty
                          ? const _EmptyChartMessage(
                            'No episodes to plot for this session.',
                          )
                          : _EventFrequencyChart(
                            frequency: SessionAnalytics.eventFrequency(
                              startedAt: _session!.startedAt,
                              duration: _sessionDuration,
                              events: _events,
                            ),
                          ),
                ),
                const SizedBox(height: 12),
              ],
              if (_breakdown case final breakdown?) ...[
                _ChartCard(
                  title: 'Score breakdown',
                  trailing: 'WHERE POINTS WENT',
                  child: _ScoreBreakdown(
                    score: breakdown,
                    events: _events,
                    startedAt: _session?.startedAt,
                  ),
                ),
                if (widget.onOpenHelp != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: widget.onOpenHelp,
                      icon: const Icon(Icons.info_outline, size: 18),
                      label: const Text('How is this score calculated?'),
                    ),
                  ),
                const SizedBox(height: 12),
              ] else if (widget.fromHistory &&
                  !_loading &&
                  widget.finalRiskScore != null) ...[
                const _ChartCard(
                  title: 'Score breakdown',
                  trailing: 'WHERE POINTS WENT',
                  child: _EmptyChartMessage(
                    'Not recorded for this session. Breakdowns are saved for '
                    'sessions from 18 Nov 2026 onwards.',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_dataset case final d?) ..._sessionAnalytics(d),
              _RecommendationsCard(controller: _recommendations),
              const SizedBox(height: 12),
              if (_performance case final performance?) ...[
                _ChartCard(
                  title: 'Model Performance',
                  trailing: 'ON DEVICE',
                  child: _SessionModelPerformance(
                    summary: performance,
                    sessionDuration: _sessionDuration,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              _EventDetailsSection(
                events: _events,
                loading: _loading,
                loadError: _loadError,
                onRetry: _loadSessionDetails,
                startedAt: _session?.startedAt,
              ),
              const SizedBox(height: 12),
              const _PrivacyStrip(
                text:
                    'Detection events are stored locally on this device. Camera frames are not saved or uploaded.',
              ),
              const SizedBox(height: 8),
              if (!widget.fromHistory) ...[
                _PrimaryButton(
                  label: 'History & Trends',
                  icon: Icons.insights_outlined,
                  inverse: true,
                  onPressed: widget.onHistory,
                ),
                const SizedBox(height: 8),
              ],
              _PrimaryButton(
                label: widget.fromHistory ? 'Back to history' : 'Done',
                onPressed: widget.onDone,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

// ── Risk summary card ────────────────────────────────────────────────────────
class _RiskSummaryCard extends StatelessWidget {
  const _RiskSummaryCard({
    required this.label,
    required this.color,
    required this.score,
  });

  final String label;
  final Color color;
  final int? score;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      children: [
        Icon(Icons.health_and_safety_outlined, color: color, size: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('FINAL SAFETY SCORE', style: _Styles.eyebrow),
              const SizedBox(height: 4),
              Text(
                score == null ? '—' : '$score / 100',
                style: TextStyle(
                  color: color,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '$label risk',
                style: TextStyle(
                  color: color,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

// ── Event details (chips, timeline, duration) ────────────────────────────────
/// Detected behaviours: category chips, one row per behaviour, and a
/// timeline of episodes (first five, expandable).
class _EventDetailsSection extends StatefulWidget {
  const _EventDetailsSection({
    required this.events,
    required this.loading,
    required this.loadError,
    required this.onRetry,
    this.startedAt,
  });

  final List<DetectionEvent> events;
  final bool loading;
  final String? loadError;
  final VoidCallback onRetry;

  /// Session start, for the "+N min" offsets. Null hides them.
  final DateTime? startedAt;

  @override
  State<_EventDetailsSection> createState() => _EventDetailsSectionState();
}

class _EventDetailsSectionState extends State<_EventDetailsSection> {
  static const _collapsedCount = 5;
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final events = widget.events;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionHeading(
            title: 'Detected behaviours',
            trailing:
                widget.loading || widget.loadError != null || events.isEmpty
                    ? null
                    : '${events.length} TOTAL',
          ),
          const SizedBox(height: 12),
          if (widget.loading)
            const LinearProgressIndicator(minHeight: 2)
          else if (widget.loadError != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.loadError!,
                  style: const TextStyle(color: _Palette.muted, fontSize: 13),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: widget.onRetry,
                    child: const Text('Retry'),
                  ),
                ),
              ],
            )
          else if (events.isEmpty)
            const _NoPenaltyLine(
              text: 'No fatigue or distraction events were recorded.',
            )
          else ...[
            _CategoryChips(events: events),
            const SizedBox(height: 14),
            _BehaviourBreakdown(
              counts: SessionAnalytics.behaviourCounts(events),
            ),
            const Divider(height: 28, color: _Palette.gridLine),
            const Text('TIMELINE', style: _Styles.eyebrow),
            const SizedBox(height: 8),
            for (final (i, event)
                in (_showAll ? events : events.take(_collapsedCount)).indexed)
              _TimelineRow(
                event: event,
                startedAt: widget.startedAt,
                last:
                    i ==
                    (_showAll
                            ? events.length
                            : math.min(events.length, _collapsedCount)) -
                        1,
              ),
            if (events.any((e) => e.durationMs != null))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Durations are approximate and may be shorter than the actual '
                  'behaviour.',
                  style: TextStyle(fontSize: 12, color: _Palette.muted),
                ),
              ),
            if (events.length > _collapsedCount)
              Center(
                child: TextButton.icon(
                  onPressed: () => setState(() => _showAll = !_showAll),
                  icon: Icon(
                    _showAll ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                  label: Text(
                    _showAll ? 'Show less' : 'Show all ${events.length} events',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _CategoryChips extends StatelessWidget {
  const _CategoryChips({required this.events});

  final List<DetectionEvent> events;

  @override
  Widget build(BuildContext context) {
    var fatigue = 0, distraction = 0;
    for (final event in events) {
      switch (tryCategoryForEventType(event.eventType)) {
        case DetectionEventCategory.fatigue:
          fatigue++;
        case DetectionEventCategory.distraction:
          distraction++;
        case null:
          break;
      }
    }
    Widget chip(IconData icon, int count, String label, Color color) =>
        Semantics(
          label: '$count $label',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: const TextStyle(fontSize: 13, color: _Palette.ink),
                ),
              ],
            ),
          ),
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip(
          Icons.bedtime_outlined,
          fatigue,
          'Fatigue',
          _Palette.fatigueSeries,
        ),
        chip(
          Icons.phone_iphone,
          distraction,
          'Distraction',
          _Palette.distractionSeries,
        ),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.event,
    required this.startedAt,
    required this.last,
  });

  final DetectionEvent event;
  final DateTime? startedAt;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final color = _seriesColor(tryCategoryForEventType(event.eventType));
    final t = event.detectedAt.toLocal();
    final time =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    final start = startedAt;
    final offset =
        start == null ? null : event.detectedAt.difference(start).inMinutes;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 16,
            child: Column(
              children: [
                const SizedBox(height: 5),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Container(width: 2, color: _Palette.gridLine),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _eventLabel(event.eventType),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          [
                            offset == null || offset.isNegative
                                ? time
                                : '$time · +$offset min',
                            if (event.durationMs case final ms?)
                              'lasted ${formatEventDuration(ms)}',
                          ].join(' · '),
                          style: const TextStyle(
                            fontSize: 12,
                            color: _Palette.muted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusPill(
                    text: '${(event.confidence * 100).round()}%',
                    color: color,
                    compact: true,
                    pale: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DurationPanel extends StatelessWidget {
  const _DurationPanel({required this.duration});

  final String duration;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: _Palette.ink,
      borderRadius: BorderRadius.circular(22),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('SESSION DURATION', style: _Styles.eyebrowLight),
              const SizedBox(height: 6),
              Text(
                duration,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 29,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: const Color(0xFF2C3A33),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.timer_outlined,
            color: _Palette.mint,
            size: 28,
          ),
        ),
      ],
    ),
  );
}

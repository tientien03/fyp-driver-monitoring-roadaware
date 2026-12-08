part of '../app_shell.dart';

// History & Trends page: range picker, 3 tabs (Overview · Patterns ·
// Insights) and the saved session list.

// ── Page ─────────────────────────────────────────────────────────────────────
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.onBack, required this.onOpenSession});

  /// Optional: History is a bottom tab, so the shell passes no back action.
  final VoidCallback? onBack;
  final ValueChanged<SessionRecord> onOpenSession;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const _chartSessionLimit = 12;

  SessionTrendSummary? _trends;
  List<SessionDataset> _datasets = const [];
  _HistorySection _section = _HistorySection.overview;
  RangePreset _preset = RangePreset.all;
  DateRange? _customRange;
  List<ModelPerformanceComparison> _models = const [];
  Map<String, int> _typeTotals = const {};
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _trends = null;
      _loadError = null;
    });
    try {
      final sessions = await SessionDatabase.instance.getSessions();
      final counts = await SessionDatabase.instance.getEventTypeCounts();
      final performance =
          await SessionDatabase.instance.getAllModelPerformance();
      final datasets = await SessionDatabase.instance.loadDatasets();
      if (!mounted) return;
      setState(() {
        _datasets = datasets;
        _trends = SessionAnalytics.trends(
          sessions: sessions,
          eventCounts: counts,
        );
        _models = ModelPerformanceComparison.compare(performance);
        _typeTotals = {for (final row in counts) row.eventType: 0};
        for (final row in counts) {
          _typeTotals[row.eventType] = _typeTotals[row.eventType]! + row.count;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadError = 'Local session history could not be loaded.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final trends = _trends;
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(title: 'History & Trends', onBack: widget.onBack),
          // The four tabs stay pinned here while the content scrolls.
          if (_loadError == null && trends != null && trends.sessionCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: _SectionTabs(
                selected: _section,
                onSelected: (s) => setState(() => _section = s),
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                if (_loadError != null)
                  _ChartCard(
                    title: 'History unavailable',
                    child: Row(
                      children: [
                        Expanded(child: _EmptyChartMessage(_loadError!)),
                        TextButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                else if (trends == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (trends.sessionCount == 0)
                  const _ChartCard(
                    title: 'No sessions yet',
                    child: _EmptyChartMessage(
                      'Complete a monitoring session to see your safety score and '
                      'event trends here.',
                    ),
                  )
                else ...[
                  _RangePicker(
                    preset: _preset,
                    custom: _customRange,
                    onPreset: (p) => setState(() => _preset = p),
                    onCustom: _pickCustomRange,
                  ),
                  const SizedBox(height: 10),
                  ...switch (_section) {
                    _HistorySection.overview => _buildOverview(trends),
                    _HistorySection.patterns => _buildPatterns(),
                    _HistorySection.insights => _buildInsights(),
                  },
                ],
                const SizedBox(height: 12),
                const _PrivacyStrip(
                  text:
                      'History is read from this device only. Camera frames are '
                      'never saved.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  DateRange get _range =>
      _preset == RangePreset.custom && _customRange != null
          ? _customRange!
          : DateRange.preset(_preset, DateTime.now());

  List<SessionDataset> get _inRange => _range.filter(_datasets);

  List<SessionDataset>? get _previousRange =>
      _range.previous?.filter(_datasets);

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _preset = RangePreset.custom;
      _customRange = DateRange(
        picked.start,
        DateTime(picked.end.year, picked.end.month, picked.end.day + 1),
      );
    });
  }

  List<Widget> _buildOverview(SessionTrendSummary all) {
    final range = _range;
    final trends = SessionTrendSummary(
      points: [
        for (final p in all.points)
          if (range.contains(p.session.startedAt)) p,
      ],
    );
    final data = _inRange;
    final previous = _previousRange;
    if (trends.sessionCount == 0) {
      return const [
        _ChartCard(
          title: 'No sessions in this range',
          child: _EmptyChartMessage('Choose a longer date range.'),
        ),
      ];
    }
    return [
      _OverviewHero(
        current: _analytics.overview(data),
        previous:
            previous == null || previous.isEmpty
                ? null
                : _analytics.overview(previous),
      ),
      const SizedBox(height: 12),
      ..._buildAnalytics(trends),
      const SizedBox(height: 12),
      _BehaviourBreakdownCard(
        overview: _analytics.overview(data),
        durations: _analytics.durations(data),
      ),
      const SizedBox(height: 12),
      _RiskDistributionCard(distribution: _analytics.riskDistribution(data)),
    ];
  }

  List<Widget> _buildPatterns() {
    final data = _inRange;
    final latest = data.isEmpty ? null : data.last;
    return [
      _HeatmapCard(data: data),
      const SizedBox(height: 12),
      _PeriodsCard(periods: _analytics.higherRiskPeriods(data)),
      const SizedBox(height: 12),
      _ContributionCard(contribution: _analytics.riskContribution(data)),
      const SizedBox(height: 12),
      _PassengerContextCard(rates: _analytics.passengerContext(data)),
      const SizedBox(height: 12),
      _WorkingComparisonCard(groups: _analytics.workingComparison(data)),
      if (latest != null) ...[
        const SizedBox(height: 12),
        _BaselineCard(
          title: 'Latest session vs your usual',
          comparisons: _analytics.baseline(latest, _datasets),
        ),
      ],
    ];
  }

  List<Widget> _buildInsights() {
    final data = _inRange;
    return [
      _WeeklyReportCard(report: _analytics.weekly(_datasets, DateTime.now())),
      const SizedBox(height: 12),
      _InsightsCard(
        insights: _analytics.insights(data, previous: _previousRange),
      ),
    ];
  }

  List<Widget> _buildAnalytics(SessionTrendSummary trends) {
    final recent =
        trends.points.length > _chartSessionLimit
            ? trends.points.sublist(trends.points.length - _chartSessionLimit)
            : trends.points;
    final scored = recent.where((p) => p.safetyScore != null).toList();
    final unscored = trends.sessionCount - trends.scoredPoints.length;
    return [
      _ChartCard(
        title: 'Score by session',
        trailing: 'LAST ${recent.length}',
        subtitle:
            unscored > 0
                ? '$unscored older or incomplete '
                    'session${unscored == 1 ? ' has' : 's have'} no score.'
                : null,
        child:
            scored.isEmpty
                ? const _EmptyChartMessage('No scored sessions to plot yet.')
                : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ScoreHeadline(points: scored),
                    const SizedBox(height: 4),
                    _SafetyScoreTrendChart(points: scored),
                  ],
                ),
      ),
      const SizedBox(height: 12),
      _ChartCard(
        title: 'Fatigue vs Distraction',
        trailing: 'ALL SESSIONS',
        childGap: 6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _EventSplit(
              fatigue: trends.totalFatigue,
              distraction: trends.totalDistraction,
              typeTotals: _typeTotals,
            ),
            _SessionEventsTrendChart(points: recent),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _ChartCard(
        title: 'Model Performance',
        trailing: 'ON DEVICE',
        child: _ModelHighlight(
          models: _models,
          currentId: BehaviourModelService.instance.selectedModel.id,
        ),
      ),
      const SizedBox(height: 12),
      _ChartCard(
        title: 'Sessions',
        trailing: '${trends.sessionCount} SAVED',
        child: _SessionList(
          points: trends.points.reversed.toList(growable: false),
          onOpen: widget.onOpenSession,
        ),
      ),
    ];
  }
}

// ── Section tabs & date range ────────────────────────────────────────────────
enum _HistorySection {
  overview('Overview'),
  patterns('Patterns'),
  insights('Insights');

  const _HistorySection(this.label);
  final String label;
}

class _SectionTabs extends StatelessWidget {
  const _SectionTabs({required this.selected, required this.onSelected});

  final _HistorySection selected;
  final ValueChanged<_HistorySection> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: _Palette.slateTint,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        for (final s in _HistorySection.values)
          Expanded(
            child: _SectionTab(
              section: s,
              selected: s == selected,
              onTap: () => onSelected(s),
            ),
          ),
      ],
    ),
  );
}

/// Selected tab: raised white card with a soft shadow and a green underline.
class _SectionTab extends StatelessWidget {
  const _SectionTab({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final _HistorySection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          boxShadow:
              selected
                  ? [
                    BoxShadow(
                      color: _Palette.ink.withValues(alpha: .10),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                  : const [],
        ),
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                section.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? _Palette.primary : _Palette.slate,
                ),
              ),
            ),
            const SizedBox(height: 5),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              height: 3,
              width: selected ? 24 : 0,
              decoration: BoxDecoration(
                color: _Palette.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RangePicker extends StatelessWidget {
  const _RangePicker({
    required this.preset,
    required this.custom,
    required this.onPreset,
    required this.onCustom,
  });

  final RangePreset preset;
  final DateRange? custom;
  final ValueChanged<RangePreset> onPreset;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    String day(DateTime d) => '${d.day}/${d.month}';
    return _PillRow<RangePreset>(
      options: RangePreset.values,
      selected: preset,
      label:
          (p) => switch (p) {
            RangePreset.custom when custom?.start != null =>
              '${day(custom!.start!)}–${day(custom!.end!.subtract(const Duration(days: 1)))}',
            RangePreset.all => 'All',
            _ => p.label,
          },
      onSelected: (p) => p == RangePreset.custom ? onCustom() : onPreset(p),
    );
  }
}

// ── Overview: score headline & trend charts ──────────────────────────────────
/// Latest score and the change from the session before it.
class _ScoreHeadline extends StatelessWidget {
  const _ScoreHeadline({required this.points});

  /// Scored sessions, oldest first.
  final List<SessionTrendPoint> points;

  @override
  Widget build(BuildContext context) {
    final latest = points.last.safetyScore!;
    final previous =
        points.length > 1 ? points[points.length - 2].safetyScore : null;
    final delta = previous == null ? null : latest - previous;
    final level = SessionRiskScoreMapping.levelForSafetyScore(latest);
    final color = switch (level) {
      'Low' => _Palette.lowRisk,
      'Medium' => _Palette.amber,
      _ => _Palette.highRisk,
    };
    final (deltaIcon, deltaColor) = switch (delta) {
      null || 0 => (Icons.remove, _Palette.muted),
      > 0 => (Icons.arrow_upward, _Palette.lowRisk),
      _ => (Icons.arrow_downward, _Palette.highRisk),
    };
    return Semantics(
      label:
          'Latest score $latest'
          '${delta == null ? '' : ', ${delta >= 0 ? 'up' : 'down'} ${delta.abs()} from the previous session'}',
      excludeSemantics: true,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 4,
        children: [
          Text(
            '$latest',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: color,
              height: 1,
            ),
          ),
          if (delta != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(deltaIcon, size: 16, color: deltaColor),
                const SizedBox(width: 2),
                Text(
                  delta == 0
                      ? 'Same as previous session'
                      : '${delta > 0 ? '+' : ''}$delta vs previous session',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: deltaColor,
                  ),
                ),
              ],
            )
          else
            const Text(
              'Latest session',
              style: TextStyle(fontSize: 13, color: _Palette.muted),
            ),
        ],
      ),
    );
  }
}

// Safety score trend (line chart)
class _SafetyScoreTrendChart extends StatelessWidget {
  const _SafetyScoreTrendChart({required this.points});

  /// Only points with a non-null safetyScore.
  final List<SessionTrendPoint> points;

  static Color _scoreColor(double score) {
    if (score >= 70) return _Palette.lowRisk;
    if (score >= 40) return _Palette.amber;
    return _Palette.highRisk;
  }

  @override
  Widget build(BuildContext context) {
    final spots = [
      for (var i = 0; i < points.length; i++)
        FlSpot(i.toDouble(), points[i].safetyScore!.toDouble()),
    ];
    final showEvery = points.length > 8 ? 2 : 1;

    return SizedBox(
      height: 210,
      child: Padding(
        padding: const EdgeInsets.only(top: 10, right: 8),
        child: LineChart(
          LineChartData(
            minY: 0,
            maxY: 100,
            minX: -0.5,
            maxX: points.length - 0.5,
            borderData: FlBorderData(show: false),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: 25,
              getDrawingHorizontalLine:
                  (_) => FlLine(
                    color: _Palette.muted.withValues(alpha: 0.15),
                    strokeWidth: 1,
                  ),
            ),
            // Same cut-offs as SessionRiskScoreMapping (70 / 40).
            rangeAnnotations: RangeAnnotations(
              horizontalRangeAnnotations: [
                HorizontalRangeAnnotation(
                  y1: 70,
                  y2: 100,
                  color: _Palette.lowRisk.withValues(alpha: .07),
                ),
                HorizontalRangeAnnotation(
                  y1: 40,
                  y2: 70,
                  color: _Palette.amber.withValues(alpha: .08),
                ),
                HorizontalRangeAnnotation(
                  y1: 0,
                  y2: 40,
                  color: _Palette.highRisk.withValues(alpha: .07),
                ),
              ],
            ),
            extraLinesData: ExtraLinesData(
              horizontalLines: [
                _riskLine(70, 'Low ≥ 70', _Palette.lowRisk),
                _riskLine(40, 'High < 40', _Palette.highRisk),
              ],
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 40, // wide enough for "100"
                  interval: 25,
                  getTitlesWidget:
                      (value, meta) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          value.toInt().toString(),
                          maxLines: 1,
                          softWrap: false, // never split "100"
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 11,
                            color: _Palette.muted,
                          ),
                        ),
                      ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 26,
                  interval: 1,
                  getTitlesWidget: (value, meta) {
                    final i = value.round();
                    if (value != i.toDouble() ||
                        i < 0 ||
                        i >= points.length ||
                        i % showEvery != 0) {
                      return const SizedBox.shrink();
                    }
                    final d = points[i].session.startedAt.toLocal();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${d.day}/${d.month}',
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: _Palette.muted,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipItems:
                    (touched) =>
                        touched
                            .map(
                              (s) => LineTooltipItem(
                                'Score ${s.y.toInt()}',
                                const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            )
                            .toList(),
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: true,
                preventCurveOverShooting: true,
                barWidth: 3,
                color: _Palette.ink.withValues(alpha: 0.75),
                belowBarData: BarAreaData(
                  show: true,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      _Palette.primary.withValues(alpha: .22),
                      _Palette.primary.withValues(alpha: 0),
                    ],
                  ),
                ),
                dotData: FlDotData(
                  show: true,
                  getDotPainter:
                      (spot, _, __, ___) => FlDotCirclePainter(
                        radius: 5,
                        color: _scoreColor(spot.y),
                        strokeWidth: 2,
                        strokeColor: Colors.white,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static HorizontalLine _riskLine(double y, String text, Color color) {
    return HorizontalLine(
      y: y,
      color: color.withValues(alpha: 0.45),
      strokeWidth: 1,
      dashArray: const [6, 4],
      label: HorizontalLineLabel(
        show: true,
        alignment: Alignment.topRight,
        padding: const EdgeInsets.only(right: 2, bottom: 2),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
        labelResolver: (_) => text,
      ),
    );
  }
}

// Fatigue vs distraction per session (grouped bar chart)
class _SessionEventsTrendChart extends StatelessWidget {
  const _SessionEventsTrendChart({required this.points});

  final List<SessionTrendPoint> points;

  static const _fatigueColor = Color(0xFFE8673A);
  static const _distractionColor = Color(0xFF2F6BED);

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const _EmptyChartMessage('No sessions to plot yet.');
    }

    var maxCount = 0;
    for (final p in points) {
      if (p.fatigueCount > maxCount) maxCount = p.fatigueCount;
      if (p.distractionCount > maxCount) maxCount = p.distractionCount;
    }
    final maxY = (maxCount < 1 ? 1 : maxCount) + 1.0;
    final interval = maxY <= 6 ? 1.0 : (maxY / 4).ceilToDouble();
    final showEvery = points.length > 8 ? 2 : 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            _LegendDot(color: _fatigueColor, label: 'Fatigue'),
            SizedBox(width: 16),
            _LegendDot(color: _distractionColor, label: 'Distraction'),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 190,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: BarChart(
              BarChartData(
                minY: 0,
                maxY: maxY,
                alignment: BarChartAlignment.spaceAround,
                borderData: FlBorderData(show: false),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: interval,
                  getDrawingHorizontalLine:
                      (_) => FlLine(
                        color: _Palette.muted.withValues(alpha: 0.15),
                        strokeWidth: 1,
                      ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      interval: interval, // whole numbers only
                      getTitlesWidget: (value, meta) {
                        // Skip the extra axis-top label (maxY) unless it
                        // falls on the interval, so labels never crowd.
                        if (value % interval != 0) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            value.toInt().toString(),
                            maxLines: 1,
                            softWrap: false,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 11,
                              color: _Palette.muted,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 26,
                      getTitlesWidget: (value, meta) {
                        final i = value.toInt();
                        if (i < 0 || i >= points.length || i % showEvery != 0) {
                          return const SizedBox.shrink();
                        }
                        final d = points[i].session.startedAt.toLocal();
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${d.day}/${d.month}',
                            maxLines: 1,
                            softWrap: false,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: _Palette.muted,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem:
                        (group, groupIndex, rod, rodIndex) => BarTooltipItem(
                          '${rodIndex == 0 ? 'Fatigue' : 'Distraction'}: '
                          '${rod.toY.toInt()}',
                          const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < points.length; i++)
                    BarChartGroupData(
                      x: i,
                      barsSpace: 4,
                      barRods: [
                        _rod(points[i].fatigueCount, _fatigueColor),
                        _rod(points[i].distractionCount, _distractionColor),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  static BarChartRodData _rod(int count, Color color) {
    return BarChartRodData(
      toY: count.toDouble(),
      color: color,
      width: 9,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 12.5, color: _Palette.muted),
        ),
      ],
    );
  }
}

// ── Overview: behaviours & model ─────────────────────────────────────────────
/// Emoji for a behaviour type (History "Top behaviours").
String _behaviourEmoji(String eventType) => switch (eventType) {
  'drowsy_eye' => '👁',
  'yawn' => '😮',
  'nodding' => '💤',
  'talking_phone' => '📞',
  'texting_phone' => '💬',
  'eating_drinking' => '🥤',
  'hair_and_makeup' => '💄',
  'turning' => '↩️',
  _ => '•',
};

/// All-session fatigue/distraction split and the top three behaviours.
class _EventSplit extends StatelessWidget {
  const _EventSplit({
    required this.fatigue,
    required this.distraction,
    required this.typeTotals,
  });

  final int fatigue, distraction;
  final Map<String, int> typeTotals;

  @override
  Widget build(BuildContext context) {
    final total = fatigue + distraction;
    final top =
        typeTotals.entries.where((e) => e.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    if (total == 0) {
      return const _NoPenaltyLine(text: 'No episodes recorded yet.');
    }
    final fatiguePct = (fatigue * 100 / total).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '😴 Fatigue $fatiguePct%',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _Palette.fatigueSeries,
                ),
              ),
            ),
            Text(
              '📱 Distraction ${100 - fatiguePct}%',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: _Palette.distractionSeries,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Semantics(
          label:
              'Fatigue $fatiguePct percent, distraction ${100 - fatiguePct} percent',
          excludeSemantics: true,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 10,
              child: Row(
                children: [
                  if (fatigue > 0)
                    Expanded(
                      flex: fatigue,
                      child: const ColoredBox(color: _Palette.fatigueSeries),
                    ),
                  if (fatigue > 0 && distraction > 0) const SizedBox(width: 2),
                  if (distraction > 0)
                    Expanded(
                      flex: distraction,
                      child: const ColoredBox(
                        color: _Palette.distractionSeries,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (top.isNotEmpty) ...[
          const SizedBox(height: 10),
          // One compact line: emoji + count; names are read by screen readers.
          Semantics(
            label:
                'Top behaviours: ${top.take(3).map((e) => '${_eventLabel(e.key)} ${e.value}').join(', ')}',
            excludeSemantics: true,
            child: Row(
              children: [
                const Text('TOP', style: _Styles.eyebrow),
                const SizedBox(width: 8),
                for (final entry in top.take(3)) ...[
                  Tooltip(
                    message: _eventLabel(entry.key),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _seriesColor(
                          tryCategoryForEventType(entry.key),
                        ).withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        '${_behaviourEmoji(entry.key)} ${entry.value}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _Palette.ink,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        const Text('PER SESSION', style: _Styles.eyebrow),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// Current model as a highlight card; older models (if any) faded below.
class _ModelHighlight extends StatelessWidget {
  const _ModelHighlight({required this.models, required this.currentId});

  final List<ModelPerformanceComparison> models;
  final String currentId;

  @override
  Widget build(BuildContext context) {
    ModelPerformanceComparison? current;
    for (final m in models) {
      if (m.modelId == currentId) current = m;
    }
    final others = models.where((m) => m.modelId != currentId).toList();
    final slowest =
        models.isEmpty ? 1.0 : models.map((m) => m.meanMs).reduce(math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _Palette.primaryTint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.psychology_outlined,
                  color: _Palette.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _OneLine(
                      BehaviourModelOption.labelForId(currentId),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    _OneLine(
                      current == null
                          ? 'No sessions with this model yet'
                          : '${current.sessionCount} '
                              '${current.sessionCount == 1 ? 'session' : 'sessions'}'
                              ' · ${current.inferenceCount} frames',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _Palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (current != null) ...[
                const SizedBox(width: 12),
                Container(width: 1, height: 36, color: _Palette.gridLine),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _ms(current.meanMs),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _Palette.primary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Text(
                      'average',
                      style: TextStyle(fontSize: 11, color: _Palette.muted),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        _ModelSpecRow(modelId: currentId),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('OTHER MODELS', style: _Styles.eyebrow),
          for (final m in others)
            Opacity(
              opacity: .65,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _OneLine(
                            BehaviourModelOption.labelForId(m.modelId),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _ms(m.meanMs),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: slowest <= 0 ? 0 : m.meanMs / slowest,
                        minHeight: 6,
                        color: _Palette.slate,
                        backgroundColor: _Palette.gridLine,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

// ── Session list ─────────────────────────────────────────────────────────────
/// Sessions grouped by day, newest first; first [collapsed] shown.
class _SessionList extends StatefulWidget {
  const _SessionList({required this.points, required this.onOpen});

  /// Newest first.
  final List<SessionTrendPoint> points;
  final ValueChanged<SessionRecord> onOpen;

  @override
  State<_SessionList> createState() => _SessionListState();
}

class _SessionListState extends State<_SessionList> {
  static const _collapsed = 8;
  bool _showAll = false;

  static String _dayLabel(DateTime at) {
    final t = at.toLocal();
    final now = DateTime.now();
    final diff =
        DateTime(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime(t.year, t.month, t.day)).inDays;
    if (diff == 0) return 'TODAY';
    if (diff == 1) return 'YESTERDAY';
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', //
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    return '${t.day} ${months[t.month - 1]} ${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final shown =
        _showAll
            ? widget.points
            : widget.points.take(_collapsed).toList(growable: false);
    final children = <Widget>[];
    String? lastDay;
    for (final point in shown) {
      final day = _dayLabel(point.session.startedAt);
      if (day != lastDay) {
        if (lastDay != null) children.add(const SizedBox(height: 6));
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Text(day, style: _Styles.eyebrow),
          ),
        );
        lastDay = day;
      }
      children.add(
        _SessionHistoryRow(
          point: point,
          onTap: () => widget.onOpen(point.session),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        if (widget.points.length > _collapsed)
          Center(
            child: TextButton.icon(
              onPressed: () => setState(() => _showAll = !_showAll),
              icon: Icon(
                _showAll ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
              label: Text(
                _showAll
                    ? 'Show less'
                    : 'Show all ${widget.points.length} sessions',
              ),
            ),
          ),
      ],
    );
  }
}

class _SessionHistoryRow extends StatelessWidget {
  const _SessionHistoryRow({required this.point, required this.onTap});

  final SessionTrendPoint point;
  final VoidCallback onTap;

  /// "45 s", "12 min" or "1 h 05 min".
  static String _duration(int seconds) {
    if (seconds < 60) return '$seconds s';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
  }

  @override
  Widget build(BuildContext context) {
    final score = point.safetyScore;
    final level = SessionRiskScoreMapping.levelForSafetyScore(score);
    final color = switch (level) {
      'Low' => _Palette.lowRisk,
      'Medium' => _Palette.amber,
      'High' => _Palette.highRisk,
      _ => _Palette.muted,
    };
    final t = point.session.startedAt.toLocal();
    final time =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    final duration = _duration(point.session.elapsedSeconds);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        label:
            '$time, $duration, '
            '${score == null ? 'no score' : 'score $score, $level risk'}, '
            '${point.fatigueCount} fatigue, ${point.distractionCount} distraction',
        excludeSemantics: true,
        child: Material(
          color: _Palette.bg,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withValues(alpha: .12),
                      border: Border.all(color: color, width: 2.5),
                    ),
                    child: Text(
                      score?.toString() ?? '—',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$time · $duration',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '😴 ${point.fatigueCount}   📱 ${point.distractionCount}'
                          '${score == null ? '' : '   · $level risk'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: _Palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: _Palette.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Small helpers ────────────────────────────────────────────────────────────
/// Text kept on a single line; shrinks to fit instead of wrapping.
class _OneLine extends StatelessWidget {
  const _OneLine(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(text, style: style, maxLines: 1, softWrap: false),
  );
}

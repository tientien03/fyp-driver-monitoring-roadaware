part of '../app_shell.dart';

// Chart helpers and Session Summary cards (charts, score breakdown,
// model performance, recommendations).

// ── Shared chart helpers ─────────────────────────────────────────────────────
String _eventLabel(String eventType) => switch (eventType) {
  'drowsy_eye' => 'Drowsy eyes',
  'yawn' => 'Yawning',
  'nodding' => 'Head nodding',
  'eating_drinking' => 'Eating or drinking',
  'hair_and_makeup' => 'Hair or makeup',
  'talking_phone' => 'Talking on phone',
  'texting_phone' => 'Texting',
  'turning' => 'Looking away',
  _ => eventType.replaceAll('_', ' '),
};

Color _seriesColor(DetectionEventCategory? category) => switch (category) {
  DetectionEventCategory.fatigue => _Palette.fatigueSeries,
  DetectionEventCategory.distraction => _Palette.distractionSeries,
  null => _Palette.muted,
};

const _axisLabelStyle = TextStyle(color: _Palette.muted, fontSize: 12);
const _tooltipTextStyle = TextStyle(
  color: Colors.white,
  fontSize: 13,
  fontWeight: FontWeight.w600,
  height: 1.4,
);

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
    this.childGap = 12,
  });

  /// Space between the heading (or subtitle) and [child].
  final double childGap;

  final String title;
  final String? subtitle;
  final String? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading(title: title, trailing: trailing),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: const TextStyle(color: _Palette.muted, fontSize: 12),
          ),
        ],
        SizedBox(height: childGap),
        child,
      ],
    ),
  );
}

class _SeriesLegend extends StatelessWidget {
  const _SeriesLegend();

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 14,
    runSpacing: 6,
    children: [
      _LegendItem(color: _Palette.fatigueSeries, label: 'Fatigue'),
      _LegendItem(color: _Palette.distractionSeries, label: 'Distraction'),
    ],
  );
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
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
      Text(label, style: const TextStyle(fontSize: 12, color: _Palette.ink)),
    ],
  );
}

class _EmptyChartMessage extends StatelessWidget {
  const _EmptyChartMessage(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: const TextStyle(color: _Palette.muted, fontSize: 13),
    ),
  );
}

BarChartRodData _stackedRod({
  required int fatigue,
  required int distraction,
  required double width,
}) {
  final total = (fatigue + distraction).toDouble();
  const gap = BorderSide(color: Colors.white, width: 1);
  return BarChartRodData(
    toY: total,
    width: width,
    color: Colors.transparent,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
    rodStackItems: [
      if (fatigue > 0)
        BarChartRodStackItem(
          0,
          fatigue.toDouble(),
          _Palette.fatigueSeries,
          borderSide: gap,
        ),
      if (distraction > 0)
        BarChartRodStackItem(
          fatigue.toDouble(),
          total,
          _Palette.distractionSeries,
          borderSide: gap,
        ),
    ],
  );
}

double _countAxisInterval(double maxCount) =>
    maxCount <= 4 ? 1 : (maxCount / 4).ceilToDouble();

FlTitlesData _countTitles({
  required GetTitleWidgetFunction bottom,
  required double maxCount,
}) => FlTitlesData(
  topTitles: const AxisTitles(),
  rightTitles: const AxisTitles(),
  leftTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 24,
      interval: _countAxisInterval(maxCount),
      getTitlesWidget: (value, meta) {
        // fl_chart also labels the axis top (maxY), which sits above the
        // tallest bar (e.g. 4.5); toInt() turned it into a second "4".
        // Only label whole multiples of the interval.
        if (value % _countAxisInterval(maxCount) != 0) {
          return const SizedBox.shrink();
        }
        return SideTitleWidget(
          meta: meta,
          child: Text(value.toInt().toString(), style: _axisLabelStyle),
        );
      },
    ),
  ),
  bottomTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 22,
      getTitlesWidget: bottom,
    ),
  ),
);

FlGridData _countGrid(double maxCount) => FlGridData(
  drawVerticalLine: false,
  horizontalInterval: _countAxisInterval(maxCount),
  getDrawingHorizontalLine:
      (_) => const FlLine(color: _Palette.gridLine, strokeWidth: 1),
);

// ── Session charts ───────────────────────────────────────────────────────────
/// Stacked fatigue/distraction episodes per time window of one session.
class _EventFrequencyChart extends StatelessWidget {
  const _EventFrequencyChart({required this.frequency});

  final EventFrequency frequency;

  @override
  Widget build(BuildContext context) {
    final buckets = frequency.buckets;
    final maxCount =
        buckets
            .fold<int>(1, (max, bucket) => math.max(max, bucket.total))
            .toDouble();
    final labelStep = math.max(1, (buckets.length / 6).ceil());
    final total = buckets.fold<int>(0, (sum, bucket) => sum + bucket.total);
    return Semantics(
      label:
          'Event frequency chart: $total episodes across ${buckets.length} '
          'windows of ${frequency.bucketMinutes} minutes.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SeriesLegend(),
          const SizedBox(height: 12),
          SizedBox(
            height: 160,
            child: BarChart(
              BarChartData(
                maxY: maxCount + (maxCount <= 4 ? 0.5 : maxCount * 0.1),
                alignment: BarChartAlignment.spaceAround,
                borderData: FlBorderData(show: false),
                gridData: _countGrid(maxCount),
                titlesData: _countTitles(
                  maxCount: maxCount,
                  bottom: (value, meta) {
                    final index = value.toInt();
                    if (index % labelStep != 0 || index >= buckets.length) {
                      return const SizedBox.shrink();
                    }
                    return SideTitleWidget(
                      meta: meta,
                      child: Text(
                        '${buckets[index].startMinute}m',
                        style: _axisLabelStyle,
                      ),
                    );
                  },
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => _Palette.ink,
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      final bucket = buckets[group.x];
                      return BarTooltipItem(
                        '${bucket.startMinute}–${bucket.endMinute} min\n'
                        'Fatigue ${bucket.fatigueCount} · '
                        'Distraction ${bucket.distractionCount}',
                        _tooltipTextStyle,
                      );
                    },
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < buckets.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        _stackedRod(
                          fatigue: buckets[i].fatigueCount,
                          distraction: buckets[i].distractionCount,
                          width: buckets.length > 8 ? 10 : 16,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Minutes from session start · ${frequency.bucketMinutes}-minute '
            'windows · tap a bar for counts',
            style: const TextStyle(color: _Palette.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// One row per behaviour type: icon, full label (wraps, never cut off),
/// count, and a full-width bar underneath.
class _BehaviourBreakdown extends StatelessWidget {
  const _BehaviourBreakdown({required this.counts});

  final List<BehaviourCount> counts;

  static IconData _icon(String eventType) => switch (eventType) {
    'drowsy_eye' => Icons.visibility_off_outlined,
    'nodding' => Icons.arrow_downward,
    'talking_phone' => Icons.phone_in_talk_outlined,
    'texting_phone' => Icons.sms_outlined,
    'eating_drinking' => Icons.local_cafe_outlined,
    'hair_and_makeup' => Icons.face_retouching_natural_outlined,
    'turning' => Icons.u_turn_left,
    _ => Icons.warning_amber_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final maxCount = counts.fold<int>(1, (max, c) => math.max(max, c.count));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final count in counts)
          Semantics(
            label:
                '${_eventLabel(count.eventType)}: ${count.count} episodes, '
                '${count.category?.label ?? 'uncategorised'}',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _seriesColor(
                        count.category,
                      ).withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    // Yawning uses the open-mouth emoji (driver request).
                    child:
                        count.eventType == 'yawn'
                            ? const Text('😮', style: TextStyle(fontSize: 18))
                            : Icon(
                              _icon(count.eventType),
                              size: 18,
                              color: _seriesColor(count.category),
                            ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                _eventLabel(count.eventType),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: _Palette.ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${count.count}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: _Palette.ink,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: count.count / maxCount,
                            minHeight: 7,
                            color: _seriesColor(count.category),
                            backgroundColor: _Palette.gridLine,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ── Score breakdown ──────────────────────────────────────────────────────────
/// How the Safety Score was reached: the score, a bar of where points went,
/// one line per deduction and the per-minute strip. The full rules are in
/// the help guide ("How is this score calculated?").
class _ScoreBreakdown extends StatelessWidget {
  const _ScoreBreakdown({
    required this.score,
    this.events = const [],
    this.startedAt,
  });

  final SessionRiskScore score;

  /// Saved episodes, to name the behaviours behind each minute's points.
  final List<DetectionEvent> events;
  final DateTime? startedAt;

  static Color _levelColor(int value) =>
      switch (SessionRiskScoreMapping.levelForSafetyScore(value)) {
        'Low' => _Palette.lowRisk,
        'Medium' => _Palette.amber,
        'High' => _Palette.highRisk,
        _ => _Palette.muted,
      };

  static String _pts(double value) {
    if (value <= 0) return '0';
    return value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
  }

  static String _pct(double ratio) => '${(ratio * 100).round()}%';

  static const behaviourColor = Color(0xFF6E95F5);
  static const yawnColor = Color(0xFFD9542A);
  static const blinkColor = Color(0xFFB9772E);

  @override
  Widget build(BuildContext context) {
    final behaviours = [
      if (score.textingEpisodes > 0) '${score.textingEpisodes} texting',
      if (score.turningEpisodes > 0) '${score.turningEpisodes} turning',
      if (score.talkingEpisodes > 0) '${score.talkingEpisodes} call',
    ];
    // (label, value, penalty, colour)
    final rows = [
      (
        'Fatigue',
        '${_pct(score.fatigueRatio)} of frames',
        score.fatiguePenalty,
        _Palette.fatigueSeries,
      ),
      (
        'Drowsy',
        '${score.drowsyMinutes} min',
        score.drowsyPenalty,
        _Palette.critical,
      ),
      (
        'Distraction',
        '${_pct(score.distractionRatio)} of frames',
        score.distractionPenalty,
        _Palette.distractionSeries,
      ),
      (
        'Behaviour',
        behaviours.join(' · '),
        score.behaviorPenalty,
        behaviourColor,
      ),
      ('Yawns', '${score.yawnCount}', score.yawnPenalty, yawnColor),
      (
        'Blinks',
        '${score.blinkRate.toStringAsFixed(0)}/min',
        score.blinkPenalty,
        blinkColor,
      ),
    ];
    final costly =
        rows.where((r) => r.$3 > 0).toList()
          ..sort((a, b) => b.$3.compareTo(a.$3));
    final free = rows.where((r) => r.$3 <= 0).map((r) => r.$1).toList();
    final lost = 100 - score.score;
    final penaltySum = score.averagePenaltyTotal;
    final scoreColor = _levelColor(score.score);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${score.score}',
              style: TextStyle(
                fontSize: 34,
                height: 1,
                fontWeight: FontWeight.w800,
                color: scoreColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(left: 3, bottom: 3),
              child: Text(
                '/100',
                style: TextStyle(fontSize: 13, color: _Palette.muted),
              ),
            ),
            const Spacer(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  lost == 0 ? 'No points lost' : '−$lost points',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: lost == 0 ? _Palette.teal : _Palette.highRisk,
                  ),
                ),
                Text(
                  '${score.observedMinutes.toStringAsFixed(0)} min observed',
                  style: const TextStyle(fontSize: 11, color: _Palette.muted),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Semantics(
          label: 'Score ${score.score} out of 100',
          excludeSemantics: true,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (score.score > 0)
                    Expanded(
                      flex: score.score * 100,
                      child: ColoredBox(color: scoreColor),
                    ),
                  for (final row in costly)
                    if (lost > 0 && penaltySum > 0)
                      Expanded(
                        flex: math.max(
                          1,
                          (row.$3 * lost * 100 / penaltySum).round(),
                        ),
                        child: Container(
                          margin: const EdgeInsets.only(left: 2),
                          color: row.$4,
                        ),
                      ),
                  if (score.score == 0 && penaltySum <= 0)
                    const Expanded(child: ColoredBox(color: _Palette.gridLine)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        for (final (label, value, penalty, color) in costly)
          _DeductionRow(
            label: label,
            detail: value,
            points: _pts(penalty),
            color: color,
          ),
        if (free.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              children: [
                const Icon(Icons.check_circle, size: 14, color: _Palette.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'No loss: ${free.join(' · ')}',
                    style: const TextStyle(fontSize: 12, color: _Palette.muted),
                  ),
                ),
              ],
            ),
          ),
        if ((penaltySum - lost).abs() >= 1)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Minutes can’t drop below 0.',
              style: TextStyle(fontSize: 11, color: _Palette.muted),
            ),
          ),
        if (score.minutes.length > 1) ...[
          const SizedBox(height: 14),
          const Text('BY MINUTE', style: _Styles.eyebrow),
          const SizedBox(height: 8),
          _MinuteStrip(
            minutes: score.minutes,
            episodes: switch (startedAt) {
              final start? => SessionRiskScorer.episodesByMinute(start, [
                for (final e in events) (e.eventType, e.detectedAt),
              ]),
              null => const {},
            },
          ),
        ],
      ],
    );
  }
}

/// One deduction on a single line: colour dot, label, short value, points.
class _DeductionRow extends StatelessWidget {
  const _DeductionRow({
    required this.label,
    required this.points,
    required this.color,
    this.detail = '',
  });

  final String label;
  final String detail;
  final String points;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label${detail.isEmpty ? '' : ', $detail'}: minus $points points',
    excludeSemantics: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: _Palette.muted),
            ),
          ),
          Text(
            '−$points',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}

/// One bar per minute (height = minute score, colour = risk level). Tap a
/// bar (or use the arrows) to see which behaviours cost that minute its
/// points. Starts on the lowest-scoring minute. Minutes without valid
/// observation are shown as an empty slot and cannot be selected.
class _MinuteStrip extends StatefulWidget {
  const _MinuteStrip({required this.minutes, this.episodes = const {}});

  final List<MinuteScore> minutes;

  /// Saved episodes by minute index, then event type.
  final Map<int, Map<String, int>> episodes;

  @override
  State<_MinuteStrip> createState() => _MinuteStripState();
}

class _MinuteStripState extends State<_MinuteStrip> {
  int? _selected;

  List<MinuteScore> get _scored =>
      widget.minutes.where((m) => m.observedMs > 0).toList()
        ..sort((a, b) => a.minuteIndex.compareTo(b.minuteIndex));

  /// Lowest score first; the earliest such minute on a tie.
  int? get _worst {
    MinuteScore? worst;
    for (final m in _scored) {
      if (worst == null || m.score < worst.score) worst = m;
    }
    return worst?.minuteIndex;
  }

  void _step(int direction) {
    final scored = _scored;
    final at = scored.indexWhere((m) => m.minuteIndex == _selected);
    final next = at + direction;
    if (at < 0 || next < 0 || next >= scored.length) return;
    setState(() => _selected = scored[next].minuteIndex);
  }

  @override
  Widget build(BuildContext context) {
    final minutes = widget.minutes;
    final last = minutes.map((m) => m.minuteIndex).reduce(math.max);
    final byIndex = {for (final m in minutes) m.minuteIndex: m};
    final scored = _scored;
    final selectedIndex =
        (byIndex[_selected]?.observedMs ?? 0) > 0 ? _selected : _worst;
    final selected = byIndex[selectedIndex];
    final position = scored.indexWhere((m) => m.minuteIndex == selectedIndex);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label:
              'Minute scores: ${scored.map((m) => 'minute ${m.minuteIndex + 1} ${m.score}').join(', ')}',
          child: SizedBox(
            height: 56,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i <= last; i++)
                  Expanded(
                    child: switch (byIndex[i]) {
                      final m? when m.observedMs > 0 => GestureDetector(
                        key: ValueKey('minute-bar-$i'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _selected = i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: FractionallySizedBox(
                            heightFactor: math.max(.06, m.score / 100),
                            alignment: Alignment.bottomCenter,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: _ScoreBreakdown._levelColor(
                                  m.score,
                                ).withValues(
                                  alpha: i == selectedIndex ? 1 : .45,
                                ),
                                borderRadius: BorderRadius.circular(3),
                                border:
                                    i == selectedIndex
                                        ? Border.all(
                                          color: _Palette.ink,
                                          width: 1.5,
                                        )
                                        : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _ => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(height: 3, color: _Palette.gridLine),
                        ),
                      ),
                    },
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Text(
              'min 1',
              style: TextStyle(fontSize: 10, color: _Palette.muted),
            ),
            const Expanded(
              child: Text(
                'Tap a bar for details',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: _Palette.muted),
              ),
            ),
            Text(
              'min ${last + 1}',
              style: const TextStyle(fontSize: 10, color: _Palette.muted),
            ),
          ],
        ),
        if (selected != null) ...[
          const SizedBox(height: 10),
          _MinuteDetail(
            minute: selected,
            episodes: widget.episodes[selected.minuteIndex] ?? const {},
            onPrevious: position > 0 ? () => _step(-1) : null,
            onNext:
                position >= 0 && position < scored.length - 1
                    ? () => _step(1)
                    : null,
            isWorst: selected.minuteIndex == _worst && scored.length > 1,
          ),
        ],
      ],
    );
  }
}

/// What one minute lost its points to, one line each, from the minute's
/// stored penalties plus the saved episodes behind them.
class _MinuteDetail extends StatelessWidget {
  const _MinuteDetail({
    required this.minute,
    required this.episodes,
    required this.onPrevious,
    required this.onNext,
    required this.isWorst,
  });

  final MinuteScore minute;

  /// Saved episodes that started in this minute, by event type.
  final Map<String, int> episodes;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool isWorst;

  static String _pct(double ratio) => '${(ratio * 100).round()}%';

  /// "45% · Drowsy eyes ×2" for a ratio line.
  String _ratioDetail(double ratio, DetectionEventCategory category) => [
    _pct(ratio),
    for (final entry in episodes.entries)
      if (tryCategoryForEventType(entry.key) == category &&
          !const ScoringConfig().behaviorWeights.containsKey(entry.key))
        '${_eventLabel(entry.key)} ×${entry.value}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final weights = const ScoringConfig().behaviorWeights;
    // (label, detail, points, colour)
    final lines = <(String, String, int, Color)>[
      if (minute.fatiguePenalty > 0)
        (
          'Fatigue',
          _ratioDetail(minute.fatigueRatio, DetectionEventCategory.fatigue),
          minute.fatiguePenalty,
          _Palette.fatigueSeries,
        ),
      if (minute.drowsyPenalty > 0)
        (
          'Drowsy',
          minute.drowsyWarnings > 1
              ? '${minute.drowsyWarnings} warnings'
              : 'warning raised',
          minute.drowsyPenalty,
          _Palette.critical,
        ),
      if (minute.distractionPenalty > 0)
        (
          'Distraction',
          _ratioDetail(
            minute.distractionRatio,
            DetectionEventCategory.distraction,
          ),
          minute.distractionPenalty,
          _Palette.distractionSeries,
        ),
    ];

    // Behaviour penalty: one line per class, from the saved episodes.
    var explained = 0;
    for (final MapEntry(key: type, value: weight) in weights.entries) {
      final count = episodes[type] ?? 0;
      if (count == 0) continue;
      explained += count * weight;
      lines.add((
        _eventLabel(type),
        '×$count',
        count * weight,
        _ScoreBreakdown.behaviourColor,
      ));
    }
    // Some episodes could not be saved: show the rest as one line.
    if (minute.behaviorPenalty > explained) {
      lines.add((
        'Behaviour',
        'details not saved',
        minute.behaviorPenalty - explained,
        _ScoreBreakdown.behaviourColor,
      ));
    }
    if (minute.yawnPenalty > 0) {
      lines.add((
        'Yawns',
        '${minute.yawnCount}',
        minute.yawnPenalty,
        _ScoreBreakdown.yawnColor,
      ));
    }
    if (minute.blinkPenalty > 0) {
      lines.add((
        'Blinks',
        '${minute.blinkRate.toStringAsFixed(0)}/min',
        minute.blinkPenalty,
        _ScoreBreakdown.blinkColor,
      ));
    }

    // Seen this minute but cost nothing (e.g. a short episode while the
    // share of frames stayed under the limit).
    bool charged(String type) =>
        weights.containsKey(type) ||
        switch (tryCategoryForEventType(type)) {
          DetectionEventCategory.fatigue => minute.fatiguePenalty > 0,
          DetectionEventCategory.distraction => minute.distractionPenalty > 0,
          null => false,
        };
    final free = [
      for (final entry in episodes.entries)
        if (!charged(entry.key)) '${_eventLabel(entry.key)} ×${entry.value}',
    ];
    final seconds = (minute.observedMs / 1000).round();

    return Container(
      key: ValueKey('minute-detail-${minute.minuteIndex}'),
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 8),
      decoration: BoxDecoration(
        color: _Palette.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'Minute ${minute.minuteIndex + 1}  '),
                      TextSpan(
                        text: '${minute.score}',
                        style: TextStyle(
                          color: _ScoreBreakdown._levelColor(minute.score),
                        ),
                      ),
                      TextSpan(
                        text:
                            '  ${seconds < 60 ? '$seconds s' : '1 min'}'
                            '${isWorst ? ' · lowest' : ''}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w400,
                          color: _Palette.muted,
                        ),
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Previous minute',
                visualDensity: VisualDensity.compact,
                onPressed: onPrevious,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next minute',
                visualDensity: VisualDensity.compact,
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (lines.isEmpty)
                  const _NoPenaltyLine(text: 'No points lost.')
                else
                  for (final (label, detail, points, color) in lines)
                    _DeductionRow(
                      label: label,
                      detail: detail,
                      points: '$points',
                      color: color,
                    ),
                if (free.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Not charged: ${free.join(' · ')}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: _Palette.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NoPenaltyLine extends StatelessWidget {
  const _NoPenaltyLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(Icons.check_circle, size: 16, color: _Palette.teal),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 13, color: _Palette.muted),
        ),
      ),
    ],
  );
}

//  Model performance
/// Session model performance: a headroom headline and three stat tiles.
class _SessionModelPerformance extends StatelessWidget {
  const _SessionModelPerformance({
    required this.summary,
    required this.sessionDuration,
  });

  final InferencePerformanceSummary summary;
  final Duration? sessionDuration;

  @override
  Widget build(BuildContext context) {
    final modelFps = summary.inferenceFps;
    final analysed = switch (sessionDuration) {
      final duration? => summary.analysedFps(duration),
      null => null,
    };
    // Pure arithmetic: how many times faster the model ran than the rate at
    // which the app actually analysed frames.
    final headroom =
        analysed != null && analysed > 0 ? modelFps / analysed : null;
    String times(double value) =>
        value >= 10 ? value.round().toString() : value.toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (headroom != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: headroom >= 1 ? _Palette.lightTeal : _Palette.lightAmber,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.bolt,
                  color: headroom >= 1 ? _Palette.teal : _Palette.amber,
                  size: 26,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headroom >= 1
                            ? '${times(headroom)}× faster than needed'
                            : 'Running at its limit',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _Palette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'The phone could run ${modelFps.toStringAsFixed(1)} FPS; '
                        'the app analysed ${analysed!.toStringAsFixed(2)} '
                        'frames per second',
                        style: const TextStyle(
                          fontSize: 12,
                          color: _Palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _PerfTile(
                  icon: Icons.timer_outlined,
                  value: _ms(summary.meanMs),
                  label: 'Average',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PerfTile(
                  icon: Icons.trending_up,
                  value: _ms(summary.p95Ms),
                  label: 'Slowest 5%',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PerfTile(
                  icon: Icons.movie_filter_outlined,
                  value: modelFps.toStringAsFixed(1),
                  label: 'Model FPS',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ModelSpecRow(modelId: summary.modelId),
        const SizedBox(height: 6),
        Text(
          '${summary.inferenceCount} frames analysed',
          style: const TextStyle(fontSize: 12, color: _Palette.muted),
        ),
      ],
    );
  }
}

class _PerfTile extends StatelessWidget {
  const _PerfTile({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value, label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $value',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: _Palette.slateTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: _Palette.primary),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: _Palette.ink,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: _Palette.muted),
          ),
        ],
      ),
    ),
  );
}

/// Model, quantisation and input size of a behaviour model. Models no
/// longer bundled show their stored label only.
class _ModelSpecRow extends StatelessWidget {
  const _ModelSpecRow({required this.modelId});

  final String modelId;

  @override
  Widget build(BuildContext context) {
    final option = BehaviourModelOption.tryFromId(modelId);
    if (option == null) {
      return Text(
        BehaviourModelOption.labelForId(modelId),
        style: const TextStyle(fontSize: 12, color: _Palette.muted),
      );
    }
    Widget cell(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: _Palette.muted),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: _Palette.ink,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label:
          'Model ${option.architecture}, quantisation ${option.quantisation}, '
          'input size ${option.inputSize} pixels',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: _Palette.slateTint,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            cell('Model', option.architecture),
            cell('Quantisation', option.quantisation),
            cell('Input size', '${option.inputSize} px'),
          ],
        ),
      ),
    );
  }
}

String _ms(double value) =>
    value >= 100 ? '${value.round()} ms' : '${value.toStringAsFixed(1)} ms';

// Recommendations card
class _RecommendationsCard extends StatelessWidget {
  const _RecommendationsCard({required this.controller});

  final RecommendationController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final result = controller.result;
      final isAi = result?.source == RecommendationSource.llm;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _SectionHeading(title: 'Recommendations'),
                ),
                if (result != null)
                  _StatusPill(
                    text: isAi ? 'AI-GENERATED' : 'ON-DEVICE',
                    color: isAi ? _Palette.primary : _Palette.slate,
                    pale: true,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (result == null)
              const LinearProgressIndicator(minHeight: 2)
            else
              for (final tip in result.recommendations)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        isAi
                            ? Icons.auto_awesome_outlined
                            : Icons.tips_and_updates_outlined,
                        size: 18,
                        color: _Palette.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tip.title,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tip.detail,
                              style: const TextStyle(
                                fontSize: 13,
                                color: _Palette.muted,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            if (controller.aiError != null) ...[
              Text(
                controller.aiError!,
                style: const TextStyle(fontSize: 12, color: _Palette.amber),
              ),
              const SizedBox(height: 6),
            ],
            if (result != null && !isAi)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed:
                      controller.aiAvailable && !controller.loadingAi
                          ? controller.requestAiRecommendations
                          : null,
                  icon:
                      controller.loadingAi
                          ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text(
                    controller.loadingAi
                        ? 'AI is writing tips… (up to 1 min)'
                        : controller.aiError != null
                        ? 'Retry AI recommendations'
                        : 'Get AI recommendations',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _Palette.primary,
                    side: const BorderSide(color: _Palette.primarySoft),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              controller.aiAvailable
                  ? 'AI tips are written by ${OnDeviceLlm.modelName} running '
                      'on this phone. '
                      'Nothing is sent anywhere. Tips are advisory and do not '
                      'replace your own judgement or rest.'
                  : 'To get AI tips, download the on-device AI model in '
                      'Settings (one time, ${OnDeviceLlm.downloadSizeLabel}). '
                      'Tips are advisory and do '
                      'not replace your own judgement or rest.',
              style: const TextStyle(
                fontSize: 12,
                color: _Palette.muted,
                height: 1.4,
              ),
            ),
          ],
        ),
      );
    },
  );
}

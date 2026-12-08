part of '../app_shell.dart';

// History & Trends analytics cards, grouped by tab.

// ── Shared helpers ───────────────────────────────────────────────────────────

const _analytics = BehaviourAnalytics();

String _rate(double? v) => v == null ? '–' : v.toStringAsFixed(1);
String _minutes(int ms) =>
    ms > 0 && ms < 30000 ? '<1 min' : '${(ms / 60000).round()} min';
String _seconds(num ms) => '${(ms / 1000).toStringAsFixed(1)} s';
String _pct(double? v) => v == null ? '–' : '${(v * 100).round()}%';

class _Insufficient extends StatelessWidget {
  const _Insufficient(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.hourglass_empty, size: 18, color: _Palette.muted),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 13, color: _Palette.muted),
        ),
      ),
    ],
  );
}

class _StatLine extends StatelessWidget {
  const _StatLine(this.label, this.value, {this.note});

  final String label, value;
  final String? note;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _Palette.gridLine)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: _Palette.muted),
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: value,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _Palette.ink,
                ),
              ),
              if (note != null && note!.isNotEmpty)
                TextSpan(
                  text: '   $note',
                  style: const TextStyle(fontSize: 11, color: _Palette.muted),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Pills sharing one line equally (labels shrink to fit).
class _PillRow<T> extends StatelessWidget {
  const _PillRow({
    required this.options,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.fontSize = 12,
  });

  final List<T> options;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  /// Label size; smaller for rows with longer labels.
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (i, o) in options.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: _Pill(
            compact: true,
            fontSize: fontSize,
            label: Center(
              child: Text(
                label(o),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
              ),
            ),
            selected: o == selected,
            onSelected: (_) => onSelected(o),
          ),
        ),
      ],
    ],
  );
}

/// App-styled selector pill (replaces Material chips, which had checkmarks
/// and the seed-colour tint that did not match the rest of the app).
class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.compact = false,
    this.fontSize = 12,
  });

  /// Less side padding, for pills sharing a row.
  final bool compact;
  final double fontSize;
  final Widget label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? _Palette.primary : Colors.white,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? _Palette.primary : const Color(0xFFD5DDD8),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onSelected(!selected),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 4 : 12,
            vertical: 8,
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : _Palette.slate,
            ),
            child: label,
          ),
        ),
      ),
    ),
  );
}

// ── Overview tab ─────────────────────────────────────────────────────────────

/// Overview hero: time-weighted score with risk level, then rates,
/// monitored time and coverage, each against the previous equal period.
class _OverviewHero extends StatelessWidget {
  const _OverviewHero({required this.current, this.previous});

  final OverviewStats current;
  final OverviewStats? previous;

  @override
  Widget build(BuildContext context) {
    final c = current, p = previous;
    final score = c.weightedScore;
    final level =
        score == null
            ? null
            : SessionRiskScoreMapping.levelForSafetyScore(score.round());
    final levelColor = switch (level) {
      'Low' => _Palette.lowRisk,
      'Medium' => _Palette.amber,
      'High' => _Palette.highRisk,
      _ => _Palette.muted,
    };
    final scoreDiff =
        score == null || p?.weightedScore == null
            ? null
            : score - p!.weightedScore!;
    final unknown = c.sessions - c.sessionsWithMinuteData;
    final coverage = c.coverage;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SAFETY SCORE', style: _Styles.eyebrow),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                score == null ? '–' : '${score.round()}',
                style: const TextStyle(
                  fontSize: 44,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: _Palette.ink,
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  '/ 100',
                  style: TextStyle(fontSize: 15, color: _Palette.muted),
                ),
              ),
              const Spacer(),
              if (level != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: levelColor.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$level risk',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: levelColor,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Weighted by observed time · ${c.sessions} '
                  'session${c.sessions == 1 ? '' : 's'}',
                  style: const TextStyle(fontSize: 12, color: _Palette.muted),
                ),
              ),
              if (scoreDiff != null)
                _ChangeBadge(
                  text:
                      '${scoreDiff >= 0 ? '+' : '−'}${scoreDiff.abs().round()} pts',
                  good: scoreDiff >= 0,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MiniKpi(
                  label: 'Fatigue',
                  value: _rate(c.fatiguePerHour),
                  unit: 'per hour',
                  color: _Palette.fatigueSeries,
                  change: percentChange(c.fatiguePerHour, p?.fatiguePerHour),
                  higherIsBetter: false,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MiniKpi(
                  label: 'Distraction',
                  value: _rate(c.distractionPerHour),
                  unit: 'per hour',
                  color: _Palette.distractionSeries,
                  change: percentChange(
                    c.distractionPerHour,
                    p?.distractionPerHour,
                  ),
                  higherIsBetter: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MiniKpi(
                  label: 'Monitored',
                  value: '${c.monitoredMs ~/ 60000}',
                  unit: 'min · ${c.totalEvents} events',
                  color: _Palette.teal,
                  change: percentChange(
                    c.monitoredMs.toDouble(),
                    p?.monitoredMs.toDouble(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MiniKpi(
                  label: 'Coverage',
                  value: _pct(coverage),
                  unit: '${_minutes(c.observedMs)} observed',
                  color:
                      coverage != null &&
                              coverage < _analytics.config.lowCoverage
                          ? _Palette.amber
                          : _Palette.primary,
                ),
              ),
            ],
          ),
          if (coverage != null && coverage < _analytics.config.lowCoverage) ...[
            const SizedBox(height: 10),
            const _Insufficient(
              'Insufficient coverage: less than half of the monitoring time '
              'could be analysed, so these figures are incomplete.',
            ),
          ],
          if (c.fatiguePerHour == null && c.observedMs > 0) ...[
            const SizedBox(height: 10),
            const _Insufficient('Rates need at least 10 observed minutes.'),
          ],
          if (unknown > 0) ...[
            const SizedBox(height: 10),
            Text(
              '$unknown older session${unknown == 1 ? '' : 's'} without '
              'per-minute data ${unknown == 1 ? 'is' : 'are'} left out of rates '
              'and coverage.',
              style: const TextStyle(fontSize: 11, color: _Palette.muted),
            ),
          ],
          if (p != null) ...[
            const SizedBox(height: 6),
            const Text(
              'Badges compare with the previous period of the same length.',
              style: TextStyle(fontSize: 11, color: _Palette.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniKpi extends StatelessWidget {
  const _MiniKpi({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
    this.change,
    this.higherIsBetter = true,
  });

  final String label, value, unit;
  final Color color;
  final double? change;
  final bool higherIsBetter;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
    decoration: BoxDecoration(
      color: _Palette.bg,
      borderRadius: BorderRadius.circular(14),
      border: Border(left: BorderSide(color: color, width: 3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _Styles.eyebrow.copyWith(fontSize: 11),
              ),
            ),
            if (change case final c?)
              _ChangeBadge(
                text: '${c >= 0 ? '+' : '−'}${(c.abs() * 100).round()}%',
                good: higherIsBetter ? c >= 0 : c <= 0,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: _Palette.ink,
          ),
        ),
        Text(
          unit,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: _Palette.muted),
        ),
      ],
    ),
  );
}

class _ChangeBadge extends StatelessWidget {
  const _ChangeBadge({required this.text, required this.good});

  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final color = good ? _Palette.lowRisk : _Palette.highRisk;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Frequency (per observed hour) or duration per behaviour type.
class _BehaviourBreakdownCard extends StatefulWidget {
  const _BehaviourBreakdownCard({
    required this.overview,
    required this.durations,
  });

  final OverviewStats overview;
  final DurationSummary durations;

  @override
  State<_BehaviourBreakdownCard> createState() =>
      _BehaviourBreakdownCardState();
}

class _BehaviourBreakdownCardState extends State<_BehaviourBreakdownCard> {
  bool _byDuration = false;

  @override
  Widget build(BuildContext context) {
    final o = widget.overview;
    final d = widget.durations;
    final rows = <(String, double, String)>[];
    if (_byDuration) {
      for (final s in d.byType) {
        rows.add((
          s.eventType,
          s.totalMs.toDouble(),
          '${_seconds(s.totalMs)} total · avg ${_seconds(s.meanMs)} · '
              'median ${_seconds(s.medianMs)} · max ${_seconds(s.maxMs)}',
        ));
      }
    } else {
      for (final MapEntry(:key, :value) in o.eventsByType.entries) {
        final rate = o.ratePerHourOf(key);
        if (rate == null) continue;
        rows.add((
          key,
          rate,
          '${rate.toStringAsFixed(1)} / h · $value event${value == 1 ? '' : 's'}',
        ));
      }
      rows.sort((a, b) => b.$2.compareTo(a.$2));
    }
    final top = rows.isEmpty ? 1.0 : rows.first.$2;
    return _ChartCard(
      title: 'Behaviours',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PillRow<bool>(
            options: const [false, true],
            selected: _byDuration,
            label: (d) => d ? 'Duration' : 'Frequency',
            onSelected: (d) => setState(() => _byDuration = d),
          ),
          const SizedBox(height: 10),
          if (rows.isEmpty)
            _Insufficient(
              _byDuration
                  ? 'No episode durations recorded yet.'
                  : 'Not enough observed time for per-hour rates.',
            )
          else
            for (final (type, value, label) in rows) ...[
              Text(
                behaviourLabel(type),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: top <= 0 ? 0 : value / top,
                  minHeight: 8,
                  backgroundColor: _Palette.gridLine,
                  color:
                      tryCategoryForEventType(type) ==
                              DetectionEventCategory.fatigue
                          ? _Palette.fatigueSeries
                          : _Palette.distractionSeries,
                ),
              ),
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: _Palette.muted),
              ),
              const SizedBox(height: 8),
            ],
          if (_byDuration && d.observedMs > 0) ...[
            const Divider(),
            _StatLine(
              'Longest fatigue episode',
              d.longestFatigueMs == null ? '–' : _seconds(d.longestFatigueMs!),
            ),
            _StatLine(
              'Longest distraction episode',
              d.longestDistractionMs == null
                  ? '–'
                  : _seconds(d.longestDistractionMs!),
            ),
            _StatLine(
              'Observed time with fatigue',
              _pct(d.share(d.fatigueExposureMs)),
            ),
            _StatLine(
              'Observed time with distraction',
              _pct(d.share(d.distractionExposureMs)),
            ),
            _StatLine(
              'Either (overlaps counted once)',
              _pct(d.share(d.combinedExposureMs)),
            ),
          ],
        ],
      ),
    );
  }
}

class _RiskDistributionCard extends StatelessWidget {
  const _RiskDistributionCard({required this.distribution});

  final RiskDistribution distribution;

  @override
  Widget build(BuildContext context) {
    final d = distribution;
    final total = d.totalMs;
    final parts = [
      ('Low', d.lowMs, _Palette.lowRisk),
      ('Medium', d.mediumMs, _Palette.amber),
      ('High', d.highMs, _Palette.highRisk),
      ('Unobserved', d.unobservedMs, _Palette.gridLine),
    ];
    return _ChartCard(
      title: 'Time at each risk level',
      trailing: 'PER MINUTE',
      child:
          total <= 0
              ? const _Insufficient('No monitoring time in this range.')
              : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 18,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (_, ms, color) in parts)
                            if (ms > 0)
                              Expanded(
                                flex: (ms * 1000 ~/ total).clamp(1, 1000),
                                child: ColoredBox(color: color),
                              ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final (label, ms, color) in parts)
                    Row(
                      children: [
                        _LegendDot(color: color, label: label),
                        const Spacer(),
                        Text(
                          '${_minutes(ms)} · ${(ms * 100 / total).round()}%',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Longest continuous high-risk period: '
                    '${d.longestHighMinutes} min. Unobserved time is unknown, '
                    'not safe.',
                    style: const TextStyle(fontSize: 11, color: _Palette.muted),
                  ),
                ],
              ),
    );
  }
}

// ── Patterns tab ─────────────────────────────────────────────────────────────

class _HeatmapCard extends StatefulWidget {
  const _HeatmapCard({required this.data});

  final List<SessionDataset> data;

  @override
  State<_HeatmapCard> createState() => _HeatmapCardState();
}

class _HeatmapCardState extends State<_HeatmapCard> {
  HeatmapMetric _metric = HeatmapMetric.fatigueRate;
  HeatCell? _selected;

  @override
  Widget build(BuildContext context) {
    final minimum = _analytics.config.minimumRateObservedMs;
    final cells = _analytics.heatmap(widget.data);
    final values = [
      for (final c in cells)
        if (c.value(_metric, minimum) case final v?) v,
    ];
    final maxV = values.isEmpty ? 1.0 : values.reduce(math.max);
    final minV = values.isEmpty ? 0.0 : values.reduce(math.min);
    Color colorFor(HeatCell c) {
      final v = c.value(_metric, minimum);
      if (v == null) return _Palette.slateTint;
      final t =
          maxV == minV ? 0.5 : ((v - minV) / (maxV - minV)).clamp(0.0, 1.0);
      // Higher rate = worse; for the score, lower = worse.
      final bad = _metric == HeatmapMetric.safetyScore ? 1 - t : t;
      return Color.lerp(
        const Color(0xFFE5F3EA),
        _Palette.highRisk,
        bad.toDouble(),
      )!;
    }

    const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final s = _selected;
    return _ChartCard(
      title: 'When behaviours happen',
      subtitle: 'Day of week × time of day. Grey = not enough observation.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PillRow<HeatmapMetric>(
            options: HeatmapMetric.values,
            selected: _metric,
            fontSize: 10.5,
            label: (m) => m.label,
            onSelected: (m) => setState(() => _metric = m),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const SizedBox(width: 44),
              for (final d in days)
                Expanded(
                  child: Center(
                    child: Text(d, style: const TextStyle(fontSize: 11)),
                  ),
                ),
            ],
          ),
          for (var block = 0; block < 6; block++)
            Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    HeatCell.blockLabel(block),
                    style: const TextStyle(fontSize: 10, color: _Palette.muted),
                  ),
                ),
                for (var day = 1; day <= 7; day++)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final c = cells.firstWhere(
                          (c) => c.weekday == day && c.block == block,
                        );
                        return GestureDetector(
                          onTap: () => setState(() => _selected = c),
                          child: Container(
                            height: 26,
                            margin: const EdgeInsets.all(1.5),
                            decoration: BoxDecoration(
                              color: colorFor(c),
                              borderRadius: BorderRadius.circular(4),
                              border:
                                  identical(c, s)
                                      ? Border.all(color: _Palette.ink)
                                      : null,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            s == null
                ? 'Tap a cell for details.'
                : '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][s.weekday - 1]} '
                    '${HeatCell.blockLabel(s.block)}: ${_minutes(s.observedMs)} observed, '
                    '${s.fatigueEvents} fatigue + ${s.distractionEvents} distraction '
                    'events, ${s.sessions} session${s.sessions == 1 ? '' : 's'}'
                    '${s.sufficient(minimum) ? ' · ${_metric.label}: ${s.value(_metric, minimum)!.toStringAsFixed(1)}' : ' · not enough observation'}.',
            style: const TextStyle(fontSize: 12, color: _Palette.slate),
          ),
        ],
      ),
    );
  }
}

class _PeriodsCard extends StatelessWidget {
  const _PeriodsCard({required this.periods});

  final List<PeriodFinding> periods;

  @override
  Widget build(BuildContext context) => _ChartCard(
    title: 'Higher-risk periods',
    subtitle: 'Compared with your overall average. Associations, not causes.',
    child:
        periods.isEmpty
            ? const _Insufficient(
              'No period stands out yet (each needs 30 observed minutes from '
              'at least 2 sessions).',
            )
            : Column(
              children: [for (final p in periods.take(5)) _PeriodTile(p)],
            ),
  );
}

/// One period: when, how much data, and how much higher fatigue was.
class _PeriodTile extends StatelessWidget {
  const _PeriodTile(this.p);

  final PeriodFinding p;

  @override
  Widget build(BuildContext context) {
    final fatigue = p.fatigueChange;
    final up = (fatigue ?? 0) > 0;
    final chips = [
      if (p.distractionChange case final d?)
        ('${_signedPct(d)} distraction', _Palette.distractionSeries),
      if (p.averageScore case final s?)
        ('Avg score ${s.round()}', _Palette.slate),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _Palette.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: Colors.white,
                child: Icon(
                  p.dimension == 'Time of day'
                      ? Icons.schedule
                      : Icons.calendar_today_outlined,
                  size: 17,
                  color: _Palette.slate,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.label,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${p.sessions} sessions · ${_minutes(p.observedMs)} observed',
                      style: const TextStyle(
                        fontSize: 11,
                        color: _Palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    fatigue == null ? '–' : _signedPct(fatigue),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: up ? _Palette.fatigueSeries : _Palette.slate,
                    ),
                  ),
                  const Text(
                    'fatigue',
                    style: TextStyle(fontSize: 10, color: _Palette.muted),
                  ),
                ],
              ),
            ],
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (text, color) in chips) _Tag(text, color: color),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Small rounded label used inside analytics cards.
class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
        ],
        Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    ),
  );
}

String _signedPct(double v) =>
    '${v >= 0 ? '+' : '−'}${(v.abs() * 100).round()}%';

/// Where the points go across the range: average points lost per observed
/// minute by cause, biggest first. Colours match the Score breakdown.
class _ContributionCard extends StatelessWidget {
  const _ContributionCard({required this.contribution});

  final RiskContribution contribution;

  @override
  Widget build(BuildContext context) {
    final c = contribution;
    String parts(List<(String, double)> items) => [
      for (final (name, v) in items)
        if (v >= .05) '$name ${v.toStringAsFixed(1)}',
    ].join(' · ');
    // Two groups only. Fatigue: drowsy frames, warnings, yawns, blinks.
    // Distraction: distracted frames and phone / turning episodes.
    final all = [
      (
        'Fatigue',
        c.fatigue + c.drowsy + c.yawn + c.blink,
        _Palette.fatigueSeries,
        parts([
          ('frames', c.fatigue),
          ('warnings', c.drowsy),
          ('yawns', c.yawn),
          ('blinks', c.blink),
        ]),
      ),
      (
        'Distraction',
        c.distraction + c.behaviour,
        _Palette.distractionSeries,
        parts([('frames', c.distraction), ('phone/turning', c.behaviour)]),
      ),
    ];
    // Under 0.05 shows as "0.0": treat it as no loss.
    final rows =
        all.where((r) => r.$2 >= .05).toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
    final free = [
      for (final r in all)
        if (r.$2 < .05) r.$1,
    ];
    final top = rows.isEmpty ? 1.0 : rows.first.$2;
    return _ChartCard(
      title: 'What lowers your score',
      subtitle: 'Average points lost per minute.',
      child:
          c.observedMs <= 0
              ? const _Insufficient('No scored minutes in this range.')
              : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '−${c.total.toStringAsFixed(1)}',
                        style: const TextStyle(
                          fontSize: 28,
                          height: 1,
                          fontWeight: FontWeight.w800,
                          color: _Palette.highRisk,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 2),
                        child: Text(
                          'per minute',
                          style: TextStyle(fontSize: 12, color: _Palette.muted),
                        ),
                      ),
                      const Spacer(),
                      if (rows.isNotEmpty)
                        Text(
                          'Most: ${rows.first.$1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: rows.first.$3,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (rows.isEmpty)
                    const _Insufficient('No points lost in this range.'),
                  for (final (label, v, color, detail) in rows)
                    Semantics(
                      label:
                          '$label: ${v.toStringAsFixed(1)} points per minute',
                      excludeSemantics: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SizedBox(
                                  width: 84,
                                  child: Text(
                                    label,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: LinearProgressIndicator(
                                      value: v / top,
                                      minHeight: 10,
                                      color: color,
                                      backgroundColor: color.withValues(
                                        alpha: .12,
                                      ),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 46,
                                  child: Text(
                                    '−${v.toStringAsFixed(1)}',
                                    textAlign: TextAlign.end,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: color,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (detail.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 84,
                                  top: 2,
                                ),
                                child: Text(
                                  detail,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: _Palette.muted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (free.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle,
                            size: 14,
                            color: _Palette.teal,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'No loss: ${free.join(' · ')}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: _Palette.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (c.clampedMinutes > 0)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'Minutes can’t drop below 0.',
                        style: TextStyle(fontSize: 11, color: _Palette.muted),
                      ),
                    ),
                ],
              ),
    );
  }
}

class _BaselineCard extends StatelessWidget {
  const _BaselineCard({required this.comparisons, required this.title});

  final List<BaselineComparison> comparisons;
  final String title;

  @override
  Widget build(BuildContext context) => _ChartCard(
    title: title,
    subtitle: 'Against your earlier sessions. Green band = your usual range.',
    child:
        comparisons.every((c) => c.status == BaselineStatus.insufficient)
            ? _Insufficient(
              'A baseline needs at least '
              '${_analytics.config.minimumBaselineSessions} earlier sessions '
              'with per-minute data.',
            )
            : Column(
              children: [
                for (final (i, c) in comparisons.indexed) ...[
                  if (i > 0)
                    const Divider(height: 18, color: _Palette.gridLine),
                  _BaselineRow(c),
                ],
              ],
            ),
  );
}

/// One metric: value, a status tag, and where it sits in the usual range.
class _BaselineRow extends StatelessWidget {
  const _BaselineRow(this.c);

  final BaselineComparison c;

  static String _num(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (c.status) {
      BaselineStatus.better => (
        'Better',
        _Palette.primary,
        Icons.thumb_up_alt_outlined,
      ),
      BaselineStatus.usual => ('Usual', _Palette.slate, Icons.check),
      BaselineStatus.worse => (
        c.higherIsWorse ? 'Higher' : 'Lower',
        _Palette.amber,
        c.higherIsWorse ? Icons.arrow_upward : Icons.arrow_downward,
      ),
      BaselineStatus.unusual => (
        'Unusual',
        _Palette.critical,
        Icons.priority_high,
      ),
      BaselineStatus.insufficient => (
        'Need more data',
        _Palette.muted,
        Icons.hourglass_empty,
      ),
    };
    final hasRange = c.current != null && c.q1 != null && c.q3 != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                c.metric,
                style: const TextStyle(fontSize: 12, color: _Palette.muted),
              ),
            ),
            _Tag(label, color: color, icon: icon),
          ],
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: c.current == null ? '–' : _num(c.current!),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _Palette.ink,
                ),
              ),
              if (c.q1 != null && c.q3 != null)
                TextSpan(
                  text: '   usual ${_num(c.q1!)}–${_num(c.q3!)}',
                  style: const TextStyle(fontSize: 11, color: _Palette.muted),
                ),
            ],
          ),
        ),
        if (hasRange) ...[
          const SizedBox(height: 6),
          _RangeBar(
            value: c.current!,
            q1: c.q1!,
            q3: c.q3!,
            median: c.median,
            color: color,
          ),
        ],
      ],
    );
  }
}

/// Track with the usual range (Q1–Q3) shaded, a median tick and a dot for
/// this session's value.
class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.value,
    required this.q1,
    required this.q3,
    required this.median,
    required this.color,
  });

  final double value, q1, q3;
  final double? median;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final lo = math.min(value, q1), hi = math.max(value, q3);
    final pad = hi > lo ? (hi - lo) * 0.15 : 1.0;
    final start = lo - pad, span = hi + pad - start;
    return LayoutBuilder(
      builder: (context, box) {
        double x(double v) => (v - start) / span * box.maxWidth;
        return SizedBox(
          height: 14,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 6,
                decoration: BoxDecoration(
                  color: _Palette.gridLine,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Positioned(
                left: x(q1),
                width: math.max(3, x(q3) - x(q1)),
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: _Palette.primarySoft,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              if (median case final m?)
                Positioned(
                  left: x(m) - 1,
                  child: Container(
                    width: 2,
                    height: 10,
                    color: _Palette.primary,
                  ),
                ),
              Positioned(
                left: x(value) - 7,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Session Summary: after a warning ─────────────────────────────────────────
class _WarningResponseCard extends StatelessWidget {
  const _WarningResponseCard({required this.response});

  final WarningResponse response;

  @override
  Widget build(BuildContext context) {
    final r = response;
    if (r.delivered == 0) {
      return _ChartCard(
        title: 'After a warning',
        child: _Insufficient(
          r.notDelivered > 0
              ? '${r.notDelivered} warning(s) could not play (sound and '
                  'vibration unavailable); none delivered.'
              : 'No delivered warnings recorded yet.',
        ),
      );
    }
    final before = r.beforePerHour, after = r.afterPerHour;
    final fewer = before != null && after != null && after < before;
    return _ChartCard(
      title: 'After a warning',
      subtitle:
          'Delivered warnings only. Fewer events afterwards does not prove '
          'the warning caused it.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _MiniKpi(
                  label: 'Warnings',
                  value: '${r.delivered}',
                  unit: 'delivered',
                  color: _Palette.amber,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MiniKpi(
                  label: 'Stopped in',
                  value:
                      r.medianRecoveryMs == null
                          ? '–'
                          : _seconds(r.medianRecoveryMs!),
                  unit:
                      r.meanRecoveryMs == null
                          ? 'median'
                          : 'median · mean ${_seconds(r.meanRecoveryMs!)}',
                  color: _Palette.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ShareBar(
            label: 'Still going 10 s later',
            count: r.persisted,
            total: r.delivered,
            color: _Palette.amber,
          ),
          _ShareBar(
            label: 'Same behaviour again within 5 min',
            count: r.recurred,
            total: r.delivered,
            color: _Palette.fatigueSeries,
          ),
          _ShareBar(
            label: 'Another warning within 5 min',
            count: r.repeated,
            total: r.delivered,
            color: _Palette.critical,
          ),
          const SizedBox(height: 2),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _Palette.bg,
              borderRadius: BorderRadius.circular(14),
            ),
            child:
                r.compared == 0
                    ? const Text(
                      'Events per hour before vs after: not enough observed '
                      'time around the warnings yet.',
                      style: TextStyle(fontSize: 12, color: _Palette.muted),
                    )
                    : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Events per observed hour, before → after '
                          '(${r.compared} warnings compared)',
                          style: const TextStyle(
                            fontSize: 12,
                            color: _Palette.muted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Text(
                              _rate(before),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child: Icon(
                                Icons.arrow_forward,
                                size: 16,
                                color: _Palette.muted,
                              ),
                            ),
                            Text(
                              _rate(after),
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color:
                                    fewer ? _Palette.primary : _Palette.amber,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
          ),
        ],
      ),
    );
  }
}

/// "3 of 5" with a thin bar showing the share.
class _ShareBar extends StatelessWidget {
  const _ShareBar({
    required this.label,
    required this.count,
    required this.total,
    required this.color,
  });

  final String label;
  final int count, total;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
            Text(
              '$count of $total',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: total == 0 ? 0 : count / total,
            minHeight: 6,
            color: color,
            backgroundColor: _Palette.gridLine,
          ),
        ),
      ],
    ),
  );
}

// ── Insights tab ─────────────────────────────────────────────────────────────

class _InsightsCard extends StatelessWidget {
  const _InsightsCard({required this.insights, this.title = 'Recommendations'});

  final List<AnalyticsInsight> insights;
  final String title;

  static (IconData, Color) _look(String kind) => switch (kind) {
    'rest' => (Icons.local_cafe_outlined, _Palette.highRisk),
    'period' => (Icons.calendar_month_outlined, _Palette.amber),
    'change' => (Icons.trending_up, _Palette.fatigueSeries),
    'behaviour' => (Icons.phone_iphone, _Palette.distractionSeries),
    'warning' => (Icons.notifications_active_outlined, _Palette.amber),
    'anomaly' => (Icons.error_outline, _Palette.highRisk),
    'coverage' => (Icons.videocam_off_outlined, _Palette.slate),
    _ => (Icons.lightbulb_outline, _Palette.teal),
  };

  @override
  Widget build(BuildContext context) => _ChartCard(
    title: title,
    subtitle: 'Each tip shows the numbers it is based on.',
    child:
        insights.isEmpty
            ? const _Insufficient(
              'No recommendation is supported by enough data yet.',
            )
            : Column(
              children: [
                for (final (index, i) in insights.indexed) ...[
                  if (index > 0) const SizedBox(height: 10),
                  _InsightTile(insight: i, look: _look(i.kind)),
                ],
              ],
            ),
  );
}

class _InsightTile extends StatelessWidget {
  const _InsightTile({required this.insight, required this.look});

  final AnalyticsInsight insight;
  final (IconData, Color) look;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = look;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  insight.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _Palette.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  insight.detail,
                  style: const TextStyle(fontSize: 13, color: _Palette.ink),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.analytics_outlined,
                        size: 14,
                        color: _Palette.muted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          insight.evidence,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.35,
                            color: _Palette.slate,
                          ),
                        ),
                      ),
                    ],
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

class _WeeklyReportCard extends StatelessWidget {
  const _WeeklyReportCard({required this.report});

  final WeeklyReport report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final c = r.current;
    final p = r.previous;
    final scoreDiff =
        c.weightedScore == null || p.weightedScore == null
            ? null
            : c.weightedScore! - p.weightedScore!;
    Widget tile(String label, String value, String caption) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _Palette.bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: _WeekStat(label: label, value: value, caption: caption),
      ),
    );
    return _ChartCard(
      title: 'This week',
      trailing: 'LAST 7 DAYS',
      child:
          c.sessions == 0
              ? const _Insufficient('No sessions in the last 7 days.')
              : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      tile(
                        'Safety score',
                        c.weightedScore?.round().toString() ?? '–',
                        scoreDiff == null
                            ? 'time-weighted'
                            : '${scoreDiff >= 0 ? '+' : '−'}${scoreDiff.abs().round()} vs last week',
                      ),
                      const SizedBox(width: 8),
                      tile(
                        'Monitored',
                        '${c.monitoredMs ~/ 60000} min',
                        '${c.sessions} session${c.sessions == 1 ? '' : 's'} · ${_pct(c.coverage)} seen',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      tile(
                        'Fatigue',
                        _rate(c.fatiguePerHour),
                        'events per hour',
                      ),
                      const SizedBox(width: 8),
                      tile(
                        'Distraction',
                        _rate(c.distractionPerHour),
                        'events per hour',
                      ),
                    ],
                  ),
                  if (r.topBehaviours.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text('MOST FREQUENT', style: _Styles.eyebrow),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final e in r.topBehaviours)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: (tryCategoryForEventType(e.key) ==
                                          DetectionEventCategory.fatigue
                                      ? _Palette.fatigueSeries
                                      : _Palette.distractionSeries)
                                  .withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${behaviourLabel(e.key)} · ${e.value}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Text('COMPARED WITH LAST WEEK', style: _Styles.eyebrow),
                  const SizedBox(height: 6),
                  if (p.sessions == 0)
                    const Text(
                      'No sessions in the previous 7 days to compare with.',
                      style: TextStyle(fontSize: 12, color: _Palette.muted),
                    )
                  else if (r.changes.isEmpty)
                    const Text(
                      'No notable change.',
                      style: TextStyle(fontSize: 12, color: _Palette.muted),
                    )
                  else
                    for (final change in r.changes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              change.contains(' up ')
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward,
                              size: 14,
                              color: _Palette.slate,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                change,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 8),
                  _StatLine(
                    'Warnings delivered',
                    '${r.warnings.delivered}',
                    note:
                        r.warnings.medianRecoveryMs == null
                            ? null
                            : 'episode ended after '
                                '${_seconds(r.warnings.medianRecoveryMs!)} (median)',
                  ),
                  if (r.periods.isNotEmpty)
                    _StatLine('Higher-risk period', r.periods.first.label),
                ],
              ),
    );
  }
}

/// Patterns: fatigue and distraction per valid monitored hour, with and
/// without visible passengers (24 Nov 2026). Descriptive only; the score is
/// never adjusted for passengers. Time without an identified driver is
/// left out.
class _PassengerContextCard extends StatelessWidget {
  const _PassengerContextCard({required this.rates});

  final List<PassengerContextRate> rates;

  @override
  Widget build(BuildContext context) {
    final shown = rates.where((r) => r.validMs > 0).toList();
    final scale = _maxRate([
      for (final r in shown) ...[r.fatiguePerHour, r.distractionPerHour],
    ]);
    return _ChartCard(
      title: 'Passenger context',
      subtitle: 'Events per hour, by visible passengers.',
      child:
          shown.isEmpty
              ? const _Insufficient('No tracked sessions in this range yet.')
              : Column(
                children: [
                  for (final (i, r) in shown.indexed) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _ContextRateTile(
                      icon: switch (r.status) {
                        PassengerStatus.none => Icons.person_rounded,
                        PassengerStatus.present => Icons.groups_rounded,
                        PassengerStatus.unknown => Icons.help_outline_rounded,
                      },
                      tint: switch (r.status) {
                        PassengerStatus.none => _Palette.primaryTint,
                        PassengerStatus.present => _Palette.lightTeal,
                        PassengerStatus.unknown => _Palette.slateTint,
                      },
                      accent: switch (r.status) {
                        PassengerStatus.none => _Palette.primary,
                        PassengerStatus.present => _Palette.teal,
                        PassengerStatus.unknown => _Palette.slate,
                      },
                      label: switch (r.status) {
                        PassengerStatus.none => 'Alone',
                        PassengerStatus.present => 'With passengers',
                        PassengerStatus.unknown => 'Unknown',
                      },
                      chip: _validTime(r.validMs),
                      fatigue: r.fatiguePerHour,
                      distraction: r.distractionPerHour,
                      scale: scale,
                    ),
                  ],
                  const SizedBox(height: 12),
                  const _RateLegend(),
                ],
              ),
    );
  }
}

/// Patterns: sessions started while working vs not working (24 Nov 2026).
/// Working status comes from the driver (Start Monitoring, RoadAware opening
/// or Home). Older sessions without a status are left out.
class _WorkingComparisonCard extends StatelessWidget {
  const _WorkingComparisonCard({required this.groups});

  final List<WorkingComparison> groups;

  @override
  Widget build(BuildContext context) {
    WorkingComparison? find(bool working) {
      for (final g in groups) {
        if (g.working == working && g.sessions > 0) return g;
      }
      return null;
    }

    final working = find(true), notWorking = find(false);
    final scale = _maxRate([
      for (final g in [working, notWorking])
        if (g != null) ...[g.fatiguePerHour, g.distractionPerHour],
    ]);
    return _ChartCard(
      title: 'Working vs not working',
      subtitle: 'Sessions grouped by your answer at the start.',
      child:
          working == null && notWorking == null
              ? const _Insufficient(
                'No sessions with a working status in this range yet.',
              )
              : Column(
                children: [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _WorkingTile(
                            label: 'Working',
                            icon: Icons.local_taxi_rounded,
                            tint: _Palette.lightTeal,
                            accent: _Palette.teal,
                            group: working,
                            scale: scale,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _WorkingTile(
                            label: 'Not working',
                            icon: Icons.directions_car_rounded,
                            tint: _Palette.slateTint,
                            accent: _Palette.slate,
                            group: notWorking,
                            scale: scale,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const _RateLegend(),
                ],
              ),
    );
  }
}

String _validTime(int ms) {
  final minutes = (ms / 60000).round();
  return minutes < 60
      ? '$minutes min'
      : '${(ms / 3600000).toStringAsFixed(1)} h';
}

/// Largest shown rate, so bars in one card share a scale; at least 1.
double _maxRate(List<double?> values) {
  var max = 1.0;
  for (final v in values) {
    if (v != null && v > max) max = v;
  }
  return max;
}

/// One passenger context: icon, name, valid time, fatigue and distraction bars.
class _ContextRateTile extends StatelessWidget {
  const _ContextRateTile({
    required this.icon,
    required this.tint,
    required this.accent,
    required this.label,
    required this.chip,
    required this.fatigue,
    required this.distraction,
    required this.scale,
  });

  final IconData icon;
  final Color tint, accent;
  final String label, chip;
  final double? fatigue, distraction;
  final double scale;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
    decoration: BoxDecoration(
      color: _Palette.bg,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _IconBadge(icon: icon, tint: tint, accent: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _Palette.ink,
                ),
              ),
            ),
            _TimeChip(chip),
          ],
        ),
        const SizedBox(height: 10),
        if (fatigue == null && distraction == null)
          const _NotEnough()
        else ...[
          _RateBar(value: fatigue, scale: scale, color: _Palette.fatigueSeries),
          const SizedBox(height: 6),
          _RateBar(
            value: distraction,
            scale: scale,
            color: _Palette.distractionSeries,
          ),
        ],
      ],
    ),
  );
}

/// Working or Not working: average score, sessions and the two rate bars.
class _WorkingTile extends StatelessWidget {
  const _WorkingTile({
    required this.label,
    required this.icon,
    required this.tint,
    required this.accent,
    required this.group,
    required this.scale,
  });

  final String label;
  final IconData icon;
  final Color tint, accent;
  final WorkingComparison? group;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final g = group;
    final score = g?.averageScore?.round();
    final noRates =
        g == null || (g.fatiguePerHour == null && g.distractionPerHour == null);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _Palette.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconBadge(icon: icon, tint: tint, accent: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: _Palette.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                score?.toString() ?? '—',
                style: TextStyle(
                  fontSize: 28,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: score == null ? _Palette.muted : accent,
                ),
              ),
              const SizedBox(width: 4),
              const Text(
                'avg score',
                style: TextStyle(fontSize: 11, color: _Palette.muted),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            g == null
                ? 'No sessions'
                : '${g.sessions} session${g.sessions == 1 ? '' : 's'}',
            style: const TextStyle(fontSize: 11.5, color: _Palette.muted),
          ),
          const SizedBox(height: 10),
          if (noRates)
            const _NotEnough()
          else ...[
            _RateBar(
              value: g.fatiguePerHour,
              scale: scale,
              color: _Palette.fatigueSeries,
            ),
            const SizedBox(height: 6),
            _RateBar(
              value: g.distractionPerHour,
              scale: scale,
              color: _Palette.distractionSeries,
            ),
          ],
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({
    required this.icon,
    required this.tint,
    required this.accent,
  });

  final IconData icon;
  final Color tint, accent;

  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
    child: Icon(icon, size: 17, color: accent),
  );
}

class _TimeChip extends StatelessWidget {
  const _TimeChip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: _Palette.slate,
      ),
    ),
  );
}

/// Horizontal bar for an events-per-hour rate; '—' when too little data.
class _RateBar extends StatelessWidget {
  const _RateBar({
    required this.value,
    required this.scale,
    required this.color,
  });

  final double? value;
  final double scale;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Stack(
              children: [
                Container(height: 8, color: _Palette.gridLine),
                FractionallySizedBox(
                  widthFactor: v == null ? 0 : (v / scale).clamp(0.02, 1.0),
                  child: Container(height: 8, color: color),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 30,
          child: Text(
            v == null ? '—' : v.toStringAsFixed(1),
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _Palette.ink,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _NotEnough extends StatelessWidget {
  const _NotEnough();

  @override
  Widget build(BuildContext context) => const Text(
    'Under 10 min of data',
    style: TextStyle(fontSize: 11.5, color: _Palette.muted),
  );
}

class _RateLegend extends StatelessWidget {
  const _RateLegend();

  @override
  Widget build(BuildContext context) {
    Widget dot(Color c, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(text, style: const TextStyle(fontSize: 11, color: _Palette.muted)),
      ],
    );
    return Row(
      children: [
        dot(_Palette.fatigueSeries, 'Fatigue / h'),
        const SizedBox(width: 14),
        dot(_Palette.distractionSeries, 'Distraction / h'),
      ],
    );
  }
}

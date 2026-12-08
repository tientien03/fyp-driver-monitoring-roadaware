part of '../app_shell.dart';

// Home page: readiness hero, last session, this week, how it works.

// ── Page ─────────────────────────────────────────────────────────────────────
/// Home: readiness hero with Start, last session, how it works, privacy.
/// Fits one screen; scrolls only on small screens or with large fonts.
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.cameraStatus,
    required this.modelStatus,
    required this.storageStatus,
    required this.readinessLabel,
    required this.onStart,
    this.lastSession,
    this.onOpenLastSession,
    this.week,
    this.previousWeek,
    this.insight,
    this.working,
    this.onStartWork,
    this.onEndWork,
  });
  final String cameraStatus;
  final String modelStatus;
  final String storageStatus;
  final String readinessLabel;
  final VoidCallback onStart;

  /// Most recent saved session, or null when there is none (or not loaded).
  final SessionTrendPoint? lastSession;
  final ValueChanged<SessionRecord>? onOpenLastSession;

  /// Last 7 days and the 7 days before (null without sessions).
  final OverviewStats? week, previousWeek;

  /// The single most important evidence-backed insight.
  final AnalyticsInsight? insight;

  /// Open work period, or null when not working.
  final WorkPeriod? working;
  final VoidCallback? onStartWork, onEndWork;

  @override
  Widget build(BuildContext context) => _PageSurface(
    child: _FitScreen(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/images/logo.png',
                width: 48,
                height: 48,
                semanticLabel: 'RoadAware logo',
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'RoadAware',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 2),
                  Text('EDGE AI SAFETY SYSTEM', style: _Styles.eyebrow),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _HomeHero(
          readinessLabel: readinessLabel,
          cameraStatus: cameraStatus,
          modelStatus: modelStatus,
          storageStatus: storageStatus,
          onStart: onStart,
        ),
        if (onStartWork != null && onEndWork != null) ...[
          const SizedBox(height: 10),
          _WorkingStatusCard(
            period: working,
            onStart: onStartWork!,
            onEnd: onEndWork!,
          ),
        ],
        const SizedBox(height: 16),
        const _SectionHeading(title: 'Last session'),
        const SizedBox(height: 8),
        _LastSessionCard(
          point: lastSession,
          loading: storageStatus == 'Checking',
          onOpen: onOpenLastSession,
        ),
        if (week != null) ...[
          const SizedBox(height: 16),
          const _SectionHeading(title: 'Last 7 days'),
          const SizedBox(height: 8),
          _WeekCard(week: week!, previous: previousWeek, insight: insight),
        ],
        const SizedBox(height: 16),
        const _SectionHeading(title: 'How it works'),
        const SizedBox(height: 8),
        const _HowItWorks(),
        const SizedBox(height: 12),
        const _PrivacyStrip(
          text: 'Camera frames are processed on this phone, never stored.',
        ),
        const Spacer(),
      ],
    ),
  );
}

// ── Working status ──────────────────────────────────────────────────────────
/// Current working status with a manual Start / End work button.
class _WorkingStatusCard extends StatelessWidget {
  const _WorkingStatusCard({
    required this.period,
    required this.onStart,
    required this.onEnd,
  });

  final WorkPeriod? period;
  final VoidCallback onStart, onEnd;

  @override
  Widget build(BuildContext context) {
    final p = period;
    String two(int v) => v.toString().padLeft(2, '0');
    final text =
        p == null
            ? 'Not working'
            : 'Working since ${two(p.startedAt.hour)}:${two(p.startedAt.minute)}'
                ' · ${p.source.label}';
    return Semantics(
      container: true,
      label: text,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(
              p == null ? Icons.work_off_outlined : Icons.work_outline,
              size: 20,
              color: p == null ? _Palette.muted : _Palette.teal,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _Palette.ink,
                ),
              ),
            ),
            TextButton(
              onPressed: p == null ? onStart : onEnd,
              child: Text(p == null ? 'Start work' : 'End work'),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Readiness hero ───────────────────────────────────────────────────────────
/// Map a Home status string to a chip state.
enum _CheckState { ok, pending, warn, fail }

_CheckState _checkState(String status) => switch (status) {
  'Allowed' || 'Ready' => _CheckState.ok,
  'Checking' || 'Loading' => _CheckState.pending,
  'Unavailable' => _CheckState.fail,
  _ => _CheckState.warn,
};

class _HomeHero extends StatelessWidget {
  const _HomeHero({
    required this.readinessLabel,
    required this.cameraStatus,
    required this.modelStatus,
    required this.storageStatus,
    required this.onStart,
  });
  final String readinessLabel;
  final String cameraStatus, modelStatus, storageStatus;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final states = [
      _checkState(cameraStatus),
      _checkState(modelStatus),
      _checkState(storageStatus),
    ];
    final ready = states.every((s) => s == _CheckState.ok);
    final dot =
        ready
            ? _Palette.mint
            : states.contains(_CheckState.pending)
            ? Colors.white54
            : _Palette.amber;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: _Palette.ink,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x331E2A24),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.circle, size: 12, color: dot),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    readinessLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const Icon(
                Icons.directions_car_outlined,
                color: _Palette.mint,
                size: 28,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _HeroCheck(
                  label: 'Camera',
                  status: cameraStatus,
                  state: states[0],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeroCheck(
                  label: 'Model',
                  status: modelStatus,
                  state: states[1],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeroCheck(
                  label: 'Storage',
                  status: storageStatus,
                  state: states[2],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _PrimaryButton(
            label: 'Start Monitoring',
            icon: Icons.play_arrow_rounded,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

class _HeroCheck extends StatelessWidget {
  const _HeroCheck({
    required this.label,
    required this.status,
    required this.state,
  });

  final String label, status;
  final _CheckState state;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (state) {
      _CheckState.ok => (Icons.check_circle, _Palette.mint),
      _CheckState.pending => (Icons.more_horiz, Colors.white54),
      _CheckState.warn => (Icons.error_outline, _Palette.amber),
      _CheckState.fail => (Icons.cancel_outlined, const Color(0xFFFF8A8A)),
    };
    return Semantics(
      label: '$label: $status',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF26352D),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                state == _CheckState.ok ? label : status,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Last session card ────────────────────────────────────────────────────────
class _LastSessionCard extends StatelessWidget {
  const _LastSessionCard({
    required this.point,
    required this.loading,
    required this.onOpen,
  });

  final SessionTrendPoint? point;
  final bool loading;
  final ValueChanged<SessionRecord>? onOpen;

  static String _when(DateTime at) {
    final t = at.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final time =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today $time';
    if (diff == 1) return 'Yesterday $time';
    return '${t.day} ${months[t.month - 1]} $time';
  }

  @override
  Widget build(BuildContext context) {
    final p = point;
    if (p == null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            const _IconTile(icon: Icons.insights_outlined, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                loading
                    ? 'Loading your last session…'
                    : 'No sessions yet. Your first result will appear here.',
                style: const TextStyle(fontSize: 13, color: _Palette.muted),
              ),
            ),
          ],
        ),
      );
    }
    final score = p.safetyScore;
    final level =
        score == null
            ? null
            : SessionRiskScoreMapping.levelForSafetyScore(score);
    final color = switch (level) {
      'Low' => _Palette.lowRisk,
      'Medium' => _Palette.amber,
      'High' => _Palette.highRisk,
      _ => _Palette.muted,
    };
    final minutes = p.session.elapsedSeconds ~/ 60;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onOpen == null ? null : () => onOpen!(p.session),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Row(
            children: [
              Column(
                children: [
                  Text(
                    score?.toString() ?? '—',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: color,
                      height: 1,
                    ),
                  ),
                  const Text(
                    '/100',
                    style: TextStyle(fontSize: 11, color: _Palette.muted),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _StatusPill(
                          text: level == null ? 'Not scored' : '$level risk',
                          color: color,
                          compact: true,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _when(p.session.startedAt),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: _Palette.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // One line: duration and counts, emoji instead of words.
                    Text(
                      '${minutes < 1 ? '<1' : minutes} min  ·  '
                      '😴 ${p.fatigueCount}  ·  📱 ${p.distractionCount}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _Palette.ink),
                    ),
                  ],
                ),
              ),
              if (onOpen != null)
                const Icon(Icons.chevron_right, color: _Palette.muted),
            ],
          ),
        ),
      ),
    );
  }
}

// ── How it works ─────────────────────────────────────────────────────────────
class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    const steps = [
      (Icons.phone_android, 'Set up', 'Mount the phone'),
      (Icons.face_outlined, 'Calibrate', '30 s baseline'),
      (Icons.shield_outlined, 'Monitor', 'Alerts on risk'),
    ];
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (icon, title, detail)) in steps.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: _Palette.primaryTint,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: _Palette.primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(icon, size: 18, color: _Palette.primary),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      detail,
                      style: const TextStyle(
                        fontSize: 11,
                        color: _Palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── This week card ───────────────────────────────────────────────────────────
/// Home summary of the last 7 days: weighted score, rates, monitored time,
/// comparison with the 7 days before and one insight with its evidence.
class _WeekCard extends StatelessWidget {
  const _WeekCard({required this.week, this.previous, this.insight});

  final OverviewStats week;
  final OverviewStats? previous;
  final AnalyticsInsight? insight;

  @override
  Widget build(BuildContext context) {
    String rate(double? v) => v == null ? '–' : v.toStringAsFixed(1);
    final score = week.weightedScore;
    final before = previous?.weightedScore;
    final diff = score == null || before == null ? null : score - before;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _WeekStat(
                  label: 'Safety score',
                  value: score == null ? '–' : '${score.round()}',
                  caption:
                      diff == null
                          ? 'time-weighted'
                          : '${diff >= 0 ? '+' : '−'}${diff.abs().round()} vs previous 7 days',
                ),
              ),
              Expanded(
                child: _WeekStat(
                  label: 'Monitored',
                  value: '${week.monitoredMs ~/ 60000} min',
                  caption:
                      '${week.sessions} session${week.sessions == 1 ? '' : 's'}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _WeekStat(
                  label: 'Fatigue',
                  value: rate(week.fatiguePerHour),
                  caption: 'events per hour',
                ),
              ),
              Expanded(
                child: _WeekStat(
                  label: 'Distraction',
                  value: rate(week.distractionPerHour),
                  caption: 'events per hour',
                ),
              ),
            ],
          ),
          if (insight case final i?) ...[
            const Divider(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.lightbulb_outline,
                  size: 20,
                  color: _Palette.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        i.evidence,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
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
          ],
        ],
      ),
    );
  }
}

class _WeekStat extends StatelessWidget {
  const _WeekStat({
    required this.label,
    required this.value,
    required this.caption,
  });

  final String label, value, caption;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label.toUpperCase(), style: _Styles.eyebrow),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
      Text(
        caption,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: _Palette.muted),
      ),
    ],
  );
}

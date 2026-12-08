part of '../app_shell.dart';

// Monitoring page: live camera, risk cues, warning cards and banners.

// ── Page ─────────────────────────────────────────────────────────────────────
/// Live monitoring screen. Laid out to fit one portrait screen without
/// scrolling: top bar, safety line, camera (fills the remaining height) with a
/// risk badge, three cue tiles, last alert, and Stop.
class MonitoringPage extends StatefulWidget {
  const MonitoringPage({
    super.key,
    required this.elapsedSeconds,
    required this.modelReady,
    required this.cameraReady,
    required this.behaviourSnapshot,
    required this.temporalRiskSnapshot,
    required this.modelLabel,
    required this.latestInferenceMs,
    required this.meanInferenceMs,
    required this.localRecordStatus,
    this.lastAlert,
    this.warning,
    this.onDismissWarning,
    this.lightingIssue,
    this.faceAnalysisOn = true,
    this.alertSoundOn = false,
    this.vibrationOn = false,
    this.driverTracking = DriverTrackingStatus.off,
    this.visiblePassengers,
    this.roiActive = false,
    this.driverSearchingAgain = false,
    this.working = false,
    required this.onCameraStatusChanged,
    required this.onBehaviourDetectionChanged,
    required this.onFaceSnapshot,
    required this.onStop,
  });
  final int elapsedSeconds;
  final bool modelReady;
  final bool cameraReady;
  final BehaviourDetectionSnapshot behaviourSnapshot;
  final TemporalRiskSnapshot temporalRiskSnapshot;
  final String modelLabel;
  final double? latestInferenceMs;
  final double? meanInferenceMs;
  final String localRecordStatus;
  final DriverAlert? lastAlert;

  /// Current warning card (null when none); auto-dismissed by the shell.
  final DriverWarning? warning;
  final VoidCallback? onDismissWarning;

  /// Set while detection is paused for poor lighting.
  final LightingIssue? lightingIssue;

  /// False when face analysis (ML Kit) is off for this session: model only.
  final bool faceAnalysisOn;
  final bool alertSoundOn;
  final bool vibrationOn;

  /// Selected-driver status (off when face analysis is off).
  final DriverTrackingStatus driverTracking;

  /// Stable visible-passenger count; null = unknown.
  final int? visiblePassengers;

  /// True while the model runs on the driver crop (adaptive ROI).
  final bool roiActive;

  /// The driver was lost and is being selected again automatically.
  final bool driverSearchingAgain;

  /// Working status at the start of this session.
  final bool working;
  final ValueChanged<CameraPreviewStatus> onCameraStatusChanged;
  final ValueChanged<BehaviourDetectionSnapshot> onBehaviourDetectionChanged;
  final ValueChanged<FacePlacementSnapshot> onFaceSnapshot;
  final VoidCallback onStop;

  @override
  State<MonitoringPage> createState() => _MonitoringPageState();
}

class _MonitoringPageState extends State<MonitoringPage> {
  /// Below this height the fixed layout would not fit, so the page scrolls
  /// with a fixed-height camera instead.
  static const _minFixedHeight = 560.0;

  final _cameraKey = GlobalKey();
  bool _showDetails = false;

  /// Last completed model result. The model reports `processing` before every
  /// frame; showing that would make the badge flicker.
  late BehaviourDetectionSnapshot _shown = widget.behaviourSnapshot;

  @override
  void didUpdateWidget(MonitoringPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.behaviourSnapshot;
    if (next.status != BehaviourDetectionStatus.processing) _shown = next;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final s = w.elapsedSeconds;
    final elapsed =
        '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
    final driverUnavailable =
        w.faceAnalysisOn &&
        w.cameraReady &&
        w.driverTracking != DriverTrackingStatus.tracked;
    // Unavailable monitoring is never shown as awake.
    final cue =
        driverUnavailable
            ? _ModelCue(
              w.driverTracking == DriverTrackingStatus.lost
                  ? 'Driver not identified'
                  : 'Finding driver…',
              'No driver',
              _CueTone.neutral,
            )
            : _ModelCue.from(
              _shown,
              risk: w.temporalRiskSnapshot,
              faceAnalysisOn: w.faceAnalysisOn,
            );
    final driverLost =
        w.faceAnalysisOn &&
        w.cameraReady &&
        (w.driverTracking == DriverTrackingStatus.lost ||
            w.driverSearchingAgain);
    final storageProblem =
        w.localRecordStatus.startsWith('Some') ||
        w.localRecordStatus.startsWith('Local') ||
        w.localRecordStatus.contains('could not');

    final camera = LiveCameraPanel(
      key: _cameraKey,
      autoStart: true,
      fillAvailableSpace: true,
      showPlacementFeedback: false,
      enableBehaviourDetection: w.modelReady,
      showCameraStatusText: false,
      overlay: _RiskBadge(cue: cue),
      onCameraStatusChanged: w.onCameraStatusChanged,
      onBehaviourDetectionChanged: w.onBehaviourDetectionChanged,
      onPlacementChanged: w.onFaceSnapshot,
    );

    List<Widget> below() => [
      if (!w.faceAnalysisOn) ...[
        const SizedBox(height: 10),
        const _ModelOnlyBanner(),
      ],
      if (w.lightingIssue case final issue?) ...[
        const SizedBox(height: 10),
        _LightingBanner(issue: issue),
      ],
      if (driverLost) ...[
        const SizedBox(height: 10),
        const _DriverLostBanner(),
      ],

      // The lost banner already says it; the strip would only repeat it.
      if ((w.faceAnalysisOn || w.working) && !driverLost) ...[
        const SizedBox(height: 8),
        _DriverStatusStrip(
          tracking: w.driverTracking,
          visiblePassengers: w.visiblePassengers,
          roiActive: w.roiActive,
          working: w.working,
        ),
      ],
      const SizedBox(height: 10),
      _CueTiles(
        cue: cue,
        risk: w.temporalRiskSnapshot,
        modelReady: w.modelReady,
        faceAnalysisOn: w.faceAnalysisOn,
      ),
      if (_showDetails) ...[
        const SizedBox(height: 8),
        _DetailsRow(
          modelLabel: w.modelLabel,
          latestInferenceMs: w.latestInferenceMs,
          meanInferenceMs: w.meanInferenceMs,
          risk: w.temporalRiskSnapshot,
          snapshot: _shown,
        ),
      ],
      if (w.lastAlert != null) ...[
        const SizedBox(height: 8),
        _AlertStatusStrip(lastAlert: w.lastAlert!),
      ],
      if (storageProblem) ...[
        const SizedBox(height: 6),
        Text(
          w.localRecordStatus,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _Palette.amber, fontSize: 12),
        ),
      ],
      const SizedBox(height: 10),
      _EndSessionButton(onPressed: w.onStop),
    ];

    final above = [
      _MonitoringTopBar(
        elapsed: elapsed,
        cameraReady: w.cameraReady,
        soundOn: w.alertSoundOn,
        vibrationOn: w.vibrationOn,
        detailsOn: _showDetails,
        onToggleDetails: () => setState(() => _showDetails = !_showDetails),
      ),
      const SizedBox(height: 8),
      const _DrivingSafetyBanner(),
      const SizedBox(height: 8),
    ];

    final layout = LayoutBuilder(
      builder: (context, constraints) {
        const padding = EdgeInsets.fromLTRB(14, 6, 14, 14);
        if (constraints.maxHeight >= _minFixedHeight) {
          return Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [...above, Expanded(child: camera), ...below()],
            ),
          );
        }
        return ListView(
          padding: padding,
          children: [
            ...above,
            SizedBox(height: 320, child: camera),
            ...below(),
          ],
        );
      },
    );
    // The layout keeps its place in the tree, so the camera is never
    // rebuilt when a warning card appears or goes away.
    return _PageSurface(
      child: Stack(
        children: [
          Positioned.fill(child: layout),
          // Centred on screen; taps outside the card still reach the page.
          Positioned.fill(
            left: 24,
            right: 24,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                transitionBuilder:
                    (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween(begin: .94, end: 1.0).animate(animation),
                        child: child,
                      ),
                    ),
                child:
                    w.warning == null
                        ? const SizedBox.shrink()
                        : _WarningCard(
                          key: ValueKey(w.warning!.at),
                          warning: w.warning!,
                          onDismiss: w.onDismissWarning,
                        ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Warning card (Level 1 / 2 / distraction / rest) ──────────────────────────
/// Warning card: icon, level title, short message, Dismiss button and a
/// bar that runs down over the 5 s before it closes by itself.
class _WarningCard extends StatelessWidget {
  const _WarningCard({super.key, required this.warning, this.onDismiss});

  final DriverWarning warning;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (warning.level) {
      WarningLevel.fatigue1 => (
        Icons.warning_amber_rounded,
        const Color(0xFFC2963A),
      ),
      WarningLevel.fatigue2 => (Icons.emergency_share, _Palette.highRisk),
      WarningLevel.distraction => (
        Icons.phone_iphone,
        _Palette.distractionSeries,
      ),
      // Rest prompts use a calm blue, never the warning red/amber.
      WarningLevel.rest || WarningLevel.restFatigue => (
        Icons.local_cafe_outlined,
        const Color(0xFF5B85C9),
      ),
    };
    return Semantics(
      liveRegion: true,
      label: '${warning.title}. ${warning.message}',
      child: Material(
        color: Colors.white,
        elevation: 8,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E6E4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 38, color: color),
              const SizedBox(height: 10),
              Text(
                warning.title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _Palette.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                warning.message,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: _Palette.ink),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 1, end: 0),
                  duration: WarningEscalation.displayFor,
                  builder:
                      (context, value, _) => LinearProgressIndicator(
                        value: value,
                        minHeight: 3,
                        color: color,
                        backgroundColor: _Palette.gridLine,
                      ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: onDismiss,
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xFFF2F3F2),
                    foregroundColor: _Palette.slate,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Dismiss'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Top bar ──────────────────────────────────────────────────────────────────
/// One dark bar: LIVE pill, session timer, alert outputs, details toggle.
class _MonitoringTopBar extends StatelessWidget {
  const _MonitoringTopBar({
    required this.elapsed,
    required this.cameraReady,
    required this.soundOn,
    required this.vibrationOn,
    required this.detailsOn,
    required this.onToggleDetails,
  });

  final String elapsed;
  final bool cameraReady, soundOn, vibrationOn, detailsOn;
  final VoidCallback onToggleDetails;

  @override
  Widget build(BuildContext context) {
    final outputs = [if (soundOn) 'sound', if (vibrationOn) 'vibration'];
    final alertsLabel =
        outputs.isEmpty
            ? 'Alerts on-screen only. Sound and vibration are off in Settings.'
            : 'Alerts on: ${outputs.join(' and ')}.';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: _Palette.ink,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          _StatusPill(
            text: cameraReady ? '● LIVE' : 'STARTING',
            color: cameraReady ? _Palette.mint : _Palette.amber,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              label:
                  cameraReady
                      ? 'Session time $elapsed'
                      : 'Session begins when the camera is ready',
              excludeSemantics: true,
              child: Text(
                cameraReady ? elapsed : 'Starting…',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          Semantics(
            label: alertsLabel,
            excludeSemantics: true,
            child: Tooltip(
              message: alertsLabel,
              child: Row(
                children: [
                  Icon(
                    soundOn ? Icons.volume_up : Icons.volume_off,
                    color: soundOn ? Colors.white : Colors.white38,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    vibrationOn ? Icons.vibration : Icons.mobile_off,
                    color: vibrationOn ? Colors.white : Colors.white38,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: onToggleDetails,
            tooltip: detailsOn ? 'Hide details' : 'Show details',
            icon: Icon(
              detailsOn ? Icons.info : Icons.info_outline,
              color: detailsOn ? _Palette.mint : Colors.white70,
              size: 22,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Live cues (risk badge + tiles) ───────────────────────────────────────────
enum _CueTone { ok, caution, neutral }

Color _toneColor(_CueTone tone) => switch (tone) {
  _CueTone.ok => _Palette.teal,
  _CueTone.caution => _Palette.amber,
  _CueTone.neutral => _Palette.muted,
};

/// Short reading of the latest completed model result.
class _ModelCue {
  const _ModelCue(this.badge, this.tile, this.tone);

  /// Text on the camera badge, e.g. "Yawning".
  final String badge;

  /// One word for the Model tile, e.g. "Yawn".
  final String tile;
  final _CueTone tone;

  factory _ModelCue.from(
    BehaviourDetectionSnapshot snapshot, {
    required TemporalRiskSnapshot risk,
    bool faceAnalysisOn = true,
  }) {
    final detections = snapshot.detections;
    switch (snapshot.status) {
      case BehaviourDetectionStatus.waiting:
      case BehaviourDetectionStatus.processing:
        return const _ModelCue('Analysing…', 'Starting', _CueTone.neutral);
      case BehaviourDetectionStatus.noDetections:
        return const _ModelCue('No risk cue', 'No cue', _CueTone.ok);
      case BehaviourDetectionStatus.error:
      case BehaviourDetectionStatus.unavailable:
        return const _ModelCue(
          'Detection unavailable',
          'Unavailable',
          _CueTone.caution,
        );
      case BehaviourDetectionStatus.stopped:
        return const _ModelCue(
          'Detection stopped',
          'Stopped',
          _CueTone.neutral,
        );
      case BehaviourDetectionStatus.detections:
        break;
    }
    // Face analysis off: the model alone decides, so the eye and head
    // classes count but are labelled unconfirmed (docs/05).
    if (!faceAnalysisOn) {
      final risky =
          detections
              .where((d) => _allLabels.containsKey(_key(d.className)))
              .toList()
            ..sort((a, b) => b.confidence.compareTo(a.confidence));
      if (risky.isNotEmpty) {
        final key = _key(risky.first.className);
        final (badge, tile) = _allLabels[key]!;
        return _ModelCue(
          _unconfirmable.contains(key) ? '$badge · unconfirmed' : badge,
          tile,
          _CueTone.caution,
        );
      }
      return _awake(detections) ??
          const _ModelCue('No risk cue', 'No cue', _CueTone.ok);
    }
    // A model drowsy_eye counts only when the EAR confirms it (1.5 s); a
    // longer EAR closure (2.5 s) also counts on its own (docs/05).
    if (detections.any((d) => _key(d.className) == 'drowsyeye')) {
      return risk.eyeClosureConfirmed
          ? const _ModelCue('Drowsy eyes', 'Drowsy', _CueTone.caution)
          : const _ModelCue('Checking eyes', 'Checking', _CueTone.neutral);
    }
    // nodding/turning count only when the head angle agrees (docs/05).
    bool confirmed(String key) => switch (key) {
      'nodding' => risk.nodAngleRecent,
      'turning' => risk.turnAngleRecent,
      _ => true,
    };
    final risky =
        detections.where((d) => _labels.containsKey(_key(d.className))).toList()
          ..sort((a, b) => b.confidence.compareTo(a.confidence));
    final counted = risky.where((d) => confirmed(_key(d.className)));
    if (counted.isNotEmpty) {
      final (badge, tile) = _labels[_key(counted.first.className)]!;
      return _ModelCue(badge, tile, _CueTone.caution);
    }
    if (risky.isNotEmpty) {
      return const _ModelCue('Checking head', 'Checking', _CueTone.neutral);
    }
    return _awake(detections) ??
        const _ModelCue('No risk cue', 'No cue', _CueTone.ok);
  }

  /// `awake` is shown with the model's confidence (e.g. "Awake 87%") so the
  /// driver can see how sure the model is. Display only: it is never stored,
  /// scored or alerted on (docs/05).
  static _ModelCue? _awake(List<BehaviourDetection> detections) {
    final awake = detections.where((d) => _key(d.className) == 'awake');
    if (awake.isEmpty) return null;
    final best = awake
        .map((d) => d.confidence)
        .reduce((a, b) => a > b ? a : b)
        .clamp(0.0, 1.0);
    final percent = (best * 100).round();
    return _ModelCue('Awake $percent%', 'Awake $percent%', _CueTone.ok);
  }

  /// Fatigue and distraction classes: (badge text, tile word).
  static const _labels = {
    'yawn': ('Yawning', 'Yawn'),
    'nodding': ('Head nodding', 'Nodding'),
    'eatingdrinking': ('Eating or drinking', 'Eating'),
    'hairandmakeup': ('Hair or makeup', 'Grooming'),
    'talkingphone': ('Talking on phone', 'Phone'),
    'textingphone': ('Texting', 'Texting'),
    'turning': ('Looking away', 'Turning'),
  };

  static const _allLabels = {
    ..._labels,
    'drowsyeye': ('Drowsy eyes', 'Drowsy'),
  };

  // Classes that face analysis normally confirms.
  static const _unconfirmable = {'drowsyeye', 'nodding', 'turning'};

  static String _key(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
}

/// Badge drawn on the camera preview.
class _RiskBadge extends StatelessWidget {
  const _RiskBadge({required this.cue});

  final _ModelCue cue;

  @override
  Widget build(BuildContext context) {
    final color = switch (cue.tone) {
      _CueTone.ok => _Palette.mint,
      _CueTone.caution => _Palette.amber,
      _CueTone.neutral => Colors.white70,
    };
    return Semantics(
      liveRegion: true,
      label: 'Model: ${cue.badge}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xDD111A15),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: color.withValues(alpha: .6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              cue.tone == _CueTone.caution
                  ? Icons.warning_amber_rounded
                  : cue.tone == _CueTone.ok
                  ? Icons.check_circle_outline
                  : Icons.hourglass_empty,
              color: color,
              size: 18,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                cue.badge,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Model, Eyes and Head as three compact tiles.
class _CueTiles extends StatelessWidget {
  const _CueTiles({
    required this.cue,
    required this.risk,
    required this.modelReady,
    this.faceAnalysisOn = true,
  });

  final _ModelCue cue;
  final TemporalRiskSnapshot risk;
  final bool modelReady;
  final bool faceAnalysisOn;

  @override
  Widget build(BuildContext context) {
    final (eyes, eyesTone) =
        !faceAnalysisOn
            ? ('Off', _CueTone.neutral)
            : !risk.inputUsable
            ? ('No data', _CueTone.neutral)
            : risk.drowsyEye
            ? ('Drowsy', _CueTone.caution)
            : risk.eyeClosureConfirmed
            ? ('Closing', _CueTone.caution)
            : risk.eyeClosureDuration > Duration.zero
            ? ('Checking', _CueTone.neutral)
            : ('Normal', _CueTone.ok);
    final (head, headTone) =
        !faceAnalysisOn
            ? ('Off', _CueTone.neutral)
            : !risk.inputUsable
            ? ('No data', _CueTone.neutral)
            : risk.lookingAway
            ? ('Away', _CueTone.caution)
            : risk.nodThresholdExceeded
            ? ('Nodding', _CueTone.caution)
            : risk.possibleNod
            ? ('Head dropping', _CueTone.caution)
            : risk.headDown
            ? ('Head down', _CueTone.neutral)
            : ('Steady', _CueTone.ok);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _CueTile(
              icon: Icons.psychology_outlined,
              label: 'Model',
              value: modelReady ? cue.tile : 'Off',
              tone: modelReady ? cue.tone : _CueTone.neutral,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CueTile(
              icon:
                  eyesTone == _CueTone.caution
                      ? Icons.visibility_off_outlined
                      : Icons.remove_red_eye_outlined,
              label: 'Eyes',
              value: eyes,
              tone: eyesTone,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CueTile(
              icon: Icons.face_retouching_natural_outlined,
              label: 'Head',
              value: head,
              tone: headTone,
            ),
          ),
        ],
      ),
    );
  }
}

class _CueTile extends StatelessWidget {
  const _CueTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.tone,
  });

  final IconData icon;
  final String label, value;
  final _CueTone tone;

  @override
  Widget build(BuildContext context) {
    final color = _toneColor(tone);
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
        decoration: BoxDecoration(
          color: tone == _CueTone.caution ? _Palette.lightAmber : Colors.white,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: _Palette.muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Scales down rather than cutting off values like "Awake 87%".
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color:
                      tone == _CueTone.neutral ? _Palette.muted : _Palette.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Details & metrics ────────────────────────────────────────────────────────
/// Technical readout (model speed, EAR, raw classes). Hidden by default.
class _DetailsRow extends StatelessWidget {
  const _DetailsRow({
    required this.modelLabel,
    required this.latestInferenceMs,
    required this.meanInferenceMs,
    required this.risk,
    required this.snapshot,
  });

  final String modelLabel;
  final double? latestInferenceMs, meanInferenceMs;
  final TemporalRiskSnapshot risk;
  final BehaviourDetectionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final speed =
        latestInferenceMs == null || meanInferenceMs == null
            ? '$modelLabel · waiting for first inference'
            : '$modelLabel · ${latestInferenceMs!.round()} ms · '
                '${(1000 / meanInferenceMs!).toStringAsFixed(1)} FPS '
                '(avg ${meanInferenceMs!.round()} ms)';
    final ear =
        risk.inputUsable &&
                risk.eyeAspectRatio != null &&
                risk.eyeClosureThreshold != null
            ? 'EAR ${risk.eyeAspectRatio!.toStringAsFixed(3)} · '
                'cutoff ${risk.eyeClosureThreshold!.toStringAsFixed(3)}'
            : 'EAR unavailable';
    final classes = snapshot.detections
        .map((d) => '${d.className} ${(d.confidence * 100).round()}%')
        .join(', ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(
          fontSize: 12,
          color: _Palette.muted,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(speed),
            Text(classes.isEmpty ? ear : '$ear · $classes'),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.value,
    required this.label,
    required this.tint,
    required this.accent,
  });

  final IconData icon;
  final String value, label;
  final Color tint, accent;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      children: [
        Container(
          width: 43,
          height: 43,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                label,
                style: const TextStyle(color: _Palette.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

// ── Banners & alert status ───────────────────────────────────────────────────
/// Slim one-line safety reminder.
class _DrivingSafetyBanner extends StatelessWidget {
  const _DrivingSafetyBanner();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Do not interact with the phone while driving.',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _Palette.lightAmber,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        children: [
          Icon(Icons.do_not_touch_outlined, color: _Palette.amber, size: 18),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Do not interact with the phone while driving.',
              style: TextStyle(
                color: _Palette.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Driver, calibration and visible-passenger status (face analysis on).
class _DriverStatusStrip extends StatelessWidget {
  const _DriverStatusStrip({
    required this.tracking,
    required this.visiblePassengers,
    required this.roiActive,
    this.working = false,
  });

  final DriverTrackingStatus tracking;
  final int? visiblePassengers;
  final bool roiActive;
  final bool working;

  @override
  Widget build(BuildContext context) {
    final (driver, ok) = switch (tracking) {
      DriverTrackingStatus.tracked => ('Driver tracked', true),
      DriverTrackingStatus.searching ||
      DriverTrackingStatus.confirming => ('Selecting driver', false),
      DriverTrackingStatus.reacquiring => ('Finding driver', false),
      DriverTrackingStatus.lost => ('Driver not identified', false),
      DriverTrackingStatus.off => ('Face analysis off', false),
    };
    final passengers =
        visiblePassengers == null
            ? 'Visible passengers: unknown'
            : 'Visible passengers: $visiblePassengers';
    final faceOn = tracking != DriverTrackingStatus.off;
    final parts = [
      if (working) 'Working',
      if (faceOn) ...[driver, 'Calibration locked', passengers],
      if (roiActive) 'Driver crop on',
    ];
    return Semantics(
      container: true,
      label: parts.join('. '),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              !faceOn
                  ? Icons.work_outline
                  : ok
                  ? Icons.person_pin_circle_outlined
                  : Icons.person_search,
              size: 18,
              color: !faceOn || ok ? _Palette.mint : _Palette.amber,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                parts.join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: _Palette.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The selected driver has not been found for 10 s. Nothing is recorded
/// while the app selects the driver again by itself (no tap, no question).
class _DriverLostBanner extends StatelessWidget {
  const _DriverLostBanner();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    label: 'Driver not identified. Not recording. Finding the driver again.',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _Palette.lightAmber,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Row(
        children: [
          Icon(Icons.person_search, color: _Palette.amber),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Driver not identified',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _Palette.ink,
                  ),
                ),
                Text(
                  'Not recording · finding the driver again automatically',
                  style: TextStyle(fontSize: 12, color: _Palette.slate),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: _Palette.amber,
            ),
          ),
        ],
      ),
    ),
  );
}

/// End the session: a solid red button so it is easy to find.
class _EndSessionButton extends StatelessWidget {
  const _EndSessionButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    width: double.infinity,
    child: FilledButton.icon(
      key: const ValueKey('end-session'),
      onPressed: onPressed,
      icon: const Icon(Icons.stop_rounded, size: 24),
      label: const Text(
        'End Session',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: _Palette.critical,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
  );
}

/// Shown for the whole session when face analysis (ML Kit) is off.
class _ModelOnlyBanner extends StatelessWidget {
  const _ModelOnlyBanner();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        children: [
          Icon(Icons.face_retouching_off, color: _Palette.muted, size: 18),
          SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Face analysis off · model only. ',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: 'Eye and head results are not checked by the face.',
                  ),
                ],
              ),
              style: TextStyle(fontSize: 12.5, color: _Palette.ink),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Shown while detection is paused because the image is unusable.
class _LightingBanner extends StatelessWidget {
  const _LightingBanner({required this.issue});

  final LightingIssue issue;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _Palette.lightAmber,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            issue == LightingIssue.tooDark
                ? Icons.nightlight_outlined
                : Icons.wb_sunny_outlined,
            color: _Palette.amber,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${issue.label} · detection paused. ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text:
                        issue == LightingIssue.tooDark
                            ? 'Add some light on your face.'
                            : 'Avoid direct light into the camera.',
                  ),
                ],
              ),
              style: const TextStyle(fontSize: 13, color: _Palette.ink),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Last alert: time, event and which channels delivered it. Shown only after
/// an alert has fired; the alert outputs themselves are in the top bar.
class _AlertStatusStrip extends StatelessWidget {
  const _AlertStatusStrip({required this.lastAlert});

  final DriverAlert lastAlert;

  @override
  Widget build(BuildContext context) {
    final alert = lastAlert;
    final t = alert.at.toLocal();
    final time =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';
    final text =
        'Last alert $time · ${_eventLabel(alert.eventType)} · '
        '${alert.delivery.describe()}';
    final color =
        alert.category == DetectionEventCategory.fatigue
            ? _Palette.fatigueSeries
            : _Palette.distractionSeries;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: .35)),
        ),
        child: Row(
          children: [
            Icon(Icons.notifications_active, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: _Palette.ink,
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

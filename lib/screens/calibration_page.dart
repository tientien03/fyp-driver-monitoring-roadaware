part of '../app_shell.dart';

// Calibration screens: 1 live calibration · 2 calibration complete.

/// Seconds of valid input calibration needs (CalibrationConfig default).
final int _calibrationSeconds =
    const CalibrationConfig().targetDuration.inSeconds;

// ── 1. Calibration page (step 2 of 3) ────────────────────────────────────────
/// Calibration learns the normal driving posture (looking ahead), so it can
/// run while driving; the driver should watch the road, not the screen.
/// Monitoring then starts on its own after the countdown.
class _DriveHint extends StatelessWidget {
  const _DriveHint();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: _Palette.lightTeal,
      borderRadius: BorderRadius.circular(12),
    ),
    child: const Row(
      children: [
        Icon(Icons.directions_car_outlined, color: _Palette.teal, size: 20),
        SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'You can drive while it calibrates. ',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: 'Keep your eyes on the road, not the screen.'),
              ],
            ),
            style: TextStyle(fontSize: 12.5, color: _Palette.ink),
          ),
        ),
      ],
    ),
  );
}

/// Driver Calibration (step 2 of 3). The camera fills the screen with a
/// progress ring on it; quality tiles sit underneath.
class CalibrationPage extends StatelessWidget {
  const CalibrationPage({
    super.key,
    required this.state,
    required this.onBack,
    required this.onRestart,
    required this.onContinue,
    required this.onFaceSnapshot,
  });

  final CalibrationState state;
  final VoidCallback onBack;
  final VoidCallback onRestart;
  final VoidCallback onContinue;
  final ValueChanged<FacePlacementSnapshot> onFaceSnapshot;

  static const _minFixedHeight = 500.0;

  @override
  Widget build(BuildContext context) {
    final seconds = math.min(
      state.validDuration.inSeconds,
      _calibrationSeconds,
    );
    final camera = LiveCameraPanel(
      compactSetup: true,
      autoStart: true,
      liveCalibrationSampling: true,
      showPlacementFeedback: true,
      fillAvailableSpace: true,
      onPlacementChanged: onFaceSnapshot,
      overlay: _ProgressRing(
        progress: state.progress,
        size: 78,
        dark: true,
        center: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$seconds s',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              'of $_calibrationSeconds',
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ],
        ),
      ),
    );
    final below = <Widget>[
      if (state.isPaused) ...[
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: _Palette.lightAmber,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.pause_circle_outline,
                  color: _Palette.amber,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.currentInstruction,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _Palette.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      if (!state.isComplete) ...[const SizedBox(height: 8), const _DriveHint()],
      const SizedBox(height: 10),
      _BlinkCounter(count: state.blinkCount),
      const SizedBox(height: 8),
      _QualityGrid(
        ready: state.isComplete,
        face: state.faceDetected,
        eyes: state.eyesDetected,
        pose: state.headPoseDetected,
        lighting: state.lightingGood,
      ),
    ];
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(title: 'Driver Calibration', onBack: onBack),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: _StepIndicator(current: 1),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const padding = EdgeInsets.symmetric(horizontal: 20);
                if (constraints.maxHeight >= _minFixedHeight) {
                  return Padding(
                    padding: padding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [Expanded(child: camera), ...below],
                    ),
                  );
                }
                return ListView(
                  padding: padding,
                  children: [SizedBox(height: 300, child: camera), ...below],
                );
              },
            ),
          ),
          if (state.result case null)
            _BottomAction(
              label: 'Restart Calibration',
              icon: Icons.refresh,
              onPressed: onRestart,
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onRestart,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Restart'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onContinue,
                      icon: const Icon(Icons.arrow_forward),
                      label: const Text('Proceed'),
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

/// Circular progress with a widget in the middle.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing({
    required this.progress,
    required this.size,
    required this.center,
    this.dark = false,
  });

  final double progress;
  final double size;
  final Widget center;

  /// Drawn over the camera: dark translucent disc behind the ring.
  final bool dark;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${(progress * 100).round()} percent',
    child: SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dark ? const Color(0xDD111A15) : Colors.white,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(5),
            child: SizedBox.expand(
              child: CircularProgressIndicator(
                value: progress.clamp(0, 1),
                strokeWidth: size / 14,
                strokeCap: StrokeCap.round,
                color: _Palette.teal,
                backgroundColor:
                    dark ? Colors.white24 : const Color(0xFFE7EAE8),
              ),
            ),
          ),
          center,
        ],
      ),
    ),
  );
}

/// Face / Eyes / Head pose / Lighting as a 2×2 grid of ✓ / ○ tiles.
class _QualityGrid extends StatelessWidget {
  const _QualityGrid({
    required this.ready,
    this.face = false,
    this.eyes = false,
    this.pose = false,
    this.lighting = false,
  });

  final bool ready;
  final bool face;
  final bool eyes;
  final bool pose;
  final bool lighting;

  @override
  Widget build(BuildContext context) {
    Widget row(_QualityChip a, _QualityChip b) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: a),
          const SizedBox(width: 8),
          Expanded(child: b),
        ],
      ),
    );
    return Column(
      children: [
        row(
          _QualityChip('Face', ready || face, icon: Icons.face_outlined),
          _QualityChip(
            'Eyes',
            ready || eyes,
            icon: Icons.remove_red_eye_outlined,
          ),
        ),
        const SizedBox(height: 8),
        row(
          _QualityChip(
            'Head pose',
            ready || pose,
            icon: Icons.accessibility_new,
          ),
          _QualityChip(
            'Lighting',
            ready || lighting,
            icon: Icons.wb_sunny_outlined,
          ),
        ),
      ],
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip(this.label, this.ready, {required this.icon});
  final String label;
  final bool ready;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: ${ready ? 'good' : 'not yet'}',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ready ? _Palette.lightTeal : Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: ready ? _Palette.teal : _Palette.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          Icon(
            ready ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 18,
            color: ready ? _Palette.teal : _Palette.gridLine,
          ),
        ],
      ),
    ),
  );
}

/// Live count of natural blinks during calibration.
class _BlinkCounter extends StatelessWidget {
  const _BlinkCounter({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: '$count blinks counted',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.flare_outlined, size: 18, color: _Palette.primary),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Blinks counted',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _Palette.primary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}

// ── 2. Calibration complete page ─────────────────────────────────────────────
/// Shown when calibration finishes. Monitoring starts on its own after a
/// visible 5-second countdown (driver decision, 18 Nov 2026); the driver can
/// start at once or stay on this page.
class CalibrationCompletePage extends StatefulWidget {
  const CalibrationCompletePage({
    super.key,
    required this.onBack,
    required this.onStart,
    required this.result,
    this.autoStartSeconds = 5,
  });

  final VoidCallback onBack;
  final VoidCallback onStart;
  final CalibrationResult result;
  final int autoStartSeconds;

  @override
  State<CalibrationCompletePage> createState() =>
      _CalibrationCompletePageState();
}

class _CalibrationCompletePageState extends State<CalibrationCompletePage> {
  Timer? _timer;
  late int _remaining = widget.autoStartSeconds;

  bool get _counting => _timer != null;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    if (!mounted) return;
    if (_remaining <= 1) {
      _start();
      return;
    }
    setState(() => _remaining--);
  }

  void _stopCountdown() {
    _timer?.cancel();
    _timer = null;
  }

  void _start() {
    // If the model cannot load, the shell shows a message and this page
    // stays, with the Start button available.
    setState(_stopCountdown);
    widget.onStart();
  }

  @override
  void dispose() {
    _stopCountdown();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseline = widget.result.baseline;
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(
            title: 'Driver Calibration',
            onBack: () {
              _stopCountdown();
              widget.onBack();
            },
          ),
          Expanded(
            child: _FitScreen(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              children: [
                const _StepIndicator(current: 1),
                const Spacer(),
                const SizedBox(height: 16),
                const Center(
                  child: _ProgressRing(
                    progress: 1,
                    size: 120,
                    center: Icon(
                      Icons.check_rounded,
                      size: 56,
                      color: _Palette.teal,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Baseline ready',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.result.baseline.sampleCount == 0
                      ? 'Demo baseline: typical values, not measured from a face.'
                      : 'Alerts are now tuned to your normal face.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _Palette.muted, fontSize: 14),
                ),
                const SizedBox(height: 20),
                _BaselineGrid(
                  tiles: [
                    _BaselineTile(
                      icon: Icons.remove_red_eye_outlined,
                      value: baseline.averageEar.toStringAsFixed(3),
                      label: 'Eye openness',
                      detail: 'EAR',
                    ),
                    _BaselineTile(
                      icon: Icons.flare_outlined,
                      value: '${baseline.blinkCount}',
                      label: 'Blinks',
                      detail:
                          baseline.blinksPerMinute == null
                              ? 'during calibration'
                              : '${baseline.blinksPerMinute!.round()} per minute',
                    ),
                    _BaselineTile(
                      icon: Icons.swap_horiz,
                      value: '${baseline.averageYaw.toStringAsFixed(1)}°',
                      label: 'Head turn',
                      detail: 'yaw',
                    ),
                    _BaselineTile(
                      icon: Icons.swap_vert,
                      value: '${baseline.averagePitch.toStringAsFixed(1)}°',
                      label: 'Head tilt',
                      detail: 'pitch',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const _PrivacyStrip(
                  text:
                      'Kept in memory for this session only. Camera frames are not saved.',
                ),
                const Spacer(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
            child: Column(
              children: [
                _PrimaryButton(
                  label:
                      _counting
                          ? 'Starting monitoring in $_remaining s'
                          : 'Start Monitoring',
                  icon: Icons.arrow_forward,
                  onPressed: _start,
                ),
                if (_counting)
                  TextButton(
                    onPressed: () => setState(_stopCountdown),
                    child: const Text('Stay on this page'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Baseline tiles in rows of two.
class _BaselineGrid extends StatelessWidget {
  const _BaselineGrid({required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < tiles.length; i += 2) ...[
        if (i > 0) const SizedBox(height: 8),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: 8),
              Expanded(
                child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox(),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}

class _BaselineTile extends StatelessWidget {
  const _BaselineTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.detail,
  });

  final IconData icon;
  final String value, label, detail;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label ($detail): $value',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: _Palette.primary),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          Text(
            detail,
            style: const TextStyle(fontSize: 11, color: _Palette.muted),
          ),
        ],
      ),
    ),
  );
}

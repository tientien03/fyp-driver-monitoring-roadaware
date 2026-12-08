import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../app_route_observer.dart';
import '../features/camera.dart';
import '../features/demo_mode.dart';
import '../features/detection.dart';
import '../features/face_placement.dart';

// Live camera panel: preview, placement/detection overlays, demo driver.

// ── Panel ────────────────────────────────────────────────────────────────────
class LiveCameraPanel extends StatefulWidget {
  const LiveCameraPanel({
    super.key,
    this.service,
    this.autoStart = false,
    this.onPlacementChanged,
    this.showPlacementFeedback = true,
    this.compactSetup = false,
    this.enableBehaviourDetection = false,
    this.showCameraStatusText = true,
    this.onBehaviourDetectionChanged,
    this.onCameraStatusChanged,
    this.liveCalibrationSampling = false,
    this.fillAvailableSpace = false,
    this.overlay,
  });

  final CameraService? service;
  final bool autoStart;
  final ValueChanged<FacePlacementSnapshot>? onPlacementChanged;
  final bool showPlacementFeedback;
  final bool compactSetup;
  final bool enableBehaviourDetection;
  final bool showCameraStatusText;
  final ValueChanged<BehaviourDetectionSnapshot>? onBehaviourDetectionChanged;
  final ValueChanged<CameraPreviewStatus>? onCameraStatusChanged;
  final bool liveCalibrationSampling;

  /// Fills the parent's constraints (no card, no fixed aspect ratio) so a
  /// screen can lay out without scrolling. Status and retry buttons are drawn
  /// inside the camera area.
  final bool fillAvailableSpace;

  /// Drawn over the preview while the camera is ready: top-left in the
  /// monitoring layout, bottom-right in [compactSetup] (replacing the
  /// "Live front camera" label).
  final Widget? overlay;

  @override
  State<LiveCameraPanel> createState() => _LiveCameraPanelState();
}

class _LiveCameraPanelState extends State<LiveCameraPanel>
    with WidgetsBindingObserver, RouteAware {
  late final CameraPreviewController _controller;
  bool _routeVisible = true;
  bool _appResumed = true;
  CameraFeed? _autoStartedFeed;
  ValueListenable<FacePlacementSnapshot>? _placementSource;
  ValueListenable<BehaviourDetectionSnapshot>? _detectionSource;
  CameraPreviewStatus? _reportedCameraStatus;

  @override
  void initState() {
    super.initState();
    _appResumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _controller = CameraPreviewController(
      widget.service ?? DeviceCameraService(),
      enableBehaviourDetection: widget.enableBehaviourDetection,
    );
    if (!_appResumed) _controller.suspend();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _routeVisible && _appResumed) _controller.start();
      });
    }
  }

  void _preparePlacement(CameraFeed feed) {
    _placementSource?.removeListener(_reportPlacement);
    _placementSource = feed.placement;
    _placementSource!.addListener(_reportPlacement);
    _reportPlacement();
    if (widget.liveCalibrationSampling) {
      _setGuideState(feed, FaceCalibrationDisplayState.recording);
    }
  }

  void _reportPlacement() {
    final snapshot = _placementSource?.value;
    if (snapshot != null) widget.onPlacementChanged?.call(snapshot);
  }

  void _prepareDetection(CameraFeed feed) {
    _detectionSource?.removeListener(_reportDetections);
    final feed = _controller.feed;
    if (widget.liveCalibrationSampling && feed != null) {
      _setGuideState(feed, FaceCalibrationDisplayState.idle);
    }
    if (widget.enableBehaviourDetection && feed is BehaviourDetectionFeed) {
      _detectionSource = (feed as BehaviourDetectionFeed).behaviourDetections;
      _detectionSource!.addListener(_reportDetections);
      _reportDetections();
    } else {
      _detectionSource = null;
      widget.onBehaviourDetectionChanged?.call(
        BehaviourDetectionSnapshot.waiting,
      );
    }
  }

  void _reportDetections() {
    final snapshot = _detectionSource?.value;
    if (snapshot != null) widget.onBehaviourDetectionChanged?.call(snapshot);
  }

  void _setGuideState(CameraFeed feed, FaceCalibrationDisplayState state) {
    if (feed is FaceCalibrationFeed) {
      (feed as FaceCalibrationFeed).setCalibrationDisplayState(state);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    appRouteObserver.unsubscribe(this);
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  void _updateVisibility() {
    if (_routeVisible && _appResumed) {
      _controller.resume();
    } else {
      _controller.suspend();
    }
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _updateVisibility();
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    _updateVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A runtime permission dialog can temporarily make Android inactive.
    // Wait for paused/hidden before suspending a permission request.
    if (state == AppLifecycleState.inactive && _controller.busy) return;
    _appResumed = state == AppLifecycleState.resumed;
    _updateVisibility();
  }

  @override
  void dispose() {
    _placementSource?.removeListener(_reportPlacement);
    _detectionSource?.removeListener(_reportDetections);
    appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final status = _controller.status;
        if (_reportedCameraStatus != status) {
          _reportedCameraStatus = status;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onCameraStatusChanged?.call(status);
          });
        }
        final ready = status == CameraPreviewStatus.ready;
        final feed = _controller.feed;
        if (ready && feed != null && !identical(_autoStartedFeed, feed)) {
          _autoStartedFeed = feed;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && identical(_controller.feed, feed)) {
              _preparePlacement(feed);
              _prepareDetection(feed);
            }
          });
        }
        final message = switch (status) {
          CameraPreviewStatus.idle =>
            'Camera off. Start the front-camera preview to check your position.',
          CameraPreviewStatus.checking => 'Checking camera permission…',
          CameraPreviewStatus.starting => 'Starting the front camera…',
          CameraPreviewStatus.ready =>
            widget.enableBehaviourDetection
                ? 'Camera preview is on. Raw model detections appear below as frames are processed. No session or alerts are active.'
                : 'Camera on — live preview only. Monitoring is inactive.',
          CameraPreviewStatus.denied =>
            'Camera access denied. Tap Retry and allow camera access to see the preview.',
          CameraPreviewStatus.permanentlyDenied =>
            'Camera access denied. Allow Camera in app settings, then return here.',
          CameraPreviewStatus.restricted =>
            'Camera access is restricted by this device. Check device restrictions.',
          CameraPreviewStatus.unavailable =>
            'Front camera unavailable. Use an Android phone with a front camera.',
          CameraPreviewStatus.error =>
            'Camera could not run. Close other camera apps and tap Retry.',
          CameraPreviewStatus.paused =>
            'Camera paused while this screen is away. Monitoring is inactive.',
        };
        if (widget.compactSetup) {
          return _buildCompactSetup(status, ready, feed, message);
        }
        if (widget.fillAvailableSpace) {
          return _buildFill(status, ready, feed, message);
        }
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.showCameraStatusText || !ready) ...[
                  if (widget.showCameraStatusText)
                    Text(
                      'Camera access',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  if (widget.showCameraStatusText) const SizedBox(height: 8),
                  Semantics(liveRegion: true, child: Text(message)),
                  const SizedBox(height: 12),
                ],
                AspectRatio(
                  aspectRatio: 3 / 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: const Color(0xFF222D27),
                      child:
                          ready && _controller.feed != null
                              ? Center(child: _controller.feed!.buildPreview())
                              : Center(
                                child:
                                    _controller.busy
                                        ? const CircularProgressIndicator()
                                        : const Icon(
                                          Icons.videocam_off_outlined,
                                          size: 48,
                                          color: Colors.white70,
                                        ),
                              ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                if (widget.showPlacementFeedback &&
                    ready &&
                    _controller.feed != null)
                  ValueListenableBuilder<FacePlacementSnapshot>(
                    valueListenable: _controller.feed!.placement,
                    builder:
                        (context, placement, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Face positioning',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 6),
                            Semantics(
                              liveRegion: true,
                              child: Text(placement.guidance),
                            ),
                            if (placement.status == FacePlacementStatus.error)
                              TextButton(
                                onPressed: () => _controller.start(),
                                child: const Text('Retry camera'),
                              ),
                            const SizedBox(height: 12),
                          ],
                        ),
                  ),

                const SizedBox(height: 12),
                if (!ready)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed:
                            _controller.busy ? null : () => _controller.start(),
                        icon: const Icon(Icons.videocam_outlined),
                        label: Text(
                          status == CameraPreviewStatus.idle
                              ? 'Start camera preview'
                              : _controller.busy
                              ? 'Starting camera…'
                              : 'Retry camera',
                        ),
                      ),
                      if (status == CameraPreviewStatus.denied ||
                          status == CameraPreviewStatus.permanentlyDenied)
                        OutlinedButton(
                          onPressed: _controller.openSettings,
                          child: const Text('Open app settings'),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFill(
    CameraPreviewStatus status,
    bool ready,
    CameraFeed? feed,
    String message,
  ) => ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: ColoredBox(
      color: const Color(0xFF1E2A24),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!ready) _demoDriverLayer(ready, feed),
          if (ready && feed != null)
            Center(child: feed.buildPreview())
          else
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _controller.busy
                        ? const CircularProgressIndicator()
                        : const Icon(
                          Icons.videocam_off_outlined,
                          size: 44,
                          color: Colors.white70,
                        ),
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    if (!_controller.busy) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () => _controller.start(),
                            icon: const Icon(Icons.videocam_outlined),
                            label: Text(
                              status == CameraPreviewStatus.idle
                                  ? 'Start camera'
                                  : 'Retry camera',
                            ),
                          ),
                          if (status == CameraPreviewStatus.denied ||
                              status == CameraPreviewStatus.permanentlyDenied)
                            OutlinedButton(
                              onPressed: _controller.openSettings,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Open app settings'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (ready) _demoDriverLayer(ready, feed),
          if (kDebugMode && ready)
            Positioned(
              left: 2,
              bottom: 2,
              child: _HiddenLensFlip(onTap: _controller.flipLens),
            ),
          if (ready && widget.overlay != null)
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Align(
                alignment: Alignment.topLeft,
                child: widget.overlay!,
              ),
            ),
        ],
      ),
    ),
  );

  /// Emulator (VM) only: an illustrated driver shown while the camera is
  /// off or sees no face, so demos are not an empty frame. It is drawn, not
  /// detected, and is labelled as such.
  Widget _demoDriverLayer(bool ready, CameraFeed? feed) {
    final placement = ready ? feed?.placement : null;
    return Positioned.fill(
      child: ValueListenableBuilder<bool>(
        valueListenable: DemoMode.notifier,
        builder: (context, demo, _) {
          if (!demo) return const SizedBox.shrink();
          if (placement == null) return const DemoDriver();
          return ValueListenableBuilder<FacePlacementSnapshot>(
            valueListenable: placement,
            builder:
                (context, snapshot, _) =>
                    snapshot.status == FacePlacementStatus.visible
                        ? const SizedBox.shrink()
                        : const DemoDriver(),
          );
        },
      ),
    );
  }

  Widget _buildCompactStatusOverlay({
    required String title,
    required String detail,
    required bool complete,
  }) => Container(
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: const Color(0xF2FFFFFF),
      borderRadius: BorderRadius.circular(16),
    ),
    child:
        complete && title == 'Face in view'
            ? const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle, color: Color(0xFF12A98B), size: 16),
                SizedBox(width: 6),
                Text(
                  'Face in view',
                  style: TextStyle(
                    color: Color(0xFF12A98B),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            )
            : _CompactSetupStatus(
              title: title,
              detail: detail,
              complete: complete,
            ),
  );

  Widget _buildCompactSetup(
    CameraPreviewStatus status,
    bool ready,
    CameraFeed? feed,
    String cameraMessage,
  ) {
    final placement = feed?.placement;
    final fill = widget.fillAvailableSpace;
    final overlay = widget.overlay;
    final frame = ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: ColoredBox(
        color: const Color(0xFF1E2A24),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (ready && feed != null)
              // In fill mode the frame's shape varies with the screen,
              // so the preview keeps its own aspect ratio (letterboxed).
              fill ? Center(child: feed.buildPreview()) : feed.buildPreview()
            else
              const CustomPaint(painter: _IdleFaceGuidePainter()),
            _demoDriverLayer(ready, feed),
            if (_controller.busy)
              const Center(child: CircularProgressIndicator()),
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child:
                  ready && placement != null
                      ? ValueListenableBuilder<FacePlacementSnapshot>(
                        valueListenable: placement,
                        builder:
                            (
                              context,
                              snapshot,
                              _,
                            ) => _buildCompactStatusOverlay(
                              title: switch (snapshot.status) {
                                FacePlacementStatus.visible => 'Face in view',
                                FacePlacementStatus.off => 'Face analysis off',
                                _ when DemoMode.enabled => 'Demo face in view',
                                FacePlacementStatus.noFace =>
                                  'No face detected',
                                _ => 'Camera active',
                              },
                              detail:
                                  DemoMode.enabled &&
                                          snapshot.status !=
                                              FacePlacementStatus.visible
                                      ? 'Illustration, not a real detection.'
                                      : snapshot.guidance,
                              complete:
                                  snapshot.status ==
                                  FacePlacementStatus.visible,
                            ),
                      )
                      : _buildCompactStatusOverlay(
                        title:
                            !ready
                                ? (switch (status) {
                                  CameraPreviewStatus.idle => 'Camera preview',
                                  CameraPreviewStatus.denied ||
                                  CameraPreviewStatus.permanentlyDenied =>
                                    'Camera permission needed',
                                  CameraPreviewStatus.unavailable =>
                                    'Camera unavailable',
                                  _ => 'Starting camera',
                                })
                                : 'Camera active',
                        detail: cameraMessage,
                        complete: false,
                      ),
            ),
            if (kDebugMode && ready)
              Positioned(
                left: 4,
                bottom: 4,
                child: _HiddenLensFlip(onTap: _controller.flipLens),
              ),
            if (ready && overlay != null)
              Positioned(right: 12, bottom: 12, child: overlay)
            else
              Positioned(
                bottom: 16,
                left: 0,
                right: 0,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xDD111A15),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Text(
                        ready ? 'Live front camera' : 'Front camera off',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fill)
          Expanded(child: frame)
        else
          AspectRatio(aspectRatio: 0.9, child: frame),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!ready)
              OutlinedButton.icon(
                onPressed: _controller.busy ? null : () => _controller.start(),
                icon: const Icon(Icons.videocam_outlined),
                label: Text(
                  status == CameraPreviewStatus.idle
                      ? 'Start camera'
                      : _controller.busy
                      ? 'Starting camera…'
                      : 'Retry camera',
                ),
              ),
            if (status == CameraPreviewStatus.denied ||
                status == CameraPreviewStatus.permanentlyDenied)
              TextButton(
                onPressed: _controller.openSettings,
                child: const Text('Open app settings'),
              ),
          ],
        ),
      ],
    );
  }
}

// ── Small overlays ───────────────────────────────────────────────────────────
/// TESTING ONLY (debug builds): an almost invisible front/back camera
/// switch in the preview's bottom-left corner.
class _HiddenLensFlip extends StatelessWidget {
  const _HiddenLensFlip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Switch camera (testing)',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: const SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: Icon(Icons.cameraswitch, size: 14, color: Color(0x14FFFFFF)),
        ),
      ),
    ),
  );
}

class _CompactSetupStatus extends StatelessWidget {
  const _CompactSetupStatus({
    required this.title,
    required this.detail,
    required this.complete,
  });

  final String title;
  final String detail;
  final bool complete;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: const Color(0xFFE8ECEA),
          child: Icon(
            complete ? Icons.check : Icons.person_outline,
            color: const Color(0xFF56625C),
            size: 20,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: title == 'Camera active' ? 10 : null,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                style: const TextStyle(color: Color(0xFF6B7570), fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _IdleFaceGuidePainter extends CustomPainter {
  const _IdleFaceGuidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final oval =
        Path()..addOval(
          Rect.fromCenter(
            center: Offset(size.width / 2, size.height * .48),
            width: size.width * .48,
            height: size.height * .72,
          ),
        );
    final paint =
        Paint()
          ..color = const Color(0xFF8FD1A8)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
    for (final metric in oval.computeMetrics()) {
      for (double distance = 0; distance < metric.length; distance += 12) {
        canvas.drawPath(
          metric.extractPath(distance, (distance + 7).clamp(0, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ── Demo driver (Demo version only) ──────────────────────────────────────────
/// Illustrated stand-in driver for emulator demos. Not a real person, not a
/// detection: it never feeds the face analysis or the models.
class DemoDriver extends StatelessWidget {
  const DemoDriver({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Demo driver illustration. No real face is being analysed.',
    child: Stack(
      fit: StackFit.expand,
      children: [
        const CustomPaint(painter: _DemoDriverPainter()),
        Align(
          alignment: const Alignment(0, 0.62),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFE08A1E),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                'DEMO · illustration, not detected',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _DemoDriverPainter extends CustomPainter {
  const _DemoDriverPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final unit = (w < h ? w : h);
    final cx = w / 2;

    // Car interior.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF34463D), Color(0xFF1A241F)],
        ).createShader(Offset.zero & size),
    );
    // Seat back.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, h * 0.62),
          width: unit * 0.78,
          height: h * 0.75,
        ),
        Radius.circular(unit * 0.18),
      ),
      Paint()..color = const Color(0xFF263530),
    );
    // Shoulders and body.
    final body =
        Path()
          ..moveTo(cx - unit * 0.42, h)
          ..quadraticBezierTo(
            cx - unit * 0.42,
            h * 0.66,
            cx - unit * 0.12,
            h * 0.63,
          )
          ..lineTo(cx + unit * 0.12, h * 0.63)
          ..quadraticBezierTo(cx + unit * 0.42, h * 0.66, cx + unit * 0.42, h)
          ..close();
    canvas.drawPath(body, Paint()..color = const Color(0xFF3F6FB5));
    // Neck.
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(cx, h * 0.6),
        width: unit * 0.11,
        height: h * 0.08,
      ),
      Paint()..color = const Color(0xFFD9A47E),
    );
    // Head.
    final headCenter = Offset(cx, h * 0.42);
    final head = Rect.fromCenter(
      center: headCenter,
      width: unit * 0.3,
      height: unit * 0.38,
    );
    canvas.drawOval(head, Paint()..color = const Color(0xFFE8B992));
    // Hair.
    canvas.drawArc(
      head.inflate(unit * 0.01),
      3.3,
      2.8,
      true,
      Paint()..color = const Color(0xFF3A2A22),
    );
    // Eyes, brows and mouth.
    final feature = Paint()..color = const Color(0xFF2B2B2B);
    for (final side in [-1.0, 1.0]) {
      final eye = headCenter.translate(side * unit * 0.065, unit * 0.01);
      canvas.drawCircle(eye, unit * 0.014, feature);
      canvas.drawLine(
        eye.translate(-unit * 0.025, -unit * 0.035),
        eye.translate(unit * 0.025, -unit * 0.04),
        feature
          ..strokeWidth = unit * 0.008
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawArc(
      Rect.fromCenter(
        center: headCenter.translate(0, unit * 0.08),
        width: unit * 0.08,
        height: unit * 0.04,
      ),
      0.2,
      2.7,
      false,
      Paint()
        ..color = const Color(0xFF8A4B3A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * 0.01
        ..strokeCap = StrokeCap.round,
    );
    // Steering wheel rim at the bottom.
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(cx, h * 1.08),
        width: unit * 0.95,
        height: h * 0.45,
      ),
      3.5,
      2.42,
      false,
      Paint()
        ..color = const Color(0xFF121815)
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * 0.06
        ..strokeCap = StrokeCap.round,
    );
    // Face placement box around the drawn head, as the real overlay would.
    final faceBox = head.inflate(unit * 0.05);
    final box =
        Paint()
          ..color = const Color(0xFF12D6A8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = unit * 0.012
          ..strokeCap = StrokeCap.round;
    canvas.drawRRect(
      RRect.fromRectAndRadius(faceBox, Radius.circular(unit * 0.04)),
      Paint()
        ..color = const Color(0x5512D6A8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * 0.005,
    );
    final arm = faceBox.shortestSide * 0.22;
    for (final corner in [
      (faceBox.topLeft, 1.0, 1.0),
      (faceBox.topRight, -1.0, 1.0),
      (faceBox.bottomLeft, 1.0, -1.0),
      (faceBox.bottomRight, -1.0, -1.0),
    ]) {
      final (point, dx, dy) = corner;
      canvas
        ..drawLine(point, point.translate(dx * arm, 0), box)
        ..drawLine(point, point.translate(0, dy * arm), box);
    }
    final label = TextPainter(
      text: TextSpan(
        text: 'Face · demo',
        style: TextStyle(
          color: const Color(0xFF0B2A22),
          fontSize: (unit * 0.04).clamp(9.0, 13.0),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final tag = Rect.fromLTWH(
      faceBox.left,
      faceBox.top - label.height - 6,
      label.width + 10,
      label.height + 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(tag, const Radius.circular(4)),
      Paint()..color = const Color(0xFF12D6A8),
    );
    label.paint(canvas, tag.topLeft.translate(5, 2));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

part of '../app_shell.dart';

// Setup page (step 1 of 3): camera permission and placement tips.

/// Camera Setup & Privacy (step 1 of 3). Fits one screen: the camera fills
/// the space left by the permission row and the "Before you drive" grid.
class SetupPage extends StatefulWidget {
  const SetupPage({super.key, required this.onBack, required this.onContinue});
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  /// Below this height the camera gets a fixed size and the page scrolls.
  static const _minFixedHeight = 520.0;

  final _cameraKey = GlobalKey();
  CameraPreviewStatus _cameraStatus = CameraPreviewStatus.checking;

  @override
  Widget build(BuildContext context) {
    final camera = LiveCameraPanel(
      key: _cameraKey,
      compactSetup: true,
      autoStart: true,
      showPlacementFeedback: true,
      fillAvailableSpace: true,
      onCameraStatusChanged: (status) {
        if (mounted) setState(() => _cameraStatus = status);
      },
    );
    final below = <Widget>[
      const SizedBox(height: 8),
      _CameraPermissionRow(status: _cameraStatus),
      const SizedBox(height: 12),
      const _SectionHeading(
        title: 'Before you drive',
        trailing: 'WHILE PARKED',
      ),
      const SizedBox(height: 8),
      const _InstructionGrid(),
    ];
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(title: 'Camera Setup & Privacy', onBack: widget.onBack),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: _StepIndicator(current: 0),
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
          // Face analysis off (Settings): no calibration, straight to monitoring.
          _BottomAction(
            label:
                FaceAnalysisSetting.enabled
                    ? 'Continue to Calibration'
                    : 'Start Monitoring (model only)',
            onPressed: widget.onContinue,
          ),
        ],
      ),
    );
  }
}

/// Real camera permission state, taken from the live preview.
class _CameraPermissionRow extends StatelessWidget {
  const _CameraPermissionRow({required this.status});

  final CameraPreviewStatus status;

  @override
  Widget build(BuildContext context) {
    final (pill, color) = switch (status) {
      CameraPreviewStatus.ready => ('ALLOWED', _Palette.teal),
      CameraPreviewStatus.checking ||
      CameraPreviewStatus.starting ||
      CameraPreviewStatus.idle => ('CHECKING', _Palette.muted),
      CameraPreviewStatus.denied ||
      CameraPreviewStatus.permanentlyDenied => ('NOT ALLOWED', _Palette.amber),
      CameraPreviewStatus.paused => ('PAUSED', _Palette.muted),
      CameraPreviewStatus.restricted ||
      CameraPreviewStatus.unavailable ||
      CameraPreviewStatus.error => ('UNAVAILABLE', _Palette.critical),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(Icons.camera_alt_outlined, color: _Palette.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Camera permission',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                Text(
                  'Frames are processed on this phone only',
                  style: TextStyle(fontSize: 12, color: _Palette.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _StatusPill(text: pill, color: color, compact: true),
        ],
      ),
    );
  }
}

class _InstructionGrid extends StatelessWidget {
  const _InstructionGrid();

  static const _items = [
    (Icons.phone_android_rounded, 'Mount phone securely'),
    (Icons.face_rounded, 'Face fully visible'),
    (Icons.wb_sunny_rounded, 'Good lighting'),
    (Icons.directions_car_rounded, 'Camera faces the driver'),
  ];

  @override
  Widget build(BuildContext context) {
    Widget tile((IconData, String) item) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: _Palette.primaryTint,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(item.$1, color: _Palette.primary, size: 17),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.$2,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
    Widget row(int a) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: tile(_items[a])),
          const SizedBox(width: 8),
          Expanded(child: tile(_items[a + 1])),
        ],
      ),
    );
    return Column(children: [row(0), const SizedBox(height: 8), row(2)]);
  }
}

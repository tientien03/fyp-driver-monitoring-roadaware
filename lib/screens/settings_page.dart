part of '../app_shell.dart';

// Settings: alerts, detection model, speed test, AI tips, help, data export,
// demo version.

// ── Page ─────────────────────────────────────────────────────────────────────
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.alertSound,
    required this.vibration,
    required this.onAlertSoundChanged,
    required this.onVibrationChanged,
    required this.selectedModel,
    required this.modelStatus,
    required this.modelSwitching,
    required this.onModelChanged,
    this.onBack,
    this.onOpenHelp,
    this.runtimeDetail = '',
    this.benchmarkRunning = false,
    this.benchmarkResult,
    this.benchmarkError,
    this.benchmarkByModel = const {},
    this.onRunBenchmark,
    this.alertCapabilities,
    this.testAlertResult,
    this.onTestAlert,
    this.demoMode = false,
    this.onDemoModeChanged,
    this.faceAnalysis = true,
    this.onFaceAnalysisChanged,
    this.onLoadDemoData,
    this.onRemoveDemoData,
    this.onExportData,
  });
  final bool alertSound, vibration;
  final ValueChanged<bool> onAlertSoundChanged, onVibrationChanged;

  /// Behaviour model used for the next monitoring session.
  final BehaviourModelOption selectedModel;
  final String modelStatus;
  final bool modelSwitching;
  final ValueChanged<BehaviourModelOption> onModelChanged;

  /// Optional: Settings is a bottom tab, so the shell passes no back action.
  final VoidCallback? onBack;

  /// Opens the Help & Safety Guide.
  final VoidCallback? onOpenHelp;

  /// Runtime actually in use, e.g. "LiteRT · CPU".
  final String runtimeDetail;
  final bool benchmarkRunning;
  final InferencePerformanceSummary? benchmarkResult;
  final String? benchmarkError;

  /// Latest speed test of each model tested during this app run.
  final Map<String, InferencePerformanceSummary> benchmarkByModel;
  final VoidCallback? onRunBenchmark;

  /// Null until the device has been checked.
  final AlertCapabilities? alertCapabilities;
  final String? testAlertResult;
  final VoidCallback? onTestAlert;

  /// Demo version switch; the section is hidden when [onDemoModeChanged]
  /// is null.
  final bool demoMode;
  final ValueChanged<bool>? onDemoModeChanged;

  /// Face analysis (ML Kit) for the next session; hidden when the callback
  /// is null. Off = model only, no calibration.
  final bool faceAnalysis;
  final ValueChanged<bool>? onFaceAnalysisChanged;

  /// Demo version only: add or remove synthetic demo sessions. Each returns
  /// a status message to show.
  final Future<String> Function()? onLoadDemoData, onRemoveDemoData;

  /// Saves all sessions as CSV files where the driver chooses; returns a
  /// status message. The section is hidden when null.
  final Future<String> Function()? onExportData;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final caps = widget.alertCapabilities;
    final result = widget.testAlertResult;
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(title: 'Settings', onBack: widget.onBack),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                _SettingsSummary(
                  soundOn: widget.alertSound,
                  vibrationOn: widget.vibration,
                  modelStatus: widget.modelStatus,
                ),
                const SizedBox(height: 22),
                const _SettingsSection(title: 'Alerts', color: _Palette.amber),
                const SizedBox(height: 10),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _ToggleTile(
                          icon: Icons.volume_up_outlined,
                          offIcon: Icons.volume_off_outlined,
                          title: 'Sound',
                          subtitle:
                              caps?.soundAvailable == false
                                  ? 'Alarm volume is muted'
                                  : 'Warning tone',
                          warning: caps?.soundAvailable == false,
                          value: widget.alertSound,
                          onChanged: widget.onAlertSoundChanged,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _ToggleTile(
                          icon: Icons.vibration,
                          offIcon: Icons.mobile_off_outlined,
                          title: 'Vibration',
                          subtitle:
                              caps?.vibrationAvailable == false
                                  ? 'This device cannot vibrate'
                                  : 'With each alert',
                          warning: caps?.vibrationAvailable == false,
                          value: widget.vibration,
                          onChanged: widget.onVibrationChanged,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onTestAlert,
                      icon: const Icon(Icons.notifications_active_outlined),
                      label: const Text('Test alert'),
                    ),
                    const SizedBox(width: 10),
                    if (result != null)
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              result.startsWith('Played')
                                  ? Icons.check_circle
                                  : Icons.error_outline,
                              size: 16,
                              color:
                                  result.startsWith('Played')
                                      ? _Palette.teal
                                      : _Palette.amber,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                result,
                                style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      result.startsWith('Played')
                                          ? _Palette.ink
                                          : _Palette.amber,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                const _SettingsSection(
                  title: 'Detection model',
                  color: _Palette.primary,
                ),
                const SizedBox(height: 10),
                _DetectionModelCard(
                  selected: widget.selectedModel,
                  status: widget.modelStatus,
                  switching: widget.modelSwitching,
                  onChanged: widget.onModelChanged,
                  runtimeDetail: widget.runtimeDetail,
                  benchmarkRunning: widget.benchmarkRunning,
                  benchmarkResult: widget.benchmarkResult,
                  benchmarkError: widget.benchmarkError,
                  benchmarkByModel: widget.benchmarkByModel,
                  onRunBenchmark: widget.onRunBenchmark,
                ),
                if (widget.onFaceAnalysisChanged != null) ...[
                  const SizedBox(height: 10),
                  _ToggleTile(
                    icon: Icons.face_retouching_natural_outlined,
                    offIcon: Icons.face_retouching_off,
                    title: 'Face analysis (ML Kit)',
                    subtitle:
                        widget.faceAnalysis
                            ? 'On · calibration, eye and head checks'
                            : 'Off · model only, no calibration. Eye and head '
                                'results are not confirmed',
                    value: widget.faceAnalysis,
                    warning: !widget.faceAnalysis,
                    onChanged: widget.onFaceAnalysisChanged!,
                  ),
                ],
                const SizedBox(height: 22),
                const _SettingsSection(
                  title: 'AI tips',
                  color: Color(0xFF7C5CD6),
                ),
                const SizedBox(height: 10),
                const _OnDeviceAiPanel(),
                if (widget.onOpenHelp != null) ...[
                  const SizedBox(height: 22),
                  const _SettingsSection(
                    title: 'Help',
                    color: _Palette.primary,
                  ),
                  const SizedBox(height: 10),
                  _HelpGuideTile(onTap: widget.onOpenHelp!),
                ],
                if (widget.onExportData != null) ...[
                  const SizedBox(height: 22),
                  const _SettingsSection(
                    title: 'Your data',
                    color: _Palette.primary,
                  ),
                  const SizedBox(height: 10),
                  _ExportDataPanel(onExport: widget.onExportData!),
                ],
                if (widget.onDemoModeChanged != null) ...[
                  const SizedBox(height: 22),
                  const _SettingsSection(
                    title: 'Demo version',
                    color: Color(0xFFE08A1E),
                  ),
                  const SizedBox(height: 10),
                  _ToggleTile(
                    icon: Icons.slideshow_outlined,
                    offIcon: Icons.slideshow_outlined,
                    title: 'Demo version',
                    subtitle:
                        widget.demoMode
                            ? 'On · demo sessions and demo driver available'
                            : 'Off · normal app',
                    value: widget.demoMode,
                    warning: false,
                    onChanged: widget.onDemoModeChanged!,
                  ),
                  if (widget.demoMode &&
                      widget.onLoadDemoData != null &&
                      widget.onRemoveDemoData != null) ...[
                    const SizedBox(height: 10),
                    _DemoDataPanel(
                      onLoad: widget.onLoadDemoData!,
                      onRemove: widget.onRemoveDemoData!,
                    ),
                  ],
                ],
                const SizedBox(height: 18),
                const _PrivacyStrip(
                  text:
                      'Sessions and events are stored only on this phone. Camera frames are never saved or uploaded.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Working-status question ("Starting work?" / "Stopped working?"), in the
/// app's card style: icon badge, centred title and message, a small note
/// chip saying why it was asked, and two full-width buttons. Pops true for
/// [yesLabel], false for [noLabel].
class _RideHailingPrompt extends StatelessWidget {
  const _RideHailingPrompt({
    required this.note,
    this.message = 'Are you starting ride-hailing work now?',
    this.title = 'Starting work?',
    this.noLabel = 'Not Now',
    this.yesLabel = 'Start Working',
    this.icon = Icons.local_taxi_rounded,
  });

  final String note;
  final String message;
  final String title, noLabel, yesLabel;
  final IconData icon;

  bool get _simulated => note.startsWith('Simulated');

  @override
  Widget build(BuildContext context) {
    final noteText = _simulated ? note.replaceFirst('Simulated: ', '') : note;
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(
                color: _Palette.lightTeal,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: _Palette.teal),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: _Palette.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14.5,
                height: 1.4,
                color: _Palette.slate,
              ),
            ),
            if (noteText.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _simulated ? _Palette.lightAmber : _Palette.slateTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _simulated ? Icons.science_outlined : Icons.info_outline,
                      size: 16,
                      color: _simulated ? _Palette.amber : _Palette.muted,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (_simulated)
                              const TextSpan(
                                text: 'Simulated · ',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            TextSpan(text: noteText),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          color: _Palette.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _Palette.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(yesLabel),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFFF2F3F2),
                  foregroundColor: _Palette.slate,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(noLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Building blocks (section, summary, toggle) ───────────────────────────────
/// Section heading with a short coloured accent bar (icons live on the
/// cards, not here, to avoid showing the same icon twice).
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 4,
        height: 18,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 10),
      Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ],
  );
}

/// Dark "Your setup" card: an even 2×2 grid of name + status, with a
/// status dot (no icons; the cards below carry them).
class _SettingsSummary extends StatelessWidget {
  const _SettingsSummary({
    required this.soundOn,
    required this.vibrationOn,
    required this.modelStatus,
  });

  final bool soundOn, vibrationOn;
  final String modelStatus;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: BoxDecoration(
      color: _Palette.ink,
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('YOUR SETUP', style: _Styles.eyebrowLight),
        const SizedBox(height: 12),
        ValueListenableBuilder<LlmModelState>(
          valueListenable: OnDeviceLlm.instance.state,
          builder: (context, ai, _) {
            final aiStatus = switch (ai.status) {
              LlmModelStatus.ready => 'Ready',
              LlmModelStatus.downloading => 'Downloading',
              LlmModelStatus.installing => 'Installing',
              LlmModelStatus.checking => 'Checking',
              _ => 'Not installed',
            };
            Widget row(_SummaryCell a, _SummaryCell b) => Row(
              children: [
                Expanded(child: a),
                const SizedBox(width: 12),
                Expanded(child: b),
              ],
            );
            return Column(
              children: [
                row(
                  _SummaryCell(
                    name: 'Sound',
                    status: soundOn ? 'On' : 'Off',
                    on: soundOn,
                  ),
                  _SummaryCell(
                    name: 'Vibration',
                    status: vibrationOn ? 'On' : 'Off',
                    on: vibrationOn,
                  ),
                ),
                const SizedBox(height: 12),
                row(
                  _SummaryCell(
                    name: 'Model',
                    status: modelStatus,
                    on: modelStatus == 'Ready',
                  ),
                  _SummaryCell(
                    name: 'AI tips',
                    status: aiStatus,
                    on: ai.status == LlmModelStatus.ready,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _SummaryCell extends StatelessWidget {
  const _SummaryCell({
    required this.name,
    required this.status,
    required this.on,
  });

  final String name, status;
  final bool on;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$name: $status',
    excludeSemantics: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Icon(
            Icons.circle,
            size: 8,
            color: on ? _Palette.mint : Colors.white38,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                status,
                style: TextStyle(
                  color: on ? _Palette.mint : Colors.white60,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Large tap-anywhere toggle; turns green when on.
class _ToggleTile extends StatelessWidget {
  const _ToggleTile({
    required this.icon,
    required this.offIcon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.warning = false,
  });

  final IconData icon, offIcon;
  final String title, subtitle;
  final bool value, warning;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    label: '$title, $subtitle',
    excludeSemantics: true,
    child: Material(
      color: value ? _Palette.lightTeal : Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    value ? icon : offIcon,
                    size: 24,
                    color: value ? _Palette.teal : _Palette.muted,
                  ),
                  const Spacer(),
                  Switch(
                    value: value,
                    onChanged: onChanged,
                    activeThumbColor: _Palette.teal,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: warning ? _Palette.amber : _Palette.muted,
                  fontWeight: warning ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ── Detection model card ─────────────────────────────────────────────────────
/// Detection model: a model dropdown, its spec and load status, then the
/// speed test.
class _DetectionModelCard extends StatelessWidget {
  const _DetectionModelCard({
    required this.selected,
    required this.status,
    required this.switching,
    required this.onChanged,
    required this.runtimeDetail,
    required this.benchmarkRunning,
    required this.benchmarkResult,
    required this.benchmarkError,
    required this.benchmarkByModel,
    required this.onRunBenchmark,
  });

  final BehaviourModelOption selected;
  final String status;
  final bool switching;
  final ValueChanged<BehaviourModelOption> onChanged;
  final String runtimeDetail;
  final bool benchmarkRunning;
  final InferencePerformanceSummary? benchmarkResult;
  final String? benchmarkError;
  final Map<String, InferencePerformanceSummary> benchmarkByModel;
  final VoidCallback? onRunBenchmark;

  @override
  Widget build(BuildContext context) {
    final ready = status == 'Ready' && !switching;
    final unavailable = status == 'Unavailable' && !switching;
    final (pill, pillColor) =
        switching
            ? ('LOADING', _Palette.amber)
            : switch (status) {
              'Ready' => ('READY', _Palette.teal),
              'Unavailable' => ('UNAVAILABLE', _Palette.critical),
              _ => (status.toUpperCase(), _Palette.amber),
            };
    final detail =
        switching
            ? 'Loading ${selected.label}…'
            : runtimeDetail.isNotEmpty && (ready || unavailable)
            ? runtimeDetail
            : 'Not loaded yet';
    final canRun = ready && !benchmarkRunning && onRunBenchmark != null;
    final result =
        benchmarkResult?.modelId == selected.id ? benchmarkResult : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ModelDropdown(
            selected: selected,
            enabled: !switching && !benchmarkRunning,
            tested: benchmarkByModel,
            onChanged: onChanged,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StatusPill(text: pill, color: pillColor, compact: true),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: unavailable ? _Palette.critical : _Palette.muted,
                  ),
                ),
              ),
              if (switching)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _ModelSpecRow(modelId: selected.id),
          const SizedBox(height: 14),
          _SpeedTestPanel(
            selected: selected,
            running: benchmarkRunning,
            canRun: canRun,
            result: result,
            error: benchmarkError,
            byModel: benchmarkByModel,
            onRun: onRunBenchmark,
          ),
        ],
      ),
    );
  }
}

Color _quantColor(String quantisation) => switch (quantisation) {
  'INT8' => _Palette.teal,
  'FP32' => _Palette.amber,
  _ => _Palette.primary,
};

/// Small coloured precision badge, e.g. "W8A32".
class _QuantBadge extends StatelessWidget {
  const _QuantBadge(this.quantisation, {this.dark = false});

  final String quantisation;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final color = _quantColor(quantisation);
    return Container(
      width: 54,
      padding: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? .28 : .13),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        quantisation,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: dark ? Colors.white : color,
          letterSpacing: .3,
        ),
      ),
    );
  }
}

/// Model picker: precision badge, input size and file size per model.
class _ModelDropdown extends StatelessWidget {
  const _ModelDropdown({
    required this.selected,
    required this.enabled,
    required this.tested,
    required this.onChanged,
  });

  final BehaviourModelOption selected;
  final bool enabled;
  final Map<String, InferencePerformanceSummary> tested;
  final ValueChanged<BehaviourModelOption> onChanged;

  Widget _row(BehaviourModelOption option, {required bool inMenu}) {
    final result = tested[option.id];
    return Row(
      children: [
        _QuantBadge(option.quantisation),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${option.architecture} · ${option.inputSize} px',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _Palette.ink,
            ),
          ),
        ),
        if (inMenu && option == BehaviourModelOption.defaultOption) ...[
          const Text(
            'Default',
            style: TextStyle(fontSize: 11, color: _Palette.primary),
          ),
          const SizedBox(width: 8),
        ],
        Text(
          inMenu && result != null ? _ms(result.meanMs) : option.description,
          style: TextStyle(
            fontSize: 12,
            color: inMenu && result != null ? _Palette.teal : _Palette.muted,
            fontWeight:
                inMenu && result != null ? FontWeight.w700 : FontWeight.w400,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Detection model: ${selected.label}',
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
      decoration: BoxDecoration(
        color: _Palette.slateTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: DropdownButtonHideUnderline(
          child: DropdownButton<BehaviourModelOption>(
            value: selected,
            isExpanded: true,
            borderRadius: BorderRadius.circular(14),
            icon: const Icon(Icons.expand_more, color: _Palette.primary),
            selectedItemBuilder:
                (context) => [
                  for (final option in BehaviourModelOption.values)
                    _row(option, inMenu: false),
                ],
            items: [
              for (final option in BehaviourModelOption.values)
                DropdownMenuItem(
                  value: option,
                  child: _row(option, inMenu: true),
                ),
            ],
            onChanged:
                enabled
                    ? (option) {
                      if (option != null) onChanged(option);
                    }
                    : null,
          ),
        ),
      ),
    ),
  );
}

// ── Speed test (gauge + model race) ──────────────────────────────────────────
/// Dark speed-test panel: an FPS gauge, three timings and a comparison of
/// every model tested during this app run.
class _SpeedTestPanel extends StatelessWidget {
  const _SpeedTestPanel({
    required this.selected,
    required this.running,
    required this.canRun,
    required this.result,
    required this.error,
    required this.byModel,
    required this.onRun,
  });

  final BehaviourModelOption selected;
  final bool running, canRun;
  final InferencePerformanceSummary? result;
  final String? error;
  final Map<String, InferencePerformanceSummary> byModel;
  final VoidCallback? onRun;

  @override
  Widget build(BuildContext context) {
    final summary = result;
    // The app sends the model about one frame per second while monitoring,
    // so model FPS divided by 1 is how much spare speed there is.
    final headroom = summary?.inferenceFps;
    String times(double v) =>
        v >= 10 ? v.round().toString() : v.toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: _Palette.ink,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.speed, color: _Palette.mint, size: 18),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('SPEED TEST', style: _Styles.eyebrowLight),
              ),
              FilledButton.icon(
                onPressed: canRun ? onRun : null,
                style: FilledButton.styleFrom(
                  backgroundColor: _Palette.mint,
                  foregroundColor: _Palette.ink,
                  disabledBackgroundColor: Colors.white12,
                  disabledForegroundColor: Colors.white38,
                  visualDensity: VisualDensity.compact,
                ),
                icon: Icon(
                  summary == null ? Icons.play_arrow_rounded : Icons.replay,
                  size: 18,
                ),
                label: Text(
                  running
                      ? 'Testing…'
                      : summary == null
                      ? 'Run test'
                      : 'Run again',
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Center(
            child: _SpeedGauge(fps: summary?.inferenceFps, running: running),
          ),
          if (error != null)
            Text(
              error!,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFF8A80)),
            )
          else if (summary == null && !running)
            const Center(
              child: Text(
                '${ModelBenchmark.defaultRuns} timed runs on a blank grey '
                'test frame. No camera image is used.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ),
          if (summary != null && headroom != null) ...[
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: (headroom >= 1 ? _Palette.mint : _Palette.amber)
                      .withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  headroom >= 1
                      ? '⚡ ${times(headroom)}× faster than monitoring needs'
                      : 'Slower than one frame per second',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: headroom >= 1 ? _Palette.mint : _Palette.amber,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _DarkStat(label: 'Average', value: _ms(summary.meanMs)),
                const SizedBox(width: 8),
                _DarkStat(label: 'Slowest 5%', value: _ms(summary.p95Ms)),
                const SizedBox(width: 8),
                _DarkStat(label: 'Fastest', value: _ms(summary.minMs)),
              ],
            ),
          ],
          if (byModel.isNotEmpty) ...[
            const SizedBox(height: 14),
            _ModelRace(byModel: byModel, selectedId: selected.id),
          ],
        ],
      ),
    );
  }
}

class _DarkStat extends StatelessWidget {
  const _DarkStat({required this.label, required this.value});

  final String label, value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Semicircle gauge of model FPS (0–[maxFps]); sweeps while a test runs.
class _SpeedGauge extends StatefulWidget {
  const _SpeedGauge({required this.fps, required this.running});

  final double? fps;
  final bool running;

  static const maxFps = 60.0;

  @override
  State<_SpeedGauge> createState() => _SpeedGaugeState();
}

class _SpeedGaugeState extends State<_SpeedGauge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.running) _sweep.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_SpeedGauge old) {
    super.didUpdateWidget(old);
    if (widget.running && !_sweep.isAnimating) {
      _sweep.repeat(reverse: true);
    } else if (!widget.running && _sweep.isAnimating) {
      _sweep.stop();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fps = widget.fps;
    final target =
        fps == null ? 0.0 : (fps / _SpeedGauge.maxFps).clamp(0.0, 1.0);
    return Semantics(
      label:
          widget.running
              ? 'Speed test running'
              : fps == null
              ? 'Speed test not run'
              : 'Model speed ${fps.toStringAsFixed(1)} frames per second',
      excludeSemantics: true,
      child: SizedBox(
        width: 220,
        height: 128,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: target),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutBack,
          builder:
              (context, value, _) => AnimatedBuilder(
                animation: _sweep,
                builder:
                    (context, _) => CustomPaint(
                      painter: _GaugePainter(
                        value:
                            widget.running
                                ? Curves.easeInOut.transform(_sweep.value)
                                : value,
                        running: widget.running,
                      ),
                      child: Align(
                        alignment: const Alignment(0, .78),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.running
                                  ? '…'
                                  : fps == null
                                  ? '--'
                                  : fps.toStringAsFixed(1),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                height: 1,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.running ? 'testing' : 'model FPS',
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ),
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  const _GaugePainter({required this.value, required this.running});

  /// 0–1 along the arc.
  final double value;
  final bool running;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 12.0;
    final radius = math.min(size.width / 2, size.height) - stroke;
    final center = Offset(size.width / 2, size.height - 6);
    final rect = Rect.fromCircle(center: center, radius: radius);
    final track =
        Paint()
          ..color = Colors.white.withValues(alpha: .1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, track);

    final v = value.clamp(0.0, 1.0);
    if (v > 0.001) {
      final fill =
          Paint()
            ..shader = const SweepGradient(
              startAngle: math.pi,
              endAngle: math.pi * 2,
              colors: [_Palette.amber, _Palette.mint, _Palette.teal],
            ).createShader(rect)
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeCap = StrokeCap.round;
      if (running) fill.color = fill.color.withValues(alpha: .6);
      canvas.drawArc(rect, math.pi, math.pi * v, false, fill);
    }

    // Ticks every 15 FPS with labels.
    final tick =
        Paint()
          ..color = Colors.white38
          ..strokeWidth = 2;
    for (var i = 0; i <= 4; i++) {
      final a = math.pi + math.pi * i / 4;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        center + dir * (radius - stroke - 2),
        center + dir * (radius - stroke - 8),
        tick,
      );
      final label = TextPainter(
        text: TextSpan(
          text: '${(_SpeedGauge.maxFps * i / 4).round()}',
          style: const TextStyle(color: Colors.white38, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pos = center + dir * (radius - stroke - 18);
      label.paint(canvas, pos - Offset(label.width / 2, label.height / 2));
    }

    // Needle dot at the current value.
    final a = math.pi + math.pi * v;
    final tip = center + Offset(math.cos(a), math.sin(a)) * radius;
    canvas.drawCircle(tip, 8, Paint()..color = Colors.white);
    canvas.drawCircle(tip, 4, Paint()..color = _Palette.ink);
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.value != value || old.running != running;
}

/// Bars for every model tested this app run, fastest first.
class _ModelRace extends StatelessWidget {
  const _ModelRace({required this.byModel, required this.selectedId});

  final Map<String, InferencePerformanceSummary> byModel;
  final String selectedId;

  @override
  Widget build(BuildContext context) {
    final ranked =
        byModel.values.toList()..sort((a, b) => a.meanMs.compareTo(b.meanMs));
    final slowest = ranked.last.meanMs <= 0 ? 1.0 : ranked.last.meanMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('COMPARE MODELS', style: _Styles.eyebrowLight),
        const SizedBox(height: 4),
        const Text(
          'Average time per frame · shorter is faster',
          style: TextStyle(fontSize: 11, color: Colors.white54),
        ),
        for (final (i, m) in ranked.indexed) ...[
          const SizedBox(height: 8),
          _RaceRow(
            summary: m,
            fraction: m.meanMs / slowest,
            fastest: i == 0 && ranked.length > 1,
            current: m.modelId == selectedId,
          ),
        ],
        if (ranked.length == 1) ...[
          const SizedBox(height: 8),
          const Text(
            'Pick another model above and run the test to compare.',
            style: TextStyle(fontSize: 11, color: Colors.white54),
          ),
        ],
      ],
    );
  }
}

class _RaceRow extends StatelessWidget {
  const _RaceRow({
    required this.summary,
    required this.fraction,
    required this.fastest,
    required this.current,
  });

  final InferencePerformanceSummary summary;
  final double fraction;
  final bool fastest, current;

  @override
  Widget build(BuildContext context) {
    final option = BehaviourModelOption.tryFromId(summary.modelId);
    final color =
        option == null ? Colors.white54 : _quantColor(option.quantisation);
    return Row(
      children: [
        SizedBox(
          width: 104,
          child: Row(
            children: [
              if (option != null)
                _QuantBadge(option.quantisation, dark: true)
              else
                const SizedBox(width: 54),
              const SizedBox(width: 6),
              Text(
                option == null ? '?' : '${option.inputSize}',
                style: TextStyle(
                  color: current ? Colors.white : Colors.white70,
                  fontSize: 12,
                  fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: fraction.clamp(0.04, 1.0)),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder:
                (context, v, _) => Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: v,
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: current ? 1 : .55),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 66,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (fastest)
                const Padding(
                  padding: EdgeInsets.only(right: 3),
                  child: Text('🏆', style: TextStyle(fontSize: 11)),
                ),
              Flexible(
                child: Text(
                  _ms(summary.meanMs),
                  maxLines: 1,
                  style: TextStyle(
                    color: current ? Colors.white : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── On-device AI tips ────────────────────────────────────────────────────────
/// Download / remove the on-device model used for AI driving tips.
class _OnDeviceAiPanel extends StatefulWidget {
  const _OnDeviceAiPanel();

  @override
  State<_OnDeviceAiPanel> createState() => _OnDeviceAiPanelState();
}

class _OnDeviceAiPanelState extends State<_OnDeviceAiPanel> {
  final OnDeviceLlm _llm = OnDeviceLlm.instance;

  @override
  void initState() {
    super.initState();
    _llm.refresh();
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Remove on-device AI?'),
            content: const Text(
              'This frees about ${OnDeviceLlm.downloadSizeLabel}. AI tips '
              'will be unavailable until you download the model again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove'),
              ),
            ],
          ),
    );
    if (confirmed == true) await _llm.delete();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<LlmModelState>(
    valueListenable: _llm.state,
    builder: (context, state, _) {
      final (status, color) = switch (state.status) {
        LlmModelStatus.ready => (
          _llm.bundled
              ? 'Pre-installed · works offline'
              : 'Ready · works offline',
          _Palette.teal,
        ),
        LlmModelStatus.installing => (
          state.message ?? 'Installing the built-in AI model…',
          _Palette.amber,
        ),
        LlmModelStatus.downloading => (
          state.message ??
              'Downloading ${((state.progress ?? 0) * 100).round()}% '
                  'of ${OnDeviceLlm.downloadSizeLabel}',
          _Palette.amber,
        ),
        LlmModelStatus.notDownloaded => ('Not downloaded', _Palette.muted),
        LlmModelStatus.unsupported => (
          state.message ?? 'Not supported on this device',
          _Palette.critical,
        ),
        LlmModelStatus.error => (
          state.message ?? 'Could not check the model',
          _Palette.critical,
        ),
        LlmModelStatus.checking => ('Checking…', _Palette.muted),
      };
      final pill = switch (state.status) {
        LlmModelStatus.ready => 'READY',
        LlmModelStatus.downloading => 'DOWNLOADING',
        LlmModelStatus.installing => 'INSTALLING',
        LlmModelStatus.notDownloaded => 'NOT DOWNLOADED',
        LlmModelStatus.unsupported => 'UNSUPPORTED',
        LlmModelStatus.error => 'ERROR',
        LlmModelStatus.checking => 'CHECKING',
      };
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFF7C5CD6).withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Icon(
                    Icons.auto_awesome,
                    color: Color(0xFF7C5CD6),
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    OnDeviceLlm.modelName,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                _StatusPill(text: pill, color: color, compact: true),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Writes the AI tips on Session Summary. Runs entirely on this '
              'phone: no account, no server, nothing uploaded.',
              style: TextStyle(
                fontSize: 12,
                color: _Palette.muted,
                height: 1.35,
              ),
            ),
            if (state.status == LlmModelStatus.downloading ||
                state.status == LlmModelStatus.installing ||
                (state.status == LlmModelStatus.ready && _llm.bundled) ||
                state.status == LlmModelStatus.unsupported ||
                state.status == LlmModelStatus.error) ...[
              const SizedBox(height: 8),
              Text(status, style: TextStyle(fontSize: 13, color: color)),
            ],
            if (state.status == LlmModelStatus.downloading ||
                state.status == LlmModelStatus.installing) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: state.progress, minHeight: 6),
            ],
            if (state.status == LlmModelStatus.notDownloaded &&
                state.message != null) ...[
              const SizedBox(height: 6),
              Text(
                state.message!,
                style: const TextStyle(fontSize: 12, color: _Palette.amber),
              ),
            ],
            if (switch (state.status) {
                  LlmModelStatus.notDownloaded => FilledButton.icon(
                    onPressed: _llm.download,
                    icon: const Icon(Icons.download),
                    label: const Text(
                      'Download model (${OnDeviceLlm.downloadSizeLabel})',
                    ),
                  ),
                  LlmModelStatus.downloading => OutlinedButton.icon(
                    onPressed: _llm.cancelDownload,
                    icon: const Icon(Icons.close),
                    label: const Text('Cancel download'),
                  ),
                  // Packaged in the app: removing would only copy it back, so
                  // no button (and no empty space where it would be).
                  LlmModelStatus.ready when _llm.bundled => null,
                  LlmModelStatus.ready => OutlinedButton.icon(
                    onPressed: _confirmDelete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove model'),
                  ),
                  _ => null,
                }
                case final Widget button) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, height: 46, child: button),
            ],
            if (state.status == LlmModelStatus.notDownloaded) ...[
              const SizedBox(height: 6),
              const Text(
                'One-time download from Hugging Face. Use Wi-Fi if you '
                'have limited mobile data.',
                style: TextStyle(fontSize: 12, color: _Palette.muted),
              ),
            ],
          ],
        ),
      );
    },
  );
}

// ── Demo data ────────────────────────────────────────────────────────────────
/// Emulator-only panel that adds or removes synthetic demo sessions.
class _DemoDataPanel extends StatefulWidget {
  const _DemoDataPanel({required this.onLoad, required this.onRemove});

  final Future<String> Function() onLoad, onRemove;

  @override
  State<_DemoDataPanel> createState() => _DemoDataPanelState();
}

class _DemoDataPanelState extends State<_DemoDataPanel> {
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<String> Function() action) async {
    setState(() => _busy = true);
    String message;
    try {
      message = await action();
    } catch (error) {
      message = 'Demo data could not be changed: $error';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '25 made-up sessions over the last four weeks, scored with the '
          'real scoring rules. They are labelled "Demo session" and can be '
          'removed without touching real sessions.',
          style: TextStyle(fontSize: 12, color: _Palette.muted),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _run(widget.onLoad),
                icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                label: const Text('Load demo'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(widget.onRemove),
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('Remove demo'),
              ),
            ),
          ],
        ),
        if (_busy || _message != null) ...[
          const SizedBox(height: 10),
          Text(
            _busy ? 'Working…' : _message!,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    ),
  );
}

/// Settings entry for the offline Help & Safety Guide.
// ── Export my data ──────────────────────────────────────────────────────────
class _ExportDataPanel extends StatefulWidget {
  const _ExportDataPanel({required this.onExport});

  final Future<String> Function() onExport;

  @override
  State<_ExportDataPanel> createState() => _ExportDataPanelState();
}

class _ExportDataPanelState extends State<_ExportDataPanel> {
  bool _busy = false;
  String? _message;

  Future<void> _export() async {
    setState(() => _busy = true);
    String message;
    try {
      message = await widget.onExport();
    } catch (error) {
      message = 'Export failed: $error';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Save all sessions, events, minute scores and warnings '
          'as CSV files in one .zip. You choose where it is saved. No camera '
          'images are included, and nothing is uploaded.',
          style: TextStyle(fontSize: 12, color: _Palette.muted),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.file_download_outlined, size: 18),
            label: const Text('Export my data (CSV)'),
          ),
        ),
        if (_busy || _message != null) ...[
          const SizedBox(height: 10),
          Text(
            _busy ? 'Preparing files…' : _message!,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    ),
  );
}

// ── Help guide tile ──────────────────────────────────────────────────────────
class _HelpGuideTile extends StatelessWidget {
  const _HelpGuideTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            _IconTile(icon: Icons.menu_book_outlined, size: 42),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Help & Safety Guide',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'How the score, alerts and checks work · works offline',
                    style: TextStyle(fontSize: 12, color: _Palette.muted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: _Palette.muted),
          ],
        ),
      ),
    ),
  );
}

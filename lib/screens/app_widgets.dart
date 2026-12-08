part of '../app_shell.dart';

// Shared UI pieces used by every page.

// ── Theme tokens ─────────────────────────────────────────────────────────────
class _Palette {
  static const bg = Color(0xFFF2F4F3),
      ink = Color(0xFF1E2A24),
      primary = Color(0xFF1E8A4F),
      primarySoft = Color(0xFFA5D9B9),
      teal = Color(0xFF12A98B),
      mint = Color(0xFF7FE0A8),
      slate = Color(0xFF5D6B66),
      amber = Color(0xFFE89024),
      critical = Color(0xFFC83D4B),
      muted = Color(0xFF6B7570),
      primaryTint = Color(0xFFE5F3EA),
      lightTeal = Color(0xFFE3F6F1),
      slateTint = Color(0xFFEDF0EE),
      lightAmber = Color(0xFFFFF2DF),
      lowRisk = Color(0xFF1E8A4F),
      highRisk = Color(0xFFC83D4B),
      fatigueSeries = Color(0xFFEB6834),
      distractionSeries = Color(0xFF2864F0),
      gridLine = Color(0xFFE4E9E6);
}

class _Styles {
  static const eyebrow = TextStyle(
    color: _Palette.muted,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: .65,
  );
  static const eyebrowLight = TextStyle(
    color: Color(0xFFB5C7BC),
    fontSize: 12,
    fontWeight: FontWeight.w600,
    letterSpacing: .8,
  );
}

// ── Page layout ──────────────────────────────────────────────────────────────
class _PageSurface extends StatelessWidget {
  const _PageSurface({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: _Palette.bg, child: SafeArea(child: child));
}

/// Lays [children] out to fill one screen: [Spacer]/[Expanded] children
/// stretch to the available height, and the page scrolls only when the
/// content is taller than the screen (small phones, large fonts).
class _FitScreen extends StatelessWidget {
  const _FitScreen({required this.children, this.padding = EdgeInsets.zero});

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder:
        (context, constraints) => SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, constraints.maxHeight - padding.vertical),
            ),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title, this.onBack});
  final String title;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
    child: SizedBox(
      height: 48,
      child: Row(
        children: [
          if (onBack != null) ...[
            _IconButton(
              icon: Icons.arrow_back_rounded,
              onTap: onBack!,
              label: 'Back',
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _Palette.ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.trailing});
  final String title;
  final String? trailing;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
        ),
      ),
      if (trailing != null) Text(trailing!, style: _Styles.eyebrow),
    ],
  );
}

// ── Buttons, pills & tiles ───────────────────────────────────────────────────
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.inverse = false,
  });
  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
  final bool inverse;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 58,
    width: double.infinity,
    child: FilledButton.icon(
      onPressed: onPressed,
      icon: icon == null ? const SizedBox.shrink() : Icon(icon),
      label: Text(
        label,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: inverse ? Colors.white : _Palette.primary,
        foregroundColor: inverse ? _Palette.ink : Colors.white,
        side: inverse ? const BorderSide(color: Color(0xFFE1E6E3)) : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
  );
}

class _BottomAction extends StatelessWidget {
  const _BottomAction({
    required this.label,
    required this.onPressed,
    this.icon = Icons.arrow_forward,
  });
  final String label;
  final VoidCallback onPressed;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
    child: _PrimaryButton(label: label, icon: icon, onPressed: onPressed),
  );
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.icon,
    required this.onTap,
    required this.label,
  });
  final IconData icon;
  final VoidCallback onTap;
  final String label;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE1E6E3)),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: _Palette.ink, size: 22),
        ),
      ),
    ),
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.text,
    required this.color,
    this.pale = false,
    this.dark = false,
    this.compact = false,
  });
  final String text;
  final Color color;
  final bool pale, dark;

  /// Smaller text and padding, for dense lists such as History rows.
  final bool compact;
  @override
  Widget build(BuildContext context) => Container(
    padding:
        compact
            ? const EdgeInsets.symmetric(horizontal: 7, vertical: 4)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color:
          dark
              ? const Color(0xDD1A241F)
              : pale
              ? color.withValues(alpha: .10)
              : color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: dark ? color : color,
        fontSize: compact ? 10 : 12,
        fontWeight: FontWeight.w800,
        letterSpacing: compact ? .2 : .35,
      ),
    ),
  );
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, this.size = 46}) : dark = false;
  final IconData icon;
  final double size;
  final bool dark;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: dark ? _Palette.ink : _Palette.primaryTint,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Icon(
      icon,
      color: dark ? Colors.white : _Palette.primary,
      size: size * .46,
    ),
  );
}

class _PrivacyStrip extends StatelessWidget {
  const _PrivacyStrip({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF2ED),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      children: [
        const Icon(Icons.lock_outline, color: Color(0xFF56705F)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Color(0xFF3F5B49),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Setup → Calibrate → Monitor progress for the start-of-session flow.
class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.current});

  /// 0 = Setup, 1 = Calibrate, 2 = Monitor.
  final int current;

  static const _labels = ['Setup', 'Calibrate', 'Monitor'];

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${current + 1} of 3: ${_labels[current]}',
    excludeSemantics: true,
    child: Row(
      children: [
        for (var i = 0; i < _labels.length; i++) ...[
          if (i > 0)
            Expanded(
              child: Container(
                height: 2,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: i <= current ? _Palette.primary : _Palette.gridLine,
              ),
            ),
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: i <= current ? _Palette.primary : Colors.white,
              shape: BoxShape.circle,
              border: Border.all(
                color: i <= current ? _Palette.primary : _Palette.gridLine,
                width: 2,
              ),
            ),
            child:
                i < current
                    ? const Icon(Icons.check, size: 13, color: Colors.white)
                    : Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: i <= current ? Colors.white : _Palette.muted,
                      ),
                    ),
          ),
          const SizedBox(width: 5),
          Text(
            _labels[i],
            style: TextStyle(
              fontSize: 12,
              fontWeight: i == current ? FontWeight.w800 : FontWeight.w500,
              color: i <= current ? _Palette.ink : _Palette.muted,
            ),
          ),
        ],
      ],
    ),
  );
}

// ── Bottom tab bar ───────────────────────────────────────────────────────────
/// The three top-level destinations that share the bottom tab bar.
enum AppTab { home, history, settings }

/// Floating bottom tab bar shown on Home, History and Settings only.
/// Session, calibration and trip pages stay full-screen without it.
class AppTabBar extends StatelessWidget {
  const AppTabBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });
  final AppTab selected;
  final ValueChanged<AppTab> onSelected;

  static const _items = [
    (AppTab.home, 'Home', Icons.home_outlined, Icons.home_rounded),
    (AppTab.history, 'History', Icons.insights_outlined, Icons.insights),
    (AppTab.settings, 'Settings', Icons.settings_outlined, Icons.settings),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE1E6E3)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F1E2A24),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          for (final (tab, label, icon, activeIcon) in _items)
            Expanded(
              child: _AppTabButton(
                label: label,
                icon: tab == selected ? activeIcon : icon,
                selected: tab == selected,
                onTap: () => onSelected(tab),
              ),
            ),
        ],
      ),
    ),
  );
}

class _AppTabButton extends StatelessWidget {
  const _AppTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? _Palette.primary : _Palette.muted;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
            decoration: BoxDecoration(
              color: selected ? _Palette.primaryTint : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Camera drawings ──────────────────────────────────────────────────────────
class _CameraPainter extends CustomPainter {
  const _CameraPainter({required this.faceMesh});
  final bool faceMesh;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2C3A33), Color(0xFF1A241F)],
        ).createShader(rect),
    );
    final grid =
        Paint()
          ..color = Colors.white.withValues(alpha: .045)
          ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 54) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 54) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final cx = size.width / 2;
    final frame = Rect.fromCenter(
      center: Offset(cx, size.height * .53),
      width: size.width * .43,
      height: size.height * .70,
    );
    final corner =
        Paint()
          ..color = _Palette.mint
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
    const len = 26.0;
    canvas.drawLine(
      frame.topLeft,
      frame.topLeft + const Offset(len, 0),
      corner,
    );
    canvas.drawLine(
      frame.topLeft,
      frame.topLeft + const Offset(0, len),
      corner,
    );
    canvas.drawLine(
      frame.topRight,
      frame.topRight + const Offset(-len, 0),
      corner,
    );
    canvas.drawLine(
      frame.topRight,
      frame.topRight + const Offset(0, len),
      corner,
    );
    canvas.drawLine(
      frame.bottomLeft,
      frame.bottomLeft + const Offset(len, 0),
      corner,
    );
    canvas.drawLine(
      frame.bottomLeft,
      frame.bottomLeft + const Offset(0, -len),
      corner,
    );
    canvas.drawLine(
      frame.bottomRight,
      frame.bottomRight + const Offset(-len, 0),
      corner,
    );
    canvas.drawLine(
      frame.bottomRight,
      frame.bottomRight + const Offset(0, -len),
      corner,
    );
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, size.height * .79),
        width: size.width * .39,
        height: size.height * .50,
      ),
      Radius.circular(size.width * .2),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xFF64726B));
    final face = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, size.height * .48),
        width: size.width * .25,
        height: size.height * .43,
      ),
      Radius.circular(size.width * .12),
    );
    canvas.drawRRect(face, Paint()..color = const Color(0xFFB0BCB5));
    final features =
        Paint()
          ..color = const Color(0xFF3A4741)
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx - size.width * .045, size.height * .47),
      Offset(cx - size.width * .025, size.height * .47),
      features,
    );
    canvas.drawLine(
      Offset(cx + size.width * .025, size.height * .47),
      Offset(cx + size.width * .045, size.height * .47),
      features,
    );
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(cx, size.height * .54),
        width: size.width * .06,
        height: size.height * .025,
      ),
      .15,
      2.8,
      false,
      features..strokeWidth = 1.3,
    );
    if (faceMesh) {
      final mesh =
          Paint()
            ..color = _Palette.mint.withValues(alpha: .8)
            ..strokeWidth = 1.2;
      final dots = [
        Offset(cx - 23, size.height * .45),
        Offset(cx + 23, size.height * .45),
        Offset(cx, size.height * .50),
        Offset(cx - 15, size.height * .55),
        Offset(cx + 15, size.height * .55),
      ];
      canvas.drawLine(dots[0], dots[2], mesh);
      canvas.drawLine(dots[2], dots[1], mesh);
      canvas.drawLine(dots[3], dots[4], mesh);
      for (final p in dots) {
        canvas.drawCircle(p, 2.4, Paint()..color = _Palette.mint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CameraPainter oldDelegate) =>
      oldDelegate.faceMesh != faceMesh;
}

class DemoCameraPanel extends StatelessWidget {
  const DemoCameraPanel({
    super.key,
    required this.height,
    this.faceMesh = false,
  });
  final double height;
  final bool faceMesh;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(27),
    child: SizedBox(
      height: height,
      child: CustomPaint(
        painter: _CameraPainter(faceMesh: faceMesh),
        child: const Stack(
          children: [
            Positioned(
              top: 14,
              left: 14,
              child: _StatusPill(
                text: 'â—  SIMULATED FRONT CAMERA',
                color: _Palette.primarySoft,
                dark: true,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

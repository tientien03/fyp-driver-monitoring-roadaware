part of '../app_shell.dart';

// Help & Safety Guide page: search, category chips and FAQ answers.

// ── Page ─────────────────────────────────────────────────────────────────────
/// Offline Help & Safety Guide: searchable FAQ grouped by category.
/// Opened from Settings and Session Summary only, never from the live
/// monitoring screen, so the driver is not invited to read while driving.
class HelpGuidePage extends StatefulWidget {
  const HelpGuidePage({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  State<HelpGuidePage> createState() => _HelpGuidePageState();
}

/// Icon and colour for each guide category (content stays in
/// features/help_guide.dart, free of Flutter).
(IconData, Color) _categoryStyle(String title) => switch (title) {
  'Safety Score' => (Icons.speed, _Palette.primary),
  'Detection' => (Icons.visibility_outlined, _Palette.fatigueSeries),
  'Alerts' => (Icons.notifications_active_outlined, _Palette.amber),
  'Calibration & lighting' => (Icons.wb_sunny_outlined, _Palette.teal),
  'Your data' => (Icons.lock_outline, _Palette.distractionSeries),
  _ => (Icons.help_outline, _Palette.muted),
};

class _HelpGuidePageState extends State<HelpGuidePage> {
  final _search = TextEditingController();
  final Set<String> _open = {};
  late final List<FaqCategory> _guide = buildHelpGuide();

  /// Category chip filter; null shows all.
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final groups =
        [
          for (final category in _guide)
            if (_category == null || _category == category.title)
              (
                category.title,
                category.entries.where((e) => e.matches(query)).toList(),
              ),
        ].where((group) => group.$2.isNotEmpty).toList();
    final total = _guide.fold<int>(0, (sum, c) => sum + c.entries.length);
    return _PageSurface(
      child: Column(
        children: [
          _TopBar(title: 'Help & Safety Guide', onBack: widget.onBack),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                if (query.isEmpty && _category == null) ...[
                  _GuideHero(answers: total, topics: _guide.length),
                  const SizedBox(height: 12),
                ],
                Material(
                  type: MaterialType.transparency,
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search, e.g. "blink" or "alerts"',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon:
                          query.isEmpty
                              ? null
                              : IconButton(
                                tooltip: 'Clear search',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(_search.clear),
                              ),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _CategoryChip(
                        label: 'All',
                        icon: Icons.apps,
                        color: _Palette.ink,
                        selected: _category == null,
                        onTap: () => setState(() => _category = null),
                      ),
                      for (final c in _guide)
                        _CategoryChip(
                          label: c.title,
                          icon: _categoryStyle(c.title).$1,
                          color: _categoryStyle(c.title).$2,
                          selected: _category == c.title,
                          onTap:
                              () => setState(
                                () =>
                                    _category =
                                        _category == c.title ? null : c.title,
                              ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (groups.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.search_off,
                          size: 40,
                          color: _Palette.muted,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No answers match "$query".',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _Palette.muted),
                        ),
                      ],
                    ),
                  ),
                for (final (title, entries) in groups) ...[
                  _GuideSectionHeader(title: title, count: entries.length),
                  const SizedBox(height: 8),
                  for (final entry in entries) ...[
                    _FaqTile(
                      entry: entry,
                      color: _categoryStyle(title).$2,
                      // Search results open automatically.
                      open: query.isNotEmpty || _open.contains(entry.question),
                      onToggle:
                          () => setState(() {
                            if (!_open.remove(entry.question)) {
                              _open.add(entry.question);
                            }
                          }),
                    ),
                    const SizedBox(height: 8),
                  ],
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Hero & category chips ────────────────────────────────────────────────────
/// Dark intro card: what the guide is, the score bands at a glance and a
/// "read when parked" reminder.
class _GuideHero extends StatelessWidget {
  const _GuideHero({required this.answers, required this.topics});

  final int answers, topics;

  @override
  Widget build(BuildContext context) {
    const low = SessionRiskScoreMapping.lowRiskMinimum;
    const medium = SessionRiskScoreMapping.mediumRiskMinimum;
    Widget band(int flex, Color color, String label, String range) => Expanded(
      flex: flex,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 10,
            margin: const EdgeInsets.only(right: 3),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            range,
            style: const TextStyle(color: Colors.white60, fontSize: 11),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: _Palette.ink,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _Palette.mint.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.menu_book, color: _Palette.mint),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'How RoadAware reads your drive',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '$answers answers · $topics topics · works offline',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('SAFETY SCORE BANDS', style: _Styles.eyebrowLight),
          const SizedBox(height: 8),
          Semantics(
            label:
                'High risk below $medium, medium risk $medium to ${low - 1}, '
                'low risk $low and above',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                band(medium, _Palette.highRisk, 'High risk', '0–${medium - 1}'),
                band(
                  low - medium,
                  _Palette.amber,
                  'Medium',
                  '$medium–${low - 1}',
                ),
                band(100 - low + 1, _Palette.lowRisk, 'Low risk', '$low–100'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.local_parking, color: _Palette.mint, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Read only when parked. The score is a driving aid, not a '
                    'medical diagnosis or a guarantee of safety.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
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

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? color : Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: selected ? Colors.white : color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : _Palette.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ── FAQ list ─────────────────────────────────────────────────────────────────
class _GuideSectionHeader extends StatelessWidget {
  const _GuideSectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _categoryStyle(title);
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: color.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        Text(
          '$count',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _FaqTile extends StatelessWidget {
  const _FaqTile({
    required this.entry,
    required this.color,
    required this.open,
    required this.onToggle,
  });

  final FaqEntry entry;
  final Color color;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 180),
    decoration: BoxDecoration(
      color:
          open
              ? Color.alphaBlend(color.withValues(alpha: .05), Colors.white)
              : Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border(
        left: BorderSide(color: open ? color : Colors.transparent, width: 4),
      ),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: open ? .9 : .12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.question_mark,
                        size: 15,
                        color: open ? Colors.white : color,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        entry.question,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: open ? .5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(Icons.expand_more, color: color),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child:
                open
                    ? Padding(
                      padding: const EdgeInsets.fromLTRB(48, 0, 14, 14),
                      child: _FaqAnswer(text: entry.answer, color: color),
                    )
                    : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    ),
  );
}

/// Paragraphs split by blank lines; "• " lines become coloured bullets.
class _FaqAnswer extends StatelessWidget {
  const _FaqAnswer({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 14, color: _Palette.ink, height: 1.4);
    final blocks = text.split('\n\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, block) in blocks.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          if (block.startsWith('Example'))
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lightbulb_outline, size: 18, color: color),
                  const SizedBox(width: 8),
                  Expanded(child: SelectableText(block, style: style)),
                ],
              ),
            )
          else
            for (final line in block.split('\n'))
              if (line.startsWith('• '))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7, right: 8),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: SelectableText(line.substring(2), style: style),
                      ),
                    ],
                  ),
                )
              else
                SelectableText(line, style: style),
        ],
      ],
    );
  }
}

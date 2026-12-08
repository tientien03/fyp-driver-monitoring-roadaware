// Offline Help & Safety Guide content (docs/04, docs/06).
//
// Every number below is read from the code that applies it (ScoringConfig,
// TemporalRiskRules, AlertPolicy, LightingMonitor, CalibrationConfig), so
// the answers change if a rule changes. Edit wording here; edit rules in
// their own classes.

import 'alerts.dart';
import 'calibration.dart';
import 'detection.dart';
import 'risk_rules.dart';

// ── 1. FAQ types ─────────────────────────────────────────────────────────────
class FaqEntry {
  const FaqEntry({required this.question, required this.answer});

  final String question;

  /// Plain text. Paragraphs are separated by a blank line; lines starting
  /// with "• " are shown as bullets.
  final String answer;

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return question.toLowerCase().contains(q) ||
        answer.toLowerCase().contains(q);
  }
}

class FaqCategory {
  const FaqCategory({required this.title, required this.entries});

  final String title;
  final List<FaqEntry> entries;
}

/// The published paper that inspired the penalty-based approach.
const referencePaperUrl =
    'https://link.springer.com/article/10.1007/s10791-026-10217-7';

// ── 2. Number formatting ─────────────────────────────────────────────────────
String _seconds(Duration d) {
  final s = d.inMilliseconds / 1000;
  return s == s.roundToDouble()
      ? '${s.round()} s'
      : '${s.toStringAsFixed(1)} s';
}

String _pct(double ratio) => '${(ratio * 100).round()}%';

String _tiers(List<ScoreTier> tiers, {bool percent = false}) => tiers
    .map(
      (t) =>
          'more than ${percent ? _pct(t.above) : t.above.round()} → '
          '−${t.points}',
    )
    .join('; ');

// ── 3. Guide content (built from the live rules) ─────────────────────────────
List<FaqCategory> buildHelpGuide({
  ScoringConfig scoring = const ScoringConfig(),
  CalibrationConfig calibration = const CalibrationConfig(),
}) {
  const low = SessionRiskScoreMapping.lowRiskMinimum;
  const medium = SessionRiskScoreMapping.mediumRiskMinimum;
  final lighting = LightingMonitor();
  final w = scoring.behaviorWeights;
  final windowMin = scoring.window.inMinutes;

  // Worked example, computed with the same tiers the app uses.
  const exampleFatigue = 0.20;
  final exampleFatiguePenalty = ScoringConfig.penaltyFor(
    scoring.fatigueRatioTiers,
    exampleFatigue,
  );
  final exampleTexting = w['texting_phone'] ?? 0;
  final exampleMinute = (100 - exampleFatiguePenalty - exampleTexting).clamp(
    0,
    100,
  );
  final exampleSession = ((exampleMinute + 100 * 3) / 4).round();

  return [
    FaqCategory(
      title: 'Safety Score',
      entries: [
        FaqEntry(
          question: 'What does the Safety Score mean?',
          answer:
              'The Safety Score runs from 0 to 100. A higher score means the '
              'app detected less risk during the session.\n\n'
              '• $low–100: Low risk\n'
              '• $medium–${low - 1}: Medium risk\n'
              '• Below $medium: High risk\n\n'
              'It only reflects what the camera and models could detect. It '
              'is not a medical diagnosis and does not guarantee that you are '
              'safe to drive. If you feel tired, stop and rest.',
        ),
        FaqEntry(
          question: 'How is the score calculated?',
          answer:
              'Each minute starts at 100 points and loses points for:\n\n'
              '• Fatigue: the share of checked frames showing drowsy eyes, '
              'yawning or nodding (${_tiers(scoring.fatigueRatioTiers, percent: true)}).\n'
              '• Distraction: the share of checked frames showing phone use, '
              'turning away, eating/drinking or grooming '
              '(${_tiers(scoring.distractionRatioTiers, percent: true)}).\n'
              '• Risky behaviour: a fixed penalty for each confirmed episode of '
              'texting (−${w['texting_phone']}), turning away '
              '(−${w['turning']}) or talking on the phone '
              '(−${w['talking_phone']}).\n'
              '• Classified as drowsy: −${scoring.drowsyWarningPenalty} once '
              'in a minute in which a fatigue warning (Level 1 or 2) was '
              'raised.\n'
              '• Yawns: number of yawns in the minute '
              '(${_tiers(scoring.yawnCountTiers)}).\n'
              '${scoring.blinkRateTiers.isEmpty ? '• Blinks: the blink rate is measured and shown, but does not cost points yet.' : '• Blink rate: ${_tiers(scoring.blinkRateTiers)} blinks per minute.'}\n\n'
              'Fatigue and distraction measure how often a risk shows up. The '
              'risky-behaviour penalty measures how serious a confirmed '
              'behaviour is, so it is shown as its own line.\n\n'
              'Example: one minute where ${_pct(exampleFatigue)} of frames '
              'show fatigue (−$exampleFatiguePenalty) and you text once '
              '(−$exampleTexting) scores $exampleMinute. If the next three '
              'minutes are clean (100 each), the session scores '
              '$exampleSession.',
        ),
        FaqEntry(
          question: 'How are minute-level results calculated?',
          answer:
              'The session is split into $windowMin-minute windows. Only valid '
              'observation time counts: time when the model checked frames '
              'and the lighting was usable. Each check covers the time since '
              'the previous one, up to ${_seconds(scoring.maximumInferenceCoverage)}.\n\n'
              'For each minute the app works out the fatigue and distraction '
              'shares, blinks, yawns, confirmed episodes and their duration, '
              'then a minute score.\n\n'
              'The session score is the average of the minute scores, weighted '
              'by how much valid time each minute had. Because it is an '
              'average, a long session is not marked down just for being '
              'long. Minutes with no valid time are left out. A minute never '
              'goes below 0.',
        ),
        FaqEntry(
          question: 'Why might a detected event not change the score much?',
          answer:
              'An event is one continuous episode, for example one yawn. The '
              'fatigue and distraction penalties look at how many checked '
              'frames in a minute showed the problem, and only apply above a '
              'threshold (fatigue above '
              '${_pct(scoring.fatigueRatioTiers.last.above)} of frames, '
              'distraction above '
              '${_pct(scoring.distractionRatioTiers.last.above)}). A short '
              'episode covers only a few frames, so it may stay under the '
              'threshold.\n\n'
              'Only texting, turning away and talking on the phone carry a '
              'fixed per-episode penalty. Other events (for example eating) '
              'count through the distraction share only. The score is also '
              'averaged over the whole session, so one difficult minute among '
              'many clean ones lowers it only a little.',
        ),
        const FaqEntry(
          question: 'Where does this scoring approach come from?',
          answer:
              'The idea of starting from 100 and subtracting penalties for '
              'fatigue, distraction and risky behaviour is inspired by a '
              'published driver-monitoring study (link below). Its exact '
              'weights and thresholds have not been validated for this app. '
              'RoadAware\'s values are prototype settings chosen for this '
              'project.\n\n'
              'Reference: $referencePaperUrl',
        ),
      ],
    ),
    FaqCategory(
      title: 'Detection',
      entries: [
        FaqEntry(
          question: 'How is a blink counted?',
          answer:
              'During calibration the app learns how open your eyes normally '
              'are and sets a personal "eye closed" level. A blink is counted '
              'when your eye goes from open, to closed (at or below that '
              'level), and back to open within '
              '${_seconds(TemporalRiskRules.defaultMaximumNaturalBlinkDuration)}. '
              'Readings must be continuous (no gap over '
              '${TemporalRiskRules.defaultMaximumSampleGap.inMilliseconds} ms); '
              'longer closures are treated as drowsy eyes, not blinks.\n\n'
              'Session Summary shows the blink count and the blink rate per '
              'minute of valid observation.',
        ),
        FaqEntry(
          question: 'What does event duration mean?',
          answer:
              'Duration is how long one episode lasted, from when it was '
              'confirmed to when it stopped (saved as milliseconds).\n\n'
              '• Phone use, eating and similar behaviours come from the '
              'behaviour model, which checks about once per second, so their '
              'durations are estimates (about ±1 second).\n'
              '• Eye closure, nodding and turning away are timed from face '
              'measurements taken several times per second, so they are more '
              'precise.\n\n'
              'Duration is shown for information. It does not add extra '
              'penalty points.',
        ),
        FaqEntry(
          question: 'How are drowsy eyes, nodding and turning confirmed?',
          answer:
              '• Drowsy eyes: your eyes must stay below your personal '
              '"closed" level for at least '
              '${_seconds(TemporalRiskRules.defaultMinimumEyeClosureDuration)} '
              'while the model sees drowsy eyes, or for at least '
              '${_seconds(TemporalRiskRules.defaultEarOnlyEyeClosureDuration)} '
              'if the model misses them.\n'
              '• Turning away: your head must turn more than '
              '${TemporalRiskRules.defaultYawThresholdDegrees.round()}° from '
              'your calibrated position for at least '
              '${TemporalRiskRules.defaultHeadDeviationPersistence.inMilliseconds} ms.\n'
              '• Nodding: your head must drop at least '
              '${TemporalRiskRules.defaultNodDownDegrees.round()}° within '
              '${_seconds(TemporalRiskRules.defaultNodMaxDescent)} and come '
              'back up within '
              '${_seconds(TemporalRiskRules.defaultNodMaxDown)}. Keeping your '
              'head down (for example to read) is not a nod.\n\n'
              'If the behaviour model reports turning or nodding, your head '
              'movement must agree within the last '
              '${_seconds(TemporalRiskRules.defaultHeadPoseConfirmWindow)}.',
        ),
        FaqEntry(
          question: 'What if passengers are in view?',
          answer:
              '• The app selects the driver once (the nearest face in the '
              'driver area) and keeps following that person. It does not '
              'switch to a passenger who comes closer.\n'
              '• Calibration and eye/head checks use only the driver. '
              'Behaviours seen on passengers are not recorded.\n'
              '• If the driver cannot be found for a while, monitoring shows '
              '"Driver not identified" and records nothing. When stopped, '
              'tap Re-select.\n'
              '• "Visible passengers" counts faces the camera can see, not '
              'everyone in the car. Passengers never change your score. No '
              'faces or identities are saved.',
        ),
      ],
    ),
    FaqCategory(
      title: 'Alerts',
      entries: [
        FaqEntry(
          question: 'How do alerts work?',
          answer:
              '• Each new confirmed episode is saved first, then may sound an '
              'alert.\n'
              '• The same event type reported twice within '
              '${_seconds(duplicateEventWindow)} (by the model and by the face '
              'checks) is saved once.\n'
              '• After an alert there is a ${_seconds(AlertPolicy.defaultCooldown)} '
              'cooldown, so you are not alerted repeatedly. The first alert '
              'plays straight away.\n'
              '• Fatigue comes first: if fatigue and distraction start '
              'together you get the fatigue alert, and a fatigue alert can '
              'play during a distraction cooldown.\n'
              '• Events are still recorded when their alert is held back by '
              'the cooldown.\n'
              '• A card shows the warning: Level 1 for a fatigue episode, '
              'Level 2 when ${WarningEscalation.level2Episodes} or more fatigue '
              'episodes happen within '
              '${WarningEscalation.level2Window.inMinutes} min. It closes by '
              'itself after ${_seconds(WarningEscalation.displayFor)}.\n'
              '• After ${WarningEscalation.restAfter.inHours} h of monitoring, '
              'a rest reminder appears every '
              '${WarningEscalation.restRepeat.inMinutes} min.\n'
              '• If ${WarningEscalation.restFatigueEpisodes} or more fatigue '
              'episodes are recorded within '
              '${WarningEscalation.restFatigueWindow.inMinutes} min, a rest '
              'suggestion appears once per session.\n'
              '• Rest prompts are suggestions, not warnings. The first one is '
              'spoken calmly with the phone\'s offline voice (if Alert sound is '
              'on); warnings are never spoken.\n\n'
              'Sound and vibration can be switched off in Settings. The app '
              'only reports the alert outputs that actually played.',
        ),
      ],
    ),
    FaqCategory(
      title: 'Calibration & lighting',
      entries: [
        FaqEntry(
          question: 'What do calibration and lighting checks do?',
          answer:
              'Calibration takes about '
              '${_seconds(calibration.targetDuration)} before each session. '
              'Look ahead normally while the app learns your usual eye '
              'openness, blink pattern and head position. You can already be '
              'driving: keep your eyes on the road, not the screen, and '
              'monitoring starts by itself when it is done. Your alerts are '
              'then measured against your own baseline. Calibration also '
              'checks that your face is centred and that the image brightness '
              'is between ${calibration.minimumBrightness.round()} and '
              '${calibration.maximumBrightness.round()} (out of 255). The '
              'baseline is kept only for that session.\n\n'
              'During monitoring the app keeps checking brightness. If the '
              'image stays too dark or too bright for '
              '${_seconds(LightingMonitor.defaultHold)}, detection pauses and '
              'a "detection paused" banner appears. Nothing is scored or '
              'alerted while paused. It resumes after '
              '${_seconds(lighting.hold)} of usable light. The camera also '
              'uses automatic exposure where the phone supports it.',
        ),
      ],
    ),
    const FaqCategory(
      title: 'Your data',
      entries: [
        FaqEntry(
          question: 'What data is stored?',
          answer:
              'Everything stays on this phone, in a local database:\n\n'
              '• Sessions: start time, duration and final score.\n'
              '• Events: type, time, model confidence and duration.\n'
              '• Score breakdown and per-minute results.\n'
              '• Model speed statistics and your settings.\n\n'
              'Camera frames are analysed in memory and never saved or '
              'uploaded. Face landmarks and your calibration baseline are '
              'not stored.\n\n'
              'AI tips: if you install them in Settings, the language model '
              'is downloaded once from Hugging Face. After that, tips are '
              'written on the phone and no session data is sent anywhere.',
        ),
      ],
    ),
  ];
}

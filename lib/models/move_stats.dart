// lib/models/move_stats.dart
class MoveStats {
  int attempts;
  int correct;
  int wrongInRow;
  DateTime? lastSeen;
  Duration interval;
  DateTime? nextReview;
  int repetitions;
  double easinessFactor;

  MoveStats({
    this.attempts = 0,
    this.correct = 0,
    this.wrongInRow = 0,
    this.lastSeen,
    this.interval = Duration.zero,
    this.nextReview,
    this.repetitions = 0,
    this.easinessFactor = 2.5,
  });

  double get accuracy => attempts == 0 ? 0.0 : correct / attempts;

  /// SM-2: quality 0..5.
  /// 5 — чистый ответ, 3 — после подсказки / со второй попытки.
  void recordCorrect({int quality = 5}) {
    attempts++;
    correct++;
    wrongInRow = 0;
    final now = DateTime.now();
    lastSeen = now;

    if (repetitions == 0) {
      interval = const Duration(days: 1);
    } else if (repetitions == 1) {
      interval = const Duration(days: 6);
    } else {
      final days = (interval.inDays * easinessFactor).round().clamp(1, 180);
      interval = Duration(days: days);
    }
    repetitions++;

    final q = quality.clamp(0, 5);
    easinessFactor = easinessFactor +
        (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02));
    if (easinessFactor < 1.3) easinessFactor = 1.3;
    if (easinessFactor > 3.0) easinessFactor = 3.0;

    nextReview = now.add(interval);
  }

  void recordWrong() {
    attempts++;
    wrongInRow++;
    final now = DateTime.now();
    lastSeen = now;
    repetitions = 0;
    interval = const Duration(minutes: 10);
    nextReview = now.add(interval);
    easinessFactor = (easinessFactor - 0.2).clamp(1.3, 3.0);
  }

  bool get isOverdue =>
      nextReview != null && nextReview!.isBefore(DateTime.now());

  Map<String, dynamic> toJson() => {
    'attempts': attempts,
    'correct': correct,
    'wrongInRow': wrongInRow,
    'lastSeen': lastSeen?.toIso8601String(),
    'intervalSec': interval.inSeconds,
    'nextReview': nextReview?.toIso8601String(),
    'repetitions': repetitions,
    'easinessFactor': easinessFactor,
  };

  factory MoveStats.fromJson(Map<String, dynamic> json) {
    return MoveStats(
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      correct: (json['correct'] as num?)?.toInt() ?? 0,
      wrongInRow: (json['wrongInRow'] as num?)?.toInt() ?? 0,
      lastSeen: json['lastSeen'] != null
          ? DateTime.tryParse(json['lastSeen'] as String)
          : null,
      interval:
      Duration(seconds: (json['intervalSec'] as num?)?.toInt() ?? 0),
      nextReview: json['nextReview'] != null
          ? DateTime.tryParse(json['nextReview'] as String)
          : null,
      repetitions: (json['repetitions'] as num?)?.toInt() ?? 0,
      easinessFactor:
      (json['easinessFactor'] as num?)?.toDouble() ?? 2.5,
    );
  }
}

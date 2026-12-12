// lib/models/move_stats.dart
class MoveStats {
  int attempts;
  int correct;
  int wrongInRow;
  DateTime? lastSeen;
  Duration interval;
  DateTime? nextReview;

  MoveStats({
    this.attempts = 0,
    this.correct = 0,
    this.wrongInRow = 0,
    this.lastSeen,
    this.interval = Duration.zero,
    this.nextReview,
  });

  double get accuracy => attempts == 0 ? 0.0 : correct / attempts;

  void recordCorrect() {
    attempts++;
    correct++;
    wrongInRow = 0;
    final now = DateTime.now();
    lastSeen = now;
    if (interval == Duration.zero) {
      interval = const Duration(hours: 4);
    } else {
      final nextSec = (interval.inSeconds * 2.5).toInt();
      interval = Duration(seconds: nextSec);
      if (interval > const Duration(days: 180)) {
        interval = const Duration(days: 180);
      }
    }
    nextReview = now.add(interval);
  }

  void recordWrong() {
    attempts++;
    wrongInRow++;
    final now = DateTime.now();
    lastSeen = now;
    interval = const Duration(hours: 4);
    nextReview = now.add(interval);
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
    );
  }
}

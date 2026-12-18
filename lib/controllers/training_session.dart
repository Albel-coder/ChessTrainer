// lib/controllers/training_session.dart
import 'dart:math';
import 'package:dartchess_webok/dartchess_webok.dart';
import '../models/opening_tree.dart';
import '../models/move_stats.dart';

enum TrainingState {
  idle,
  userTurn,
  opponentTurn,
  lineFinished,
  allFinished,
}

enum MistakeType { none, soft, hard }

enum LineSelectionMode { sequential, srs, random }

class MoveAttemptResult {
  final bool correct;
  final MistakeType mistakeType;
  final String? correctMoveSan;
  final String? correctMoveUci;
  final MoveStats? stats;

  const MoveAttemptResult({
    required this.correct,
    this.mistakeType = MistakeType.none,
    this.correctMoveSan,
    this.correctMoveUci,
    this.stats,
  });
}

class LineOverview {
  final int index;
  final List<String> moves;
  final double accuracy; // -1 — статистики нет
  final int overdueCount;
  final int maxWrongInRow;
  final bool isCompleted;

  const LineOverview({
    required this.index,
    required this.moves,
    required this.accuracy,
    required this.overdueCount,
    required this.maxWrongInRow,
    required this.isCompleted,
  });
}

class _LinePick {
  final int index;
  final String reason;
  const _LinePick(this.index, this.reason);
}

class TrainingSession {
  final OpeningNode root;
  final bool playAsWhite;
  final List<List<String>> allLines;

  bool singleAttempt;
  bool autoStartAtWeakMove = true;
  LineSelectionMode _selectionMode = LineSelectionMode.srs;

  final Set<int> _completedLines = {};

  int _currentLineIndex = -1;
  List<String> _targetLine = const [];
  List<String> _fullLine = const [];
  int _startHalfMove = 0;
  int _playIndex = 0;
  int _totalMistakes = 0;

  TrainingState state = TrainingState.idle;
  String? feedback;
  String? hintMove;
  String? _correctMoveUci;
  MistakeType _lastMistakeType = MistakeType.none;
  String? _lastSelectionReason;
  bool _hintUsedThisMove = false;
  int _attemptsThisMove = 0;

  final Map<String, MoveStats> _moveStats = {};

  TrainingSession(
      this.root, {
        required this.playAsWhite,
        this.singleAttempt = false,
        Map<String, MoveStats>? initialStats,
      }) : allLines = root.getAllLines() {
    if (initialStats != null) _moveStats.addAll(initialStats);
  }

  // ---------- Геттеры ----------
  int get totalLines => allLines.length;
  int get completedLinesCount => _completedLines.length;
  double get progress =>
      totalLines == 0 ? 0.0 : completedLinesCount / totalLines;
  int get mistakes => _totalMistakes;
  int get currentLineIndex => _currentLineIndex;
  int get playIndex => _playIndex;
  int get startHalfMove => _startHalfMove;
  LineSelectionMode get selectionMode => _selectionMode;
  String? get lastSelectionReason => _lastSelectionReason;

  List<String> get targetLine => List.unmodifiable(_targetLine);
  List<String> get playedMoves =>
      _playIndex == 0 ? const [] : _targetLine.sublist(0, _playIndex);

  bool get isLineActive => _currentLineIndex >= 0;
  bool get isUserTurn => state == TrainingState.userTurn;
  bool get isLineFinished => state == TrainingState.lineFinished;
  bool get isAllFinished => state == TrainingState.allFinished;

  String? get correctMoveUci => _correctMoveUci;
  MistakeType get lastMistakeType => _lastMistakeType;
  Map<String, MoveStats> get moveStats => Map.unmodifiable(_moveStats);

  String? get expectedUserMoveSan =>
      isUserTurn && _playIndex < _targetLine.length
          ? _targetLine[_playIndex]
          : null;

  String? get expectedOpponentMoveSan =>
      state == TrainingState.opponentTurn && _playIndex < _targetLine.length
          ? _targetLine[_playIndex]
          : null;

  String get currentFen {
    if (!isLineActive) return root.position.fen;
    final path = _fullLine.sublist(0, _startHalfMove + _playIndex);
    final node = root.nodeAtPath(path);
    return node?.position.fen ?? root.position.fen;
  }

  String? get expectedFenAfterUserMove =>
      isUserTurn ? _fenAfterMoveAt(_playIndex) : null;

  String? get expectedFenAfterOpponentMove =>
      state == TrainingState.opponentTurn
          ? _fenAfterMoveAt(_playIndex)
          : null;

  MoveStats? get currentMoveStats {
    if (!isUserTurn) return null;
    return _moveStats[currentFen];
  }

  int get dueMovesCount {
    var n = 0;
    for (final s in _moveStats.values) {
      if (s.isOverdue) n++;
    }
    return n;
  }

  DateTime? get nextReviewDate {
    DateTime? earliest;
    for (final s in _moveStats.values) {
      if (s.nextReview == null) continue;
      if (earliest == null || s.nextReview!.isBefore(earliest)) {
        earliest = s.nextReview;
      }
    }
    return earliest;
  }

  String? _fenAfterMoveAt(int index) {
    if (index >= _targetLine.length) return null;
    try {
      final path = _fullLine.sublist(0, _startHalfMove + index);
      final node = root.nodeAtPath(path);
      if (node == null) return null;
      final move = node.position.parseSan(_targetLine[index]);
      if (move == null) return null;
      return node.position.play(move).fen;
    } catch (_) {
      return null;
    }
  }

  bool _isUserSide(Side turn) => (turn == Side.white) == playAsWhite;

  Side _sideAt(int localIndex) {
    final path = _fullLine.sublist(0, _startHalfMove + localIndex);
    final node = root.nodeAtPath(path);
    return node?.position.turn ?? Side.white;
  }

  // ---------- Настройки ----------

  void setSelectionMode(LineSelectionMode mode) => _selectionMode = mode;

  void setAutoStartAtWeakMove(bool value) => autoStartAtWeakMove = value;

  // ---------- Выбор линии ----------

  bool startNextLine({bool skipCurrent = false}) {
    final pick = _pickNextLineIndex(skipCurrent: skipCurrent);
    if (pick == null) {
      if (skipCurrent && _currentLineIndex >= 0) {
        _beginLine(_currentLineIndex, reason: 'Текущая линия');
        return true;
      }
      state = TrainingState.allFinished;
      feedback = _buildAllFinishedMessage();
      _lastSelectionReason = null;
      return false;
    }
    _beginLine(pick.index, reason: pick.reason);
    return true;
  }

  _LinePick? _pickNextLineIndex({bool skipCurrent = false}) {
    final n = allLines.length;
    if (n == 0) return null;

    final candidates = <int>[];
    for (var i = 0; i < n; i++) {
      if (_completedLines.contains(i)) continue;
      if (skipCurrent && i == _currentLineIndex) continue;
      candidates.add(i);
    }
    if (candidates.isEmpty) return null;

    switch (_selectionMode) {
      case LineSelectionMode.sequential:
        final idx = _pickSequential(candidates);
        return _LinePick(idx, 'По порядку: линия ${idx + 1}');
      case LineSelectionMode.random:
        final idx = candidates[Random().nextInt(candidates.length)];
        return _LinePick(idx, 'Случайная линия ${idx + 1}');
      case LineSelectionMode.srs:
        return _pickBySrsWithReason(candidates);
    }
  }

  int _pickSequential(List<int> candidates) {
    for (final c in candidates) {
      if (c > _currentLineIndex) return c;
    }
    return candidates.first;
  }

  _LinePick _pickBySrsWithReason(List<int> candidates) {
    final due = candidates.where(_lineHasDueMove).toList();
    final pool = due.isNotEmpty ? due : candidates;

    pool.sort((a, b) {
      final diff = _linePriority(b).compareTo(_linePriority(a));
      if (diff != 0) return diff;
      return a.compareTo(b);
    });
    final chosen = pool.first;

    final reasons = <String>[];
    final line = allLines[chosen];
    var overdue = 0;
    var worstWrong = 0;
    var worstAcc = 1.0;
    var hasNew = false;
    for (var i = 0; i < line.length; i++) {
      final node = root.nodeAtPath(line.sublist(0, i));
      if (node == null) continue;
      if (!_isUserSide(node.position.turn)) continue;
      final s = _moveStats[node.position.fen];
      if (s == null) {
        hasNew = true;
        continue;
      }
      if (s.isOverdue) overdue++;
      if (s.wrongInRow > worstWrong) worstWrong = s.wrongInRow;
      if (s.attempts > 0 && s.accuracy < worstAcc) worstAcc = s.accuracy;
    }

    if (overdue > 0) reasons.add('$overdue просрочено');
    if (worstWrong >= 2) reasons.add('серия $worstWrong ошибок');
    if (worstAcc < 0.6) {
      reasons.add('точность ${(worstAcc * 100).toStringAsFixed(0)}%');
    }
    if (hasNew) reasons.add('новые ходы');
    if (reasons.isEmpty) reasons.add('плановое повторение');

    return _LinePick(
      chosen,
      'Линия ${chosen + 1}: ${reasons.join(' · ')}',
    );
  }

  bool _lineHasDueMove(int lineIndex) {
    final line = allLines[lineIndex];
    final now = DateTime.now();
    for (var i = 0; i < line.length; i++) {
      final node = root.nodeAtPath(line.sublist(0, i));
      if (node == null) continue;
      if (!_isUserSide(node.position.turn)) continue;
      final s = _moveStats[node.position.fen];
      if (s == null) return true;
      if (s.nextReview == null) return true;
      if (s.nextReview!.isBefore(now)) return true;
    }
    return false;
  }

  double _linePriority(int lineIndex) {
    final line = allLines[lineIndex];
    var totalWeight = 0.0;
    var userMoves = 0;
    var overdueCount = 0;
    var maxWrongInRow = 0;
    var minAccuracy = 1.0;

    for (var i = 0; i < line.length; i++) {
      final node = root.nodeAtPath(line.sublist(0, i));
      if (node == null) continue;
      if (!_isUserSide(node.position.turn)) continue;
      userMoves++;

      final s = _moveStats[node.position.fen];
      if (s == null) {
        totalWeight += 0.5;
        continue;
      }
      totalWeight += (1.0 - s.accuracy);
      if (s.accuracy < minAccuracy) minAccuracy = s.accuracy;
      if (s.isOverdue) overdueCount++;
      if (s.wrongInRow > maxWrongInRow) maxWrongInRow = s.wrongInRow;
    }

    if (userMoves == 0) return 0;

    final base = totalWeight / userMoves;
    return base +
        overdueCount * 0.8 +
        maxWrongInRow * 0.6 +
        (minAccuracy < 0.5 ? 0.3 : 0.0);
  }

  int _firstWeakOrDueMoveOffset(int lineIndex) {
    final line = allLines[lineIndex];
    final now = DateTime.now();
    var firstUserIdx = -1;
    for (var i = 0; i < line.length; i++) {
      final node = root.nodeAtPath(line.sublist(0, i));
      if (node == null) continue;
      if (!_isUserSide(node.position.turn)) continue;
      if (firstUserIdx < 0) firstUserIdx = i;

      final s = _moveStats[node.position.fen];
      if (s == null) return i;
      if (s.isOverdue) return i;
      if (s.wrongInRow >= 1) return i;
      if (s.attempts > 0 && s.accuracy < 0.6) return i;
    }
    return firstUserIdx < 0 ? 0 : firstUserIdx;
  }

  // ---------- Управление текущей линией ----------

  void restartLine() {
    if (_currentLineIndex < 0) return;
    _beginLine(_currentLineIndex, reason: 'Рестарт линии');
  }

  void restartAll() {
    _completedLines.clear();
    _currentLineIndex = -1;
    _targetLine = const [];
    _fullLine = const [];
    _playIndex = 0;
    _startHalfMove = 0;
    _totalMistakes = 0;
    state = TrainingState.idle;
    feedback = null;
    hintMove = null;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
    _lastSelectionReason = null;
    _hintUsedThisMove = false;
    _attemptsThisMove = 0;
    // _moveStats — сохраняется.
  }

  void clearAllStats() {
    _moveStats.clear();
  }

  void startLineByIndex(int index) {
    if (index < 0 || index >= allLines.length) return;
    final offset = autoStartAtWeakMove
        ? _firstWeakOrDueMoveOffset(index)
        : 0;
    _beginLine(index, reason: 'Выбрано вручную', forceOffset: offset);
  }

  void _beginLine(int index, {String? reason, int? forceOffset}) {
    _currentLineIndex = index;
    _fullLine = allLines[index];

    if (forceOffset != null) {
      _startHalfMove = forceOffset;
    } else if (autoStartAtWeakMove) {
      _startHalfMove = _firstWeakOrDueMoveOffset(index);
    } else {
      _startHalfMove = 0;
    }

    _targetLine = _fullLine.sublist(_startHalfMove);
    _playIndex = 0;
    hintMove = null;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
    _lastSelectionReason = reason;
    _hintUsedThisMove = false;
    _attemptsThisMove = 0;
    _updateStateFromTurn();
  }

  // ---------- Ходы ----------

  MoveAttemptResult submitUserMove(String playedFen) {
    if (!isUserTurn) return const MoveAttemptResult(correct: false);
    final path = _fullLine.sublist(0, _startHalfMove + _playIndex);
    final positionBefore = root.nodeAtPath(path)?.position;
    if (positionBefore == null) {
      return const MoveAttemptResult(correct: false);
    }

    final fenBefore = currentFen;
    final expectedSan = _targetLine[_playIndex];
    final expectedMove = positionBefore.parseSan(expectedSan);
    final expectedFen = expectedMove != null
        ? positionBefore.play(expectedMove).fen
        : null;

    final stats = _moveStats.putIfAbsent(fenBefore, () => MoveStats());

    if (expectedFen != null && _fensEquivalent(playedFen, expectedFen)) {
      final quality = _hintUsedThisMove
          ? 3
          : (_attemptsThisMove > 0 ? 3 : 5);
      stats.recordCorrect(quality: quality);
      _playIndex++;
      _correctMoveUci = null;
      _lastMistakeType = MistakeType.none;
      _hintUsedThisMove = false;
      _attemptsThisMove = 0;
      feedback = null;
      _updateStateFromTurn();
      return MoveAttemptResult(
        correct: true,
        stats: stats,
        correctMoveSan: expectedSan,
        correctMoveUci: expectedMove?.uci,
      );
    }

    final mistakeType = _detectMistakeType(playedFen);
    stats.recordWrong();
    _totalMistakes++;
    _attemptsThisMove++;
    _lastMistakeType = mistakeType;
    _correctMoveUci = expectedMove?.uci;
    feedback = mistakeType == MistakeType.soft
        ? 'Этот ход есть в другом варианте. Найдите правильный для этой ветки.'
        : 'Ошибка! Этот ход не по теории.';
    return MoveAttemptResult(
      correct: false,
      mistakeType: mistakeType,
      correctMoveSan: expectedSan,
      correctMoveUci: expectedMove?.uci,
      stats: stats,
    );
  }

  void skipAfterMistake() {
    if (state != TrainingState.userTurn) return;
    _playIndex++;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
    _hintUsedThisMove = false;
    _attemptsThisMove = 0;
    feedback = null;
    _updateStateFromTurn();
  }

  void advanceOpponentMove() {
    if (state != TrainingState.opponentTurn) return;
    _playIndex++;
    _updateStateFromTurn();
  }

  void _updateStateFromTurn() {
    if (_playIndex >= _targetLine.length) {
      _completeLine();
      return;
    }
    final side = _sideAt(_playIndex);
    final isUser = _isUserSide(side);
    state = isUser ? TrainingState.userTurn : TrainingState.opponentTurn;
    feedback = isUser ? 'Ваш ход' : 'Соперник думает...';
  }

  void _completeLine() {
    _completedLines.add(_currentLineIndex);
    if (_completedLines.length >= totalLines) {
      state = TrainingState.allFinished;
      feedback = _buildAllFinishedMessage();
    } else {
      state = TrainingState.lineFinished;
      feedback =
      'Вариант завершён! (${_completedLines.length} из $totalLines)';
    }
  }

  void showHint() {
    hintMove = expectedUserMoveSan;
    _hintUsedThisMove = true;
  }

  void clearHint() => hintMove = null;

  // ---------- Диагностика ошибок ----------

  MistakeType _detectMistakeType(String playedFen) {
    final path = _fullLine.sublist(0, _startHalfMove + _playIndex);
    final currentNode = root.nodeAtPath(path);
    if (currentNode == null) return MistakeType.hard;
    for (final child in currentNode.children.values) {
      if (_fensEquivalent(child.position.fen, playedFen)) {
        return MistakeType.soft;
      }
    }
    return MistakeType.hard;
  }

  bool _fensEquivalent(String a, String b) =>
      _normalizeFen(a) == _normalizeFen(b);

  String _normalizeFen(String fen) {
    final parts = fen.trim().split(RegExp(r'\s+'));
    if (parts.length < 3) return fen.trim();
    return '${parts[0]} ${parts[1]} ${parts[2]}';
  }

  // ---------- Сводки ----------

  String _buildAllFinishedMessage() {
    final due = dueMovesCount;
    if (due > 0) {
      return 'Есть $due просроченных ходов — нажмите «Повторить».';
    }
    final next = nextReviewDate;
    if (next != null) {
      final diff = next.difference(DateTime.now());
      if (diff.isNegative) {
        return 'Всё отработано, но SRS готов вернуть часть ходов.';
      }
      final label =
      diff.inDays > 0 ? '${diff.inDays} дн' : '${diff.inHours} ч';
      return 'Всё в расписании. Ближайшее повторение через $label. 🎉';
    }
    return 'Все варианты ($totalLines из $totalLines) отработаны! 🎉';
  }

  List<LineOverview> getLineOverviews() {
    final now = DateTime.now();
    return List.generate(allLines.length, (i) {
      final line = allLines[i];
      var totalAcc = 0.0;
      var accCount = 0;
      var overdue = 0;
      var worstWrong = 0;
      for (var j = 0; j < line.length; j++) {
        final node = root.nodeAtPath(line.sublist(0, j));
        if (node == null) continue;
        if (!_isUserSide(node.position.turn)) continue;
        final s = _moveStats[node.position.fen];
        if (s == null) continue;
        if (s.attempts > 0) {
          totalAcc += s.accuracy;
          accCount++;
        }
        if (s.isOverdue) overdue++;
        if (s.wrongInRow > worstWrong) worstWrong = s.wrongInRow;
      }
      return LineOverview(
        index: i,
        moves: line,
        accuracy: accCount == 0 ? -1 : totalAcc / accCount,
        overdueCount: overdue,
        maxWrongInRow: worstWrong,
        isCompleted: _completedLines.contains(i),
      );
    });
  }
}

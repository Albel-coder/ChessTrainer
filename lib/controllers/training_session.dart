// lib/controllers/training_session.dart
import 'package:dartchess/dartchess.dart' show Side;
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

class TrainingSession {
  final OpeningNode root;
  final bool playAsWhite;
  final List<List<String>> allLines;

  bool singleAttempt;

  final Set<int> _completedLines = {};

  int _currentLineIndex = -1;
  List<String> _targetLine = const [];
  int _playIndex = 0;

  int _totalMistakes = 0;

  TrainingState state = TrainingState.idle;
  String? feedback;
  String? hintMove;
  String? _correctMoveUci;
  MistakeType _lastMistakeType = MistakeType.none;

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
    final node = root.nodeAtPath(playedMoves);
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

  String? _fenAfterMoveAt(int index) {
    if (index >= _targetLine.length) return null;
    try {
      final path =
      index == 0 ? const <String>[] : _targetLine.sublist(0, index);
      final node = root.nodeAtPath(path);
      if (node == null) return null;
      final move = node.position.parseSan(_targetLine[index]);
      if (move == null) return null;
      return node.position.play(move).fen;
    } catch (_) {
      return null;
    }
  }

  // ---------- Управление линиями ----------

  bool startNextLine({bool skipCurrent = false}) {
    final n = allLines.length;
    if (n == 0) {
      state = TrainingState.allFinished;
      feedback = 'Нет линий для тренировки';
      return false;
    }

    final candidates = <int>[];
    for (var i = 0; i < n; i++) {
      if (_completedLines.contains(i)) continue;
      if (skipCurrent && i == _currentLineIndex) continue;
      candidates.add(i);
    }

    if (candidates.isEmpty) {
      if (skipCurrent && _currentLineIndex >= 0) {
        _beginLine(_currentLineIndex);
        return true;
      }
      state = TrainingState.allFinished;
      feedback = 'Все варианты ($totalLines из $totalLines) отработаны! 🎉';
      return false;
    }

    var pick = candidates.first;
    for (final c in candidates) {
      if (c > _currentLineIndex) {
        pick = c;
        break;
      }
    }

    _beginLine(pick);
    return true;
  }

  void restartLine() {
    if (_currentLineIndex < 0) return;
    _beginLine(_currentLineIndex);
  }

  void resetProgress() {
    _completedLines.clear();
    _currentLineIndex = -1;
    _targetLine = const [];
    _playIndex = 0;
    _totalMistakes = 0;
    state = TrainingState.idle;
    feedback = null;
    hintMove = null;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
    // _moveStats НЕ очищаем — SRS-прогресс переживает reset.
  }

  void clearAllStats() {
    _moveStats.clear();
  }

  void _beginLine(int index) {
    _currentLineIndex = index;
    _targetLine = allLines[index];
    _playIndex = 0;
    hintMove = null;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
    _updateStateFromTurn();
  }

  // ---------- Ходы ----------

  MoveAttemptResult submitUserMove(String playedFen) {
    if (!isUserTurn) {
      return const MoveAttemptResult(correct: false);
    }
    final positionBefore = root.nodeAtPath(playedMoves)?.position;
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
      stats.recordCorrect();
      _playIndex++;
      _correctMoveUci = null;
      _lastMistakeType = MistakeType.none;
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
    _lastMistakeType = mistakeType;
    _correctMoveUci = expectedMove?.uci;
    feedback = mistakeType == MistakeType.soft
        ? 'Этот ход есть в другом варианте. Попробуйте найти правильный для этой ветки.'
        : 'Ошибка! Этот ход не по теории.';
    return MoveAttemptResult(
      correct: false,
      mistakeType: mistakeType,
      correctMoveSan: expectedSan,
      correctMoveUci: expectedMove?.uci,
      stats: stats,
    );
  }

  /// В single-attempt режиме после ошибки принудительно двигаемся дальше.
  void skipAfterMistake() {
    if (state != TrainingState.userTurn) return;
    _playIndex++;
    _correctMoveUci = null;
    _lastMistakeType = MistakeType.none;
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
    final isUser = (side == Side.white) == playAsWhite;
    state = isUser ? TrainingState.userTurn : TrainingState.opponentTurn;
    feedback = isUser ? 'Ваш ход' : 'Соперник думает...';
  }

  Side _sideAt(int index) {
    final firstSide = root.position.turn;
    return index.isEven ? firstSide : firstSide.opposite;
  }

  void _completeLine() {
    _completedLines.add(_currentLineIndex);
    if (_completedLines.length >= totalLines) {
      state = TrainingState.allFinished;
      feedback = 'Все варианты ($totalLines из $totalLines) отработаны! 🎉';
    } else {
      state = TrainingState.lineFinished;
      feedback =
      'Вариант завершён! (${_completedLines.length} из $totalLines)';
    }
  }

  void showHint() {
    hintMove = expectedUserMoveSan;
  }

  void clearHint() {
    hintMove = null;
  }

  // ---------- Диагностика ошибок ----------

  MistakeType _detectMistakeType(String playedFen) {
    final currentNode = root.nodeAtPath(playedMoves);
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
}
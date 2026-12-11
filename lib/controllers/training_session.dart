// lib/controllers/training_session.dart
import 'package:dartchess/dartchess.dart' show Side;
import '../models/opening_tree.dart';

enum TrainingState {
  idle,
  userTurn,
  opponentTurn,
  lineFinished,
  allFinished,
}

class TrainingSession {
  final OpeningNode root;
  final bool playAsWhite;
  final List<List<String>> allLines;

  final Set<int> _completedLines = {};

  int _currentLineIndex = -1;
  List<String> _targetLine = const [];
  int _playIndex = 0;

  int _totalMistakes = 0;

  TrainingState state = TrainingState.idle;
  String? feedback;
  String? hintMove;

  TrainingSession(this.root, {required this.playAsWhite})
      : allLines = root.getAllLines();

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

  /// SAN ожидаемого хода пользователя.
  String? get expectedUserMoveSan =>
      isUserTurn && _playIndex < _targetLine.length
          ? _targetLine[_playIndex]
          : null;

  /// SAN ожидаемого хода соперника.
  String? get expectedOpponentMoveSan =>
      state == TrainingState.opponentTurn && _playIndex < _targetLine.length
          ? _targetLine[_playIndex]
          : null;

  /// FEN позиции, которая должна быть на доске прямо сейчас.
  String get currentFen {
    if (!isLineActive) return root.position.fen;
    final node = root.nodeAtPath(playedMoves);
    return node?.position.fen ?? root.position.fen;
  }

  /// FEN после ожидаемого хода пользователя. Используется для валидации.
  String? get expectedFenAfterUserMove =>
      isUserTurn ? _fenAfterMoveAt(_playIndex) : null;

  /// FEN после ожидаемого хода соперника.
  String? get expectedFenAfterOpponentMove =>
      state == TrainingState.opponentTurn
          ? _fenAfterMoveAt(_playIndex)
          : null;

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

  /// Начинает следующую неотработанную линию.
  /// [skipCurrent] — исключить текущую (для кнопки «Пропустить линию»).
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
  }

  void _beginLine(int index) {
    _currentLineIndex = index;
    _targetLine = allLines[index];
    _playIndex = 0;
    hintMove = null;
    _updateStateFromTurn();
  }

  // ---------- Ходы ----------

  void advanceUserMove() {
    if (!isUserTurn) return;
    _playIndex++;
    feedback = null;
    _updateStateFromTurn();
  }

  void advanceOpponentMove() {
    if (state != TrainingState.opponentTurn) return;
    _playIndex++;
    _updateStateFromTurn();
  }

  void recordMistake() {
    _totalMistakes++;
    feedback = 'Ошибка! Этот ход не по теории.';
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
}
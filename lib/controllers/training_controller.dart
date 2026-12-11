// lib/controllers/training_controller.dart
import 'package:dartchess/dartchess.dart' show Chess;
import 'package:flutter/foundation.dart';
import 'package:flutter_chess_board/flutter_chess_board.dart' hide Chess;
import '../services/pgn_parser.dart';
import 'training_session.dart';

class TrainingController extends ChangeNotifier {
  final ChessBoardController boardController = ChessBoardController();

  TrainingSession? _session;
  bool _isLoaded = false;
  bool _boardLocked = true;
  PlayerColor _boardOrientation = PlayerColor.white;
  String? _error;
  int _generation = 0;

  // ---------- Геттеры ----------
  TrainingSession? get session => _session;
  bool get isLoaded => _isLoaded;
  String? get error => _error;
  int get totalLines => _session?.totalLines ?? 0;
  int get completedLines => _session?.completedLinesCount ?? 0;
  double get progress => _session?.progress ?? 0.0;
  int get mistakes => _session?.mistakes ?? 0;
  String? get feedback => _session?.feedback;
  String? get hint => _session?.hintMove;
  PlayerColor get boardOrientation => _boardOrientation;
  List<String> get playedMoves => _session?.playedMoves ?? const [];
  int get currentLineNumber => (_session?.currentLineIndex ?? -1) + 1;

  bool get isUserTurn => _session?.isUserTurn ?? false;
  bool get isLineFinished => _session?.isLineFinished ?? false;
  bool get isAllFinished => _session?.isAllFinished ?? false;
  bool get canShowHint =>
      isUserTurn && _session?.expectedUserMoveSan != null;
  bool get canRestartLine => _session?.isLineActive ?? false;
  bool get canStartNextLine => _session != null;

  TrainingController() {
    boardController.addListener(_onBoardChanged);
  }

  @override
  void dispose() {
    boardController.removeListener(_onBoardChanged);
    super.dispose();
  }

  // ---------- Загрузка ----------

  void loadPgn(String pgn, {bool playAsWhite = true}) {
    _error = null;
    _session = null;
    _isLoaded = false;

    try {
      final root = PgnParser.parse(pgn);
      final lines = root.getAllLines();

      debugPrint('=== PGN loaded ===');
      debugPrint('Start position FEN: ${root.position.fen}');
      debugPrint('Lines: ${lines.length}');
      for (var i = 0; i < lines.length; i++) {
        debugPrint('  #$i: ${lines[i].join(' ')}');
      }

      if (lines.isEmpty) {
        _error = 'PGN не содержит распознанных вариантов';
        notifyListeners();
        return;
      }

      _boardOrientation =
      playAsWhite ? PlayerColor.white : PlayerColor.black;
      _session = TrainingSession(root, playAsWhite: playAsWhite);
      _isLoaded = true;
      _startNextLine();
    } catch (e, st) {
      _error = 'Ошибка разбора PGN: $e';
      debugPrint('loadPgn error: $e\n$st');
      notifyListeners();
    }
  }

  // ---------- Управление линиями ----------

  /// Переход к следующей линии. Если текущая не завершена — пропускает.
  void nextLine() {
    if (_session == null) return;
    if (_session!.isAllFinished) {
      restartAll();
      return;
    }
    final skip =
        _session!.isUserTurn || _session!.state == TrainingState.opponentTurn;
    _generation++;
    _session!.startNextLine(skipCurrent: skip);
    _syncBoardToSession();
    notifyListeners();
    _maybeOpponentMove();
  }

  void restartLine() {
    if (_session == null) return;
    _generation++;
    _session!.restartLine();
    _syncBoardToSession();
    notifyListeners();
    _maybeOpponentMove();
  }

  void restartAll() {
    if (_session == null) return;
    _generation++;
    _session!.resetProgress();
    _startNextLine();
  }

  void _startNextLine() {
    if (_session == null) return;
    _generation++;
    final gen = _generation;

    final ok = _session!.startNextLine();
    _syncBoardToSession();
    notifyListeners();

    if (ok && gen == _generation) _maybeOpponentMove();
  }

  // ---------- Синхронизация доски ----------

  void _syncBoardToSession() {
    if (_session == null) return;
    _boardLocked = true;
    boardController.loadFen(_session!.currentFen);
    _boardLocked = false;
  }

  void _maybeOpponentMove() {
    if (_session == null) return;
    if (_session!.state != TrainingState.opponentTurn) return;

    final gen = _generation;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (gen != _generation) return;
      if (_session == null) return;
      if (_session!.state != TrainingState.opponentTurn) return;

      final oppSan = _session!.expectedOpponentMoveSan;
      final targetFen = _session!.expectedFenAfterOpponentMove;

      if (oppSan == null || targetFen == null) {
        debugPrint(
            'Cannot compute opponent move (san=$oppSan, fen=$targetFen)');
        _session!.advanceOpponentMove();
        notifyListeners();
        return;
      }

      _boardLocked = true;
      try {
        boardController.makeMoveWithNormalNotation(oppSan);
        if (!_fensEquivalent(boardController.getFen(), targetFen)) {
          boardController.loadFen(targetFen);
        }
      } catch (e) {
        debugPrint(
            'Opponent move SAN "$oppSan" failed: $e — fallback to FEN');
        boardController.loadFen(targetFen);
      }
      _boardLocked = false;

      _session!.advanceOpponentMove();
      notifyListeners();

      if (_session!.state == TrainingState.lineFinished) {
        _scheduleAutoNext();
      }
    });
  }

  void _scheduleAutoNext() {
    final gen = _generation;
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (gen != _generation) return;
      if (_session?.state == TrainingState.lineFinished) {
        _startNextLine();
      }
    });
  }

  // ---------- Реакция на изменение доски ----------

  void _onBoardChanged() {
    if (_boardLocked || _session == null) return;
    if (_session!.state != TrainingState.userTurn) return;

    final currentFen = boardController.getFen();
    final expectedFen = _session!.expectedFenAfterUserMove;

    // Защита от «эха» loadFen: если позиция не изменилась — игнорируем.
    if (expectedFen != null &&
        _fensEquivalent(currentFen, _session!.currentFen)) {
      return;
    }

    if (expectedFen != null && _fensEquivalent(currentFen, expectedFen)) {
      debugPrint('✓ User move correct: $currentFen');
      _session!.advanceUserMove();
      notifyListeners();

      if (_session!.state == TrainingState.opponentTurn) {
        _maybeOpponentMove();
      } else if (_session!.state == TrainingState.lineFinished) {
        _scheduleAutoNext();
      }
    } else {
      debugPrint(
          '✗ User move wrong. Got: $currentFen\n  Expected: $expectedFen');
      _session!.recordMistake();
      _syncBoardToSession();
      notifyListeners();
    }
  }

  // ---------- Сравнение FEN ----------
  //
  // Сравниваем только доску, сторону и рокировки.
  // En passant (поле 4) игнорируется: chess.dart (flutter_chess_board)
  // и dartchess трактуют её по-разному после двойного хода пешки
  // (старый и новый FEN-стандарты).
  // Полушаги и номер хода (поля 5–6) для валидации хода не нужны.

  bool _fensEquivalent(String fen1, String fen2) =>
      _normalizeFen(fen1) == _normalizeFen(fen2);

  String _normalizeFen(String fen) {
    final parts = fen.trim().split(RegExp(r'\s+'));
    if (parts.length < 3) return fen.trim();
    return '${parts[0]} ${parts[1]} ${parts[2]}';
  }

  // ---------- Действия пользователя ----------

  void showHint() {
    _session?.showHint();
    notifyListeners();
    final gen = _generation;
    Future.delayed(const Duration(seconds: 3), () {
      if (gen != _generation) return;
      _session?.clearHint();
      notifyListeners();
    });
  }

  void resetAll() {
    _generation++;
    _session = null;
    _isLoaded = false;
    _error = null;
    _boardLocked = true;
    boardController.loadFen(Chess.initial.fen);
    _boardLocked = false;
    notifyListeners();
  }

  void flipBoard() {
    _boardOrientation = _boardOrientation == PlayerColor.white
        ? PlayerColor.black
        : PlayerColor.white;
    notifyListeners();
  }
}
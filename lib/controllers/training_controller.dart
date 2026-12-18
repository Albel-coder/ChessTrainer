// lib/controllers/training_controller.dart
import 'dart:async';
import 'package:dartchess_webok/dartchess_webok.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_chess_board/flutter_chess_board.dart' hide Chess;
import 'package:shared_preferences/shared_preferences.dart';
import '../services/pgn_parser.dart';
import '../services/storage_services.dart';
import 'training_session.dart';

class TrainingController extends ChangeNotifier {
  final ChessBoardController boardController = ChessBoardController();

  TrainingSession? _session;
  bool _isLoaded = false;
  bool _boardLocked = true;
  PlayerColor _boardOrientation = PlayerColor.white;
  String? _error;
  int _generation = 0;
  String _currentPgnKey = '';
  bool _singleAttempt = false;
  bool _autoStartAtWeakMove = true;
  LineSelectionMode _selectionMode = LineSelectionMode.srs;

  // ---------- Геттеры ----------
  TrainingSession? get session => _session;
  bool get isLoaded => _isLoaded;
  bool get isBoardLocked => _boardLocked;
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
  bool get singleAttempt => _singleAttempt;
  bool get autoStartAtWeakMove => _autoStartAtWeakMove;
  LineSelectionMode get selectionMode => _selectionMode;
  String? get lastSelectionReason => _session?.lastSelectionReason;
  int get dueMovesCount => _session?.dueMovesCount ?? 0;
  List<LineOverview> get lineOverviews =>
      _session?.getLineOverviews() ?? const [];

  bool get isUserTurn => _session?.isUserTurn ?? false;
  bool get isLineFinished => _session?.isLineFinished ?? false;
  bool get isAllFinished => _session?.isAllFinished ?? false;
  bool get canShowHint =>
      isUserTurn && _session?.expectedUserMoveSan != null;
  bool get canRestartLine => _session?.isLineActive ?? false;
  bool get canStartNextLine => _session != null;

  double? get currentAccuracy => _session?.currentMoveStats?.accuracy;
  int get currentWrongInRow =>
      _session?.currentMoveStats?.wrongInRow ?? 0;
  DateTime? get currentLastSeen => _session?.currentMoveStats?.lastSeen;

  List<BoardArrow> get arrows {
    final uci = _session?.correctMoveUci;
    if (uci == null || uci.length < 4) return const [];
    return [
      BoardArrow(from: uci.substring(0, 2), to: uci.substring(2, 4)),
    ];
  }

  TrainingController() {
    boardController.addListener(_onBoardChanged);
    _loadSettings();
  }

  @override
  void dispose() {
    boardController.removeListener(_onBoardChanged);
    super.dispose();
  }

  // ---------- Настройки ----------

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _singleAttempt = prefs.getBool('singleAttempt') ?? false;
      _autoStartAtWeakMove =
          prefs.getBool('autoStartAtWeakMove') ?? true;
      final modeStr = prefs.getString('selectionMode') ?? 'srs';
      _selectionMode = LineSelectionMode.values.firstWhere(
            (m) => m.name == modeStr,
        orElse: () => LineSelectionMode.srs,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleSingleAttempt(bool value) async {
    _singleAttempt = value;
    _session?.singleAttempt = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('singleAttempt', value);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setAutoStartAtWeakMove(bool value) async {
    _autoStartAtWeakMove = value;
    _session?.setAutoStartAtWeakMove(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('autoStartAtWeakMove', value);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setSelectionMode(LineSelectionMode mode) async {
    _selectionMode = mode;
    _session?.setSelectionMode(mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('selectionMode', mode.name);
    } catch (_) {}
    notifyListeners();
  }

  // ---------- Загрузка ----------

  Future<void> loadPgn(String pgn, {bool playAsWhite = true}) async {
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

      _currentPgnKey = _hashPgn(pgn);
      final stats = await StorageService.loadStats(_currentPgnKey);

      _boardOrientation =
      playAsWhite ? PlayerColor.white : PlayerColor.black;
      _session = TrainingSession(
        root,
        playAsWhite: playAsWhite,
        singleAttempt: _singleAttempt,
        initialStats: stats,
      );
      _session!.setSelectionMode(_selectionMode);
      _session!.setAutoStartAtWeakMove(_autoStartAtWeakMove);
      _isLoaded = true;
      _startNextLine();
    } catch (e, st) {
      _error = 'Ошибка разбора PGN: $e';
      debugPrint('loadPgn error: $e\n$st');
      notifyListeners();
    }
  }

  String _hashPgn(String pgn) {
    var h = 0;
    for (var i = 0; i < pgn.length; i++) {
      h = 0x1fffffff & (h * 31 + pgn.codeUnitAt(i));
    }
    return h.toRadixString(16);
  }

  void _saveStatsAsync() {
    if (_session == null) return;
    unawaited(
        StorageService.saveStats(_currentPgnKey, _session!.moveStats));
  }

  // ---------- Управление линиями ----------

  void nextLine() {
    if (_session == null) return;
    if (_session!.isAllFinished) {
      restartAll();
      return;
    }
    final skip = _session!.isUserTurn ||
        _session!.state == TrainingState.opponentTurn;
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
    _session!.restartAll();
    _startNextLine();
  }

  void startLineByIndex(int index) {
    if (_session == null) return;
    _generation++;
    _session!.startLineByIndex(index);
    _syncBoardToSession();
    notifyListeners();
    _maybeOpponentMove();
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
      } catch (_) {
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

    if (expectedFen != null &&
        _fensEquivalent(currentFen, _session!.currentFen)) {
      return;
    }

    final result = _session!.submitUserMove(currentFen);
    _saveStatsAsync();

    if (result.correct) {
      debugPrint('✓ User move correct: $currentFen');
      notifyListeners();

      if (_session!.state == TrainingState.opponentTurn) {
        _maybeOpponentMove();
      } else if (_session!.state == TrainingState.lineFinished) {
        _scheduleAutoNext();
      }
      return;
    }

    debugPrint(
        '✗ User move wrong. Got: $currentFen\n  Expected: $expectedFen\n'
            '  Type: ${result.mistakeType.name}');
    notifyListeners();

    if (_singleAttempt) {
      _boardLocked = true;
      final correctFen = _session!.expectedFenAfterUserMove;
      if (correctFen != null) {
        boardController.loadFen(correctFen);
      }
      notifyListeners();

      final gen = _generation;
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (gen != _generation) return;
        if (_session == null) return;
        _session!.skipAfterMistake();
        _syncBoardToSession();
        notifyListeners();
        _maybeOpponentMove();
      });
    } else {
      _syncBoardToSession();
    }
  }

  // ---------- Сравнение FEN ----------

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

  Future<void> clearStats() async {
    _session?.clearAllStats();
    await StorageService.clearStats(_currentPgnKey);
    notifyListeners();
  }

  void flipBoard() {
    _boardOrientation = _boardOrientation == PlayerColor.white
        ? PlayerColor.black
        : PlayerColor.white;
    notifyListeners();
  }
}

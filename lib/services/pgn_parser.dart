// lib/services/pgn_parser.dart
import 'package:dartchess/dartchess.dart';
import '../models/opening_tree.dart';

class PgnParser {
  /// Парсит первую партию PGN в дерево OpeningNode.
  /// Поддерживает `[FEN "..."]` — тренировка начинается с указанной позиции.
  static OpeningNode parse(String pgnString) {
    final firstGame = _extractFirstGame(pgnString);
    final game = PgnGame.parsePgn(firstGame);

    Position startPosition = Chess.initial;
    final fenHeader = _extractFenHeader(firstGame);
    if (fenHeader != null) {
      try {
        // dartchess 0.15.0: Chess.fromFen отсутствует,
        // используем Chess.fromSetup(Setup.parseFen(...)).
        startPosition = Chess.fromSetup(Setup.parseFen(fenHeader));
      } catch (_) {
        // Невалидный FEN — откатываемся к стандартной позиции.
        // Если PgnGame уже принял этот FEN, мы всё равно можем построить
        // дерево — но позиции после SAN будут неверны. Поэтому в
        // loadPgn выше есть try/catch, а здесь просто fallback.
        startPosition = Chess.initial;
      }
    }

    final root = OpeningNode('start', startPosition);
    _buildTree(game.moves, root);
    return root;
  }

  static String _extractFirstGame(String pgnString) {
    final matches = RegExp(r'\[Event\s').allMatches(pgnString).toList();
    if (matches.length <= 1) return pgnString;
    return pgnString.substring(matches[0].start, matches[1].start);
  }

  static String? _extractFenHeader(String pgnString) {
    final match = RegExp(r'\[FEN\s+"([^"]+)"\]').firstMatch(pgnString);
    return match?.group(1);
  }

  static void _buildTree(PgnNode<PgnNodeData> pgnNode, OpeningNode parent) {
    for (final child in pgnNode.children) {
      final san = child.data.san;
      final move = parent.position.parseSan(san);
      if (move == null) continue;

      final node = parent.children.putIfAbsent(
        san,
            () => OpeningNode(san, parent.position.play(move)),
      );
      _buildTree(child, node);
    }
  }
}
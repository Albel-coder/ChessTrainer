// lib/models/opening_tree.dart
import 'package:dartchess/dartchess.dart';

/// Узел дерева дебютов.
/// Единственный класс OpeningNode в проекте — старый lib/models/opening_node.dart
/// удалён, чтобы не было дубликата с полем `String fenAfter`.
class OpeningNode {
  final String san;
  final Position position;
  final Map<String, OpeningNode> children = {};

  OpeningNode(this.san, this.position);

  bool get isRoot => san == 'start';
  bool get isLeaf => children.isEmpty;

  /// Количество конечных вариантов (листьев) в поддереве.
  int countLeaves() {
    if (isLeaf) return isRoot ? 0 : 1;
    var total = 0;
    for (final c in children.values) {
      total += c.countLeaves();
    }
    return total;
  }

  /// Все пути от корня до каждого листа (список SAN-ходов).
  List<List<String>> getAllLines([List<String> path = const []]) {
    final next = isRoot ? <String>[] : [...path, san];
    if (isLeaf) return next.isEmpty ? [] : [next];
    final out = <List<String>>[];
    for (final c in children.values) {
      out.addAll(c.getAllLines(next));
    }
    return out;
  }

  /// Найти узел по последовательности SAN-ходов.
  OpeningNode? nodeAtPath(List<String> moves) {
    OpeningNode? node = this;
    for (final m in moves) {
      node = node?.children[m];
      if (node == null) return null;
    }
    return node;
  }
}
class OpeningNode {
  final String san;       // Ход в нотации SAN (или 'start' для корня)
  final String fenAfter;  // FEN-позиция ПОСЛЕ этого хода
  final Map<String, OpeningNode> children = {};

  OpeningNode(this.san, this.fenAfter);

  /// Считает количество конечных вариантов (листьев)
  int countLines() {
    if (children.isEmpty) return san == 'start' ? 0 : 1;
    int total = 0;
    for (final child in children.values) {
      total += child.countLines();
    }
    return total;
  }

  /// Все пути от корня до каждого листа
  List<List<String>> getAllLines([List<String> currentPath = const []]) {
    final nextPath = san == 'start' ? <String>[] : [...currentPath, san];
    if (children.isEmpty) {
      return nextPath.isEmpty ? [] : [nextPath];
    }
    final lines = <List<String>>[];
    for (final child in children.values) {
      lines.addAll(child.getAllLines(nextPath));
    }
    return lines;
  }
}
// lib/main.dart
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_chess_board/flutter_chess_board.dart' hide Color;
import 'package:file_picker/file_picker.dart';
import 'controllers/training_controller.dart';
import 'controllers/training_session.dart' show MistakeType;

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chess Trainer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: const ChessBoardScreen(),
    );
  }
}

class ChessBoardScreen extends StatefulWidget {
  const ChessBoardScreen({super.key});

  @override
  State<ChessBoardScreen> createState() => _ChessBoardScreenState();
}

class _ChessBoardScreenState extends State<ChessBoardScreen> {
  final TrainingController _training = TrainingController();

  @override
  void dispose() {
    _training.dispose();
    super.dispose();
  }

  Future<void> _pickAndLoadPgn() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pgn', 'txt'],
        withData: true,
      );
      if (result == null || result.files.single.bytes == null) return;
      final pgn = utf8.decode(result.files.single.bytes!);

      if (!mounted) return;
      final choice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('За кого тренируемся?'),
          content: const Text('Выберите сторону, за которую вы играете.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Белые'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Чёрные'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      await _training.loadPgn(pgn, playAsWhite: choice);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка загрузки файла: $e')),
      );
    }
  }

  Future<void> _showSettings() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Настройки тренировки'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('Одна попытка'),
                subtitle: const Text(
                    'После ошибки сразу переходим к следующему ходу, '
                        'показывая стрелку правильного ответа.'),
                value: _training.singleAttempt,
                onChanged: (v) {
                  _training.toggleSingleAttempt(v);
                  setLocal(() {});
                },
              ),
              ListTile(
                title: const Text('Очистить статистику'),
                subtitle: const Text(
                    'Удаляет SRS-прогресс для этого PGN.'),
                trailing: const Icon(Icons.delete_outline),
                onTap: () async {
                  await _training.clearStats();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Chess Trainer'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            icon: const Icon(Icons.upload_file),
            tooltip: 'Загрузить PGN',
            onPressed: _pickAndLoadPgn,
          ),
          AnimatedBuilder(
            animation: _training,
            builder: (context, _) => IconButton(
              icon: const Icon(Icons.lightbulb_outline),
              tooltip: 'Подсказка',
              onPressed: _training.canShowHint ? _training.showHint : null,
            ),
          ),
          AnimatedBuilder(
            animation: _training,
            builder: (context, _) => IconButton(
              icon: const Icon(Icons.flip),
              tooltip: 'Перевернуть доску',
              onPressed: _training.flipBoard,
            ),
          ),
          AnimatedBuilder(
            animation: _training,
            builder: (context, _) => IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Настройки',
              onPressed: _training.isLoaded ? _showSettings : null,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Сбросить всё',
            onPressed: _training.resetAll,
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth - 24;
            final availableHeight = constraints.maxHeight - 320;
            final minAvailable = availableWidth < availableHeight
                ? availableWidth
                : availableHeight;
            final boardSize = minAvailable.clamp(240.0, 620.0);

            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: AnimatedBuilder(
                    animation: _training,
                    builder: (context, _) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildStatusBanner(),
                          SizedBox(
                            width: boardSize,
                            height: boardSize,
                            child: ChessBoard(
                              controller: _training.boardController,
                              boardColor: BoardColor.brown,
                              boardOrientation: _training.boardOrientation,
                              arrows: _training.arrows,
                              enableUserMoves: _training.isLoaded &&
                                  _training.isUserTurn &&
                                  !_training.isBoardLocked,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (_training.isLoaded) _buildProgress(boardSize),
                          const SizedBox(height: 12),
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildStatusBanner() {
    if (!_training.isLoaded) {
      final err = _training.error;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        child: Text(
          err ?? 'Загрузите PGN для начала тренировки',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: err != null ? Colors.red : Colors.black54,
          ),
        ),
      );
    }

    final mistakeType = _training.session?.lastMistakeType;
    final Color bg;
    final Color fg;
    if (_training.isAllFinished) {
      bg = Colors.green.shade100;
      fg = Colors.green.shade900;
    } else if (_training.isLineFinished) {
      bg = Colors.blue.shade100;
      fg = Colors.blue.shade900;
    } else if (mistakeType == MistakeType.soft) {
      bg = Colors.amber.shade100;
      fg = Colors.amber.shade900;
    } else if (mistakeType == MistakeType.hard) {
      bg = Colors.red.shade100;
      fg = Colors.red.shade900;
    } else if (_training.isUserTurn) {
      bg = Colors.indigo.shade50;
      fg = Colors.indigo.shade900;
    } else {
      bg = Colors.grey.shade200;
      fg = Colors.black87;
    }

    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
      child: Text(
        _training.feedback ?? '',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildProgress(double boardSize) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: boardSize),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Линия ${_training.currentLineNumber}/${_training.totalLines}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Отработано: ${_training.completedLines}/${_training.totalLines}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Ошибок: ${_training.mistakes}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _training.mistakes > 0
                        ? Colors.red
                        : Colors.black87,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _training.progress,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: Colors.grey.shade300,
              color: Colors.indigo,
            ),
            const SizedBox(height: 8),
            _buildMoveStatsRow(),
            if (_training.hint != null) ...[
              const SizedBox(height: 8),
              Text(
                'Подсказка: ${_training.hint}',
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ],
            const SizedBox(height: 10),
            _buildMoveList(),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _training.canRestartLine
                      ? _training.restartLine
                      : null,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Заново'),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _training.canStartNextLine
                      ? _training.nextLine
                      : null,
                  icon: Icon(_training.isAllFinished
                      ? Icons.replay
                      : Icons.skip_next),
                  label: Text(
                    _training.isAllFinished
                        ? 'Начать заново'
                        : _training.isLineFinished
                        ? 'Следующий вариант'
                        : 'Пропустить линию',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMoveStatsRow() {
    final accuracy = _training.currentAccuracy;
    final wrongInRow = _training.currentWrongInRow;
    final lastSeen = _training.currentLastSeen;

    if (accuracy == null && wrongInRow == 0 && lastSeen == null) {
      return const SizedBox.shrink();
    }

    String lastSeenLabel = '—';
    if (lastSeen != null) {
      final diff = DateTime.now().difference(lastSeen);
      if (diff.inMinutes < 1) {
        lastSeenLabel = 'только что';
      } else if (diff.inHours < 1) {
        lastSeenLabel = '${diff.inMinutes} мин назад';
      } else if (diff.inDays < 1) {
        lastSeenLabel = '${diff.inHours} ч назад';
      } else {
        lastSeenLabel = '${diff.inDays} дн назад';
      }
    }

    return Wrap(
      spacing: 12,
      alignment: WrapAlignment.center,
      children: [
        if (accuracy != null)
          _statChip(
            'Accuracy',
            '${(accuracy * 100).toStringAsFixed(0)}%',
            accuracy >= 0.7 ? Colors.green : Colors.orange,
          ),
        if (wrongInRow > 0)
          _statChip(
            'Wrong in row',
            '$wrongInRow',
            wrongInRow >= 2 ? Colors.red : Colors.orange,
          ),
        if (lastSeen != null)
          _statChip('Last seen', lastSeenLabel, Colors.blueGrey),
      ],
    );
  }

  Widget _statChip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label: ',
              style: TextStyle(fontSize: 12, color: color)),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMoveList() {
    final moves = _training.playedMoves;
    if (moves.isEmpty) {
      return const Text(
        'Ходов ещё нет',
        style: TextStyle(fontStyle: FontStyle.italic, color: Colors.black54),
      );
    }

    final buffer = StringBuffer();
    for (var i = 0; i < moves.length; i++) {
      if (i.isEven) buffer.write('${i ~/ 2 + 1}. ');
      buffer.write('${moves[i]} ');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        buffer.toString().trim(),
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 14,
          height: 1.4,
        ),
      ),
    );
  }
}
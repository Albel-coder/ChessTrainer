// lib/services/storage_service.dart
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/move_stats.dart';

class StorageService {
  static const String _statsPrefix = 'move_stats_';

  static Future<void> saveStats(
      String key, Map<String, MoveStats> stats) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = jsonEncode(
        stats.map((k, v) => MapEntry(k, v.toJson())),
      );
      await prefs.setString('$_statsPrefix$key', json);
    } catch (_) {}
  }

  static Future<Map<String, MoveStats>> loadStats(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_statsPrefix$key');
      if (raw == null) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
            (k, v) =>
            MapEntry(k, MoveStats.fromJson(v as Map<String, dynamic>)),
      );
    } catch (_) {
      return {};
    }
  }

  static Future<void> clearStats(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_statsPrefix$key');
    } catch (_) {}
  }
}

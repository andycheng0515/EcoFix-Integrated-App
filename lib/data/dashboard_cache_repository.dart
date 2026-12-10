import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/dashboard_statistics.dart';

// Previously synchronised dashboard statistics.
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.statistics,
    required this.savedAt,
  });

  final DashboardStatistics statistics;
  final DateTime savedAt;
}

class DashboardCacheRepository {
  DashboardCacheRepository._();

  static const String _databaseName =
      'ecofix_dashboard.db';

  static const int _databaseVersion = 1;

  static Future<Database>? _opening;

  // Open the dashboard cache database.
  static Future<Database> _database() async {
    final existing = _opening;

    if (existing != null) {
      return existing;
    }

    final opening = _openDatabase();

    _opening = opening;

    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) {
        _opening = null;
      }

      rethrow;
    }
  }

  // Create or open the SQLite database.
  static Future<Database> _openDatabase() async {
    final root = await getDatabasesPath();

    final databasePath = p.join(
      root,
      _databaseName,
    );

    return openDatabase(
      databasePath,
      version: _databaseVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE dashboard_cache (
            user_id TEXT PRIMARY KEY,
            total_reports INTEGER NOT NULL,
            pending INTEGER NOT NULL,
            in_progress INTEGER NOT NULL,
            resolved INTEGER NOT NULL,
            saved_at TEXT NOT NULL
          )
        ''');
      },
    );
  }

  // Retrieve statistics for one specific user.
  static Future<DashboardSnapshot?> read(
      String userId,
      ) async {
    if (userId.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final db = await _database();

    final rows = await db.query(
      'dashboard_cache',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    final row = rows.first;

    final statistics =
    DashboardStatistics.fromJson({
      'totalReports': row['total_reports'],
      'pending': row['pending'],
      'inProgress': row['in_progress'],
      'resolved': row['resolved'],
    });

    return DashboardSnapshot(
      statistics: statistics,

      savedAt: DateTime.parse(
        row['saved_at'] as String,
      ).toLocal(),
    );
  }

  // Save or update statistics for one specific user.
  static Future<DateTime> save(
      String userId,
      DashboardStatistics statistics,
      ) async {
    if (userId.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final savedAt = DateTime.now().toUtc();

    final db = await _database();

    await db.insert(
      'dashboard_cache',
      {
        'user_id': userId,
        'total_reports': statistics.totalReports,
        'pending': statistics.pending,
        'in_progress': statistics.inProgress,
        'resolved': statistics.resolved,
        'saved_at': savedAt.toIso8601String(),
      },
      conflictAlgorithm:
      ConflictAlgorithm.replace,
    );

    return savedAt.toLocal();
  }

  // Remove cached statistics for one specific user
  // after an explicit authentication or access rejection.
  static Future<void> remove(
      String userId,
      ) async {
    if (userId.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final db = await _database();

    await db.delete(
      'dashboard_cache',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
  }
}
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/ecofix_report.dart';

class ReportRepository {
  ReportRepository({
    required this.userId,
  });

  final String userId;

  // Version 1: Original report database.
  // Version 2: Added protected image URL.
  // Version 3: Added custom issue category.
  static const int _databaseVersion = 3;

  Database? _db;

  bool _closed = false;

  Future<void> _pending = Future<void>.value();

  // Execute database operations sequentially.
  Future<T> _run<T>(
      Future<T> Function() action,
      ) {
    if (_closed) {
      return Future<T>.error(
        StateError('Report repository is closed.'),
      );
    }

    final result = _pending.then<T>(
          (_) => action(),
    );

    _pending = result.then<void>(
          (_) {},
      onError: (
          Object error,
          StackTrace stackTrace,
          ) {},
    );

    return result;
  }

  // Open a separate SQLite database for each user.
  Future<Database> _database() async {
    final existing = _db;

    if (existing != null) {
      return existing;
    }

    final root = await getDatabasesPath();

    final safeUserId = base64Url.encode(
      utf8.encode(userId),
    );

    final databasePath = p.join(
      root,
      'ecofix_$safeUserId.db',
    );

    final database = await openDatabase(
      databasePath,

      version: _databaseVersion,

      // Create a new Version 3 database.
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE reports (
            id TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            description TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at TEXT NOT NULL,
            latitude REAL,
            longitude REAL,
            image_path TEXT,
            is_demo INTEGER NOT NULL DEFAULT 0,
            image_url TEXT,
            custom_category TEXT
          )
        ''');
      },

      // Upgrade existing databases without
      // deleting previously cached reports.
      onUpgrade: (
          db,
          oldVersion,
          newVersion,
          ) async {
        // Version 1 to Version 2:
        // Add protected image URL support.
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE reports '
                'ADD COLUMN image_url TEXT',
          );
        }

        // Version 2 to Version 3:
        // Add custom issue category support.
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE reports '
                'ADD COLUMN custom_category TEXT',
          );
        }
      },
    );

    _db = database;

    return database;
  }

  // Retrieve all available locally cached reports.
  Future<List<EcoFixReport>> getAll() {
    return _run(() async {
      final db = await _database();

      final rows = await db.query(
        'reports',
        where: 'is_demo = ?',
        whereArgs: [0],
      );

      final reports = rows
          .map(
            (row) => EcoFixReport.fromMap(row),
      )
          .toList();

      reports.sort(
            (a, b) => b.createdAt.compareTo(
          a.createdAt,
        ),
      );

      return reports;
    });
  }

  // Save or update one confirmed report.
  Future<void> save(
      EcoFixReport report,
      ) {
    return _run(() async {
      final db = await _database();

      await db.insert(
        'reports',
        report.toMap(),
        conflictAlgorithm:
        ConflictAlgorithm.replace,
      );
    });
  }

  // Save the complete report list returned by the API.
  // A transaction prevents partially updated snapshots.
  Future<void> replaceAll(
      List<EcoFixReport> reports,
      ) {
    final snapshot = List<EcoFixReport>.of(
      reports,
    );

    return _run(() async {
      final db = await _database();

      await db.transaction((transaction) async {
        await transaction.delete('reports');

        final batch = transaction.batch();

        for (final report in snapshot) {
          if (!report.isDemo) {
            batch.insert(
              'reports',
              report.toMap(),
              conflictAlgorithm:
              ConflictAlgorithm.replace,
            );
          }
        }

        await batch.commit(
          noResult: true,
        );
      });
    });
  }

  // Finish queued database operations before closing.
  Future<void> close() async {
    if (_closed) return;

    _closed = true;

    await _pending;

    final database = _db;

    _db = null;

    if (database != null) {
      await database.close();
    }
  }
}
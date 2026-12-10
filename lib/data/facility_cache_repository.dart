import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/facility.dart';

// A previously synchronised facility snapshot.
class FacilitySnapshot {
  const FacilitySnapshot({
    required this.facilities,
    required this.savedAt,
  });

  final List<EcoFacility> facilities;
  final DateTime savedAt;
}

class FacilityCacheRepository {
  FacilityCacheRepository._();

  static const String _databaseName =
      'ecofix_facilities.db';

  static const int _databaseVersion = 1;

  static Future<Database>? _opening;

  // Open the shared public facility database.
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
          CREATE TABLE facility_cache (
            id INTEGER PRIMARY KEY,
            facilities_json TEXT NOT NULL,
            saved_at TEXT NOT NULL
          )
        ''');
      },
    );
  }

  // Retrieve the previously saved facility snapshot.
  static Future<FacilitySnapshot?> read() async {
    final db = await _database();

    final rows = await db.query(
      'facility_cache',
      where: 'id = ?',
      whereArgs: [1],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    final row = rows.first;

    final rawFacilities = jsonDecode(
      row['facilities_json'] as String,
    );

    if (rawFacilities is! List) {
      throw const FormatException(
        'Invalid facility cache.',
      );
    }

    final facilities = <EcoFacility>[];

    for (final item in rawFacilities) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
          'Invalid cached facility.',
        );
      }

      final facility = EcoFacility.fromJson(
        item,
      );

      if (facility.isActive) {
        facilities.add(facility);
      }
    }

    return FacilitySnapshot(
      facilities: facilities,

      savedAt: DateTime.parse(
        row['saved_at'] as String,
      ).toLocal(),
    );
  }

  // Save the latest cloud facility snapshot.
  static Future<DateTime> save(
      List<EcoFacility> facilities,
      ) async {
    final data = facilities
        .where(
          (facility) => facility.isActive,
    )
        .map(
          (facility) => <String, dynamic>{
        'id': facility.id,
        'name': facility.name,
        'type': facility.type,
        'description': facility.notes,
        'latitude':
        facility.location.latitude,
        'longitude':
        facility.location.longitude,
        'isDemo': facility.isDemo,
        'isActive': facility.isActive,
      },
    )
        .toList();

    final savedAt = DateTime.now().toUtc();

    final db = await _database();

    // Replace the snapshot in a single database write.
    await db.insert(
      'facility_cache',
      {
        'id': 1,
        'facilities_json': jsonEncode(data),
        'saved_at': savedAt.toIso8601String(),
      },
      conflictAlgorithm:
      ConflictAlgorithm.replace,
    );

    return savedAt.toLocal();
  }
}
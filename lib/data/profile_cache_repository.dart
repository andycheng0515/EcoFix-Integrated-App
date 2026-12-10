import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

// ==========================================
// Cached User Profile
// ==========================================

class CachedUserProfile {
  const CachedUserProfile({
    required this.uid,
    required this.name,
    required this.email,
    required this.role,
    this.phoneNumber,
  });

  final String uid;
  final String name;
  final String email;
  final String role;

  final String? phoneNumber;
}

// ==========================================
// Cached Profile Avatar
// ==========================================

class CachedProfileAvatar {
  const CachedProfileAvatar({
    required this.uid,
    required this.bytes,
    required this.mimeType,
    required this.savedAt,
  });

  final String uid;
  final Uint8List bytes;
  final String mimeType;
  final DateTime savedAt;
}

// ==========================================
// SQLite Profile Cache Repository
// ==========================================

class ProfileCacheRepository {
  ProfileCacheRepository._();

  // Version 1: Basic profile information.
  // Version 2: Optional phone number.
  // Version 3: Offline profile picture cache.
  static const int _databaseVersion = 3;

  static const int _maxAvatarBytes =
      5 * 1024 * 1024;

  // Store large images in smaller database rows.
  static const int _chunkSize = 256 * 1024;

  static const Set<String> _allowedMimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  static Future<Database>? _opening;

  // ==========================================
  // Open Database
  // ==========================================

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

    return openDatabase(
      p.join(root, 'ecofix_profiles.db'),

      version: _databaseVersion,

      // Create the latest database for new users.
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE profile_cache (
            user_id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            email TEXT NOT NULL,
            role TEXT NOT NULL,
            saved_at TEXT NOT NULL,
            phone_number TEXT
          )
        ''');

        await _createAvatarTables(db);
      },

      // Preserve existing data during migration.
      onUpgrade: (
          db,
          oldVersion,
          newVersion,
          ) async {
        // Version 1 -> Version 2.
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE profile_cache '
                'ADD COLUMN phone_number TEXT',
          );
        }

        // Version 2 -> Version 3.
        if (oldVersion < 3) {
          await _createAvatarTables(db);
        }
      },
    );
  }

  // ==========================================
  // Create Avatar Cache Tables
  // ==========================================

  static Future<void> _createAvatarTables(
      DatabaseExecutor db,
      ) async {
    // Store metadata for one avatar per Firebase UID.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS profile_avatar_cache (
        user_id TEXT PRIMARY KEY,
        mime_type TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        saved_at TEXT NOT NULL
      )
    ''');

    // Store image bytes in smaller chunks.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS profile_avatar_chunks (
        user_id TEXT NOT NULL,
        chunk_index INTEGER NOT NULL,
        image_bytes BLOB NOT NULL,
        PRIMARY KEY (user_id, chunk_index)
      )
    ''');
  }

  // ==========================================
  // Read Cached User Profile
  // ==========================================

  static Future<CachedUserProfile?> read(
      String uid,
      ) async {
    if (uid.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final db = await _database();

    final rows = await db.query(
      'profile_cache',

      where: 'user_id = ?',

      whereArgs: [uid],

      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    final row = rows.first;

    return CachedUserProfile(
      uid: row['user_id'] as String,

      name: row['name'] as String,

      email: row['email'] as String,

      role: row['role'] as String,

      phoneNumber:
      row['phone_number'] as String?,
    );
  }

  // ==========================================
  // Save Cached User Profile
  // ==========================================

  static Future<void> save(
      CachedUserProfile profile,
      ) async {
    if (profile.uid.isEmpty ||
        profile.name.trim().isEmpty ||
        profile.email.trim().isEmpty ||
        profile.role.trim().isEmpty) {
      throw ArgumentError('Invalid user profile.');
    }

    final db = await _database();

    final phone = profile.phoneNumber?.trim();

    await db.insert(
      'profile_cache',

      {
        'user_id': profile.uid,

        'name': profile.name,

        'email': profile.email,

        'role': profile.role,

        'phone_number':
        phone == null || phone.isEmpty
            ? null
            : phone,

        'saved_at':
        DateTime.now().toUtc().toIso8601String(),
      },

      conflictAlgorithm:
      ConflictAlgorithm.replace,
    );
  }

  // ==========================================
  // Read Cached Profile Picture
  // ==========================================

  static Future<CachedProfileAvatar?> readAvatar(
      String uid,
      ) async {
    if (uid.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final db = await _database();

    return db.transaction<CachedProfileAvatar?>(
          (transaction) async {
        final rows = await transaction.query(
          'profile_avatar_cache',

          where: 'user_id = ?',

          whereArgs: [uid],

          limit: 1,
        );

        if (rows.isEmpty) {
          return null;
        }

        final metadata = rows.first;

        final size = metadata['size_bytes'];

        final mimeType = metadata['mime_type'];

        final savedAtValue = metadata['saved_at'];

        // Validate stored metadata.
        if (metadata['user_id'] != uid ||
            size is! int ||
            size <= 0 ||
            size > _maxAvatarBytes ||
            mimeType is! String ||
            !_allowedMimeTypes.contains(mimeType) ||
            savedAtValue is! String) {
          throw const FormatException(
            'Invalid cached profile picture metadata.',
          );
        }

        final savedAt =
        DateTime.tryParse(savedAtValue);

        if (savedAt == null) {
          throw const FormatException(
            'Invalid profile picture cache date.',
          );
        }

        final chunkCount =
            (size + _chunkSize - 1) ~/ _chunkSize;

        final builder = BytesBuilder(copy: false);

        // Retrieve one chunk at a time.
        for (int index = 0;
        index < chunkCount;
        index++) {
          final chunks = await transaction.query(
            'profile_avatar_chunks',

            columns: ['image_bytes'],

            where:
            'user_id = ? AND chunk_index = ?',

            whereArgs: [uid, index],

            limit: 1,
          );

          if (chunks.length != 1) {
            throw const FormatException(
              'Cached profile picture is incomplete.',
            );
          }

          final bytes = chunks.first['image_bytes'];

          final remaining =
              size - builder.length;

          final expectedLength =
          remaining > _chunkSize
              ? _chunkSize
              : remaining;

          if (bytes is! Uint8List ||
              bytes.length != expectedLength) {
            throw const FormatException(
              'Invalid profile picture cache chunk.',
            );
          }

          builder.add(bytes);
        }

        final image = builder.takeBytes();

        if (image.length != size) {
          throw const FormatException(
            'Cached profile picture size mismatch.',
          );
        }

        return CachedProfileAvatar(
          uid: uid,

          bytes: image,

          mimeType: mimeType,

          savedAt: savedAt.toLocal(),
        );
      },
    );
  }

  // ==========================================
  // Save Verified Profile Picture
  // ==========================================

  static Future<bool> saveAvatar(
      CachedProfileAvatar avatar, {
        required bool Function() isCurrent,
      }) async {
    if (avatar.uid.isEmpty ||
        avatar.bytes.isEmpty ||
        avatar.bytes.length > _maxAvatarBytes ||
        !_allowedMimeTypes.contains(avatar.mimeType)) {
      throw ArgumentError(
        'Invalid profile picture cache data.',
      );
    }

    if (!isCurrent()) {
      return false;
    }

    final db = await _database();

    return db.transaction<bool>(
          (transaction) async {
        // Recheck session before writing.
        if (!isCurrent()) {
          return false;
        }

        // Remove the previous avatar atomically.
        await _deleteAvatarRows(
          transaction,
          avatar.uid,
        );

        await transaction.insert(
          'profile_avatar_cache',

          {
            'user_id': avatar.uid,

            'mime_type': avatar.mimeType,

            'size_bytes': avatar.bytes.length,

            'saved_at':
            avatar.savedAt
                .toUtc()
                .toIso8601String(),
          },
        );

        // Split the picture into smaller chunks.
        final batch = transaction.batch();

        int index = 0;

        for (
        int offset = 0;
        offset < avatar.bytes.length;
        offset += _chunkSize
        ) {
          final proposedEnd =
              offset + _chunkSize;

          final end =
          proposedEnd > avatar.bytes.length
              ? avatar.bytes.length
              : proposedEnd;

          final chunk = Uint8List.sublistView(
            avatar.bytes,
            offset,
            end,
          );

          batch.insert(
            'profile_avatar_chunks',

            {
              'user_id': avatar.uid,

              'chunk_index': index,

              'image_bytes': chunk,
            },
          );

          index++;
        }

        await batch.commit(
          noResult: true,
        );

        // Roll back if the session changed.
        if (!isCurrent()) {
          throw StateError(
            'Profile avatar session changed.',
          );
        }

        return true;
      },
    );
  }

  // ==========================================
  // Delete Cached Avatar Rows
  // ==========================================

  static Future<void> _deleteAvatarRows(
      DatabaseExecutor db,
      String uid,
      ) async {
    await db.delete(
      'profile_avatar_chunks',

      where: 'user_id = ?',

      whereArgs: [uid],
    );

    await db.delete(
      'profile_avatar_cache',

      where: 'user_id = ?',

      whereArgs: [uid],
    );
  }

  // ==========================================
  // Remove Cached Profile Picture Only
  // ==========================================

  static Future<bool> removeAvatar(
      String uid, {
        required bool Function() isCurrent,
      }) async {
    if (uid.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    if (!isCurrent()) {
      return false;
    }

    final db = await _database();

    return db.transaction<bool>(
          (transaction) async {
        if (!isCurrent()) {
          return false;
        }

        await _deleteAvatarRows(
          transaction,
          uid,
        );

        return true;
      },
    );
  }

  // ==========================================
  // Remove Complete Cached User Profile
  // ==========================================

  // Used by AuthViewModel during logout
  // and authentication session rejection.
  static Future<void> remove(
      String uid,
      ) async {
    if (uid.isEmpty) {
      throw ArgumentError('Invalid user ID.');
    }

    final db = await _database();

    await db.transaction(
          (transaction) async {
        // Remove cached avatar data.
        await _deleteAvatarRows(
          transaction,
          uid,
        );

        // Remove cached personal information.
        await transaction.delete(
          'profile_cache',

          where: 'user_id = ?',

          whereArgs: [uid],
        );
      },
    );
  }
}
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'api_service.dart';

class PushDeviceService {
  PushDeviceService._();

  static int _operation = 0;

  static Future<void> register({
    required String expectedUid,
    required String fid,
  }) {
    return _sync(expectedUid, fid);
  }

  // Call after stopping the listener, before Firebase sign-out.
  static Future<void> unregister({required String expectedUid}) {
    return _sync(expectedUid, null);
  }

  static Future<Database> _database() async {
    final root = await getDatabasesPath();

    return openDatabase(
      p.join(root, 'ecofix_push_device.db'),
      version: 1,
      onCreate: (db, version) async {
        final random = Random.secure();

        final key = List.generate(
          32,
              (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();

        await db.execute('''
          CREATE TABLE installation (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            deviceKey TEXT NOT NULL,
            revision INTEGER NOT NULL CHECK (revision BETWEEN 0 AND 9007199254740991)
          )
        ''');

        await db.rawInsert(
          'INSERT INTO installation VALUES (1, ?, 0)',
          [key],
        );

        await db.execute('''
          CREATE TABLE targets (
            fid TEXT NOT NULL,
            uid TEXT NOT NULL,
            revision INTEGER NOT NULL,
            PRIMARY KEY (fid, uid)
          )
        ''');
      },
    );
  }

  static Future<void> _sync(String uid, String? fid) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    if (uid.isEmpty || FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Push account changed.');
    }

    if (fid != null && !RegExp(r'^[A-Za-z0-9_-]{11,128}$').hasMatch(fid)) {
      throw const FormatException('Invalid push installation ID.');
    }

    final operation = ++_operation;

    void checkSession() {
      if (operation != _operation ||
          FirebaseAuth.instance.currentUser?.uid != uid) {
        throw StateError('Push operation superseded.');
      }
    }

    final db = await _database();

    final plan = await db.transaction((tx) async {
      checkSession();

      await tx.rawUpdate(
        'UPDATE installation SET revision = revision + 1',
      );

      final state = (
          await tx.rawQuery('SELECT * FROM installation')
      ).single;

      final revision = state['revision'] as int;

      // Keep the FID even if the server response is lost.
      if (fid != null) {
        await tx.rawInsert(
          'INSERT OR REPLACE INTO targets (fid, uid, revision) VALUES (?, ?, ?)',
          [fid, uid, revision],
        );
      }

      final targets = await tx.rawQuery(
        'SELECT fid FROM targets WHERE uid = ?',
        [uid],
      );

      checkSession();

      return (
      key: state['deviceKey'] as String,
      revision: revision,
      rows: targets,
      );
    });

    checkSession();

    await Future.wait<void>(plan.rows.map((row) async {
      final target = row['fid'] as String;
      final enable = target == fid;

      final response = await ApiService.post(
        enable
            ? '/api/push-devices/register'
            : '/api/push-devices/unregister',
        {
          'fid': target,
          'deviceKey': plan.key,
          'revision': plan.revision,
        },
        expectedUid: uid,
      );

      if (response['success'] != true ||
          response['enabled'] != enable) {
        throw StateError('Push device update was not confirmed.');
      }

      // A late response must not remove a more recent registration.
      if (enable) {
        await db.rawDelete(
          'DELETE FROM targets WHERE fid = ? AND revision < ?',
          [target, plan.revision],
        );
      } else {
        await db.rawDelete(
          'DELETE FROM targets WHERE fid = ? AND uid = ? AND revision <= ?',
          [target, uid, plan.revision],
        );
      }
    }));
  }
}
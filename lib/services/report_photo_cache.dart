import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/api_config.dart';
import '../models/ecofix_report.dart';
import 'api_service.dart';
import 'report_detail_service.dart';

// A downloaded or locally cached photo.
class CachedReportPhoto {
  const CachedReportPhoto({
    required this.bytes,
    required this.isCached,
  });

  final Uint8List bytes;
  final bool isCached;
}

class ReportPhotoCache {
  ReportPhotoCache._();

  static const int _maxImageBytes =
      5 * 1024 * 1024;

  // Only allow offline fallback for temporary
  // network or server failures.
  static bool canUseCachedData(Object error) {
    // Temporary network connection failures.
    if (error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException) {
      return true;
    }

    // Firebase authentication network failures.
    if (error is FirebaseAuthException) {
      return error.code == 'network-request-failed' ||
          error.code == 'too-many-requests';
    }

    if (error is ApiException) {
      // Never fall back to cached data after
      // explicit authentication or access rejection.
      if (error.isAccessDenied ||
          error.statusCode == 404) {
        return false;
      }

      // Use centralised API error classification.
      if (error.statusCode != null ||
          error.kind != ApiFailureKind.unknown) {
        return error.isTemporary;
      }

      // Compatibility with older image request errors
      // that do not yet provide an error classification.
      final message = error.message.toLowerCase();

      return message.contains('timed out') ||
          message.contains('timeout') ||
          message.contains('network connection') ||
          message.contains('unable to connect') ||
          message.contains('could not connect') ||
          message.contains('unreachable');
    }

    // Unexpected or invalid data must not be
    // treated automatically as a network failure.
    return false;
  }

  // Confirm that the same user is still logged in.
  static void _requireUser(String uid) {
    if (FirebaseAuth.instance.currentUser?.uid !=
        uid) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
        kind: ApiFailureKind.authentication,
      );
    }
  }

  // Validate the report ID and protected image endpoint.
  static void _validateReport(
      EcoFixReport report,
      ) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$')
        .hasMatch(report.id)) {
      throw const ApiException(
        'Invalid report ID.',
        kind: ApiFailureKind.validation,
      );
    }

    if (report.imageUrl != null &&
        report.imageUrl !=
            ApiConfig.reportImage(report.id)) {
      throw const ApiException(
        'Invalid report image endpoint.',
        kind: ApiFailureKind.validation,
      );
    }
  }

  // Convert identifiers into safe file names.
  static String _safeName(String value) {
    return base64Url.encode(
      utf8.encode(value),
    );
  }

  // Keep a separate photo directory for each UID.
  static Future<Directory> _directory(
      String uid,
      ) async {
    final root =
    await getApplicationDocumentsDirectory();

    return Directory(
      p.join(
        root.path,
        'report_images',
        _safeName(uid),
      ),
    );
  }

  // Read an existing photo from private storage.
  static Future<Uint8List?> _readCached(
      EcoFixReport report,
      String uid,
      ) async {
    _requireUser(uid);

    final directory = await _directory(uid);

    final safeId = _safeName(report.id);

    final cloudPath = p.join(
      directory.path,
      '$safeId.cloud',
    );

    final allowedLocalPaths = [
      p.join(directory.path, '$safeId.jpg'),
      p.join(directory.path, '$safeId.jpeg'),
      p.join(directory.path, '$safeId.png'),
      p.join(directory.path, '$safeId.webp'),
    ];

    final candidates = <String>[
      if (report.imageUrl != null)
        cloudPath,

      // Preserve previously uploaded local photos.
      if (report.imagePath != null &&
          allowedLocalPaths.contains(
            report.imagePath,
          ))
        report.imagePath!,
    ];

    for (final path in candidates) {
      try {
        final file = File(path);

        if (!await file.exists()) {
          continue;
        }

        final length = await file.length();

        if (length <= 0 ||
            length > _maxImageBytes) {
          continue;
        }

        final bytes = await file.readAsBytes();

        if (bytes.isEmpty ||
            bytes.length > _maxImageBytes) {
          continue;
        }

        _requireUser(uid);

        return bytes;
      } on FileSystemException {
        continue;
      }
    }

    _requireUser(uid);

    return null;
  }

  // Save downloaded bytes using a temporary file.
  static Future<void> _writeCached(
      EcoFixReport report,
      String uid,
      Uint8List bytes,
      ) async {
    _requireUser(uid);

    Directory? temporaryDirectory;

    try {
      final directory = await _directory(uid);

      await directory.create(
        recursive: true,
      );

      _requireUser(uid);

      temporaryDirectory =
      await directory.createTemp('photo_');

      final temporaryFile = File(
        p.join(
          temporaryDirectory.path,
          'download',
        ),
      );

      await temporaryFile.writeAsBytes(
        bytes,
        flush: true,
      );

      _requireUser(uid);

      final destination = p.join(
        directory.path,
        '${_safeName(report.id)}.cloud',
      );

      await temporaryFile.rename(destination);
    } finally {
      if (temporaryDirectory != null) {
        try {
          await temporaryDirectory.delete(
            recursive: true,
          );
        } catch (_) {
          // Temporary file cleanup failed.
        }
      }
    }
  }

  // Retrieve a photo from the cloud or local cache.
  static Future<CachedReportPhoto?> load(
      EcoFixReport report, {
        required String expectedUid,
        bool allowCloudRequest = true,
      }) async {
    _requireUser(expectedUid);

    _validateReport(report);

    // The report does not have an attached photo.
    if (report.imageUrl == null &&
        report.imagePath == null) {
      return null;
    }

    final imageUrl = report.imageUrl;

    // Retrieve the latest protected cloud image.
    if (allowCloudRequest &&
        imageUrl != null &&
        imageUrl.isNotEmpty) {
      try {
        final bytes =
        await ReportDetailService.getReportImage(
          report.id,
          expectedUid: expectedUid,
          imageUrl: imageUrl,
        );

        _requireUser(expectedUid);

        // Cloud viewing should still work if the
        // local storage operation fails.
        try {
          await _writeCached(
            report,
            expectedUid,
            bytes,
          );
        } on FileSystemException {
          // The image is available online,
          // but could not be cached.
        }

        _requireUser(expectedUid);

        return CachedReportPhoto(
          bytes: bytes,
          isCached: false,
        );
      } catch (error) {
        // Notify the authentication layer if
        // the protected photo request rejects
        // the current Firebase session.
        ApiService.reportSessionRejection(
          expectedUid,
          error,
        );

        _requireUser(expectedUid);

        // Do not bypass permission or ownership errors
        // by displaying a locally stored copy.
        if (!canUseCachedData(error)) {
          rethrow;
        }

        // Temporary connection failure:
        // attempt to read the existing photo cache.
        final cached = await _readCached(
          report,
          expectedUid,
        );

        if (cached == null) {
          rethrow;
        }

        return CachedReportPhoto(
          bytes: cached,
          isCached: true,
        );
      }
    }

    // Read local bytes when cloud access is unavailable.
    final cached = await _readCached(
      report,
      expectedUid,
    );

    if (cached == null) {
      return null;
    }

    return CachedReportPhoto(
      bytes: cached,
      isCached: true,
    );
  }
}
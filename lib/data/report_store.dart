import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/api_config.dart';
import '../models/ecofix_report.dart';
import '../services/api_service.dart';
import '../services/report_photo_cache.dart';
import 'report_repository.dart';

// Report submission result could not be confirmed.
class ReportSubmissionUncertain implements Exception {
  @override
  String toString() =>
      'Submission could not be confirmed. '
          'Check your cloud reports before trying again.';
}

// Report was created, but photo upload is pending.
class ReportImageUploadPending implements Exception {
  const ReportImageUploadPending(this.message);

  final String message;

  @override
  String toString() =>
      'Report saved to the cloud. Photo upload could not '
          'be confirmed: $message';
}

// Store a pending image upload for the same report.
class _PendingImageUpload {
  _PendingImageUpload(
      this.draftId,
      this.report,
      this.image,
      );

  final String draftId;
  final EcoFixReport report;
  final PreparedReportImage image;

  bool attempted = false;
}

class ReportStore extends ChangeNotifier {
  ReportStore(this.repository);

  final ReportRepository repository;

  List<EcoFixReport> reports = [];

  bool loading = true;
  bool cloudSynced = false;

  String? error;
  String? cacheWarning;

  bool _disposed = false;
  bool _submitting = false;
  bool _hasCloudSnapshot = false;
  bool _cacheAccessBlocked = false;

  int submissionRevision = 0;
  int _cacheRevision = 0;
  int _syncRequest = 0;

  _PendingImageUpload? _pendingImage;

  // Ensure data belongs to the current account.
  bool get _active =>
      !_disposed &&
          FirebaseAuth.instance.currentUser?.uid ==
              repository.userId;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // Display local cache errors independently.
  void _setCacheWarning(String? message) {
    if (!_active) return;

    cacheWarning = message;
    _safeNotify();
  }

  // Prevent outdated requests from replacing newer data.
  bool _isCurrent(
      int request,
      int revision,
      ) {
    return _active &&
        request == _syncRequest &&
        revision == _cacheRevision;
  }

  // Load SQLite cache and synchronise cloud reports.
  Future<void> initialize() async {
    if (!_active || _submitting) return;

    final request = ++_syncRequest;
    final revision = _cacheRevision;

    loading = true;
    cloudSynced = false;
    error = null;

    _safeNotify();

    List<EcoFixReport> cachedReports = [];

    try {
      // Read SQLite unless cache access was rejected.
      if (!_cacheAccessBlocked) {
        try {
          cachedReports = await repository.getAll();

          debugPrint(
            'SQLite cached reports loaded: '
                '${cachedReports.length}',
          );
        } catch (_) {
          debugPrint(
            'Could not open local report cache.',
          );

          if (_isCurrent(request, revision)) {
            _setCacheWarning(
              'Local report cache is unavailable. '
                  'Cloud synchronisation will continue.',
            );
          }
        }
      }

      if (!_isCurrent(request, revision)) {
        return;
      }

      // Display available cached reports.
      if (!_cacheAccessBlocked &&
          !_hasCloudSnapshot &&
          reports.isEmpty) {
        reports = cachedReports;
        _safeNotify();
      }

      // Preserve existing local photo paths.
      final localPhotos = <String, String>{};

      for (final report in [
        ...cachedReports,
        ...reports,
      ]) {
        final path = report.imagePath;

        if (path != null && path.isNotEmpty) {
          localPhotos[report.id] = path;
        }
      }

      if (!_isCurrent(request, revision)) {
        return;
      }

      // Retrieve the current user's cloud reports.
      final response = await ApiService.get(
        ApiConfig.myReports,
        expectedUid: repository.userId,
      );

      if (!_isCurrent(request, revision)) {
        return;
      }

      final rawReports = response['reports'];

      if (response['success'] != true ||
          rawReports is! List) {
        throw const ApiException(
          'Invalid reports response.',
          kind: ApiFailureKind.invalidResponse,
        );
      }

      final cloudReports = <EcoFixReport>[];

      // Validate ownership and report data.
      for (final item in rawReports) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException(
            'Invalid report data.',
          );
        }

        if (item['userId'] != repository.userId) {
          throw const ApiException(
            'Unexpected report ownership.',
            statusCode: 403,
            kind: ApiFailureKind.forbidden,
          );
        }

        final id = item['id'];

        if (id is! String || id.isEmpty) {
          throw const FormatException(
            'Invalid report ID.',
          );
        }

        cloudReports.add(
          EcoFixReport.fromJson(
            item,
            localImagePath: localPhotos[id],
          ),
        );
      }

      // Sort newest reports first.
      cloudReports.sort(
            (a, b) => b.createdAt.compareTo(
          a.createdAt,
        ),
      );

      if (!_isCurrent(request, revision)) {
        return;
      }

      // Restore access after a verified cloud response.
      reports = cloudReports;

      _cacheAccessBlocked = false;
      _hasCloudSnapshot = true;

      cloudSynced = true;
      error = null;

      _safeNotify();

      // Update the persistent SQLite cache.
      try {
        await repository.replaceAll(
          cloudReports,
        );

        debugPrint(
          'SQLite report snapshot saved: '
              '${cloudReports.length} reports.',
        );

        if (_isCurrent(request, revision)) {
          _setCacheWarning(null);
        }
      } catch (_) {
        debugPrint(
          'Cloud reports loaded, '
              'but SQLite synchronisation failed.',
        );

        if (_isCurrent(request, revision)) {
          _setCacheWarning(
            'Cloud reports loaded successfully, '
                'but offline caching failed. '
                'Some reports may not be available offline.',
          );
        }
      }
    } catch (exception) {
      if (!_isCurrent(request, revision)) {
        return;
      }

      final temporaryFailure =
      ReportPhotoCache.canUseCachedData(
        exception,
      );

      final accessRejected =
          exception is ApiException &&
              (exception.isAccessDenied ||
                  exception.statusCode == 404);

      cloudSynced = false;

      error = exception is ApiException
          ? exception.message
          : 'Could not load cloud reports.';

      if (temporaryFailure) {
        debugPrint(
          'Temporary report synchronisation failure. '
              'Available cache retained.',
        );
      } else {
        reports = [];

        _hasCloudSnapshot = false;
        _cacheAccessBlocked = true;

        debugPrint(
          'Report cache access blocked.',
        );
      }

      _safeNotify();

      // Clear the persistent cache after access rejection.
      if (accessRejected &&
          _isCurrent(request, revision)) {
        try {
          await repository.replaceAll(
            <EcoFixReport>[],
          );

          debugPrint(
            'Rejected report cache cleared.',
          );
        } catch (_) {
          debugPrint(
            'Could not clear rejected report cache.',
          );

          if (_isCurrent(request, revision)) {
            _setCacheWarning(
              'Local cache cleanup failed. '
                  'Cached report access remains blocked.',
            );
          }
        }
      }
    } finally {
      if (_active && request == _syncRequest) {
        loading = false;
        _safeNotify();
      }
    }
  }

  // Cache an individually confirmed report.
  Future<void> _cacheReport(
      EcoFixReport report,
      ) async {
    if (!_active) return;

    reports = [
      report,
      ...reports.where(
            (item) => item.id != report.id,
      ),
    ]..sort(
          (a, b) => b.createdAt.compareTo(
        a.createdAt,
      ),
    );

    _cacheRevision++;

    cloudSynced = false;
    error = null;

    _safeNotify();

    try {
      await repository.save(report);
    } catch (_) {
      debugPrint(
        'Cloud report saved, '
            'but local caching failed.',
      );

      _setCacheWarning(
        'Your report was saved to the cloud, '
            'but local caching failed. '
            'Do not submit the report again.',
      );
    }
  }

  // Save a local photo after confirmed cloud upload.
  Future<String?> _cachePhoto(
      _PendingImageUpload pending,
      ) async {
    if (!_active) return null;

    try {
      final root =
      await getApplicationDocumentsDirectory();

      final uid = base64Url.encode(
        utf8.encode(repository.userId),
      );

      final id = base64Url.encode(
        utf8.encode(pending.report.id),
      );

      final directory = Directory(
        p.join(
          root.path,
          'report_images',
          uid,
        ),
      );

      await directory.create(
        recursive: true,
      );

      if (!_active) return null;

      final file = File(
        p.join(
          directory.path,
          '$id.${pending.image.extension}',
        ),
      );

      await file.writeAsBytes(
        pending.image.bytes,
        flush: true,
      );

      return file.path;
    } catch (_) {
      debugPrint(
        'Photo uploaded, '
            'but local photo caching failed.',
      );

      return null;
    }
  }

  // Upload or retry the same report photo.
  Future<void> _uploadPending(
      _PendingImageUpload pending,
      ) async {
    void requireActive() {
      if (!_active) {
        throw const ApiException(
          'The report was saved, but your '
              'authentication session changed.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );
      }
    }

    requireActive();

    final uid = repository.userId;
    final reportId = pending.report.id;

    final expectedImageUrl =
    ApiConfig.reportImage(reportId);

    final isRetry = pending.attempted;

    EcoFixReport currentReport = pending.report;

    try {
      // Check the cloud before retrying.
      if (isRetry) {
        debugPrint(
          'Checking existing report before photo retry.',
        );

        final response = await ApiService.get(
          ApiConfig.reportDetails(reportId),
          expectedUid: uid,
        );

        requireActive();

        final data = response['report'];

        if (response['success'] != true ||
            data is! Map<String, dynamic> ||
            data['id'] != reportId ||
            data['userId'] != uid) {
          throw const ApiException(
            'Could not verify the existing report.',
            kind: ApiFailureKind.invalidResponse,
          );
        }

        if (!data.containsKey('imageUrl')) {
          throw const ApiException(
            'Could not verify the photo upload status.',
            kind: ApiFailureKind.invalidResponse,
          );
        }

        currentReport = EcoFixReport.fromJson(data);

        final existingImageUrl = data['imageUrl'];

        // Skip uploading if a photo is already attached.
        if (existingImageUrl == expectedImageUrl) {
          debugPrint(
            'Existing cloud photo confirmed. '
                'Upload skipped.',
          );

          await _cacheReport(currentReport);

          requireActive();

          _pendingImage = null;

          return;
        }

        if (existingImageUrl != null) {
          throw const ApiException(
            'Unexpected report image endpoint.',
            kind: ApiFailureKind.invalidResponse,
          );
        }

        debugPrint(
          'No attached cloud photo found. '
              'Retrying the existing report photo.',
        );
      }

      requireActive();

      pending.attempted = true;

      // Upload to the same cloud report ID.
      await ApiService.uploadReportImage(
        reportId,
        pending.image,
        expectedUid: uid,
      );

      requireActive();

      debugPrint(
        'Report photo upload confirmed.',
      );

      final localPath = await _cachePhoto(
        pending,
      );

      requireActive();

      // Preserve category, custom name and description.
      final updatedReport = EcoFixReport(
        id: currentReport.id,
        category: currentReport.category,
        customCategory: currentReport.customCategory,
        description: currentReport.description,
        status: currentReport.status,
        createdAt: currentReport.createdAt,
        latitude: currentReport.latitude,
        longitude: currentReport.longitude,
        imagePath: localPath,
        imageUrl: expectedImageUrl,
        isDemo: false,
      );

      await _cacheReport(updatedReport);

      requireActive();

      _pendingImage = null;

      debugPrint(
        'Report photo operation completed.',
      );
    } catch (error) {
      final message = error is ApiException
          ? error.message
          : 'Unable to complete the photo operation.';

      debugPrint(
        'Report photo operation not confirmed. '
            'Pending upload retained.',
      );

      throw ReportImageUploadPending(message);
    }
  }

  // Submit a community report with an optional photo.
  Future<void> add(
      EcoFixReport report,
      ) async {
    void requireActive({
      bool reportSaved = false,
    }) {
      if (!_active) {
        throw ApiException(
          reportSaved
              ? 'The report was saved, but your session '
              'changed. Log in again to view it.'
              : 'Please log in again.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
          outcome: reportSaved
              ? ApiRequestOutcome.unknown
              : ApiRequestOutcome.notSent,
        );
      }
    }

    requireActive();

    // Prevent simultaneous report submissions.
    if (_submitting) {
      throw const ApiException(
        'A report is already being submitted.',
        statusCode: 409,
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    final revisionBefore = _cacheRevision;

    _submitting = true;

    try {
      final pending = _pendingImage;

      // Retry only the previously failed image.
      if (pending != null) {
        if (pending.draftId != report.id) {
          throw const ApiException(
            'Finish the previous photo upload first.',
            kind: ApiFailureKind.validation,
            outcome: ApiRequestOutcome.notSent,
          );
        }

        // Finish without another photo upload.
        if (report.imagePath == null) {
          requireActive(reportSaved: true);

          _pendingImage = null;

          return;
        }

        await _uploadPending(pending);

        requireActive(reportSaved: true);

        return;
      }

      // ======================================
      // Community Issue Category Validation
      // ======================================

      final category = report.category.trim();

      if (!issueCategories.contains(category)) {
        throw const ApiException(
          'Please select a valid community issue.',
          statusCode: 400,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.notSent,
        );
      }

      // ======================================
      // Custom Category Validation
      // Minimum 10, maximum 60 characters.
      // ======================================

      String? customCategory;

      if (category == otherIssueCategory) {
        final customName =
        report.customCategory?.trim();

        if (!isValidCustomCategory(customName)) {
          throw const ApiException(
            'Specify the issue using '
                '$minCustomCategoryLength to '
                '$maxCustomCategoryLength characters '
                'on one line.',
            statusCode: 400,
            kind: ApiFailureKind.validation,
            outcome: ApiRequestOutcome.notSent,
          );
        }

        customCategory = customName;
      } else {
        if (report.customCategory != null) {
          throw const ApiException(
            'Custom category is only allowed '
                'for Other Issues.',
            statusCode: 400,
            kind: ApiFailureKind.validation,
            outcome: ApiRequestOutcome.notSent,
          );
        }

        customCategory = null;
      }

      // ======================================
      // Optional Description Validation
      // Empty descriptions are allowed.
      // ======================================

      final description =
      report.description.trim();

      if (description.length > 400) {
        throw const ApiException(
          'Description must not exceed '
              '400 characters.',
          statusCode: 400,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.notSent,
        );
      }

      // ======================================
      // GPS Coordinate Validation
      // ======================================

      final latitude = report.latitude;
      final longitude = report.longitude;

      if (latitude == null ||
          longitude == null ||
          !latitude.isFinite ||
          !longitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        throw const ApiException(
          'Please select a valid report location.',
          statusCode: 400,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.notSent,
        );
      }

      // ======================================
      // Image Validation
      // ======================================

      final imagePath = report.imagePath;

      final image = imagePath == null
          ? null
          : await ApiService.prepareReportImage(
        imagePath,
      );

      requireActive();

      late final Map<String, dynamic> response;

      // ======================================
      // Submit Report to Cloud Backend
      // ======================================

      try {
        response = await ApiService.post(
          ApiConfig.reports,
          {
            'category': category,
            'customCategory': customCategory,

            // Empty string is accepted.
            'description': description,

            'latitude': latitude,
            'longitude': longitude,
          },
          expectedUid: repository.userId,
        );
      } on ApiException catch (exception) {
        if (exception.wasNotSent ||
            exception.wasRejected) {
          rethrow;
        }

        throw ReportSubmissionUncertain();
      } catch (_) {
        throw ReportSubmissionUncertain();
      }

      final reportId = response['reportId'];

      if (response['success'] != true ||
          reportId is! String ||
          reportId.isEmpty ||
          !RegExp(r'^[A-Za-z0-9_-]+$')
              .hasMatch(reportId)) {
        throw ReportSubmissionUncertain();
      }

      requireActive(reportSaved: true);

      // Create the confirmed local report.
      final savedReport = EcoFixReport(
        id: reportId,
        category: category,
        customCategory: customCategory,
        description: description,
        status:
        response['status']?.toString() ?? 'Pending',
        createdAt: DateTime.now(),
        latitude: latitude,
        longitude: longitude,
        imagePath: null,
        imageUrl: null,
        isDemo: false,
      );

      submissionRevision++;

      // Preserve image data for upload or retry.
      if (image != null) {
        _pendingImage = _PendingImageUpload(
          report.id,
          savedReport,
          image,
        );
      }

      // SQLite failure must not create another report.
      await _cacheReport(savedReport);

      requireActive(reportSaved: true);

      final upload = _pendingImage;

      if (upload != null) {
        await _uploadPending(upload);

        requireActive(reportSaved: true);
      }
    } finally {
      _submitting = false;

      // Synchronise confirmed changes with the cloud.
      if (_active &&
          revisionBefore != _cacheRevision) {
        unawaited(initialize());
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;

    _pendingImage = null;

    reports = [];

    cacheWarning = null;

    super.dispose();
  }
}
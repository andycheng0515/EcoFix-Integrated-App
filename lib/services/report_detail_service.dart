import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/ecofix_report.dart';
import 'api_service.dart';

class ReportDetailService {
  ReportDetailService._();

  static const int _maxImageBytes =
      5 * 1024 * 1024;

  // Ensure the request belongs to the current user.
  static User _requireUser(String expectedUid) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null || user.uid != expectedUid) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
      );
    }

    return user;
  }

  // Validate the report ID before constructing a URL.
  static void _validateReportId(String reportId) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$')
        .hasMatch(reportId)) {
      throw const ApiException(
        'Invalid report ID.',
        statusCode: 400,
      );
    }
  }

  // Retrieve the latest report details.
  static Future<EcoFixReport> getReport(
      String reportId, {
        required String expectedUid,
        String? localImagePath,
      }) async {
    _validateReportId(reportId);
    _requireUser(expectedUid);

    final response = await ApiService.get(
      ApiConfig.reportDetails(reportId),
    );

    _requireUser(expectedUid);

    final data = response['report'];

    if (response['success'] != true ||
        data is! Map<String, dynamic>) {
      throw const ApiException(
        'Invalid report details response.',
      );
    }

    if (data['id'] != reportId ||
        data['userId'] != expectedUid) {
      throw const ApiException(
        'Unexpected report ownership.',
        statusCode: 403,
      );
    }

    return EcoFixReport.fromJson(
      data,
      localImagePath: localImagePath,
    );
  }

  // Download a protected image through the backend.
  static Future<Uint8List> getReportImage(
      String reportId, {
        required String expectedUid,
        required String imageUrl,
      }) async {
    _validateReportId(reportId);

    final expectedEndpoint =
    ApiConfig.reportImage(reportId);

    // Never send Firebase tokens to arbitrary URLs.
    if (imageUrl != expectedEndpoint) {
      throw const ApiException(
        'Invalid report image endpoint.',
      );
    }

    final client = http.Client();

    try {
      return await (() async {
        final user = _requireUser(expectedUid);

        final token = await user.getIdToken();

        _requireUser(expectedUid);

        if (token == null || token.isEmpty) {
          throw const ApiException(
            'Unable to obtain authentication token.',
            statusCode: 401,
          );
        }

        final request = http.Request(
          'GET',
          ApiConfig.uri(expectedEndpoint),
        )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'Accept': 'image/jpeg, image/png, image/webp',
          });

        final response = await client.send(request);

        if (response.statusCode != 200) {
          throw ApiException(
            response.statusCode == 404
                ? 'Report image not found.'
                : response.statusCode == 401 ||
                response.statusCode == 403
                ? 'Unable to access this image.'
                : 'Could not download the image.',
            statusCode: response.statusCode,
          );
        }

        final contentType =
        (response.headers['content-type'] ?? '')
            .split(';')
            .first
            .trim()
            .toLowerCase();

        const allowedTypes = [
          'image/jpeg',
          'image/png',
          'image/webp',
        ];

        if (!allowedTypes.contains(contentType)) {
          throw const ApiException(
            'Invalid image response.',
          );
        }

        final contentLength = response.contentLength;

        if (contentLength != null &&
            contentLength > _maxImageBytes) {
          throw const ApiException(
            'Image exceeds the allowed size.',
          );
        }

        final buffer = BytesBuilder(copy: false);

        await for (final chunk in response.stream) {
          if (buffer.length + chunk.length >
              _maxImageBytes) {
            throw const ApiException(
              'Image exceeds the allowed size.',
            );
          }

          buffer.add(chunk);
        }

        _requireUser(expectedUid);

        final bytes = buffer.takeBytes();

        if (bytes.isEmpty) {
          throw const ApiException(
            'The downloaded image is empty.',
          );
        }

        return bytes;
      })().timeout(ApiConfig.requestTimeout);
    } on TimeoutException {
      throw const ApiException(
        'Image download timed out. Please refresh.',
      );
    } on http.ClientException {
      throw const ApiException(
        'Unable to connect to the server.',
      );
    } finally {
      client.close();
    }
  }
}
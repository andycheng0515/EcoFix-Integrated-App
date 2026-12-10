import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../config/api_config.dart';
import 'api_service.dart';

class ProfileImageService {
  ProfileImageService._();

  // ==========================================
  // Verify the active Firebase UID
  // ==========================================

  static User _requireUser(String expectedUid) {
    final user =
        FirebaseAuth.instance.currentUser;

    if (user == null ||
        user.uid != expectedUid) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
        kind: ApiFailureKind.authentication,
      );
    }

    return user;
  }

  // Safely decode a JSON response.
  static Map<String, dynamic>? _decodeJson(
      http.Response response,
      ) {
    try {
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes),
      );

      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } on FormatException {
      // Binary image responses and server
      // error pages may not contain JSON.
    }

    return null;
  }

  // ==========================================
  // HTTP Error Handling
  // ==========================================

  static ApiException _httpError(
      http.Response response,
      ) {
    final status = response.statusCode;
    final data = _decodeJson(response);

    final raw = data?['message'];

    final message = raw is String &&
        raw.trim().isNotEmpty &&
        raw.length <= 250
        ? raw.trim()
        : 'Could not complete profile image request.';

    if (status == 401) {
      return ApiException(
        message,
        statusCode: status,
        kind: ApiFailureKind.authentication,
        outcome: ApiRequestOutcome.serverRejected,
      );
    }

    if (status == 403) {
      return ApiException(
        message,
        statusCode: status,
        kind: ApiFailureKind.forbidden,
        outcome: ApiRequestOutcome.serverRejected,
      );
    }

    if (status == 404) {
      return ApiException(
        message,
        statusCode: status,
        kind: ApiFailureKind.notFound,
        outcome: ApiRequestOutcome.serverRejected,
      );
    }

    if (status == 400 ||
        status == 413 ||
        status == 422) {
      return ApiException(
        message,
        statusCode: status,
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.serverRejected,
      );
    }

    if (status == 429) {
      return const ApiException(
        'Too many requests. Please try again later.',
        statusCode: 429,
        kind: ApiFailureKind.rateLimited,
      );
    }

    if (status == 408) {
      return const ApiException(
        'The profile image request timed out.',
        statusCode: 408,
        kind: ApiFailureKind.timeout,
      );
    }

    if (status >= 500 && status <= 599) {
      return ApiException(
        'The EcoFix server is temporarily unavailable.',
        statusCode: status,
        kind: ApiFailureKind.server,
      );
    }

    return ApiException(
      message,
      statusCode: status,
    );
  }

  // ==========================================
  // Send authenticated HTTP request
  // ==========================================

  static Future<http.Response> _send(
      http.BaseRequest request, {
        required String expectedUid,
      }) async {
    final client = http.Client();

    bool dispatched = false;

    ApiException classify(ApiException error) {
      if (dispatched) {
        return error;
      }

      return ApiException(
        error.message,
        statusCode: error.statusCode,
        kind: error.kind,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    try {
      final user = _requireUser(expectedUid);

      final token = await user
          .getIdToken()
          .timeout(ApiConfig.requestTimeout);

      _requireUser(expectedUid);

      if (token == null || token.isEmpty) {
        throw const ApiException(
          'Authentication token is unavailable.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );
      }

      request.followRedirects = false;

      request.headers['Authorization'] =
      'Bearer $token';

      request.headers['Accept'] =
      'image/jpeg, image/png, image/webp, '
          'application/json';

      _requireUser(expectedUid);

      dispatched = true;

      final response = await (() async {
        final streamed =
        await client.send(request);

        return http.Response.fromStream(
          streamed,
        );
      })().timeout(ApiConfig.requestTimeout);

      _requireUser(expectedUid);

      if (response.statusCode == 401) {
        throw _httpError(response);
      }

      return response;
    } on ApiException catch (error) {
      final mapped = classify(error);

      ApiService.reportSessionRejection(
        expectedUid,
        mapped,
      );

      throw mapped;
    } on FirebaseAuthException catch (error) {
      ApiService.reportSessionRejection(
        expectedUid,
        error,
      );

      throw classify(
        ApiException(
          error.code == 'network-request-failed'
              ? 'Network connection unavailable.'
              : 'Unable to verify your Firebase session.',
          kind: error.code == 'network-request-failed'
              ? ApiFailureKind.network
              : ApiFailureKind.authentication,
        ),
      );
    } on TimeoutException {
      throw classify(
        const ApiException(
          'The profile picture request timed out. '
              'Check your internet connection.',
          kind: ApiFailureKind.timeout,
        ),
      );
    } on SocketException {
      throw classify(
        const ApiException(
          'Network connection unavailable.',
          kind: ApiFailureKind.network,
        ),
      );
    } on http.ClientException {
      throw classify(
        const ApiException(
          'Unable to connect to the EcoFix server.',
          kind: ApiFailureKind.network,
        ),
      );
    } finally {
      client.close();
    }
  }

  // ==========================================
  // GET Profile Picture
  // ==========================================

  static Future<Uint8List?> getProfileImage({
    required String expectedUid,
  }) async {
    final request = http.Request(
      'GET',
      ApiConfig.uri(ApiConfig.profileImage),
    );

    final response = await _send(
      request,
      expectedUid: expectedUid,
    );

    _requireUser(expectedUid);

    // A missing avatar is not a network error.
    // Only accept the specific backend error code.
    if (response.statusCode == 404) {
      final data = _decodeJson(response);

      if (data?['code'] == 'PROFILE_IMAGE_NOT_SET') {
        return null;
      }
    }

    if (response.statusCode != 200) {
      throw _httpError(response);
    }

    final contentType =
    response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();

    const allowedTypes = {
      'image/jpeg',
      'image/png',
      'image/webp',
    };

    if (!allowedTypes.contains(contentType) ||
        response.bodyBytes.isEmpty ||
        response.bodyBytes.length >
            ApiService.maxImageBytes) {
      throw const ApiException(
        'Invalid profile picture response.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    return response.bodyBytes;
  }

  // ==========================================
  // POST Profile Picture
  // ==========================================

  static Future<bool> uploadProfileImage(
      String imagePath, {
        required String expectedUid,
      }) async {
    _requireUser(expectedUid);

    // Reuse the existing JPEG, PNG, WebP
    // and 5 MB image validation.
    final image =
    await ApiService.prepareReportImage(
      imagePath,
    );

    _requireUser(expectedUid);

    final request = http.MultipartRequest(
      'POST',
      ApiConfig.uri(ApiConfig.profileImage),
    );

    request.files.add(
      http.MultipartFile.fromBytes(
        'image',
        image.bytes,
        filename: 'profile.${image.extension}',
        contentType: MediaType.parse(
          image.mimeType,
        ),
      ),
    );

    final response = await _send(
      request,
      expectedUid: expectedUid,
    );

    _requireUser(expectedUid);

    if (response.statusCode != 200) {
      throw _httpError(response);
    }

    final data = _decodeJson(response);

    if (data?['success'] != true ||
        data?['imageUrl'] != ApiConfig.profileImage) {
      throw const ApiException(
        'Profile picture upload could not be confirmed.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    // True means that an old image still
    // requires server-side cleanup.
    return data?['cleanupPending'] == true;
  }

  // ==========================================
  // DELETE Profile Picture
  // ==========================================

  static Future<bool> removeProfileImage({
    required String expectedUid,
  }) async {
    final request = http.Request(
      'DELETE',
      ApiConfig.uri(ApiConfig.profileImage),
    );

    final response = await _send(
      request,
      expectedUid: expectedUid,
    );

    _requireUser(expectedUid);

    if (response.statusCode != 200) {
      throw _httpError(response);
    }

    final data = _decodeJson(response);

    if (data == null ||
        data['success'] != true ||
        !data.containsKey('imageUrl') ||
        data['imageUrl'] != null) {
      throw const ApiException(
        'Profile picture removal could not be confirmed.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    return data['cleanupPending'] == true;
  }
}
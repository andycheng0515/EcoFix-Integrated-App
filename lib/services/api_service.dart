import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../config/api_config.dart';

// Classify API errors consistently.
enum ApiFailureKind {
  network,
  timeout,
  authentication,
  forbidden,
  notFound,
  validation,
  rateLimited,
  server,
  invalidResponse,
  unknown,
}

// Describe how far an API request progressed.
enum ApiRequestOutcome {
  notSent,
  serverRejected,
  unknown,
}

// Application-friendly API exception.
class ApiException implements Exception {
  const ApiException(
      this.message, {
        this.statusCode,
        this.kind = ApiFailureKind.unknown,
        this.outcome = ApiRequestOutcome.unknown,
      });

  final String message;
  final int? statusCode;
  final ApiFailureKind kind;
  final ApiRequestOutcome outcome;

  bool get wasNotSent =>
      outcome == ApiRequestOutcome.notSent;

  bool get wasRejected =>
      outcome == ApiRequestOutcome.serverRejected;

  // Determine whether a failure is temporary.
  bool get isTemporary {
    final status = statusCode;

    if (status != null) {
      return status == 408 ||
          status == 429 ||
          (status >= 500 && status <= 599);
    }

    return kind == ApiFailureKind.network ||
        kind == ApiFailureKind.timeout ||
        kind == ApiFailureKind.rateLimited ||
        kind == ApiFailureKind.server;
  }

  // Detect explicit access rejection.
  bool get isAccessDenied =>
      statusCode == 401 ||
          statusCode == 403 ||
          kind == ApiFailureKind.authentication ||
          kind == ApiFailureKind.forbidden;

  @override
  String toString() => message;
}

// A validated image ready for upload.
class PreparedReportImage {
  const PreparedReportImage._(
      this.bytes,
      this.extension,
      this.mimeType,
      );

  final Uint8List bytes;
  final String extension;
  final String mimeType;
}

class ApiService {
  ApiService._();

  static const int maxImageBytes =
      5 * 1024 * 1024;

  // Notify the authentication layer when a
  // protected request rejects the current session.
  static final StreamController<String>
  _sessionRejections =
  StreamController<String>.broadcast();

  static Stream<String> get sessionRejections =>
      _sessionRejections.stream;

  // Report an explicit authentication rejection.
  static void reportSessionRejection(
      String expectedUid,
      Object error,
      ) {
    final currentUser =
        FirebaseAuth.instance.currentUser;

    // Ignore errors belonging to another account.
    if (currentUser == null ||
        currentUser.uid != expectedUid) {
      return;
    }

    bool rejected = false;

    if (error is ApiException) {
      rejected = error.statusCode == 401;
    } else if (error is FirebaseAuthException) {
      rejected = [
        'user-disabled',
        'user-not-found',
        'user-token-expired',
        'invalid-user-token',
        'invalid-credential',
      ].contains(error.code);
    }

    if (rejected) {
      _sessionRejections.add(expectedUid);
    }
  }

  // Confirm the current Firebase account.
  static String _requireUid(
      String? expectedUid,
      ) {
    final currentUser =
        FirebaseAuth.instance.currentUser;

    if (currentUser == null ||
        (expectedUid != null &&
            currentUser.uid != expectedUid)) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
        kind: ApiFailureKind.authentication,
      );
    }

    return currentUser.uid;
  }

  // Build request headers.
  static Future<Map<String, String>> _headers({
    required String? uid,
    bool jsonBody = false,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
    };

    if (jsonBody) {
      headers['Content-Type'] = 'application/json';
    }

    // Public endpoints do not require a token.
    if (uid == null) {
      return headers;
    }

    _requireUid(uid);

    final user =
    FirebaseAuth.instance.currentUser!;

    final token = await user
        .getIdToken()
        .timeout(ApiConfig.requestTimeout);

    // Prevent account switching during token retrieval.
    _requireUid(uid);

    if (token == null || token.isEmpty) {
      throw const ApiException(
        'Unable to obtain authentication token. '
            'Please log in again.',
        statusCode: 401,
        kind: ApiFailureKind.authentication,
      );
    }

    headers['Authorization'] = 'Bearer $token';

    return headers;
  }

  // Convert Firebase authentication errors.
  static ApiException _firebaseError(
      FirebaseAuthException error,
      ) {
    switch (error.code) {
      case 'network-request-failed':
        return const ApiException(
          'Network connection unavailable. '
              'Please check your internet connection.',
          kind: ApiFailureKind.network,
        );

      case 'too-many-requests':
        return const ApiException(
          'Too many requests. Please try again later.',
          statusCode: 429,
          kind: ApiFailureKind.rateLimited,
        );

      case 'user-disabled':
        return const ApiException(
          'This account has been disabled.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );

      case 'user-not-found':
      case 'user-token-expired':
      case 'invalid-user-token':
      case 'invalid-credential':
      case 'requires-recent-login':
        return const ApiException(
          'Your authentication session is no longer '
              'valid. Please log in again.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );

      default:
        return const ApiException(
          'Unable to verify your authentication '
              'session. Please try again.',
        );
    }
  }

  // Convert HTTP errors into consistent messages.
  static ApiException _httpError(
      int status,
      Map<String, dynamic>? data,
      ) {
    final rawMessage = data?['message'];

    final backendMessage =
    rawMessage is String &&
        rawMessage.trim().isNotEmpty &&
        rawMessage.length <= 250
        ? rawMessage.trim()
        : null;

    switch (status) {
      case 400:
      case 422:
        return ApiException(
          backendMessage ??
              'Please check the information provided.',
          statusCode: status,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.serverRejected,
        );

      case 401:
        return ApiException(
          backendMessage ??
              'Your session is invalid or expired. '
                  'Please log in again.',
          statusCode: status,
          kind: ApiFailureKind.authentication,
          outcome: ApiRequestOutcome.serverRejected,
        );

      case 403:
        return ApiException(
          backendMessage ??
              'You do not have permission to '
                  'access this resource.',
          statusCode: status,
          kind: ApiFailureKind.forbidden,
          outcome: ApiRequestOutcome.serverRejected,
        );

      case 404:
        return ApiException(
          backendMessage ??
              'The requested resource was not found.',
          statusCode: status,
          kind: ApiFailureKind.notFound,
        );

      case 408:
        return const ApiException(
          'Server request timed out. Please try again.',
          statusCode: 408,
          kind: ApiFailureKind.timeout,
        );

      case 409:
        return ApiException(
          backendMessage ??
              'The requested data already exists '
                  'or conflicts with existing data.',
          statusCode: status,
          kind: ApiFailureKind.validation,
        );

      case 413:
        return ApiException(
          backendMessage ??
              'The selected file is too large.',
          statusCode: status,
          kind: ApiFailureKind.validation,
        );

      case 429:
        return const ApiException(
          'Too many requests. Please try again later.',
          statusCode: 429,
          kind: ApiFailureKind.rateLimited,
        );

      default:
        if (status >= 500 && status <= 599) {
          return ApiException(
            'The EcoFix server is temporarily '
                'unavailable. Please try again.',
            statusCode: status,
            kind: ApiFailureKind.server,
          );
        }

        return ApiException(
          backendMessage ??
              'The request could not be completed.',
          statusCode: status,
        );
    }
  }

  // Decode and validate a backend JSON response.
  static Map<String, dynamic> _handleResponse(
      http.Response response,
      ) {
    final status = response.statusCode;

    Map<String, dynamic>? data;

    try {
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes),
      );

      if (decoded is Map<String, dynamic>) {
        data = decoded;
      }
    } on FormatException {
      // Some server errors return HTML instead of JSON.
    }

    // Preserve the real HTTP error code.
    if (status < 200 || status >= 300) {
      throw _httpError(status, data);
    }

    if (data == null) {
      throw ApiException(
        'Invalid response from the server.',
        statusCode: status,
        kind: ApiFailureKind.invalidResponse,
      );
    }

    if (data['success'] == false) {
      throw ApiException(
        data['message'] is String
            ? data['message'] as String
            : 'The server could not complete the request.',
        statusCode: status,
        kind: ApiFailureKind.invalidResponse,
      );
    }

    return data;
  }

  // Execute requests with centralised error handling
  // and request delivery tracking.
  static Future<Map<String, dynamic>> _execute(
      http.BaseRequest request, {
        required bool authenticated,
        bool jsonBody = false,
        String? expectedUid,
      }) async {
    String? uid;

    bool requestDispatched = false;

    final client = http.Client();

    // Classify errors occurring before dispatch.
    ApiException classifyDelivery(
        ApiException exception,
        ) {
      if (requestDispatched) {
        return exception;
      }

      return ApiException(
        exception.message,
        statusCode: exception.statusCode,
        kind: exception.kind,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    try {
      uid = authenticated
          ? _requireUid(expectedUid)
          : null;

      request.followRedirects = false;

      final headers = await _headers(
        uid: uid,
        jsonBody: jsonBody,
      );

      request.headers.addAll(headers);

      if (uid != null) {
        _requireUid(uid);
      }

      // The request may reach the backend after
      // being handed to the HTTP client.
      requestDispatched = true;

      final response = await (() async {
        final streamed = await client.send(request);

        return http.Response.fromStream(streamed);
      })().timeout(
        ApiConfig.requestTimeout,
      );

      // Do not use results from another account.
      if (uid != null) {
        _requireUid(uid);
      }

      return _handleResponse(response);
    } on ApiException catch (error) {
      final mappedError = classifyDelivery(error);

      if (uid != null) {
        reportSessionRejection(uid, mappedError);
      }

      throw mappedError;
    } on FirebaseAuthException catch (error) {
      final mappedError = classifyDelivery(
        _firebaseError(error),
      );

      if (uid != null) {
        reportSessionRejection(uid, mappedError);
      }

      throw mappedError;
    } on TimeoutException {
      final message = !requestDispatched
          ? 'Request preparation timed out. '
          'Please try again.'
          : request.method == 'GET'
          ? 'Server request timed out. '
          'Please try again.'
          : 'Request timed out. Check whether the '
          'operation succeeded before retrying.';

      throw classifyDelivery(
        ApiException(
          message,
          kind: ApiFailureKind.timeout,
        ),
      );
    } on SocketException {
      throw classifyDelivery(
        const ApiException(
          'Network connection unavailable. '
              'Please check your internet connection.',
          kind: ApiFailureKind.network,
        ),
      );
    } on http.ClientException {
      throw classifyDelivery(
        const ApiException(
          'Unable to connect to the server. '
              'Please check your network connection.',
          kind: ApiFailureKind.network,
        ),
      );
    } finally {
      client.close();
    }
  }

  // ==========================================
  // GET Request
  // ==========================================

  static Future<Map<String, dynamic>> get(
      String endpoint, {
        bool authenticated = true,
        String? expectedUid,
      }) {
    final request = http.Request(
      'GET',
      ApiConfig.uri(endpoint),
    );

    return _execute(
      request,
      authenticated: authenticated,
      expectedUid: expectedUid,
    );
  }

  // ==========================================
  // POST Request
  // ==========================================

  static Future<Map<String, dynamic>> post(
      String endpoint,
      Map<String, dynamic> body, {
        bool authenticated = true,
        String? expectedUid,
      }) {
    final request = http.Request(
      'POST',
      ApiConfig.uri(endpoint),
    );

    request.body = jsonEncode(body);

    // Never automatically retry write requests.
    return _execute(
      request,
      authenticated: authenticated,
      jsonBody: true,
      expectedUid: expectedUid,
    );
  }

  // ==========================================
  // PATCH Request
  // NEW: Update an existing resource.
  // ==========================================

  static Future<Map<String, dynamic>> patch(
      String endpoint,
      Map<String, dynamic> body, {
        bool authenticated = true,
        String? expectedUid,
      }) {
    final request = http.Request(
      'PATCH',
      ApiConfig.uri(endpoint),
    );

    request.body = jsonEncode(body);

    // Reuse token verification, UID protection,
    // timeout handling and delivery tracking.
    return _execute(
      request,
      authenticated: authenticated,
      jsonBody: true,
      expectedUid: expectedUid,
    );
  }

  // ==========================================
  // Prepare and Validate Image
  // ==========================================

  static Future<PreparedReportImage>
  prepareReportImage(String path) async {
    final Uint8List bytes;

    try {
      final file = File(path);

      final length = await file.length();

      if (length > maxImageBytes) {
        throw const ApiException(
          'Image must be 5 MB or smaller.',
          statusCode: 413,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.notSent,
        );
      }

      bytes = await file.readAsBytes();
    } on FileSystemException {
      throw const ApiException(
        'Could not read the selected image. '
            'Please choose it again.',
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    if (bytes.length > maxImageBytes) {
      throw const ApiException(
        'Image must be 5 MB or smaller.',
        statusCode: 413,
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    // Validate JPEG file signature.
    final isJpeg = bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;

    if (isJpeg) {
      return PreparedReportImage._(
        bytes,
        'jpg',
        'image/jpeg',
      );
    }

    // Validate PNG file signature.
    const pngSignature = [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
    ];

    bool isPng =
        bytes.length >= pngSignature.length;

    if (isPng) {
      for (int i = 0;
      i < pngSignature.length;
      i++) {
        if (bytes[i] != pngSignature[i]) {
          isPng = false;
          break;
        }
      }
    }

    if (isPng) {
      return PreparedReportImage._(
        bytes,
        'png',
        'image/png',
      );
    }

    // Validate WebP file signature.
    final isWebp = bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;

    if (isWebp) {
      return PreparedReportImage._(
        bytes,
        'webp',
        'image/webp',
      );
    }

    throw const ApiException(
      'Please choose a JPEG, PNG or WebP image.',
      statusCode: 400,
      kind: ApiFailureKind.validation,
      outcome: ApiRequestOutcome.notSent,
    );
  }

  // ==========================================
  // Report Image Upload
  // ==========================================

  static Future<Map<String, dynamic>>
  uploadReportImage(
      String reportId,
      PreparedReportImage image, {
        required String expectedUid,
      }) async {
    _requireUid(expectedUid);

    if (!RegExp(r'^[A-Za-z0-9_-]+$')
        .hasMatch(reportId)) {
      throw const ApiException(
        'Invalid report ID.',
        statusCode: 400,
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    final endpoint = ApiConfig.reportImage(
      reportId,
    );

    final request = http.MultipartRequest(
      'POST',
      ApiConfig.uri(endpoint),
    );

    request.files.add(
      http.MultipartFile.fromBytes(
        'image',
        image.bytes,
        filename: 'report.${image.extension}',
        contentType: MediaType.parse(
          image.mimeType,
        ),
      ),
    );

    final response = await _execute(
      request,
      authenticated: true,
      expectedUid: expectedUid,
    );

    _requireUid(expectedUid);

    // Confirm that the server saved the correct image.
    if (response['success'] != true ||
        response['reportId'] != reportId ||
        response['imageUrl'] != endpoint) {
      throw const ApiException(
        'Image upload could not be confirmed.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    return response;
  }
}
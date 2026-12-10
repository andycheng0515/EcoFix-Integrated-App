import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';

import '../config/api_config.dart';
import '../data/auth_view_model.dart';
import '../data/profile_cache_repository.dart';
import '../services/api_service.dart';
import 'report_ui.dart';

// ==========================================
// Profile Avatar Session
// ==========================================

class ProfileAvatarSession extends ChangeNotifier {
  ProfileAvatarSession({
    required this.auth,
    required this.uid,
  }) {
    auth.addListener(_handleAuthChange);
  }

  final AuthViewModel auth;
  final String uid;

  static const String _endpoint =
      '/api/auth/profile/image';

  static const int _maxImageBytes =
      5 * 1024 * 1024;

  Uint8List? _bytes;

  bool _disposed = false;
  bool _busy = false;
  bool _verified = false;

  // Whether the displayed photo comes from SQLite.
  bool _isCached = false;

  // Prevent fallback to potentially outdated
  // or explicitly rejected cached data.
  bool _cacheBlocked = false;

  int _revision = 0;

  DateTime? _cachedAt;

  String? _error;
  String? _message;
  String? _operation;

  Uint8List? get bytes => _bytes;

  bool get busy => _busy;
  bool get verified => _verified;
  bool get hasPhoto => _bytes != null;
  bool get isCached => _isCached;

  DateTime? get cachedAt => _cachedAt;

  String? get error => _error;
  String? get message => _message;
  String? get operation => _operation;

  // ==========================================
  // Authentication and Account Protection
  // ==========================================

  bool get active =>
      !_disposed &&
          !auth.restoreBlocked &&
          !auth.loading &&
          !auth.restoring &&
          auth.user?.uid == uid &&
          FirebaseAuth.instance.currentUser?.uid == uid;

  // Cached avatars are read-only.
  // A successful cloud check is required
  // before changing or removing a picture.
  bool get canModify =>
      active &&
          !_busy &&
          _verified &&
          !_isCached &&
          !auth.profileUpdating;

  bool _isCurrent(int revision) {
    return active && revision == _revision;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // Replace the currently displayed image.
  void _replaceBytes(Uint8List? value) {
    final previous = _bytes;

    _bytes = value;

    if (previous != null &&
        !identical(previous, value)) {
      unawaited(
        MemoryImage(previous)
            .evict()
            .then<void>(
              (_) {},
          onError: (
              Object error,
              StackTrace stackTrace,
              ) {},
        ),
      );
    }
  }

  // Clear displayed private image information.
  void _clearDisplayedPhoto() {
    _replaceBytes(null);

    _isCached = false;
    _cachedAt = null;
  }

  // Clear memory when the user session changes.
  void _handleAuthChange() {
    if (_disposed) return;

    if (!active) {
      _revision++;

      _clearDisplayedPhoto();

      _busy = false;
      _verified = false;

      _cacheBlocked = true;

      _error = null;
      _message = null;
      _operation = null;
    }

    _safeNotify();
  }

  void _requireActive() {
    if (!active) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
        kind: ApiFailureKind.authentication,
      );
    }
  }

  // ==========================================
  // JSON Response Handling
  // ==========================================

  Map<String, dynamic>? _decodeJson(
      http.Response response,
      ) {
    try {
      final data = jsonDecode(
        utf8.decode(response.bodyBytes),
      );

      if (data is Map<String, dynamic>) {
        return data;
      }
    } catch (_) {
      // A successful image response contains
      // binary data rather than JSON.
    }

    return null;
  }

  // ==========================================
  // HTTP Error Handling
  // ==========================================

  ApiException _responseError(
      http.Response response,
      ) {
    final data = _decodeJson(response);

    final rawMessage = data?['message'];

    final message =
    rawMessage is String &&
        rawMessage.trim().isNotEmpty &&
        rawMessage.length <= 250
        ? rawMessage.trim()
        : null;

    final status = response.statusCode;

    switch (status) {
      case 400:
      case 422:
        return ApiException(
          message ?? 'Invalid profile image.',
          statusCode: status,
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.serverRejected,
        );

      case 401:
        return ApiException(
          'Your session is invalid or expired. '
              'Please log in again.',
          statusCode: status,
          kind: ApiFailureKind.authentication,
        );

      case 403:
        return ApiException(
          'You do not have permission to '
              'access this profile picture.',
          statusCode: status,
          kind: ApiFailureKind.forbidden,
        );

      case 404:
        return ApiException(
          message ?? 'Profile image resource not found.',
          statusCode: status,
          kind: ApiFailureKind.notFound,
        );

      case 408:
        return const ApiException(
          'The profile picture request timed out.',
          statusCode: 408,
          kind: ApiFailureKind.timeout,
        );

      case 413:
        return const ApiException(
          'Image must be 5 MB or smaller.',
          statusCode: 413,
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
          message ??
              'The profile image request failed.',
          statusCode: status,
        );
    }
  }

  // ==========================================
  // Protected HTTP Request
  // ==========================================

  Future<http.Response> _request(
      http.BaseRequest request,
      ) async {
    _requireActive();

    final client = http.Client();

    try {
      final firebaseUser =
          FirebaseAuth.instance.currentUser;

      if (firebaseUser == null ||
          firebaseUser.uid != uid) {
        throw const ApiException(
          'Please log in again.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );
      }

      final token = await firebaseUser
          .getIdToken()
          .timeout(ApiConfig.requestTimeout);

      _requireActive();

      if (token == null || token.isEmpty) {
        throw const ApiException(
          'Unable to obtain authentication token.',
          statusCode: 401,
          kind: ApiFailureKind.authentication,
        );
      }

      // Never forward an authenticated
      // request to a redirected endpoint.
      request.followRedirects = false;

      request.headers['Authorization'] =
      'Bearer $token';

      request.headers['Accept'] =
      'image/jpeg, image/png, image/webp, '
          'application/json';

      _requireActive();

      final response = await (() async {
        final streamed = await client.send(request);

        final contentLength =
            streamed.contentLength;

        if (contentLength != null &&
            contentLength > _maxImageBytes) {
          throw const ApiException(
            'The profile picture response is too large.',
            kind: ApiFailureKind.invalidResponse,
          );
        }

        final builder = BytesBuilder(copy: false);

        // Enforce the size limit even if the
        // server does not provide Content-Length.
        await for (final chunk in streamed.stream) {
          if (builder.length + chunk.length >
              _maxImageBytes) {
            throw const ApiException(
              'The profile picture response is too large.',
              kind: ApiFailureKind.invalidResponse,
            );
          }

          builder.add(chunk);
        }

        return http.Response.bytes(
          builder.takeBytes(),

          streamed.statusCode,

          headers: streamed.headers,
        );
      })().timeout(ApiConfig.requestTimeout);

      _requireActive();

      if (response.statusCode == 401) {
        throw _responseError(response);
      }

      return response;
    } on ApiException catch (error) {
      ApiService.reportSessionRejection(
        uid,
        error,
      );

      rethrow;
    } on FirebaseAuthException catch (error) {
      ApiService.reportSessionRejection(
        uid,
        error,
      );

      if (error.code == 'network-request-failed') {
        throw const ApiException(
          'Network connection unavailable.',
          kind: ApiFailureKind.network,
        );
      }

      if (error.code == 'too-many-requests') {
        throw const ApiException(
          'Too many requests. Please try again later.',
          statusCode: 429,
          kind: ApiFailureKind.rateLimited,
        );
      }

      throw const ApiException(
        'Unable to verify your authentication session.',
        kind: ApiFailureKind.authentication,
      );
    } on TimeoutException {
      throw const ApiException(
        'The profile picture request timed out.',
        kind: ApiFailureKind.timeout,
      );
    } on SocketException {
      throw const ApiException(
        'Network connection unavailable. '
            'Please check your internet connection.',
        kind: ApiFailureKind.network,
      );
    } on http.ClientException {
      throw const ApiException(
        'Unable to connect to the EcoFix server. '
            'Check your internet connection.',
        kind: ApiFailureKind.network,
      );
    } finally {
      client.close();
    }
  }

  // ==========================================
  // Recognise an Account Without an Avatar
  // ==========================================

  bool _isMissingAvatar(
      http.Response response,
      ) {
    if (response.statusCode == 204) {
      return true;
    }

    if (response.statusCode != 404) {
      return false;
    }

    final data = _decodeJson(response);

    final code = data?['code']
        ?.toString()
        .trim()
        .toUpperCase();

    const missingCodes = {
      'NO_PROFILE_IMAGE',
      'PROFILE_IMAGE_NOT_FOUND',
      'NO_PROFILE_PICTURE',
      'PROFILE_PICTURE_NOT_FOUND',
      'NO_AVATAR',
      'AVATAR_NOT_FOUND',
    };

    if (missingCodes.contains(code)) {
      return true;
    }

    final message = data?['message']
        ?.toString()
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'\.$'), '');

    const missingMessages = {
      'no profile image',
      'no profile image found',
      'no profile image uploaded',
      'no profile image available',
      'profile image not found',
      'profile image is not set',
      'no profile picture',
      'no profile picture found',
      'no profile picture uploaded',
      'no profile picture available',
      'profile picture not found',
      'profile picture is not set',
      'no avatar',
      'no avatar found',
      'avatar not found',
    };

    // "API endpoint not found" is not
    // treated as an empty profile picture.
    return missingMessages.contains(message);
  }

  // ==========================================
  // Validate Avatar Image Data
  // ==========================================

  bool _validImage(
      Uint8List bytes,
      String mimeType,
      ) {
    if (bytes.isEmpty ||
        bytes.length > _maxImageBytes) {
      return false;
    }

    switch (mimeType) {
      case 'image/jpeg':
        return bytes.length >= 3 &&
            bytes[0] == 0xFF &&
            bytes[1] == 0xD8 &&
            bytes[2] == 0xFF;

      case 'image/png':
        const signature = [
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ];

        if (bytes.length < signature.length) {
          return false;
        }

        for (
        int i = 0;
        i < signature.length;
        i++
        ) {
          if (bytes[i] != signature[i]) {
            return false;
          }
        }

        return true;

      case 'image/webp':
        return bytes.length >= 12 &&
            bytes[0] == 0x52 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x46 &&
            bytes[3] == 0x46 &&
            bytes[8] == 0x57 &&
            bytes[9] == 0x45 &&
            bytes[10] == 0x42 &&
            bytes[11] == 0x50;

      default:
        return false;
    }
  }

  // ==========================================
  // Read Current Cloud Avatar
  // ==========================================

  Future<CachedProfileAvatar?> _readPhoto() async {
    final request = http.Request(
      'GET',
      ApiConfig.uri(_endpoint),
    );

    final response = await _request(request);

    // The account has no profile picture.
    if (_isMissingAvatar(response)) {
      return null;
    }

    if (response.statusCode != 200) {
      throw _responseError(response);
    }

    final mimeType =
        response.headers['content-type']
            ?.split(';')
            .first
            .trim()
            .toLowerCase() ??
            '';

    final image = response.bodyBytes;

    if (!_validImage(image, mimeType)) {
      throw const ApiException(
        'Invalid profile picture received.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    return CachedProfileAvatar(
      uid: uid,

      bytes: image,

      mimeType: mimeType,

      savedAt: DateTime.now(),
    );
  }

  // ==========================================
  // Delete Persistent Avatar Cache
  // ==========================================

  Future<bool> _clearAvatarCache(
      int revision,
      ) async {
    if (!_isCurrent(revision)) {
      return false;
    }

    try {
      return await ProfileCacheRepository.removeAvatar(
        uid,

        isCurrent: () =>
            _isCurrent(revision),
      );
    } catch (_) {
      debugPrint(
        'Could not clear profile picture cache.',
      );

      return false;
    }
  }

  // ==========================================
  // Update Persistent Avatar Cache
  // ==========================================

  Future<bool> _saveCloudAvatar(
      CachedProfileAvatar? photo,
      int revision,
      ) async {
    if (!_isCurrent(revision)) {
      return false;
    }

    // Block stale fallback until the
    // current cloud result has been saved.
    _cacheBlocked = true;

    bool saved = false;

    try {
      if (photo == null) {
        // The server confirms there is no avatar.
        saved = await ProfileCacheRepository.removeAvatar(
          uid,

          isCurrent: () =>
              _isCurrent(revision),
        );
      } else {
        if (photo.uid != uid ||
            !_validImage(
              photo.bytes,
              photo.mimeType,
            )) {
          throw const FormatException(
            'Invalid profile picture cache data.',
          );
        }

        saved = await ProfileCacheRepository.saveAvatar(
          photo,

          isCurrent: () =>
              _isCurrent(revision),
        );
      }
    } catch (_) {
      debugPrint(
        'Could not save the latest profile picture cache.',
      );
    }

    if (!_isCurrent(revision)) {
      return false;
    }

    if (saved) {
      _cacheBlocked = false;

      debugPrint(
        'SQLite profile picture cache synchronised.',
      );
    } else {
      // Try to remove any outdated cached copy.
      await _clearAvatarCache(revision);
    }

    return saved;
  }

  // ==========================================
  // Apply Confirmed Cloud Avatar
  // ==========================================

  Future<bool> _applyCloudAvatar(
      CachedProfileAvatar? photo,
      int revision,
      ) async {
    if (!_isCurrent(revision)) {
      return false;
    }

    _replaceBytes(photo?.bytes);

    _isCached = false;
    _cachedAt = null;

    // Cloud result has been verified.
    _verified = true;

    // Keep the verified avatar visible even
    // if writing the offline cache fails.
    _safeNotify();

    final saved = await _saveCloudAvatar(
      photo,
      revision,
    );

    if (!_isCurrent(revision)) {
      return false;
    }

    if (!saved) {
      _error =
      'Your cloud profile picture is available, '
          'but the offline cache could not be updated. '
          'Offline display may be unavailable.';
    }

    return true;
  }

  // ==========================================
  // Restore Cached Profile Picture
  // ==========================================

  Future<bool> _restoreCachedAvatar(
      int revision,
      ) async {
    if (!_isCurrent(revision) ||
        _cacheBlocked) {
      return false;
    }

    try {
      final cached =
      await ProfileCacheRepository.readAvatar(uid);

      if (!_isCurrent(revision) ||
          _cacheBlocked) {
        return false;
      }

      if (cached == null) {
        return false;
      }

      // Verify account ownership and file format.
      if (cached.uid != uid ||
          !_validImage(
            cached.bytes,
            cached.mimeType,
          )) {
        throw const FormatException(
          'Invalid cached profile picture.',
        );
      }

      _replaceBytes(cached.bytes);

      _isCached = true;

      _cachedAt = cached.savedAt;

      // Cached data does not verify
      // the latest cloud avatar state.
      _verified = false;

      _error =
      'Network or server unavailable. '
          'Showing your last saved profile picture. '
          'Connect to the internet to make changes.';

      debugPrint(
        'Profile picture restored from SQLite cache.',
      );

      return true;
    } catch (_) {
      if (!_isCurrent(revision)) {
        return false;
      }

      _cacheBlocked = true;

      _clearDisplayedPhoto();

      await _clearAvatarCache(revision);

      if (!_isCurrent(revision)) {
        return false;
      }

      _error =
      'The local profile picture cache '
          'could not be read. '
          'Connect to the internet and refresh.';

      return false;
    }
  }

  // ==========================================
  // Refresh Profile Picture
  // ==========================================

  Future<bool> refresh() async {
    if (!active || _busy) {
      return false;
    }

    final revision = ++_revision;

    _busy = true;

    _verified = false;

    _error = null;
    _message = null;

    _operation =
    'Loading profile picture...';

    _clearDisplayedPhoto();

    _safeNotify();

    try {
      // Always verify the latest cloud state first.
      final photo = await _readPhoto();

      if (!_isCurrent(revision)) {
        return false;
      }

      return await _applyCloudAvatar(
        photo,
        revision,
      );
    } catch (error) {
      if (!_isCurrent(revision)) {
        return false;
      }

      final temporaryFailure =
          error is ApiException &&
              !error.isAccessDenied &&
              error.statusCode != 404 &&
              error.isTemporary;

      final detail = error is ApiException
          ? error.message
          : 'Could not load your profile picture.';

      _verified = false;

      _clearDisplayedPhoto();

      if (temporaryFailure) {
        // Only temporary failures are allowed
        // to use a previously verified cache.
        _operation =
        'Checking offline profile picture...';

        _safeNotify();

        final restored =
        await _restoreCachedAvatar(
          revision,
        );

        if (!_isCurrent(revision)) {
          return false;
        }

        if (restored) {
          // Cloud verification did not succeed,
          // even though a cached image is available.
          return false;
        }

        _error ??=
        '$detail No usable offline profile '
            'picture is available.';
      } else {
        // Explicit permission rejection,
        // unknown API or invalid image response:
        // never display stale cached private data.
        _cacheBlocked = true;

        final removed =
        await _clearAvatarCache(
          revision,
        );

        if (!_isCurrent(revision)) {
          return false;
        }

        _error = removed
            ? detail
            : '$detail Local cache cleanup failed. '
            'Cached picture access remains blocked '
            'for this session.';
      }

      return false;
    } finally {
      if (!_disposed &&
          revision == _revision) {
        _busy = false;

        _operation = null;

        _safeNotify();
      }
    }
  }

  // ==========================================
  // Confirm Cloud Write Response
  // ==========================================

  void _checkWriteResponse(
      http.Response response, {
        required bool removing,
      }) {
    if (removing &&
        response.statusCode == 204) {
      return;
    }

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw _responseError(response);
    }

    final data = _decodeJson(response);

    if (data?['success'] != true) {
      throw const ApiException(
        'The profile picture operation '
            'could not be confirmed.',
        kind: ApiFailureKind.invalidResponse,
      );
    }
  }

  // ==========================================
  // Upload or Replace Profile Picture
  // ==========================================

  Future<bool> upload(String path) {
    return _changePhoto(
      imagePath: path,
      removing: false,
    );
  }

  // ==========================================
  // Remove Profile Picture
  // ==========================================

  Future<bool> remove() {
    return _changePhoto(
      removing: true,
    );
  }

  // ==========================================
  // Shared Avatar Write Operation
  // ==========================================

  Future<bool> _changePhoto({
    String? imagePath,
    required bool removing,
  }) async {
    if (!canModify) {
      return false;
    }

    if (removing && !hasPhoto) {
      return false;
    }

    if (!removing &&
        (imagePath == null ||
            imagePath.isEmpty)) {
      return false;
    }

    final revision = ++_revision;

    _busy = true;

    _error = null;
    _message = null;

    _operation = removing
        ? 'Removing profile picture...'
        : 'Uploading profile picture...';

    bool writeStarted = false;
    bool writeConfirmed = false;

    _safeNotify();

    try {
      final http.BaseRequest request;

      if (removing) {
        request = http.Request(
          'DELETE',

          ApiConfig.uri(_endpoint),
        );
      } else {
        // Reuse the existing image validation.
        final image =
        await ApiService.prepareReportImage(
          imagePath!,
        );

        if (!_isCurrent(revision)) {
          return false;
        }

        final multipart =
        http.MultipartRequest(
          'POST',

          ApiConfig.uri(_endpoint),
        );

        multipart.files.add(
          http.MultipartFile.fromBytes(
            'image',

            image.bytes,

            filename:
            'profile.${image.extension}',

            contentType:
            MediaType.parse(image.mimeType),
          ),
        );

        request = multipart;
      }

      if (!_isCurrent(revision)) {
        return false;
      }

      // ======================================
      // Invalidate Old Persistent Cache
      // ======================================

      // The old photo may become outdated
      // after a successful upload or removal.
      _cacheBlocked = true;

      final cleared =
      await _clearAvatarCache(
        revision,
      );

      if (!_isCurrent(revision)) {
        return false;
      }

      if (!cleared) {
        // Do not change cloud data if the old
        // persistent avatar cannot be invalidated.
        throw const ApiException(
          'The local profile picture cache could '
              'not be cleared. No cloud change was sent. '
              'Please refresh and try again.',
          kind: ApiFailureKind.validation,
          outcome: ApiRequestOutcome.notSent,
        );
      }

      // ======================================
      // Send Cloud Write Request
      // ======================================

      writeStarted = true;

      _verified = false;

      _clearDisplayedPhoto();

      _safeNotify();

      final response = await _request(request);

      if (!_isCurrent(revision)) {
        return false;
      }

      _checkWriteResponse(
        response,

        removing: removing,
      );

      writeConfirmed = true;

      _operation =
      'Checking updated profile picture...';

      _safeNotify();

      // ======================================
      // Verify Latest Cloud Avatar
      // ======================================

      final latestPhoto =
      await _readPhoto();

      if (!_isCurrent(revision)) {
        return false;
      }

      if (removing && latestPhoto != null) {
        throw const ApiException(
          'The profile picture removal '
              'could not be verified.',
          kind: ApiFailureKind.invalidResponse,
        );
      }

      if (!removing && latestPhoto == null) {
        throw const ApiException(
          'The uploaded profile picture '
              'could not be retrieved.',
          kind: ApiFailureKind.invalidResponse,
        );
      }

      // Update both visible avatar and SQLite.
      final applied =
      await _applyCloudAvatar(
        latestPhoto,
        revision,
      );

      if (!applied ||
          !_isCurrent(revision)) {
        return false;
      }

      _message = removing
          ? 'Profile picture removed successfully.'
          : 'Profile picture updated successfully.';

      return true;
    } catch (error) {
      if (!_isCurrent(revision)) {
        return false;
      }

      final detail = error is ApiException
          ? error.message
          : 'An unexpected error occurred.';

      if (!writeStarted) {
        // No cloud change has been sent.
        // Preserve the currently verified picture.
        _error = detail;
      } else {
        // The old cache was already removed.
        // A new cloud verification is required.
        _verified = false;

        _cacheBlocked = true;

        _clearDisplayedPhoto();

        _error = writeConfirmed
            ? 'The server confirmed the change, '
            'but the latest avatar could not '
            'be loaded. Refresh before trying '
            'again. $detail'
            : 'The profile picture operation could '
            'not be confirmed. Refresh before '
            'trying again. $detail';
      }

      return false;
    } finally {
      if (!_disposed &&
          revision == _revision) {
        _busy = false;

        _operation = null;

        _safeNotify();
      }
    }
  }

  // ==========================================
  // Dispose Avatar Session
  // ==========================================

  @override
  void dispose() {
    auth.removeListener(
      _handleAuthChange,
    );

    _disposed = true;

    _revision++;

    _clearDisplayedPhoto();

    // Keep verified SQLite data during a
    // normal application shutdown.
    //
    // AuthViewModel removes it on explicit
    // logout or rejected authentication.

    super.dispose();
  }
}

// ==========================================
// Reusable Profile Avatar Widget
// ==========================================

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.avatar,
    this.radius = 43,
  });

  final ProfileAvatarSession avatar;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: avatar,

      builder: (context, _) {
        final photo =
        avatar.active ? avatar.bytes : null;

        return Stack(
          clipBehavior: Clip.none,

          children: [
            CircleAvatar(
              radius: radius,

              backgroundColor:
              const Color(0xFFDDF3E8),

              child: ClipOval(
                child: SizedBox(
                  width: radius * 2,

                  height: radius * 2,

                  child: photo != null
                      ? Image.memory(
                    photo,

                    key: ObjectKey(photo),

                    fit: BoxFit.cover,

                    gaplessPlayback: false,

                    errorBuilder: (
                        context,
                        error,
                        stackTrace,
                        ) {
                      return _defaultIcon();
                    },
                  )
                      : avatar.active && avatar.busy
                      ? Center(
                    child: SizedBox(
                      width: radius * 0.65,

                      height: radius * 0.65,

                      child:
                      const CircularProgressIndicator(
                        color: ecoGreen,

                        strokeWidth: 2,
                      ),
                    ),
                  )
                      : _defaultIcon(),
                ),
              ),
            ),

            // Indicate that the displayed photo
            // is an offline cached copy.
            if (avatar.active &&
                avatar.isCached &&
                photo != null)
              Positioned(
                right: -1,

                bottom: -1,

                child: Container(
                  padding: const EdgeInsets.all(4),

                  decoration: BoxDecoration(
                    color: Colors.white,

                    shape: BoxShape.circle,

                    border: Border.all(
                      color:
                      const Color(0xFFFFD98A),
                    ),
                  ),

                  child: const Icon(
                    Icons.cloud_off_outlined,

                    color: Color(0xFF8F5A00),

                    size: 14,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _defaultIcon() {
    return Center(
      child: Icon(
        Icons.person_rounded,

        color: ecoGreen,

        size: radius * 1.1,
      ),
    );
  }
}

// ==========================================
// Profile Picture Management Widget
// ==========================================

class ProfileAvatarEditor extends StatefulWidget {
  const ProfileAvatarEditor({
    super.key,
    required this.avatar,
    this.enabled = true,
  });

  final ProfileAvatarSession avatar;
  final bool enabled;

  @override
  State<ProfileAvatarEditor> createState() =>
      _ProfileAvatarEditorState();
}

class _ProfileAvatarEditorState
    extends State<ProfileAvatarEditor> {
  final ImagePicker _picker = ImagePicker();

  bool _picking = false;

  String? _localError;

  bool get _canEdit =>
      widget.enabled &&
          widget.avatar.canModify &&
          !_picking;

  // ==========================================
  // Select Photo Source
  // ==========================================

  Future<void> _chooseSource() async {
    if (!_canEdit) return;

    final source =
    await showModalBottomSheet<ImageSource>(
      context: context,

      showDragHandle: true,

      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              12, 0, 12, 16,
            ),

            child: Column(
              mainAxisSize: MainAxisSize.min,

              children: [
                const Padding(
                  padding: EdgeInsets.all(12),

                  child: Text(
                    'Choose profile picture',

                    style: TextStyle(
                      color: ecoDark,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),

                ListTile(
                  leading: const Icon(
                    Icons.camera_alt_outlined,

                    color: ecoGreen,
                  ),

                  title: const Text(
                    'Take a photo',
                  ),

                  onTap: () {
                    Navigator.of(sheetContext).pop(
                      ImageSource.camera,
                    );
                  },
                ),

                ListTile(
                  leading: const Icon(
                    Icons.photo_library_outlined,

                    color: ecoGreen,
                  ),

                  title: const Text(
                    'Choose from gallery',
                  ),

                  onTap: () {
                    Navigator.of(sheetContext).pop(
                      ImageSource.gallery,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted ||
        source == null ||
        !_canEdit) {
      return;
    }

    await _pickPhoto(source);
  }

  // ==========================================
  // Select and Upload Profile Picture
  // ==========================================

  Future<void> _pickPhoto(
      ImageSource source,
      ) async {
    if (!_canEdit) return;

    setState(() {
      _picking = true;

      _localError = null;
    });

    try {
      final selected = await _picker.pickImage(
        source: source,

        maxWidth: 1024,

        maxHeight: 1024,

        imageQuality: 80,
      );

      if (!mounted ||
          selected == null ||
          !widget.enabled ||
          !widget.avatar.canModify) {
        return;
      }

      await widget.avatar.upload(
        selected.path,
      );
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _localError =
        'Could not open the camera or gallery. '
            'Please check permissions and try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _picking = false;
        });
      }
    }
  }

  // ==========================================
  // Confirm Profile Picture Removal
  // ==========================================

  Future<void> _confirmRemove() async {
    if (!_canEdit ||
        !widget.avatar.hasPhoto) {
      return;
    }

    final confirmed =
    await showDialog<bool>(
      context: context,

      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Remove profile picture?',
          ),

          content: const Text(
            'Your current profile picture will '
                'be removed and replaced with the '
                'default profile icon.',
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(false);
              },

              child: const Text(
                'Cancel',
              ),
            ),

            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
              },

              style: TextButton.styleFrom(
                foregroundColor:
                const Color(0xFFB42318),
              ),

              child: const Text(
                'Remove',
              ),
            ),
          ],
        );
      },
    );

    if (!mounted ||
        confirmed != true ||
        !_canEdit ||
        !widget.avatar.hasPhoto) {
      return;
    }

    setState(() {
      _localError = null;
    });

    await widget.avatar.remove();
  }

  // ==========================================
  // Refresh Profile Picture
  // ==========================================

  Future<void> _refresh() async {
    if (!widget.enabled ||
        !widget.avatar.active ||
        widget.avatar.busy ||
        _picking) {
      return;
    }

    setState(() {
      _localError = null;
    });

    await widget.avatar.refresh();
  }

  // ==========================================
  // Format Offline Cache Timestamp
  // ==========================================

  String _formatSavedAt(DateTime date) {
    String twoDigits(int value) =>
        value.toString().padLeft(2, '0');

    return '${twoDigits(date.day)}/'
        '${twoDigits(date.month)}/'
        '${date.year} '
        '${twoDigits(date.hour)}:'
        '${twoDigits(date.minute)}';
  }

  // ==========================================
  // Profile Picture Editor UI
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.avatar,

      builder: (context, _) {
        final avatar = widget.avatar;

        if (!avatar.active) {
          return const Center(
            child: Text(
              'Profile picture unavailable.',
            ),
          );
        }

        return Column(
          crossAxisAlignment:
          CrossAxisAlignment.stretch,

          children: [
            // ==================================
            // Current Profile Picture
            // ==================================

            Center(
              child: Stack(
                clipBehavior: Clip.none,

                children: [
                  ProfileAvatar(
                    avatar: avatar,

                    radius: 49,
                  ),

                  Positioned(
                    bottom: -3,

                    right: -5,

                    child: Material(
                      color: _canEdit
                          ? ecoGreen
                          : Colors.grey,

                      shape: const CircleBorder(),

                      child: IconButton(
                        tooltip:
                        'Change profile picture',

                        onPressed: _canEdit
                            ? _chooseSource
                            : null,

                        icon: const Icon(
                          Icons.camera_alt_outlined,

                          color: Colors.white,

                          size: 19,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 15),

            Center(
              child: Text(
                avatar.hasPhoto
                    ? 'Your profile picture'
                    : 'Profile picture',

                style: const TextStyle(
                  color: ecoDark,

                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            // ==================================
            // Offline Cache Indicator
            // ==================================

            if (avatar.isCached) ...[
              const SizedBox(height: 8),

              const Row(
                mainAxisAlignment:
                MainAxisAlignment.center,

                children: [
                  Icon(
                    Icons.cloud_off_outlined,

                    color: Color(0xFF8F5A00),

                    size: 17,
                  ),

                  SizedBox(width: 6),

                  Text(
                    'Offline cached picture',

                    style: TextStyle(
                      color: Color(0xFF8F5A00),

                      fontWeight: FontWeight.w600,

                      fontSize: 12,
                    ),
                  ),
                ],
              ),

              if (avatar.cachedAt != null)
                Padding(
                  padding:
                  const EdgeInsets.only(top: 5),

                  child: Text(
                    'Last saved: '
                        '${_formatSavedAt(avatar.cachedAt!)}',

                    textAlign: TextAlign.center,

                    style: const TextStyle(
                      color: Colors.black54,

                      fontSize: 11,
                    ),
                  ),
                ),
            ],

            const SizedBox(height: 8),

            // ==================================
            // Add or Change Profile Picture
            // ==================================

            Center(
              child: TextButton.icon(
                onPressed: _canEdit
                    ? _chooseSource
                    : null,

                icon: const Icon(
                  Icons.photo_camera_outlined,

                  size: 19,
                ),

                label: Text(
                  avatar.hasPhoto
                      ? 'Change profile picture'
                      : 'Add profile picture',
                ),
              ),
            ),

            // ==================================
            // Remove Profile Picture
            // ==================================

            if (avatar.hasPhoto)
              Center(
                child: TextButton.icon(
                  onPressed: _canEdit
                      ? _confirmRemove
                      : null,

                  icon: const Icon(
                    Icons.delete_outline,

                    size: 19,
                  ),

                  label: const Text(
                    'Remove profile picture',
                  ),

                  style: TextButton.styleFrom(
                    foregroundColor:
                    const Color(0xFFB42318),
                  ),
                ),
              ),

            const Center(
              child: Text(
                'JPEG, PNG or WebP - maximum 5 MB',

                textAlign: TextAlign.center,

                style: TextStyle(
                  fontSize: 11,

                  color: Colors.black54,
                ),
              ),
            ),

            const SizedBox(height: 12),

            const Center(
              child: Text(
                'Profile picture changes are saved '
                    'separately from your personal details.',

                textAlign: TextAlign.center,

                style: TextStyle(
                  fontSize: 11,

                  color: Colors.black54,
                ),
              ),
            ),

            // ==================================
            // Offline Editing Restriction
            // ==================================

            if (avatar.isCached) ...[
              const SizedBox(height: 12),

              _notice(
                'You can view your cached picture '
                    'offline. Connect to the internet '
                    'and refresh before changing or '
                    'removing it.',

                warning: true,
              ),
            ],

            // ==================================
            // Operation Progress
            // ==================================

            if (avatar.busy || _picking) ...[
              const SizedBox(height: 14),

              const LinearProgressIndicator(
                color: ecoGreen,
              ),

              const SizedBox(height: 9),

              Text(
                avatar.operation ??
                    'Opening photo selection...',

                textAlign: TextAlign.center,

                style: const TextStyle(
                  fontSize: 12,

                  color: Colors.black54,
                ),
              ),
            ],

            // Local image selection error.
            if (_localError != null) ...[
              const SizedBox(height: 12),

              _notice(
                _localError!,

                warning: true,
              ),
            ],

            // Cloud or local cache error.
            if (avatar.error != null) ...[
              const SizedBox(height: 12),

              _notice(
                avatar.error!,

                warning: true,
              ),
            ],

            // Confirmed successful operation.
            if (avatar.message != null) ...[
              const SizedBox(height: 12),

              _notice(
                avatar.message!,

                warning: false,
              ),
            ],

            // ==================================
            // Refresh and Recovery
            // ==================================

            if ((!avatar.verified ||
                avatar.error != null) &&
                !avatar.busy) ...[
              const SizedBox(height: 12),

              OutlinedButton.icon(
                onPressed:
                widget.enabled && !_picking
                    ? _refresh
                    : null,

                icon: const Icon(
                  Icons.refresh_rounded,
                ),

                label: const Text(
                  'Refresh profile picture',
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  // ==========================================
  // Reusable Avatar Notice
  // ==========================================

  Widget _notice(
      String message, {
        required bool warning,
      }) {
    final foreground = warning
        ? const Color(0xFF8F5A00)
        : ecoGreen;

    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(12),

      decoration: BoxDecoration(
        color: warning
            ? const Color(0xFFFFF1CC)
            : const Color(0xFFE6F1E9),

        borderRadius: BorderRadius.circular(12),
      ),

      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          Icon(
            warning
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline,

            color: foreground,

            size: 20,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              message,

              style: TextStyle(
                color: foreground,

                fontSize: 12,

                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
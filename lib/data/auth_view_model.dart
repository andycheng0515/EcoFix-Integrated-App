import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../config/api_config.dart';
import '../services/api_service.dart';
import '../services/push_device_service.dart';
import '../services/push_notification_service.dart';
import '../services/report_photo_cache.dart';
import 'profile_cache_repository.dart';

// ==========================================
// Profile Validation
// ==========================================

const int minProfileNameLength = 2;
const int maxProfileNameLength = 80;

const int minPhoneDigits = 7;
const int maxPhoneDigits = 15;
const int maxPhoneLength = 32;

// Validate a user's full name.
String? validateProfileName(String? value) {
  final name = value?.trim() ?? '';

  if (name.isEmpty) {
    return 'Please enter your full name.';
  }

  if (name.length < minProfileNameLength) {
    return 'Please enter at least '
        '$minProfileNameLength characters.';
  }

  if (name.length > maxProfileNameLength) {
    return 'Name must not exceed '
        '$maxProfileNameLength characters.';
  }

  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(name)) {
    return 'Please enter a valid name on one line.';
  }

  return null;
}

// Validate an optional phone number.
// Keep the same validation rules as the backend.
String? validateProfilePhone(String? value) {
  final phone = value?.trim() ?? '';

  // Empty phone numbers are allowed.
  if (phone.isEmpty) {
    return null;
  }

  final digits = phone.replaceAll(
    RegExp(r'[^0-9]'),
    '',
  );

  if (phone.length > maxPhoneLength ||
      !RegExp(r'^\+?[0-9 ()-]+$').hasMatch(phone) ||
      digits.length < minPhoneDigits ||
      digits.length > maxPhoneDigits) {
    return 'Enter a valid phone number containing '
        '7 to 15 digits.';
  }

  return null;
}

// ==========================================
// EcoFix User Model
// ==========================================

class EcoFixUser {
  const EcoFixUser({
    required this.uid,
    required this.name,
    required this.email,
    this.role = 'resident',
    this.phoneNumber,
  });

  final String uid;
  final String name;
  final String email;
  final String role;

  // Optional contact information.
  final String? phoneNumber;

  bool get hasPhoneNumber =>
      phoneNumber?.trim().isNotEmpty ?? false;

  String get displayPhoneNumber =>
      hasPhoneNumber
          ? phoneNumber!.trim()
          : 'Not provided';
}

// ==========================================
// Authentication and Profile ViewModel
// ==========================================

class AuthViewModel extends ChangeNotifier {
  AuthViewModel() {
    // Monitor changes in Firebase authentication.
    _authChanges = _firebase.authStateChanges().listen(
          (firebaseUser) {
        if (_disposed) return;

        final activeUser = user;

        if (activeUser != null &&
            _firebase.currentUser?.uid !=
                activeUser.uid) {
          if (_pushSession != null) {
            unawaited(_endPush(activeUser.uid));
          }
          _resetProfileOperation();

          user = null;

          restoreBlocked =
              _firebase.currentUser != null;

          error =
          'Your authentication session changed.';

          _safeNotify();
        }
      },
      onError: (Object error) {
        debugPrint(
          'Firebase authentication state check failed.',
        );
      },
    );

    // Monitor explicit authentication rejections.
    _sessionRejections =
        ApiService.sessionRejections.listen(
          _handleSessionRejection,
        );
  }

  final FirebaseAuth _firebase =
      FirebaseAuth.instance;

  late final StreamSubscription<User?> _authChanges;

  late final StreamSubscription<String>
  _sessionRejections;

  // Android push registration follows the authenticated session.
  final _push = PushNotificationService();
  Object? _pushSession;
  Future<void> _pushQueue = Future<void>.value();

  bool get _androidPush =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  // Serialize native FCM changes, even if a sign-out times out.
  Future<void> _queuePush(Future<void> Function() action) {
    _pushQueue = _pushQueue.then((_) async {
      try {
        await action();
      } catch (_) {
        debugPrint('EcoFix push operation could not be confirmed.');
      }
    });
    return _pushQueue;
  }

  void _startPush(String uid, {bool askPermission = true}) {
    if (!_androidPush || _disposed) return;
    final session = Object();
    _pushSession = session;

    bool current() =>
        !_disposed &&
        identical(session, _pushSession) &&
        user?.uid == uid &&
        _firebase.currentUser?.uid == uid;

    unawaited(_queuePush(() async {
      if (!current()) return;
      await _push.start(
        expectedUid: uid,
        askPermission: askPermission,
        onRegistered: (fid) async {
          if (!current()) return;
          await PushDeviceService.register(expectedUid: uid, fid: fid);
          if (!current()) return;
          await _queuePush(() async {
            if (!current()) return;
            final messaging = FirebaseMessaging.instance;
            if (!messaging.isAutoInitEnabled) {
              await messaging.setAutoInitEnabled(true);
            }
          });
        },
      );
    }));
  }

  Future<void> _stopListener() async {
    try {
      await _push.stop();
    } catch (_) {
      debugPrint('EcoFix push listener cleanup failed.');
    }
  }

  Future<void> _endPush(String uid) async {
    if (!_androidPush) return;
    _pushSession = null;
    final stop = _stopListener();
    final native = _queuePush(() async {
      final messaging = FirebaseMessaging.instance;
      try {
        await messaging.setAutoInitEnabled(false);
      } finally {
        await messaging.unregister();
      }
    });

    try {
      await Future.wait<void>([
        stop,
        native,
        if (_firebase.currentUser?.uid == uid)
          PushDeviceService.unregister(expectedUid: uid),
      ]).timeout(const Duration(seconds: 3));
    } catch (_) {
      debugPrint('EcoFix push unlink could not be confirmed.');
    }
  }

  Future<void> _signOutWithPush() async {
    final uid = _firebase.currentUser?.uid;
    if (uid == null) return;
    await _endPush(uid);
    if (_firebase.currentUser == null) return;
    if (_firebase.currentUser?.uid != uid) {
      throw const ApiException('Your authentication session changed.');
    }
    await _firebase.signOut();
  }

  EcoFixUser? user;

  // Authentication state.
  bool loading = false;
  bool restoring = true;
  bool restoreBlocked = false;

  String? error;

  bool _disposed = false;
  bool _restoringInProgress = false;

  // ==========================================
  // Profile Update State
  // ==========================================

  // Separate profile operations from login/logout.
  bool profileUpdating = false;

  String? profileError;
  String? profileWarning;

  // Require a fresh cloud read before another update
  // if a previous result could not be confirmed.
  bool profileRefreshRequired = false;

  // Prevent old asynchronous operations from updating
  // the profile after logout or account switching.
  int _profileRequest = 0;

  void _resetProfileOperation() {
    _profileRequest++;

    profileUpdating = false;
    profileRefreshRequired = false;

    profileError = null;
    profileWarning = null;
  }

  // Notify listeners only while active.
  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // Check whether the Firebase account is unchanged.
  bool _sameFirebaseUser(User firebaseUser) {
    return !_disposed &&
        _firebase.currentUser?.uid ==
            firebaseUser.uid;
  }

  void _requireSameUser(User firebaseUser) {
    if (!_sameFirebaseUser(firebaseUser)) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
      );
    }
  }

  // Verify the currently active profile operation.
  bool _isProfileCurrent(
      User firebaseUser,
      int request,
      ) {
    return _sameFirebaseUser(firebaseUser) &&
        user?.uid == firebaseUser.uid &&
        request == _profileRequest &&
        !loading &&
        !restoring;
  }

  // ==========================================
  // Create Backend Profile
  // ==========================================

  Future<void> _createProfile(
      User firebaseUser, {
        String? preferredName,
      }) async {
    _requireSameUser(firebaseUser);

    String name = (
        preferredName ??
            firebaseUser.displayName ??
            'EcoFix Resident'
    ).trim();

    if (validateProfileName(name) != null) {
      name = 'EcoFix Resident';
    }

    try {
      await ApiService.post(
        ApiConfig.createProfile,
        {'name': name},
        expectedUid: firebaseUser.uid,
      );
    } on ApiException catch (e) {
      // Another request may have created the profile.
      if (e.statusCode != 409) {
        rethrow;
      }
    }

    _requireSameUser(firebaseUser);
  }

  // ==========================================
  // Load Verified Backend Profile
  // ==========================================

  Future<EcoFixUser> _loadProfile(
      User firebaseUser, {
        String? preferredName,
        bool createIfMissing = true,
      }) async {
    _requireSameUser(firebaseUser);

    var response = await ApiService.get(
      ApiConfig.currentUser,
      expectedUid: firebaseUser.uid,
    );

    _requireSameUser(firebaseUser);

    var account = response['user'];

    if (response['success'] != true ||
        account is! Map<String, dynamic> ||
        account['uid'] != firebaseUser.uid) {
      throw const ApiException(
        'Invalid user profile response.',
      );
    }

    // Create missing profiles only when allowed.
    if (account['profile'] == null &&
        createIfMissing) {
      await _createProfile(
        firebaseUser,
        preferredName: preferredName,
      );

      response = await ApiService.get(
        ApiConfig.currentUser,
        expectedUid: firebaseUser.uid,
      );

      _requireSameUser(firebaseUser);

      account = response['user'];
    }

    if (response['success'] != true ||
        account is! Map<String, dynamic> ||
        account['uid'] != firebaseUser.uid) {
      throw const ApiException(
        'Invalid user profile response.',
      );
    }

    final profile = account['profile'];

    if (profile == null) {
      throw const ApiException(
        'Your EcoFix profile is missing. '
            'Please log in again.',
        statusCode: 404,
      );
    }

    if (profile is! Map<String, dynamic>) {
      throw const ApiException(
        'Invalid user profile data.',
      );
    }

    final name = profile['name'];
    final email = account['email'];
    final role = profile['role'];

    // Older profiles may not contain this field.
    final phoneNumber = profile['phoneNumber'];

    final firebaseEmail = firebaseUser.email;

    // Verify required fields and account ownership.
    if (name is! String ||
        name.trim().isEmpty ||
        email is! String ||
        email.trim().isEmpty ||
        role is! String ||
        role.trim().isEmpty ||
        firebaseEmail == null ||
        email.trim().toLowerCase() !=
            firebaseEmail.trim().toLowerCase() ||
        (phoneNumber != null &&
            phoneNumber is! String)) {
      throw const ApiException(
        'Invalid or mismatched user profile.',
      );
    }

    final phone = (phoneNumber as String?)?.trim();

    _requireSameUser(firebaseUser);

    return EcoFixUser(
      uid: firebaseUser.uid,
      name: name,
      email: email,
      role: role,

      phoneNumber:
      phone == null || phone.isEmpty
          ? null
          : phone,
    );
  }

  // ==========================================
  // Save Verified Profile to SQLite
  // ==========================================

  Future<bool> _saveProfile(
      EcoFixUser profile,
      ) async {
    if (_disposed ||
        _firebase.currentUser?.uid != profile.uid) {
      return false;
    }

    try {
      await ProfileCacheRepository.save(
        CachedUserProfile(
          uid: profile.uid,
          name: profile.name,
          email: profile.email,
          role: profile.role,
          phoneNumber: profile.phoneNumber,
        ),
      );

      debugPrint(
        'SQLite user profile cache saved.',
      );

      return true;
    } catch (_) {
      debugPrint(
        'Could not save user profile cache.',
      );

      return false;
    }
  }

  // ==========================================
  // Read Cached Profile
  // ==========================================

  Future<EcoFixUser?> _readCachedProfile(
      User firebaseUser,
      ) async {
    _requireSameUser(firebaseUser);

    final cached =
    await ProfileCacheRepository.read(
      firebaseUser.uid,
    );

    _requireSameUser(firebaseUser);

    final email = firebaseUser.email;

    if (cached == null ||
        email == null ||
        cached.uid != firebaseUser.uid ||
        cached.email.trim().toLowerCase() !=
            email.trim().toLowerCase() ||
        cached.name.trim().isEmpty ||
        cached.role.trim().isEmpty) {
      return null;
    }

    return EcoFixUser(
      uid: cached.uid,
      name: cached.name,
      email: cached.email,
      role: cached.role,
      phoneNumber: cached.phoneNumber,
    );
  }

  // ==========================================
  // Apply Verified Profile Changes
  // ==========================================

  Future<bool> _applyUpdatedProfile(
      User firebaseUser,
      EcoFixUser profile,
      int request,
      ) async {
    if (!_isProfileCurrent(
      firebaseUser,
      request,
    )) {
      return false;
    }

    // Update the application profile only after
    // the backend has returned verified data.
    user = profile;

    profileRefreshRequired = false;

    _safeNotify();

    // Save the verified profile to SQLite.
    final cacheSaved = await _saveProfile(profile);

    if (!_isProfileCurrent(
      firebaseUser,
      request,
    )) {
      return false;
    }

    final warnings = <String>[];

    if (!cacheSaved) {
      warnings.add(
        'Your cloud profile was loaded, but the '
            'offline profile cache could not be updated.',
      );
    }

    // Firestore is the main profile data source.
    // Firebase Display Name is synchronised separately.
    final currentFirebaseUser = _firebase.currentUser;

    if (currentFirebaseUser != null &&
        currentFirebaseUser.uid == profile.uid &&
        currentFirebaseUser.displayName != profile.name) {
      try {
        await currentFirebaseUser
            .updateDisplayName(profile.name)
            .timeout(ApiConfig.requestTimeout);
      } catch (_) {
        // A failed display-name sync does not undo
        // an already confirmed Firestore update.
        warnings.add(
          'Your EcoFix profile is available, but '
              'Firebase display name synchronisation '
              'could not be confirmed.',
        );
      }
    }

    if (!_isProfileCurrent(
      firebaseUser,
      request,
    )) {
      return false;
    }

    profileWarning = warnings.isEmpty
        ? null
        : warnings.join('\n');

    _safeNotify();

    return true;
  }

  // ==========================================
  // Update Profile
  // NEW: PATCH /api/auth/profile
  // ==========================================

  Future<bool> updateProfile({
    required String name,
    required String? phoneNumber,
  }) async {
    if (_disposed ||
        loading ||
        restoring ||
        profileUpdating) {
      return false;
    }

    final firebaseUser = _firebase.currentUser;
    final activeUser = user;

    if (firebaseUser == null ||
        activeUser == null ||
        firebaseUser.uid != activeUser.uid) {
      profileError = 'Please log in again.';

      _safeNotify();

      return false;
    }

    // Do not blindly repeat a previous update
    // whose result was not confirmed.
    if (profileRefreshRequired) {
      profileError =
      'Refresh your cloud profile before '
          'saving another update.';

      _safeNotify();

      return false;
    }

    final nameError = validateProfileName(name);

    if (nameError != null) {
      profileError = nameError;
      profileWarning = null;

      _safeNotify();

      return false;
    }

    final phoneError =
    validateProfilePhone(phoneNumber);

    if (phoneError != null) {
      profileError = phoneError;
      profileWarning = null;

      _safeNotify();

      return false;
    }

    final normalizedName = name.trim();
    final trimmedPhone = phoneNumber?.trim();

    final normalizedPhone =
    trimmedPhone == null ||
        trimmedPhone.isEmpty
        ? null
        : trimmedPhone;

    final request = ++_profileRequest;

    profileUpdating = true;
    profileError = null;
    profileWarning = null;

    bool updateConfirmed = false;

    _safeNotify();

    try {
      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      // Only permitted editable fields are sent.
      // UID, email and role cannot be modified here.
      final response = await ApiService.patch(
        ApiConfig.updateProfile,
        {
          'name': normalizedName,
          'phoneNumber': normalizedPhone,
        },
        expectedUid: firebaseUser.uid,
      );

      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      if (response['success'] != true) {
        throw const ApiException(
          'Profile update could not be confirmed.',
          kind: ApiFailureKind.invalidResponse,
        );
      }

      // The backend confirmed the update.
      updateConfirmed = true;

      // Reload the canonical profile from the backend.
      // Never create a profile during an update.
      final updatedProfile = await _loadProfile(
        firebaseUser,
        createIfMissing: false,
      );

      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      // Apply the verified server result.
      return await _applyUpdatedProfile(
        firebaseUser,
        updatedProfile,
        request,
      );
    } catch (exception) {
      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      if (updateConfirmed) {
        // PATCH succeeded but the following GET failed.
        // Do not tell the user that nothing was saved.
        profileRefreshRequired = true;

        profileError =
        'Your profile was saved to the cloud, '
            'but the latest information could not '
            'be loaded. Refresh your profile.';
      } else if (exception is ApiException &&
          (exception.wasNotSent ||
              exception.wasRejected)) {
        profileError = exception.message;
      } else {
        // The update may already have reached Firestore.
        profileRefreshRequired = true;

        profileError =
        'The profile update could not be confirmed. '
            'Refresh your cloud profile before trying '
            'again. ${_authError(exception)}';
      }

      return false;
    } finally {
      if (!_disposed &&
          request == _profileRequest) {
        profileUpdating = false;

        _safeNotify();
      }
    }
  }

  // ==========================================
  // Refresh Cloud Profile
  // ==========================================

  Future<bool> refreshProfile() async {
    if (_disposed ||
        loading ||
        restoring ||
        profileUpdating) {
      return false;
    }

    final firebaseUser = _firebase.currentUser;

    if (firebaseUser == null ||
        user?.uid != firebaseUser.uid) {
      profileError = 'Please log in again.';

      _safeNotify();

      return false;
    }

    final request = ++_profileRequest;

    profileUpdating = true;
    profileError = null;
    profileWarning = null;

    _safeNotify();

    try {
      final profile = await _loadProfile(
        firebaseUser,
        createIfMissing: false,
      );

      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      return await _applyUpdatedProfile(
        firebaseUser,
        profile,
        request,
      );
    } catch (exception) {
      if (!_isProfileCurrent(
        firebaseUser,
        request,
      )) {
        return false;
      }

      profileError =
      'Could not refresh your cloud profile. '
          '${_authError(exception)}';

      return false;
    } finally {
      if (!_disposed &&
          request == _profileRequest) {
        profileUpdating = false;

        _safeNotify();
      }
    }
  }

  // ==========================================
  // Authentication and Access Rejection
  // ==========================================

  bool _isAccessRejected(Object exception) {
    if (exception is ApiException) {
      return [401, 403, 404].contains(
        exception.statusCode,
      );
    }

    if (exception is FirebaseAuthException) {
      return [
        'user-disabled',
        'user-not-found',
        'user-token-expired',
        'invalid-user-token',
        'invalid-credential',
      ].contains(exception.code);
    }

    return false;
  }

  // Remove invalid profile and end its session.
  Future<void> _invalidateSession(
      String uid,
      ) async {
    try {
      await ProfileCacheRepository.remove(uid);
    } catch (_) {
      debugPrint(
        'Could not remove invalid profile cache.',
      );
    }

    if (_firebase.currentUser?.uid == uid) {
      try {
        await _signOutWithPush();
      } catch (_) {
        debugPrint(
          'Could not clear Firebase session.',
        );
      }
    }
  }

  // Handle a rejected session only for the active user.
  void _handleSessionRejection(String uid) {
    if (_disposed ||
        restoring ||
        loading ||
        user?.uid != uid ||
        _firebase.currentUser?.uid != uid) {
      return;
    }

    unawaited(_rejectActiveSession(uid));
  }

  // Block private screens and end a rejected session.
  Future<void> _rejectActiveSession(
      String uid,
      ) async {
    if (_disposed ||
        loading ||
        restoring ||
        user?.uid != uid ||
        _firebase.currentUser?.uid != uid) {
      return;
    }

    loading = true;

    // Cancel pending profile UI updates.
    _resetProfileOperation();

    user = null;
    restoreBlocked = true;

    error = 'Your session is invalid or expired. '
        'Please log in again.';

    _safeNotify();

    debugPrint(
      'Authentication session rejected. '
          'Private access blocked.',
    );

    try {
      await _invalidateSession(uid);

      if (_disposed) return;

      if (_firebase.currentUser == null) {
        debugPrint(
          'Rejected Firebase session cleared.',
        );
      } else {
        error =
        'Your session could not be cleared. '
            'Please sign out and try again.';
      }
    } catch (_) {
      if (_disposed) return;

      error =
      'Unable to clear the invalid session. '
          'Please sign out and try again.';
    } finally {
      loading = false;

      _safeNotify();
    }
  }

  // ==========================================
  // Session Restoration
  // ==========================================

  Future<void> restoreSession() async {
    if (_disposed ||
        _restoringInProgress ||
        loading) {
      return;
    }

    _restoringInProgress = true;

    _resetProfileOperation();

    restoring = true;
    restoreBlocked = false;
    error = null;
    user = null;

    _safeNotify();

    User? firebaseUser;

    try {
      // Wait for persisted Firebase authentication.
      firebaseUser = await _firebase
          .authStateChanges()
          .first
          .timeout(
        const Duration(seconds: 15),
      );

      if (_disposed) return;

      // No saved Firebase session: show login.
      if (firebaseUser == null) {
        return;
      }

      // Session restoration must not create profiles.
      final profile = await _loadProfile(
        firebaseUser,
        createIfMissing: false,
      ).timeout(ApiConfig.requestTimeout);

      _requireSameUser(firebaseUser);

      await _saveProfile(profile);

      _requireSameUser(firebaseUser);

      user = profile;
      _startPush(profile.uid);

      debugPrint(
        'Firebase session restored using cloud profile.',
      );
    } catch (exception) {
      if (_disposed) return;

      // Use cached profiles only for temporary failures.
      if (firebaseUser != null &&
          _sameFirebaseUser(firebaseUser) &&
          ReportPhotoCache.canUseCachedData(
            exception,
          )) {
        try {
          final cached = await _readCachedProfile(
            firebaseUser,
          );

          if (cached != null &&
              _sameFirebaseUser(firebaseUser)) {
            user = cached;
            _startPush(cached.uid, askPermission: false);

            debugPrint(
              'Firebase session restored '
                  'using cached profile.',
            );

            return;
          }
        } catch (_) {
          debugPrint(
            'Could not restore cached user profile.',
          );
        }

        error = 'A saved session was found, but '
            'no usable offline profile is available. '
            'Connect to the internet and retry.';
      } else {
        if (firebaseUser != null &&
            _isAccessRejected(exception)) {
          await _invalidateSession(
            firebaseUser.uid,
          );
        }

        error = _authError(exception);
      }

      if (_disposed) return;

      user = null;
      restoreBlocked = true;
    } finally {
      _restoringInProgress = false;
      restoring = false;

      _safeNotify();
    }
  }

  // ==========================================
  // Login
  // ==========================================

  Future<bool> login({
    required String email,
    required String password,
  }) {
    return _authenticate(
      email: email,
      password: password,
    );
  }

  // ==========================================
  // Registration
  // ==========================================

  Future<bool> register({
    required String name,
    required String email,
    required String password,
  }) {
    return _authenticate(
      email: email,
      password: password,
      name: name,
    );
  }

  // Handle explicit login and registration.
  Future<bool> _authenticate({
    required String email,
    required String password,
    String? name,
  }) async {
    if (_disposed || loading || restoring) {
      return false;
    }

    loading = true;

    _resetProfileOperation();

    restoreBlocked = false;
    error = null;
    user = null;

    _safeNotify();

    bool accountCreated = false;
    String? loginUid = _firebase.currentUser?.uid;

    try {
      // Validate registration name.
      if (name != null) {
        final nameError = validateProfileName(name);

        if (nameError != null) {
          throw ApiException(
            nameError,
            statusCode: 400,
          );
        }
      }

      // Clear any previous Firebase session.
      if (_firebase.currentUser != null) {
        await _signOutWithPush();
      }

      late final UserCredential credential;

      if (name == null) {
        credential =
        await _firebase.signInWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
      } else {
        credential =
        await _firebase.createUserWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );

        accountCreated = true;
      }

      final firebaseUser = credential.user;
      loginUid = firebaseUser?.uid;

      if (firebaseUser == null) {
        throw const ApiException(
          'Authentication could not be completed.',
        );
      }

      _requireSameUser(firebaseUser);

      if (name != null) {
        await firebaseUser.updateDisplayName(
          name.trim(),
        );
      }

      // Retrieve or create the backend profile.
      final profile = await _loadProfile(
        firebaseUser,
        preferredName: name,
      );

      _requireSameUser(firebaseUser);

      await _saveProfile(profile);

      _requireSameUser(firebaseUser);

      user = profile;
      _startPush(profile.uid);

      return true;
    } catch (exception) {
      if (_disposed) return false;

      user = null;

      error = accountCreated
          ? 'Your account was created, but profile '
          'setup could not be completed. '
          'Please log in again to finish setup.'
          : _authError(exception);

      try {
        if (_firebase.currentUser?.uid == loginUid) {
          await _signOutWithPush();
        }
      } catch (_) {
        restoreBlocked = true;

        error = 'Unable to clear the previous '
            'authentication session. Please sign out '
            'before trying again.';
      }

      return false;
    } finally {
      loading = false;

      _safeNotify();
    }
  }

  // ==========================================
  // Logout
  // ==========================================

  Future<void> logout() async {
    if (_disposed || loading || restoring) {
      return;
    }

    final uid =
        _firebase.currentUser?.uid ?? user?.uid;

    loading = true;

    // Prevent an unfinished profile request from
    // updating the next authenticated session.
    _resetProfileOperation();

    error = null;

    _safeNotify();

    try {
      await _signOutWithPush();

      user = null;
      restoreBlocked = false;

      // Remove cached profile for the signed-out user.
      if (uid != null) {
        try {
          await ProfileCacheRepository.remove(uid);
        } catch (_) {
          debugPrint(
            'Could not remove cached user profile.',
          );
        }
      }

      debugPrint(
        'Firebase session signed out.',
      );
    } catch (_) {
      user = null;
      restoreBlocked = true;

      error = 'Unable to sign out completely. '
          'Please try again.';
    } finally {
      loading = false;

      _safeNotify();
    }
  }

  // ==========================================
  // Authentication Error Messages
  // ==========================================

  String _authError(Object exception) {
    if (exception is ApiException) {
      return exception.message;
    }

    if (exception is TimeoutException) {
      return 'The connection timed out. Please retry.';
    }

    if (exception is FirebaseAuthException) {
      return switch (exception.code) {
        'invalid-email' =>
        'Please enter a valid email address.',

        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' =>
        'Incorrect email or password.',

        'email-already-in-use' =>
        'This email address is already registered.',

        'weak-password' =>
        'Please choose a stronger password.',

        'user-disabled' =>
        'This account has been disabled.',

        'network-request-failed' =>
        'Unable to connect to the network.',

        'too-many-requests' =>
        'Too many attempts. Please try again later.',

        'operation-not-allowed' =>
        'Email and password authentication is unavailable.',

        'user-token-expired' ||
        'invalid-user-token' =>
        'Your session is no longer valid. '
            'Please log in again.',

        _ =>
        'Authentication failed. Please try again.',
      };
    }

    return 'Unable to complete authentication. '
        'Please try again.';
  }

  @override
  void dispose() {
    _disposed = true;
    _pushSession = null;
    unawaited(_stopListener());

    _resetProfileOperation();

    unawaited(_authChanges.cancel());

    unawaited(_sessionRejections.cancel());

    super.dispose();
  }
}
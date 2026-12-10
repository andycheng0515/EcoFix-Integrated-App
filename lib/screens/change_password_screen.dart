import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/auth_view_model.dart';
import '../services/api_service.dart';
import '../widgets/report_ui.dart';

// Minimum length for a new password.
const int minNewPasswordLength = 8;

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({
    super.key,
    required this.auth,
    required this.user,
  });

  final AuthViewModel auth;
  final EcoFixUser user;

  @override
  State<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState
    extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();

  final _currentPasswordController =
  TextEditingController();

  final _newPasswordController =
  TextEditingController();

  final _confirmPasswordController =
  TextEditingController();

  late final String _uid;

  bool _showCurrentPassword = false;
  bool _showNewPassword = false;
  bool _showConfirmPassword = false;

  bool _saving = false;
  bool _success = false;
  bool _uncertain = false;

  String? _error;
  String? _operation;

  @override
  void initState() {
    super.initState();

    _uid = widget.user.uid;
  }

  @override
  void dispose() {
    // Passwords must never be stored
    // in SQLite, Firestore or application logs.
    _currentPasswordController.clear();
    _newPasswordController.clear();
    _confirmPasswordController.clear();

    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();

    super.dispose();
  }

  // ==========================================
  // Authentication Protection
  // ==========================================

  // Confirm that this screen belongs to
  // the currently authenticated account.
  bool get _sameUser =>
      widget.auth.user?.uid == _uid &&
          FirebaseAuth.instance.currentUser?.uid == _uid &&
          !widget.auth.restoreBlocked;

  bool get _authBusy =>
      widget.auth.loading ||
          widget.auth.restoring ||
          widget.auth.profileUpdating;

  bool get _busy =>
      _saving || _authBusy;

  // Only support accounts using email
  // and password authentication.
  bool get _supportsPassword {
    final firebaseUser =
        FirebaseAuth.instance.currentUser;

    if (firebaseUser == null ||
        firebaseUser.uid != _uid ||
        firebaseUser.email == null ||
        firebaseUser.email!.isEmpty) {
      return false;
    }

    return firebaseUser.providerData.any(
          (provider) =>
      provider.providerId == 'password',
    );
  }

  bool get _canEdit =>
      _sameUser &&
          _supportsPassword &&
          !_busy &&
          !_success &&
          !_uncertain;

  // ==========================================
  // Password Validation
  // ==========================================

  String? _validateCurrentPassword(
      String? value,
      ) {
    if (value == null || value.isEmpty) {
      return 'Please enter your current password.';
    }

    return null;
  }

  String? _validateNewPassword(
      String? value,
      ) {
    final password = value ?? '';

    if (password.isEmpty) {
      return 'Please enter a new password.';
    }

    if (password.length < minNewPasswordLength) {
      return 'Please enter at least '
          '$minNewPasswordLength characters.';
    }

    if (password.trim().isEmpty) {
      return 'Password cannot contain only spaces.';
    }

    if (password ==
        _currentPasswordController.text) {
      return 'New password must be different '
          'from your current password.';
    }

    return null;
  }

  String? _validateConfirmPassword(
      String? value,
      ) {
    if (value == null || value.isEmpty) {
      return 'Please confirm your new password.';
    }

    if (value != _newPasswordController.text) {
      return 'Passwords do not match.';
    }

    return null;
  }

  // Clear sensitive input fields.
  void _clearPasswords() {
    _currentPasswordController.clear();
    _newPasswordController.clear();
    _confirmPasswordController.clear();
  }

  // ==========================================
  // Change Password Operation
  // ==========================================

  Future<void> _changePassword() async {
    if (!_canEdit) return;

    // Close the keyboard.
    FocusScope.of(context).unfocus();

    // Validate every required field.
    if (_formKey.currentState?.validate() != true) {
      return;
    }

    final firebaseUser =
        FirebaseAuth.instance.currentUser;

    if (firebaseUser == null ||
        firebaseUser.uid != _uid ||
        firebaseUser.email == null) {
      setState(() {
        _error = 'Please log in again.';
      });

      return;
    }

    // Do not trim passwords.
    // Spaces may be part of a user's password.
    final currentPassword =
        _currentPasswordController.text;

    final newPassword =
        _newPasswordController.text;

    final email = firebaseUser.email!;

    // Track whether the password update
    // has already been requested.
    bool updateStarted = false;

    setState(() {
      _saving = true;
      _success = false;
      _uncertain = false;

      _error = null;

      _operation =
      'Verifying your current password...';

      _showCurrentPassword = false;
      _showNewPassword = false;
      _showConfirmPassword = false;
    });

    try {
      // ======================================
      // Step 1: Re-authenticate Current User
      // ======================================

      final credential =
      EmailAuthProvider.credential(
        email: email,
        password: currentPassword,
      );

      final result =
      await firebaseUser.reauthenticateWithCredential(
        credential,
      );

      if (!mounted || !_sameUser) {
        return;
      }

      // Ensure re-authentication belongs
      // to the original account.
      if (result.user?.uid != _uid) {
        setState(() {
          _error =
          'Could not verify the current account.';
        });

        return;
      }

      final verifiedUser =
          FirebaseAuth.instance.currentUser;

      if (verifiedUser == null ||
          verifiedUser.uid != _uid) {
        setState(() {
          _error = 'Please log in again.';
        });

        return;
      }

      // ======================================
      // Step 2: Update Password
      // ======================================

      setState(() {
        _operation =
        'Updating your password securely...';
      });

      updateStarted = true;

      // Firebase manages password storage.
      // Passwords are not sent to the EcoFix backend.
      await verifiedUser.updatePassword(
        newPassword,
      );

      if (!mounted || !_sameUser) {
        return;
      }

      // ======================================
      // Step 3: Confirm Successful Update
      // ======================================

      _clearPasswords();

      setState(() {
        _success = true;

        _uncertain = false;

        _error = null;
        _operation = null;
      });
    } on FirebaseAuthException catch (error) {
      // Only forward explicit session rejection
      // errors to the application's auth handler.
      //
      // An incorrect current password must not
      // automatically sign out a valid session.
      if ([
        'user-disabled',
        'user-not-found',
        'user-token-expired',
        'invalid-user-token',
      ].contains(error.code)) {
        ApiService.reportSessionRejection(
          _uid,
          error,
        );
      }

      if (!mounted || !_sameUser) {
        return;
      }

      _handleFirebaseError(
        error,
        updateStarted: updateStarted,
      );
    } catch (_) {
      if (!mounted || !_sameUser) {
        return;
      }

      if (updateStarted) {
        // The update may have reached Firebase.
        // Do not automatically repeat the request.
        _clearPasswords();

        setState(() {
          _uncertain = true;

          _error =
          'The password change could not be '
              'confirmed. Sign out and verify which '
              'password works before trying again.';
        });
      } else {
        _currentPasswordController.clear();

        setState(() {
          _error =
          'Could not verify your current password. '
              'Check your internet connection and '
              'try again.';
        });
      }
    } finally {
      // Always release the loading state.
      if (mounted) {
        setState(() {
          _saving = false;
          _operation = null;
        });
      }
    }
  }

  // ==========================================
  // Firebase Authentication Error Handling
  // ==========================================

  void _handleFirebaseError(
      FirebaseAuthException error, {
        required bool updateStarted,
      }) {
    final code = error.code;

    // Errors before updatePassword was called
    // cannot have changed the user's password.
    if (!updateStarted) {
      _currentPasswordController.clear();

      final String message;

      switch (code) {
        case 'wrong-password':
        case 'invalid-credential':
        case 'invalid-login-credentials':
          message =
          'Your current password is incorrect.';
          break;

        case 'too-many-requests':
          message =
          'Too many attempts. Please try again later.';
          break;

        case 'network-request-failed':
          message =
          'Network connection unavailable. '
              'Please check your internet connection.';
          break;

        case 'user-mismatch':
          message =
          'The credentials do not belong '
              'to the current account.';
          break;

        case 'user-disabled':
          message =
          'This account has been disabled.';
          break;

        case 'user-not-found':
        case 'user-token-expired':
        case 'invalid-user-token':
          message =
          'Your authentication session is invalid. '
              'Please log in again.';
          break;

        case 'operation-not-allowed':
          message =
          'Password authentication is unavailable.';
          break;

        case 'multi-factor-auth-required':
          message =
          'Additional identity verification '
              'is required for this account.';
          break;

        default:
          message =
          'Could not verify your current password. '
              'Please try again.';
      }

      setState(() {
        _error = message;
        _uncertain = false;
      });

      return;
    }

    // ======================================
    // Explicit Password Update Rejections
    // ======================================

    final String? rejectedMessage;

    switch (code) {
      case 'weak-password':
      case 'password-does-not-meet-requirements':
        rejectedMessage =
        'Your new password does not meet '
            'the security requirements. '
            'Please choose a stronger password.';
        break;

      case 'requires-recent-login':
        rejectedMessage =
        'Your session requires recent authentication. '
            'Please enter your current password again.';
        break;

      case 'operation-not-allowed':
        rejectedMessage =
        'Password changes are unavailable '
            'for this account.';
        break;

      case 'too-many-requests':
        rejectedMessage =
        'Too many requests. Please try again later.';
        break;

      default:
        rejectedMessage = null;
    }

    if (rejectedMessage != null) {
      _currentPasswordController.clear();

      setState(() {
        _error = rejectedMessage;
        _uncertain = false;
      });

      return;
    }

    // ======================================
    // Uncertain Password Update Result
    // ======================================

    // Network errors or unexpected errors after
    // dispatch may leave the update result unknown.
    _clearPasswords();

    setState(() {
      _uncertain = true;

      _error =
      'The password change could not be confirmed. '
          'It may already have been saved. '
          'Sign out and verify which password works '
          'before attempting another change.';
    });
  }

  // ==========================================
  // Cancel Password Change
  // ==========================================

  void _cancel() {
    if (_busy || _uncertain || _success) {
      return;
    }

    _clearPasswords();

    Navigator.of(context).pop(false);
  }

  // Return after a confirmed password change.
  void _finish() {
    if (_busy || !_success) return;

    Navigator.of(context).pop(true);
  }

  // Sign out using the existing AuthViewModel.
  // The application will return to the login screen.
  Future<void> _signOut() async {
    if (_busy || !_sameUser) return;

    _clearPasswords();

    await widget.auth.logout();
  }

  // ==========================================
  // Main Change Password Screen
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.auth,

      builder: (context, _) {
        if (!_sameUser) {
          return Scaffold(
            appBar: AppBar(
              title: const Text(
                'Change password',
              ),
            ),

            body: const Center(
              child: Text(
                'Please log in again.',
              ),
            ),
          );
        }

        return PopScope<bool>(
          // Prevent accidental navigation
          // during a password update.
          //
          // An uncertain result requires verification
          // before allowing another password attempt.
          canPop: !_busy && !_uncertain,

          child: Scaffold(
            appBar: AppBar(
              title: const Text(
                'Change password',
              ),
            ),

            body: SafeArea(
              child: ListView(
                keyboardDismissBehavior:
                ScrollViewKeyboardDismissBehavior
                    .onDrag,

                padding: const EdgeInsets.fromLTRB(
                  20, 22, 20, 30,
                ),

                children: [
                  const SectionHeading(
                    'Account security',

                    subtitle:
                    'Keep your EcoFix account secure.',
                  ),

                  const SizedBox(height: 23),

                  const Center(
                    child: CircleAvatar(
                      radius: 44,

                      backgroundColor:
                      Color(0xFFDDF3E8),

                      child: Icon(
                        Icons.security_outlined,

                        size: 46,

                        color: ecoGreen,
                      ),
                    ),
                  ),

                  const SizedBox(height: 22),

                  _buildAccountCard(),

                  const SizedBox(height: 20),

                  if (_success)
                    _buildSuccessContent()
                  else if (_uncertain)
                    _buildUncertainContent()
                  else if (!_supportsPassword)
                      _buildNotice(
                        'This account does not support '
                            'email and password changes.',

                        icon: Icons.info_outline,

                        warning: true,
                      )
                    else
                      _buildPasswordForm(),

                  const SizedBox(height: 20),

                  const Center(
                    child: Text(
                      'Your password is managed by '
                          'Firebase Authentication and is '
                          'not stored in the EcoFix database.',

                      textAlign: TextAlign.center,

                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // Current Account Information
  // ==========================================

  Widget _buildAccountCard() {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(15),

      decoration: BoxDecoration(
        color: Colors.white,

        borderRadius:
        BorderRadius.circular(15),

        border: Border.all(
          color: const Color(0xFFE6ECE7),
        ),
      ),

      child: Row(
        children: [
          const Icon(
            Icons.email_outlined,
            color: ecoGreen,
            size: 23,
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,

              children: [
                const Text(
                  'Current account',

                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.black54,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  widget.user.email,

                  style: const TextStyle(
                    color: ecoDark,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),

          const Icon(
            Icons.lock_outline,
            color: Colors.black45,
            size: 19,
          ),
        ],
      ),
    );
  }

  // ==========================================
  // Password Form
  // ==========================================

  Widget _buildPasswordForm() {
    return Form(
      key: _formKey,

      child: Column(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          // ==================================
          // Current Password
          // ==================================

          _passwordField(
            label: 'Current Password *',

            hint: 'Enter your current password',

            controller:
            _currentPasswordController,

            visible: _showCurrentPassword,

            onToggle: () {
              setState(() {
                _showCurrentPassword =
                !_showCurrentPassword;
              });
            },

            validator:
            _validateCurrentPassword,

            inputAction:
            TextInputAction.next,
          ),

          const SizedBox(height: 20),

          // ==================================
          // New Password
          // ==================================

          _passwordField(
            label: 'New Password *',

            hint: 'Enter your new password',

            controller:
            _newPasswordController,

            visible: _showNewPassword,

            onToggle: () {
              setState(() {
                _showNewPassword =
                !_showNewPassword;
              });
            },

            validator:
            _validateNewPassword,

            inputAction:
            TextInputAction.next,
          ),

          const SizedBox(height: 7),

          const Text(
            'Use at least 8 characters. '
                'A longer, unique password is recommended.',

            style: TextStyle(
              fontSize: 11,
              color: Colors.black54,
              height: 1.4,
            ),
          ),

          const SizedBox(height: 20),

          // ==================================
          // Confirm New Password
          // ==================================

          _passwordField(
            label: 'Confirm New Password *',

            hint: 'Confirm your new password',

            controller:
            _confirmPasswordController,

            visible: _showConfirmPassword,

            onToggle: () {
              setState(() {
                _showConfirmPassword =
                !_showConfirmPassword;
              });
            },

            validator:
            _validateConfirmPassword,

            inputAction:
            TextInputAction.done,
          ),

          const SizedBox(height: 20),

          _buildNotice(
            'Your current password will be verified '
                'before any password change is made.',

            icon: Icons.shield_outlined,

            warning: false,
          ),

          const SizedBox(height: 18),

          // ==================================
          // Operation Progress
          // ==================================

          if (_saving) ...[
            const LinearProgressIndicator(
              color: ecoGreen,
            ),

            const SizedBox(height: 10),

            Text(
              _operation ??
                  'Processing your request...',

              style: const TextStyle(
                fontSize: 12,
                color: Colors.black54,
              ),
            ),

            const SizedBox(height: 15),
          ],

          // ==================================
          // Password Update Error
          // ==================================

          if (_error != null) ...[
            _buildNotice(
              _error!,

              icon: Icons.error_outline,

              warning: true,
            ),

            const SizedBox(height: 15),
          ],

          // ==================================
          // Change Password Button
          // ==================================

          ElevatedButton.icon(
            onPressed:
            _canEdit ? _changePassword : null,

            icon: _saving
                ? const SizedBox(
              width: 17,
              height: 17,

              child:
              CircularProgressIndicator(
                strokeWidth: 2,
              ),
            )
                : const Icon(
              Icons.lock_reset_rounded,
            ),

            label: Text(
              _saving
                  ? 'Please wait...'
                  : 'Change password',
            ),
          ),

          const SizedBox(height: 10),

          // ==================================
          // Cancel
          // ==================================

          SizedBox(
            width: double.infinity,

            child: OutlinedButton(
              onPressed:
              _busy ? null : _cancel,

              style: OutlinedButton.styleFrom(
                minimumSize:
                const Size.fromHeight(48),
              ),

              child: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // Reusable Password Input Field
  // ==========================================

  Widget _passwordField({
    required String label,
    required String hint,
    required TextEditingController controller,
    required bool visible,
    required VoidCallback onToggle,
    required String? Function(String?) validator,
    required TextInputAction inputAction,
  }) {
    return Column(
      crossAxisAlignment:
      CrossAxisAlignment.start,

      children: [
        Text(
          label,

          style: const TextStyle(
            fontWeight: FontWeight.w700,
          ),
        ),

        const SizedBox(height: 8),

        TextFormField(
          controller: controller,

          enabled: _canEdit,

          obscureText: !visible,

          maxLines: 1,

          autocorrect: false,

          enableSuggestions: false,

          keyboardType:
          TextInputType.visiblePassword,

          textInputAction: inputAction,

          autovalidateMode:
          AutovalidateMode.onUserInteraction,

          decoration: InputDecoration(
            prefixIcon: const Icon(
              Icons.lock_outline,
            ),

            hintText: hint,

            suffixIcon: IconButton(
              tooltip: visible
                  ? 'Hide password'
                  : 'Show password',

              onPressed:
              _canEdit ? onToggle : null,

              icon: Icon(
                visible
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ),

          validator: validator,
        ),
      ],
    );
  }

  // ==========================================
  // Successful Password Change
  // ==========================================

  Widget _buildSuccessContent() {
    return Column(
      crossAxisAlignment:
      CrossAxisAlignment.stretch,

      children: [
        Container(
          padding: const EdgeInsets.all(23),

          decoration: BoxDecoration(
            color: Colors.white,

            borderRadius:
            BorderRadius.circular(17),

            border: Border.all(
              color: const Color(0xFFDCE6DF),
            ),
          ),

          child: const Column(
            children: [
              CircleAvatar(
                radius: 32,

                backgroundColor:
                Color(0xFFDDF3E8),

                child: Icon(
                  Icons.check_circle_outline,

                  color: ecoGreen,

                  size: 38,
                ),
              ),

              SizedBox(height: 16),

              Text(
                'Password changed successfully',

                textAlign: TextAlign.center,

                style: TextStyle(
                  fontSize: 20,
                  color: ecoDark,
                  fontWeight: FontWeight.w800,
                ),
              ),

              SizedBox(height: 10),

              Text(
                'Your new password has been saved '
                    'by Firebase Authentication. '
                    'Use your new password the next '
                    'time you log in.',

                textAlign: TextAlign.center,

                style: TextStyle(
                  fontSize: 13,
                  color: Colors.black54,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        ElevatedButton.icon(
          onPressed:
          _busy ? null : _finish,

          icon: const Icon(
            Icons.check_rounded,
          ),

          label: const Text('Done'),
        ),

        const SizedBox(height: 10),

        OutlinedButton.icon(
          onPressed:
          _busy ? null : _signOut,

          icon: const Icon(
            Icons.logout_rounded,
          ),

          label: const Text(
            'Sign out and log in again',
          ),
        ),
      ],
    );
  }

  // ==========================================
  // Uncertain Password Change Result
  // ==========================================

  Widget _buildUncertainContent() {
    return Column(
      crossAxisAlignment:
      CrossAxisAlignment.stretch,

      children: [
        _buildNotice(
          _error ??
              'The password change could '
                  'not be confirmed.',

          icon: Icons.warning_amber_rounded,

          warning: true,
        ),

        const SizedBox(height: 16),

        const Text(
          'Sign out and try logging in using your '
              'new password. If it does not work, '
              'try your previous password. '
              'Avoid repeated login attempts.',

          style: TextStyle(
            color: Colors.black54,
            fontSize: 13,
            height: 1.5,
          ),
        ),

        const SizedBox(height: 20),

        ElevatedButton.icon(
          onPressed:
          _busy ? null : _signOut,

          icon: const Icon(
            Icons.logout_rounded,
          ),

          label: const Text(
            'Sign out and verify',
          ),
        ),
      ],
    );
  }

  // ==========================================
  // Reusable Security Notice
  // ==========================================

  Widget _buildNotice(
      String message, {
        required IconData icon,
        required bool warning,
      }) {
    final foreground = warning
        ? const Color(0xFF8F5A00)
        : ecoDark;

    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(13),

      decoration: BoxDecoration(
        color: warning
            ? const Color(0xFFFFF1CC)
            : const Color(0xFFE6F1E9),

        borderRadius:
        BorderRadius.circular(13),
      ),

      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          Icon(
            icon,

            color: warning
                ? foreground
                : ecoGreen,

            size: 21,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              message,

              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
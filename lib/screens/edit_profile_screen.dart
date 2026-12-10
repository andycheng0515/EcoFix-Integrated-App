import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/auth_view_model.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/report_ui.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({
    super.key,
    required this.auth,
    required this.user,
    required this.avatar,
  });

  final AuthViewModel auth;
  final EcoFixUser user;

  // Share the same avatar state as ProfileScreen.
  final ProfileAvatarSession avatar;

  @override
  State<EditProfileScreen> createState() =>
      _EditProfileScreenState();
}

class _EditProfileScreenState
    extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;

  late final String _uid;

  String? _localMessage;

  @override
  void initState() {
    super.initState();

    _uid = widget.user.uid;

    _nameController = TextEditingController(
      text: widget.user.name,
    );

    _phoneController = TextEditingController(
      text: widget.user.phoneNumber ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();

    // The avatar controller is owned
    // and disposed by ProfileScreen.

    super.dispose();
  }

  // Verify the current authenticated account.
  bool get _sameUser =>
      widget.auth.user?.uid == _uid &&
          FirebaseAuth.instance.currentUser?.uid == _uid &&
          !widget.auth.restoreBlocked;

  // Authentication and profile update state.
  bool get _authBusy =>
      widget.auth.profileUpdating ||
          widget.auth.loading ||
          widget.auth.restoring;

  // Prevent simultaneous profile and avatar writes.
  bool get _busy =>
      _authBusy || widget.avatar.busy;

  bool get _canEdit =>
      _sameUser &&
          !_busy &&
          !widget.auth.profileRefreshRequired;

  String get _roleLabel {
    final role = widget.auth.user?.role ??
        widget.user.role;

    return role == 'resident'
        ? 'Resident'
        : role;
  }

  // ==========================================
  // Save Profile Information
  // ==========================================

  Future<void> _saveChanges() async {
    if (!_canEdit) return;

    FocusScope.of(context).unfocus();

    if (_formKey.currentState?.validate() != true) {
      return;
    }

    final current = widget.auth.user;

    if (current == null || !_sameUser) {
      return;
    }

    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();

    final currentPhone =
        current.phoneNumber?.trim() ?? '';

    setState(() {
      _localMessage = null;
    });

    // Avoid sending unnecessary profile updates.
    if (name == current.name &&
        phone == currentPhone) {
      setState(() {
        _localMessage =
        'No personal information changes to save. '
            'Profile picture changes are saved separately.';
      });

      return;
    }

    final saved = await widget.auth.updateProfile(
      name: name,
      phoneNumber: phone.isEmpty ? null : phone,
    );

    if (!mounted || !_sameUser) return;

    if (saved &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
  }

  // ==========================================
  // Refresh Cloud Profile Information
  // ==========================================

  Future<void> _refreshProfile() async {
    if (!_sameUser || _busy) return;

    FocusScope.of(context).unfocus();

    setState(() {
      _localMessage = null;
    });

    final refreshed =
    await widget.auth.refreshProfile();

    if (!mounted || !_sameUser) return;

    if (!refreshed) return;

    final current = widget.auth.user;

    if (current == null) return;

    _formKey.currentState?.reset();

    _nameController.text = current.name;

    _phoneController.text =
        current.phoneNumber ?? '';

    setState(() {
      _localMessage =
      'Latest cloud profile loaded.';
    });
  }

  // Cancel unsaved name and phone changes.
  // Previously confirmed avatar changes remain saved.
  void _cancel() {
    if (_busy) return;

    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.auth,
        widget.avatar,
      ]),

      builder: (context, _) {
        final auth = widget.auth;
        final current = auth.user;

        if (!_sameUser || current == null) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Edit profile'),
            ),

            body: const Center(
              child: Text(
                'Please log in again.',
              ),
            ),
          );
        }

        final refreshRequired =
            auth.profileRefreshRequired;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Edit profile'),

            actions: [
              IconButton(
                tooltip: 'Reload cloud profile',

                onPressed:
                _busy ? null : _refreshProfile,

                icon: const Icon(
                  Icons.refresh_rounded,
                  color: ecoGreen,
                ),
              ),
            ],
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
                  'Personal information',

                  subtitle:
                  'Update your EcoFix account details.',
                ),

                const SizedBox(height: 20),

                // ==================================
                // Profile Picture Management
                // ==================================

                Container(
                  width: double.infinity,

                  padding: const EdgeInsets.all(18),

                  decoration: BoxDecoration(
                    color: Colors.white,

                    borderRadius:
                    BorderRadius.circular(17),

                    border: Border.all(
                      color: const Color(0xFFE6ECE7),
                    ),
                  ),

                  child: ProfileAvatarEditor(
                    avatar: widget.avatar,

                    enabled:
                    !_authBusy && !refreshRequired,
                  ),
                ),

                const SizedBox(height: 22),

                // Read-only account information notice.
                _buildNotice(
                  'Your email address and account role '
                      'cannot be changed here.',

                  icon: Icons.info_outline,
                  warning: false,
                ),

                const SizedBox(height: 19),

                Form(
                  key: _formKey,

                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,

                    children: [
                      // ==================================
                      // Full Name
                      // ==================================

                      const Text(
                        'Full Name *',

                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 8),

                      TextFormField(
                        controller: _nameController,

                        enabled: _canEdit,

                        maxLines: 1,

                        maxLength: maxProfileNameLength,

                        textCapitalization:
                        TextCapitalization.words,

                        textInputAction:
                        TextInputAction.next,

                        autovalidateMode:
                        AutovalidateMode
                            .onUserInteraction,

                        decoration:
                        const InputDecoration(
                          prefixIcon: Icon(
                            Icons.person_outline,
                          ),

                          hintText:
                          'Enter your full name',
                        ),

                        validator: validateProfileName,
                      ),

                      const SizedBox(height: 15),

                      // ==================================
                      // Email Address
                      // ==================================

                      const Text(
                        'Email Address',

                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 8),

                      _readOnlyField(
                        icon: Icons.email_outlined,

                        value: current.email,
                      ),

                      const SizedBox(height: 6),

                      const Text(
                        'Email address is read-only.',

                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),

                      const SizedBox(height: 20),

                      // ==================================
                      // Optional Phone Number
                      // ==================================

                      const Text(
                        'Phone Number (optional)',

                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 8),

                      TextFormField(
                        controller: _phoneController,

                        enabled: _canEdit,

                        maxLines: 1,

                        maxLength: maxPhoneLength,

                        keyboardType:
                        TextInputType.phone,

                        textInputAction:
                        TextInputAction.done,

                        autovalidateMode:
                        AutovalidateMode
                            .onUserInteraction,

                        decoration:
                        const InputDecoration(
                          prefixIcon: Icon(
                            Icons.phone_outlined,
                          ),

                          hintText: 'e.g. +60123456789',
                        ),

                        validator: validateProfilePhone,
                      ),

                      const Text(
                        'Enter 7 to 15 digits, or leave '
                            'this field empty.',

                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),

                      const SizedBox(height: 20),

                      // ==================================
                      // Account Role
                      // ==================================

                      const Text(
                        'Account Role',

                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 8),

                      _readOnlyField(
                        icon: Icons.security_outlined,

                        value: _roleLabel,
                      ),

                      const SizedBox(height: 20),

                      // ==================================
                      // Profile Update Progress
                      // ==================================

                      if (_authBusy) ...[
                        const LinearProgressIndicator(
                          color: ecoGreen,
                        ),

                        const SizedBox(height: 10),

                        const Text(
                          'Communicating with the '
                              'EcoFix cloud backend...',

                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),

                        const SizedBox(height: 14),
                      ],

                      // Profile update error.
                      if (auth.profileError != null) ...[
                        _buildNotice(
                          auth.profileError!,

                          icon: Icons.error_outline,

                          warning: true,
                        ),

                        const SizedBox(height: 12),
                      ],

                      // Non-fatal synchronisation warning.
                      if (auth.profileWarning != null) ...[
                        _buildNotice(
                          auth.profileWarning!,

                          icon:
                          Icons.warning_amber_rounded,

                          warning: true,
                        ),

                        const SizedBox(height: 12),
                      ],

                      // Local form message.
                      if (_localMessage != null) ...[
                        _buildNotice(
                          _localMessage!,

                          icon: Icons.info_outline,

                          warning: false,
                        ),

                        const SizedBox(height: 12),
                      ],

                      // ==================================
                      // Uncertain Update Recovery
                      // ==================================

                      if (refreshRequired) ...[
                        const Text(
                          'Refresh the cloud profile before '
                              'making another change.',

                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF8F5A00),
                          ),
                        ),

                        const SizedBox(height: 10),

                        OutlinedButton.icon(
                          onPressed:
                          _busy ? null : _refreshProfile,

                          icon: const Icon(
                            Icons.refresh_rounded,
                          ),

                          label: const Text(
                            'Refresh cloud profile',
                          ),

                          style:
                          OutlinedButton.styleFrom(
                            minimumSize:
                            const Size.fromHeight(48),
                          ),
                        ),

                        const SizedBox(height: 12),
                      ],

                      // ==================================
                      // Save Personal Information
                      // ==================================

                      ElevatedButton.icon(
                        onPressed:
                        _canEdit ? _saveChanges : null,

                        icon: _busy
                            ? const SizedBox(
                          width: 17,
                          height: 17,

                          child:
                          CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                            : const Icon(
                          Icons.check_rounded,
                        ),

                        label: Text(
                          widget.avatar.busy
                              ? 'Profile picture processing...'
                              : _authBusy
                              ? 'Please wait...'
                              : 'Save changes',
                        ),
                      ),

                      const SizedBox(height: 10),

                      // ==================================
                      // Cancel Editing
                      // ==================================

                      OutlinedButton(
                        onPressed:
                        _busy ? null : _cancel,

                        style:
                        OutlinedButton.styleFrom(
                          minimumSize:
                          const Size.fromHeight(48),
                        ),

                        child: const Text('Cancel'),
                      ),

                      const SizedBox(height: 14),

                      const Center(
                        child: Text(
                          'Profile changes require an '
                              'internet connection. Cancel '
                              'discards unsaved personal details, '
                              'but does not undo previously '
                              'saved profile picture changes.',

                          textAlign: TextAlign.center,

                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.black54,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // Read-Only Profile Field
  // ==========================================

  Widget _readOnlyField({
    required IconData icon,
    required String value,
  }) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(15),

      decoration: BoxDecoration(
        color: const Color(0xFFEEF2EE),

        borderRadius:
        BorderRadius.circular(15),

        border: Border.all(
          color: const Color(0xFFDCE6DF),
        ),
      ),

      child: Row(
        children: [
          Icon(
            icon,
            color: Colors.black54,
            size: 21,
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Text(
              value,

              style: const TextStyle(
                color: ecoDark,
              ),
            ),
          ),

          const SizedBox(width: 10),

          const Icon(
            Icons.lock_outline,

            color: Colors.black45,

            size: 17,
          ),
        ],
      ),
    );
  }

  // ==========================================
  // Profile Notice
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
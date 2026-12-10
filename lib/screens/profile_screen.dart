
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/auth_view_model.dart';
import '../data/notification_store.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/report_ui.dart';

import 'change_password_screen.dart';
import 'edit_profile_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.user,
    required this.auth,
    required this.notificationStore,
    required this.onOpenNotifications,
    required this.onLogout,
  });

  final EcoFixUser user;
  final AuthViewModel auth;

  final NotificationStore notificationStore;
  final VoidCallback onOpenNotifications;

  final Future<void> Function() onLogout;

  @override
  State<ProfileScreen> createState() =>
      _ProfileScreenState();
}

class _ProfileScreenState
    extends State<ProfileScreen> {
  late ProfileAvatarSession _avatar;

  @override
  void initState() {
    super.initState();

    _createAvatarSession();
  }

  // ==========================================
  // Create Isolated Avatar Session
  // ==========================================

  void _createAvatarSession() {
    _avatar = ProfileAvatarSession(
      auth: widget.auth,
      uid: widget.user.uid,
    );

    // Retrieve the user's current cloud avatar.
    unawaited(_avatar.refresh());
  }

  @override
  void didUpdateWidget(
      covariant ProfileScreen oldWidget,
      ) {
    super.didUpdateWidget(oldWidget);

    // Preserve the same avatar controller
    // when personal information changes.
    //
    // A different Firebase UID must receive
    // a separate avatar controller.
    if (oldWidget.user.uid != widget.user.uid ||
        oldWidget.auth != widget.auth) {
      _avatar.dispose();

      _createAvatarSession();
    }
  }

  @override
  void dispose() {
    // Remove private avatar information
    // when the authenticated session closes.
    _avatar.dispose();

    super.dispose();
  }

  // ==========================================
  // Authentication Protection
  // ==========================================

  bool get _sameUser =>
      widget.auth.user?.uid == widget.user.uid &&
          FirebaseAuth.instance.currentUser?.uid ==
              widget.user.uid &&
          !widget.auth.restoreBlocked;

  bool get _sameNotificationUser =>
      _sameUser &&
          widget.notificationStore.expectedUid ==
              widget.user.uid;

  bool get _busy =>
      widget.auth.profileUpdating ||
          widget.auth.loading ||
          widget.auth.restoring ||
          _avatar.busy;

  String _roleLabel(EcoFixUser current) {
    if (current.role == 'resident') {
      return 'Resident';
    }

    return current.role;
  }

  // ==========================================
  // Open Edit Profile
  // ==========================================

  Future<void> _openEditProfile() async {
    if (!_sameUser || _busy) return;

    final current = widget.auth.user;

    if (current == null) return;

    final saved =
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => EditProfileScreen(
          auth: widget.auth,
          user: current,

          // Share the same avatar controller.
          avatar: _avatar,
        ),
      ),
    );

    if (!mounted || !_sameUser) return;

    if (saved == true) {
      _message(
        widget.auth.profileWarning == null
            ? 'Profile updated successfully.'
            : 'Profile updated. Please review '
            'the synchronisation warning.',
      );
    }
  }

  // ==========================================
  // Open Change Password
  // ==========================================

  Future<void> _openChangePassword() async {
    if (!_sameUser || _busy) return;

    final current = widget.auth.user;

    if (current == null) return;

    final changed =
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ChangePasswordScreen(
          auth: widget.auth,
          user: current,
        ),
      ),
    );

    if (!mounted || !_sameUser) return;

    // Show a success message only after
    // Firebase confirmed the password update.
    if (changed == true) {
      _message(
        'Password changed successfully.',
      );
    }
  }

  // ==========================================
  // Open Notification Centre
  // ==========================================

  void _openNotifications() {
    if (!mounted ||
        !_sameNotificationUser ||
        _busy) {
      return;
    }

    // Dashboard and Profile use the same
    // notification navigation callback.
    widget.onOpenNotifications();
  }

  // Refresh the unread notification count.
  Future<void> _refreshNotificationCount() async {
    if (!mounted || !_sameNotificationUser) {
      return;
    }

    final store = widget.notificationStore;

    if (store.isLoading ||
        store.isLoadingMore ||
        store.isMarkingAllAsRead) {
      return;
    }

    await store.refreshUnreadCount();
  }

  // ==========================================
  // Refresh Profile, Avatar and Notifications
  // ==========================================

  Future<void> _refreshProfile() async {
    if (!_sameUser || _busy) return;

    final uid = widget.user.uid;

    await widget.auth.refreshProfile();

    if (!mounted ||
        !_sameUser ||
        widget.user.uid != uid) {
      return;
    }

    // Reload the latest protected cloud avatar.
    await Future.wait<void>([
      _avatar.refresh(),
      _refreshNotificationCount(),
    ]);
  }

  // Refresh only the profile picture.
  Future<void> _refreshAvatar() async {
    if (!_sameUser || _busy) return;

    await _avatar.refresh();
  }

  // ==========================================
  // Notification Option
  // ==========================================

  Widget _buildNotificationOption() {
    return AnimatedBuilder(
      animation: widget.notificationStore,

      builder: (context, _) {
        final store = widget.notificationStore;

        final validUser = _sameNotificationUser;

        final unreadCount = validUser
            ? store.unreadCount
            : 0;

        final countUnavailable =
            validUser &&
                store.unreadCountError != null;

        final badgeText = unreadCount > 99
            ? '99+'
            : unreadCount.toString();

        final subtitle = countUnavailable
            ? 'Notification count may be out of date'
            : 'Report confirmations and status updates';

        return _ProfileOption(
          icon: Icons.notifications_outlined,

          title: 'Notifications',

          subtitle: subtitle,

          onTap: validUser && !_busy
              ? _openNotifications
              : null,

          trailing: Row(
            mainAxisSize: MainAxisSize.min,

            children: [
              if (unreadCount > 0) ...[
                Semantics(
                  label:
                  '$unreadCount unread notifications',

                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),

                    padding:
                    const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),

                    decoration: BoxDecoration(
                      color: const Color(0xFFD32F2F),

                      borderRadius:
                      BorderRadius.circular(20),
                    ),

                    alignment: Alignment.center,

                    child: Text(
                      badgeText,

                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 7),
              ],

              const Icon(
                Icons.chevron_right_rounded,
              ),
            ],
          ),
        );
      },
    );
  }

  // ==========================================
  // Main Profile Screen
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.auth,
        _avatar,
      ]),

      builder: (context, _) {
        final auth = widget.auth;
        final current = auth.user;

        if (!_sameUser || current == null) {
          return const Center(
            child: Text(
              'Please log in again.',
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: _refreshProfile,

          child: ListView(
            physics:
            const AlwaysScrollableScrollPhysics(),

            padding: const EdgeInsets.fromLTRB(
              20, 22, 20, 30,
            ),

            children: [
              // ==================================
              // Profile Heading
              // ==================================

              Row(
                children: [
                  const Expanded(
                    child: SectionHeading(
                      'Profile',

                      subtitle:
                      'Manage your EcoFix account.',
                    ),
                  ),

                  IconButton(
                    tooltip: 'Refresh profile',

                    onPressed:
                    _busy ? null : _refreshProfile,

                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: ecoGreen,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 17),

              // ==================================
              // Profile Update Progress
              // ==================================

              if (auth.profileUpdating) ...[
                const LinearProgressIndicator(
                  color: ecoGreen,
                ),

                const SizedBox(height: 9),

                const Text(
                  'Synchronising your profile...',

                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),

                const SizedBox(height: 14),
              ],

              // Profile update error.
              if (auth.profileError != null) ...[
                _ProfileNotice(
                  message: auth.profileError!,
                  icon: Icons.error_outline,
                ),

                const SizedBox(height: 12),
              ],

              // Profile synchronisation warning.
              if (auth.profileWarning != null) ...[
                _ProfileNotice(
                  message: auth.profileWarning!,
                  icon: Icons.warning_amber_rounded,
                ),

                const SizedBox(height: 12),
              ],

              // Require cloud verification after
              // an uncertain profile update.
              if (auth.profileRefreshRequired) ...[
                const _ProfileNotice(
                  message:
                  'The latest cloud profile must be '
                      'verified before making another update.',

                  icon: Icons.cloud_off_outlined,
                ),

                const SizedBox(height: 8),

                Align(
                  alignment: Alignment.centerRight,

                  child: TextButton.icon(
                    onPressed:
                    _busy ? null : _refreshProfile,

                    icon: const Icon(
                      Icons.refresh_rounded,
                      size: 18,
                    ),

                    label: const Text(
                      'Refresh cloud profile',
                    ),
                  ),
                ),

                const SizedBox(height: 12),
              ],

              // ==================================
              // Profile Summary
              // ==================================

              Container(
                padding: const EdgeInsets.all(17),

                decoration: BoxDecoration(
                  color: Colors.white,

                  borderRadius:
                  BorderRadius.circular(17),

                  border: Border.all(
                    color: const Color(0xFFE6ECE7),
                  ),
                ),

                child: Row(
                  crossAxisAlignment:
                  CrossAxisAlignment.center,

                  children: [
                    // Shared cloud profile picture.
                    GestureDetector(
                      onTap: _busy
                          ? null
                          : _openEditProfile,

                      child: ProfileAvatar(
                        avatar: _avatar,
                        radius: 32,
                      ),
                    ),

                    const SizedBox(width: 13),

                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                        CrossAxisAlignment.start,

                        children: [
                          // Latest full name.
                          Text(
                            current.name,

                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                              color: ecoDark,
                            ),
                          ),

                          const SizedBox(height: 3),

                          // Read-only email.
                          Text(
                            current.email,

                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                            ),
                          ),

                          const SizedBox(height: 7),

                          // Account role.
                          Container(
                            padding:
                            const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),

                            decoration: BoxDecoration(
                              color:
                              const Color(0xFFDDF3E8),

                              borderRadius:
                              BorderRadius.circular(8),
                            ),

                            child: Text(
                              _roleLabel(current),

                              style: const TextStyle(
                                color: ecoGreen,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Edit Profile shortcut.
                    IconButton(
                      tooltip: 'Edit profile',

                      onPressed:
                      _busy ? null : _openEditProfile,

                      icon: const Icon(
                        Icons.edit_outlined,
                        color: ecoGreen,
                      ),
                    ),
                  ],
                ),
              ),

              // ==================================
              // Avatar Loading Status
              // ==================================

              if (_avatar.busy) ...[
                const SizedBox(height: 10),

                const LinearProgressIndicator(
                  color: ecoGreen,
                ),

                const SizedBox(height: 8),

                Text(
                  _avatar.operation ??
                      'Synchronising profile picture...',

                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.black54,
                  ),
                ),
              ],

              // Avatar loading or update error.
              if (_avatar.error != null) ...[
                const SizedBox(height: 12),

                _ProfileNotice(
                  message: _avatar.error!,

                  icon:
                  Icons.image_not_supported_outlined,
                ),

                Align(
                  alignment: Alignment.centerRight,

                  child: TextButton.icon(
                    onPressed:
                    _busy ? null : _refreshAvatar,

                    icon: const Icon(
                      Icons.refresh_rounded,
                      size: 18,
                    ),

                    label: const Text(
                      'Refresh profile picture',
                    ),
                  ),
                ),
              ],

              // Successful avatar operation.
              if (_avatar.message != null &&
                  _avatar.error == null) ...[
                const SizedBox(height: 12),

                _ProfileSuccessNotice(
                  message: _avatar.message!,
                ),
              ],

              const SizedBox(height: 15),

              // ==================================
              // Personal Information
              // ==================================

              Container(
                padding: const EdgeInsets.all(16),

                decoration: BoxDecoration(
                  color: Colors.white,

                  borderRadius:
                  BorderRadius.circular(15),

                  border: Border.all(
                    color: const Color(0xFFE6ECE7),
                  ),
                ),

                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,

                  children: [
                    const Text(
                      'Personal information',

                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: ecoDark,
                      ),
                    ),

                    const SizedBox(height: 17),

                    _ProfileInformation(
                      icon: Icons.person_outline,
                      title: 'Full Name',
                      value: current.name,
                    ),

                    const Divider(height: 26),

                    _ProfileInformation(
                      icon: Icons.email_outlined,
                      title: 'Email Address',
                      value: current.email,
                    ),

                    const Divider(height: 26),

                    _ProfileInformation(
                      icon: Icons.phone_outlined,
                      title: 'Phone Number',
                      value: current.displayPhoneNumber,
                    ),

                    const Divider(height: 26),

                    _ProfileInformation(
                      icon: Icons.security_outlined,
                      title: 'Account Role',
                      value: _roleLabel(current),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 15),

              // ==================================
              // Edit Profile Button
              // ==================================

              ElevatedButton.icon(
                onPressed:
                _busy ? null : _openEditProfile,

                icon: const Icon(
                  Icons.edit_outlined,
                ),

                label: const Text(
                  'Edit profile',
                ),
              ),

              const SizedBox(height: 21),

              // ==================================
              // Notifications
              // ==================================

              // Open the real shared Notification Centre.
              _buildNotificationOption(),

              const SizedBox(height: 9),

              // ==================================
              // Account Security
              // ==================================

              _ProfileOption(
                icon: Icons.security_outlined,

                title: 'Security',

                subtitle:
                'Change your account password',

                onTap: _busy
                    ? null
                    : _openChangePassword,
              ),

              const SizedBox(height: 9),

              // ==================================
              // About EcoFix
              // ==================================

              _ProfileOption(
                icon: Icons.info_outline,

                title: 'About EcoFix',

                subtitle:
                'Community service tracking for Sibu',

                onTap: () => showAboutDialog(
                  context: context,

                  applicationName: 'EcoFix',

                  applicationVersion: '1.0',

                  children: const [
                    Text(
                      'EcoFix helps residents report and '
                          'track community and environmental '
                          'issues in Sibu, Sarawak.',
                    ),

                    SizedBox(height: 10),

                    Text(
                      'EcoFix uses Firebase Authentication '
                          'and a cloud backend, with local '
                          'SQLite caching for offline access.',
                    ),

                    SizedBox(height: 10),

                    Text(
                      'Profile pictures and report photos '
                          'are stored using protected cloud '
                          'image storage.',
                    ),

                    SizedBox(height: 10),

                    Text(
                      'Developed as an academic project. '
                          'Reports are not sent directly '
                          'to the municipal council.',
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              // ==================================
              // Logout
              // ==================================

              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                  await widget.onLogout();
                },

                icon: const Icon(
                  Icons.logout_rounded,
                ),

                label: const Text('Log out'),

                style: OutlinedButton.styleFrom(
                  foregroundColor:
                  const Color(0xFFB42318),

                  minimumSize:
                  const Size.fromHeight(50),

                  side: const BorderSide(
                    color: Color(0xFFE9C7C4),
                  ),
                ),
              ),

              const SizedBox(height: 14),

              const Text(
                'EcoFix - Community Service Tracking',

                textAlign: TextAlign.center,

                style: TextStyle(
                  fontSize: 12,
                  color: Colors.black54,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ==========================================
  // Account Message
  // ==========================================

  void _message(String text) {
    if (!mounted) return;

    final messenger =
    ScaffoldMessenger.of(context);

    messenger.hideCurrentSnackBar();

    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
      ),
    );
  }
}

// ==========================================
// Profile Information Row
// ==========================================

class _ProfileInformation
    extends StatelessWidget {
  const _ProfileInformation({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment:
      CrossAxisAlignment.start,

      children: [
        Icon(
          icon,
          color: ecoGreen,
          size: 22,
        ),

        const SizedBox(width: 13),

        Expanded(
          child: Column(
            crossAxisAlignment:
            CrossAxisAlignment.start,

            children: [
              Text(
                title,

                style: const TextStyle(
                  color: Colors.black54,
                  fontSize: 12,
                ),
              ),

              const SizedBox(height: 4),

              Text(
                value,

                style: const TextStyle(
                  color: ecoDark,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ==========================================
// Profile Option Tile
// ==========================================

class _ProfileOption extends StatelessWidget {
  const _ProfileOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  // Optional custom trailing widget.
  // Used by the notification unread badge.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,

      shape: RoundedRectangleBorder(
        borderRadius:
        BorderRadius.circular(15),

        side: const BorderSide(
          color: Color(0xFFE6ECE7),
        ),
      ),

      clipBehavior: Clip.antiAlias,

      child: ListTile(
        onTap: onTap,

        leading: Icon(
          icon,
          color: ecoGreen,
        ),

        title: Text(
          title,

          style: const TextStyle(
            fontWeight: FontWeight.w700,
          ),
        ),

        subtitle: Text(
          subtitle,

          style: const TextStyle(
            fontSize: 11,
          ),
        ),

        trailing: trailing ??
            const Icon(
              Icons.chevron_right_rounded,
            ),
      ),
    );
  }
}

// ==========================================
// Profile Warning Notice
// ==========================================

class _ProfileNotice extends StatelessWidget {
  const _ProfileNotice({
    required this.message,
    required this.icon,
  });

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(13),

      decoration: BoxDecoration(
        color: const Color(0xFFFFF1CC),

        borderRadius:
        BorderRadius.circular(13),
      ),

      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          Icon(
            icon,

            color: const Color(0xFF8F5A00),

            size: 20,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              message,

              style: const TextStyle(
                fontSize: 12,
                height: 1.4,
                color: Color(0xFF8F5A00),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// Successful Profile Picture Notice
// ==========================================

class _ProfileSuccessNotice
    extends StatelessWidget {
  const _ProfileSuccessNotice({
    required this.message,
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(13),

      decoration: BoxDecoration(
        color: const Color(0xFFE6F1E9),

        borderRadius:
        BorderRadius.circular(13),
      ),

      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          const Icon(
            Icons.check_circle_outline,

            color: ecoGreen,

            size: 20,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              message,

              style: const TextStyle(
                fontSize: 12,
                height: 1.4,
                color: ecoGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

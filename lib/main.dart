
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' as platform;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'data/auth_view_model.dart';
import 'data/notification_store.dart';
import 'data/report_repository.dart';
import 'data/report_store.dart';

import 'models/ecofix_report.dart';

import 'screens/auth_screen.dart';
import 'screens/home_dashboard_screen.dart';
import 'screens/my_reports_screen.dart';
import 'screens/nearby_facilities_screen.dart';
import 'screens/notification_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/report_details_screen.dart';
import 'screens/submit_report_screen.dart';

import 'services/api_service.dart';
import 'services/report_detail_service.dart';

import 'widgets/report_ui.dart';

// ==========================================
// Initialise EcoFix and Firebase
// ==========================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final firebaseApp =
  await Firebase.initializeApp();

  debugPrint(
    'Firebase initialized successfully.',
  );

  debugPrint(
    'Firebase Project ID: '
        '${firebaseApp.options.projectId}',
  );

  runApp(const EcoFixApp());
}

// ==========================================
// EcoFix Application
// ==========================================

class EcoFixApp extends StatelessWidget {
  const EcoFixApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,

      title: 'EcoFix - Sibu',

      theme: ThemeData(
        useMaterial3: true,

        scaffoldBackgroundColor: ecoBackground,

        colorScheme: ColorScheme.fromSeed(
          seedColor: ecoGreen,
          surface: Colors.white,
        ),

        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),

        // Shared input field design.
        inputDecorationTheme: InputDecorationTheme(
          filled: true,

          fillColor: Colors.white,

          border: OutlineInputBorder(
            borderRadius:
            BorderRadius.circular(15),
          ),

          enabledBorder: OutlineInputBorder(
            borderRadius:
            BorderRadius.circular(15),

            borderSide: const BorderSide(
              color: Color(0xFFDCE6DF),
            ),
          ),

          contentPadding:
          const EdgeInsets.symmetric(
            horizontal: 15,
            vertical: 15,
          ),
        ),

        // Shared button design.
        elevatedButtonTheme:
        ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: ecoGreen,

            foregroundColor: Colors.white,

            elevation: 0,

            minimumSize:
            const Size.fromHeight(52),

            shape: RoundedRectangleBorder(
              borderRadius:
              BorderRadius.circular(15),
            ),
          ),
        ),
      ),

      home: const _EcoFixRoot(),
    );
  }
}

// ==========================================
// Authentication Root
// ==========================================

bool get _androidPush => !platform.kIsWeb &&
    platform.defaultTargetPlatform == platform.TargetPlatform.android;

bool _reportPush(RemoteMessage message) =>
    message.data['screen'] == 'notifications' &&
    (message.data['type'] == 'report_in_progress' ||
     message.data['type'] == 'report_resolved');

class _EcoFixRoot extends StatefulWidget {
  const _EcoFixRoot();

  @override
  State<_EcoFixRoot> createState() =>
      _EcoFixRootState();
}

class _EcoFixRootState
    extends State<_EcoFixRoot> {
  final AuthViewModel _auth =
  AuthViewModel();

  // Shared notification store.
  //
  // The store belongs to the application root
  // so that private routes can safely close
  // after authentication changes.
  final NotificationStore _notificationStore =
  NotificationStore();

  String? _activeUid;

  StreamSubscription<RemoteMessage>? _taps;
  String? _lastTap;
  bool _acceptLaunch = true;
  int _openRequest = 0;

  Future<void> _readLaunch() async {
    try {
      final message = await FirebaseMessaging.instance.getInitialMessage();
      if (mounted && _acceptLaunch && message != null) _tap(message);
    } catch (_) {
      debugPrint('EcoFix could not read the launch notification.');
    }
  }

  void _tap(RemoteMessage message) {
    if (!mounted || !_reportPush(message) || _auth.loading) return;
    if (_auth.restoring ? !_acceptLaunch : _authenticatedUid() == null) return;
    final id = message.messageId;
    if (id != null && id == _lastTap) return;
    _lastTap = id;
    setState(() => _openRequest++);
  }

  @override
  void initState() {
    super.initState();

    if (_androidPush) {
      _taps = FirebaseMessaging.onMessageOpenedApp.listen(_tap);
      unawaited(_readLaunch());
    }

    // Monitor authentication changes.
    _auth.addListener(
      _handleAuthenticationChange,
    );

    // Restore the saved Firebase session.
    unawaited(
      _auth.restoreSession(),
    );
  }

  // ========================================
  // Notification Session Protection
  // ========================================

  String? _authenticatedUid() {
    final user = _auth.user;

    if (user == null ||
        _auth.restoring ||
        _auth.restoreBlocked ||
        FirebaseAuth.instance.currentUser?.uid !=
            user.uid) {
      return null;
    }

    return user.uid;
  }

  // Synchronise the notification session
  // with the authenticated Firebase user.
  void _handleAuthenticationChange() {
    if (!mounted) return;

    final previousUid = _activeUid;
    final nextUid = _authenticatedUid();
    if ((!_auth.restoring && nextUid == null) ||
        (previousUid != null && previousUid != nextUid)) {
      _acceptLaunch = false;
      _openRequest = 0;
    }

    // Profile updates must not reset the
    // current user's notification store.
    if (previousUid == nextUid) {
      return;
    }

    _activeUid = nextUid;

    // Clear the previous user's notification data.
    //
    // setUser also invalidates requests belonging
    // to the previous notification session.
    _notificationStore.setUser(nextUid);

    // Close private routes after logout,
    // session invalidation or account switching.
    if (previousUid != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) {
        if (!mounted) return;

        Navigator.of(context).popUntil(
              (route) => route.isFirst,
        );
      });
    }

    // Retrieve the unread notification count
    // after successful authentication.
    if (nextUid != null) {
      unawaited(
        _notificationStore.refreshUnreadCount(),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    _auth.removeListener(
      _handleAuthenticationChange,
    );

    // Invalidate outstanding notification requests
    // before disposing of the shared store.
    _notificationStore.reset();
    _notificationStore.dispose();

    _auth.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _auth,

      builder: (context, _) {
        // ==================================
        // Session Restoration Screen
        // ==================================

        if (_auth.restoring) {
          return const Scaffold(
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(24),

                  child: Column(
                    mainAxisSize:
                    MainAxisSize.min,

                    children: [
                      Icon(
                        Icons.eco_rounded,
                        color: ecoGreen,
                        size: 70,
                      ),

                      SizedBox(height: 16),

                      Text(
                        'EcoFix',

                        style: TextStyle(
                          fontSize: 28,
                          fontWeight:
                          FontWeight.w800,
                          color: ecoDark,
                        ),
                      ),

                      SizedBox(height: 24),

                      CircularProgressIndicator(
                        color: ecoGreen,
                      ),

                      SizedBox(height: 15),

                      Text(
                        'Restoring your session...',

                        textAlign:
                        TextAlign.center,

                        style: TextStyle(
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        // ==================================
        // Blocked Session Screen
        // ==================================

        // Prevent access to private pages when
        // session restoration could not be completed.
        if (_auth.restoreBlocked) {
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding:
                  const EdgeInsets.all(24),

                  child: Column(
                    mainAxisSize:
                    MainAxisSize.min,

                    children: [
                      const Icon(
                        Icons.cloud_off_outlined,
                        color: ecoGreen,
                        size: 64,
                      ),

                      const SizedBox(height: 20),

                      const Text(
                        'Session unavailable',

                        textAlign:
                        TextAlign.center,

                        style: TextStyle(
                          fontSize: 23,
                          fontWeight:
                          FontWeight.w800,
                          color: ecoDark,
                        ),
                      ),

                      const SizedBox(height: 12),

                      Text(
                        _auth.error ??
                            'Could not restore '
                                'your session.',

                        textAlign:
                        TextAlign.center,

                        style: const TextStyle(
                          color: Colors.black54,
                          height: 1.5,
                        ),
                      ),

                      const SizedBox(height: 24),

                      SizedBox(
                        width: double.infinity,

                        child: FilledButton.icon(
                          onPressed: _auth.loading
                              ? null
                              : _auth.restoreSession,

                          icon: const Icon(
                            Icons.refresh_rounded,
                          ),

                          label:
                          const Text('Retry'),
                        ),
                      ),

                      const SizedBox(height: 8),

                      TextButton(
                        onPressed: _auth.loading
                            ? null
                            : _auth.logout,

                        child: const Text(
                          'Sign out and return '
                              'to login',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        final user = _auth.user;

        // ==================================
        // Login / Registration
        // ==================================

        if (user == null) {
          return AuthScreen(
            viewModel: _auth,
          );
        }

        // ==================================
        // Verify Notification Session
        // ==================================

        if (_authenticatedUid() != user.uid ||
            _notificationStore.expectedUid !=
                user.uid) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(
                color: ecoGreen,
              ),
            ),
          );
        }

        // ==================================
        // Authenticated User Session
        // ==================================

        // Preserve the same isolated session
        // when the user's name or phone changes.
        //
        // A different Firebase UID creates
        // a new isolated report session.
        return _EcoFixSession(
          key: ValueKey(user.uid),
          openRequest: _openRequest,

          user: user,

          auth: _auth,

          notificationStore: _notificationStore,
        );
      },
    );
  }
}

// ==========================================
// Isolated EcoFix User Session
// ==========================================

class _EcoFixSession extends StatefulWidget {
  const _EcoFixSession({
    super.key,
    required this.user,
    required this.auth,
    required this.notificationStore,
    required this.openRequest,
  });

  final EcoFixUser user;

  final AuthViewModel auth;

  final NotificationStore notificationStore;
  final int openRequest;

  @override
  State<_EcoFixSession> createState() =>
      _EcoFixSessionState();
}

class _EcoFixSessionState
    extends State<_EcoFixSession> {
  late final ReportRepository _repository;

  late final ReportStore _store;

  @override
  void initState() {
    super.initState();

    // Open the report database belonging
    // to the authenticated Firebase UID.
    _repository = ReportRepository(
      userId: widget.user.uid,
    );

    _store = ReportStore(
      _repository,
    );

    _store.initialize();
  }

  @override
  void dispose() {
    _store.dispose();

    unawaited(
      _repository.close().catchError(
            (Object error) {
          debugPrint(
            'Could not close report cache.',
          );
        },
      ),
    );

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _EcoFixShell(
      openRequest: widget.openRequest,
      user: widget.user,

      auth: widget.auth,

      store: _store,

      notificationStore:
      widget.notificationStore,
    );
  }
}

// ==========================================
// Main EcoFix Navigation Shell
// ==========================================

class _EcoFixShell extends StatefulWidget {
  const _EcoFixShell({
    required this.user,
    required this.auth,
    required this.store,
    required this.notificationStore,
    required this.openRequest,
  });

  final EcoFixUser user;

  final AuthViewModel auth;

  final ReportStore store;

  final NotificationStore notificationStore;
  final int openRequest;

  @override
  State<_EcoFixShell> createState() =>
      _EcoFixShellState();
}

class _EcoFixShellState
    extends State<_EcoFixShell> {
  int _tab = 0;

  bool _notificationRouteOpen = false;

  StreamSubscription<RemoteMessage>? _messages;
  AppLifecycleListener? _lifecycle;
  Timer? _syncTimer;
  String? _lastMessage;

  @override
  void initState() {
    super.initState();
    if (!_androidPush) return;
    _messages = FirebaseMessaging.onMessage.listen(_foreground);
    _lifecycle = AppLifecycleListener(onRestart: _scheduleSync);
    _checkTap();
  }

  @override
  void didUpdateWidget(covariant _EcoFixShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openRequest != oldWidget.openRequest) _checkTap();
  }

  void _checkTap() {
    final request = widget.openRequest;
    if (request == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.openRequest == request) _viewInbox();
    });
  }

  void _viewInbox() {
    if (!mounted || widget.auth.loading || !_sameUser(widget.user.uid)) return;
    _syncTimer?.cancel();
    if (_notificationRouteOpen) {
      Navigator.of(context).popUntil(
        (route) => route.settings.name == '/ecofix/notifications' || route.isFirst,
      );
      _scheduleSync();
    } else {
      unawaited(_openNotifications());
    }
  }

  void _foreground(RemoteMessage message) {
    if (!mounted || !_reportPush(message) || widget.auth.loading ||
        !_sameUser(widget.user.uid)) return;
    final id = message.messageId;
    if (id != null && id == _lastMessage) return;
    _lastMessage = id;
    _scheduleSync();
    if (_notificationRouteOpen) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        persist: false,
        content: const Text('A report status has changed.'),
        action: SnackBarAction(label: 'View', onPressed: _viewInbox),
      ),
    );
  }

  void _scheduleSync() {
    if (!mounted) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(milliseconds: 350), _syncInbox);
  }

  void _syncInbox() {
    if (!mounted) return;
    final store = widget.notificationStore;
    store.removeListener(_syncInbox);
    if (widget.auth.loading || !_sameUser(widget.user.uid)) return;
    if (store.isLoading || store.isLoadingMore || store.isMarkingAllAsRead ||
        store.notifications.any((item) => store.isUpdating(item.id))) {
      store.addListener(_syncInbox);
      return;
    }
    if (_notificationRouteOpen) {
      unawaited(store.refresh());
    } else {
      unawaited(_refreshNotificationCount());
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    widget.notificationStore.removeListener(_syncInbox);
    _lifecycle?.dispose();
    unawaited(_messages?.cancel());
    super.dispose();
  }

  // ========================================
  // Current User Protection
  // ========================================

  bool _sameUser(String expectedUid) {
    return mounted &&
        widget.user.uid == expectedUid &&
        widget.auth.user?.uid == expectedUid &&
        FirebaseAuth.instance.currentUser?.uid ==
            expectedUid &&
        !widget.auth.restoring &&
        !widget.auth.restoreBlocked &&
        widget.store.repository.userId ==
            expectedUid &&
        widget.notificationStore.expectedUid ==
            expectedUid;
  }

  // ========================================
  // Refresh Notification Count
  // ========================================

  Future<void> _refreshNotificationCount() async {
    if (!mounted) return;

    final uid = widget.user.uid;

    if (!_sameUser(uid)) return;

    final store = widget.notificationStore;

    if (store.isLoading ||
        store.isLoadingMore ||
        store.isMarkingAllAsRead) {
      return;
    }

    await store.refreshUnreadCount();
  }

  // ========================================
  // Main Tab Navigation
  // ========================================

  void _selectTab(int index) {
    if (!mounted ||
        !_sameUser(widget.user.uid)) {
      return;
    }

    setState(() {
      _tab = index;
    });

    // Refresh unread notifications when
    // returning to Dashboard or Profile.
    if (index == 0 || index == 4) {
      unawaited(
        _refreshNotificationCount(),
      );
    }
  }

  // ========================================
  // Open Notification Centre
  // ========================================

  Future<void> _openNotifications() async {
    if (!mounted ||
        _notificationRouteOpen) {
      return;
    }

    final uid = widget.user.uid;

    if (!_sameUser(uid)) return;

    final auth = widget.auth;
    final store = widget.notificationStore;

    _notificationRouteOpen = true;

    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/ecofix/notifications'),
          builder: (_) {
            return AnimatedBuilder(
              animation: Listenable.merge([
                auth,
                store,
              ]),

              builder: (context, _) {
                // Do not display notifications
                // after the original session ends.
                if (!_sameUser(uid)) {
                  return const Scaffold(
                    body: Center(
                      child: Text(
                        'Please log in again.',
                      ),
                    ),
                  );
                }

                return NotificationScreen(
                  store: store,

                  onOpenReport:
                  _openNotificationReport,
                );
              },
            );
          },
        ),
      );
    } finally {
      _notificationRouteOpen = false;

      // Refresh the badge after returning
      // from the Notification Centre.
      if (mounted && _sameUser(uid)) {
        unawaited(
          _refreshNotificationCount(),
        );
      }
    }
  }

  // ========================================
  // Open Report from Notification
  // ========================================

  Future<void> _openNotificationReport(
      BuildContext notificationContext,
      String reportId,
      String expectedUid,
      ) async {
    if (!notificationContext.mounted ||
        !_sameUser(expectedUid)) {
      return;
    }

    final cleanReportId = reportId.trim();

    if (cleanReportId.isEmpty) {
      return;
    }

    try {
      // Preserve an existing local photo path
      // if the current user's report is cached.
      String? localImagePath;

      for (final report in widget.store.reports) {
        if (report.id == cleanReportId) {
          localImagePath = report.imagePath;
          break;
        }
      }

      // Retrieve the protected report from
      // the backend using the original UID.
      final report =
      await ReportDetailService.getReport(
        cleanReportId,

        expectedUid: expectedUid,

        localImagePath: localImagePath,
      );

      // Prevent navigation if the user has
      // logged out or changed accounts.
      if (!mounted ||
          !notificationContext.mounted ||
          !_sameUser(expectedUid)) {
        return;
      }

      // The notification page must still
      // be the currently active route.
      if (ModalRoute.of(notificationContext)
          ?.isCurrent !=
          true) {
        return;
      }

      final auth = widget.auth;
      final store = widget.notificationStore;

      await Navigator.of(notificationContext)
          .push<void>(
        MaterialPageRoute<void>(
          builder: (_) {
            return AnimatedBuilder(
              animation: Listenable.merge([
                auth,
                store,
              ]),

              builder: (context, _) {
                if (!_sameUser(expectedUid)) {
                  return const Scaffold(
                    body: Center(
                      child: Text(
                        'Please log in again.',
                      ),
                    ),
                  );
                }

                return ReportDetailsScreen(
                  report: report,
                );
              },
            );
          },
        ),
      );
    } catch (error) {
      if (!mounted ||
          !notificationContext.mounted ||
          !_sameUser(expectedUid)) {
        return;
      }

      if (ModalRoute.of(notificationContext)
          ?.isCurrent !=
          true) {
        return;
      }

      final String message;

      if (error is ApiException) {
        if (error.statusCode == 404) {
          message =
          'This report is no longer available.';
        } else if (error.statusCode == 403) {
          message =
          'You do not have permission '
              'to view this report.';
        } else {
          message = error.message;
        }
      } else {
        message =
        'Unable to open report details. '
            'Please try again.';
      }

      final messenger =
      ScaffoldMessenger.of(
        notificationContext,
      );

      messenger.hideCurrentSnackBar();

      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
        ),
      );
    }
  }

  // ========================================
  // Report Submission
  // ========================================

  Future<void> _saveReport(
      EcoFixReport report,
      ) async {
    final uid = widget.user.uid;

    try {
      await widget.store.add(report);
    } on ReportImageUploadPending {
      if (mounted && _sameUser(uid)) {
        setState(() {});

        // The report may already have been
        // submitted before the photo upload failed.
        unawaited(
          _refreshNotificationCount(),
        );
      }

      // Let SubmitReportScreen handle
      // the existing photo upload retry.
      rethrow;
    }

    if (!mounted || !_sameUser(uid)) {
      return;
    }

    // Refresh the notification count after
    // successful report and photo submission.
    unawaited(
      _refreshNotificationCount(),
    );

    // Open My Reports after successful submission.
    setState(() => _tab = 2);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          report.imagePath == null
              ? 'Report submitted successfully.'
              : 'Report and photo submitted '
              'successfully.',
        ),
      ),
    );
  }

  // ========================================
  // Account Logout
  // ========================================

  Future<void> _logout() async {
    // AuthViewModel handles Firebase logout.
    //
    // The application root clears notification
    // data when the authenticated session ends.
    await widget.auth.logout();
  }

  @override
  Widget build(BuildContext context) {
    // ======================================
    // Main Navigation Pages
    // ======================================

    final pages = [
      // Home Dashboard.
      HomeDashboardScreen(
        store: widget.store,

        notificationStore:
        widget.notificationStore,

        userName: widget.user.name,

        onOpenSubmit: () {
          _selectTab(1);
        },

        onOpenReports: () {
          _selectTab(2);
        },

        onOpenFacilities: () {
          _selectTab(3);
        },

        onOpenNotifications: () {
          unawaited(
            _openNotifications(),
          );
        },
      ),

      // Submit Report.
      SubmitReportScreen(
        onSubmit: _saveReport,
      ),

      // My Reports.
      MyReportsScreen(
        store: widget.store,
      ),

      // Nearby Facilities.
      const NearbyFacilitiesScreen(),

      // Profile Screen.
      ProfileScreen(
        user: widget.user,

        auth: widget.auth,

        notificationStore:
        widget.notificationStore,

        onOpenNotifications: () {
          unawaited(
            _openNotifications(),
          );
        },

        onLogout: _logout,
      ),
    ];

    return Scaffold(
      // ======================================
      // EcoFix Application Bar
      // ======================================

      appBar: AppBar(
        elevation: 0,

        title: Row(
          children: [
            Container(
              width: 35,

              height: 35,

              decoration: BoxDecoration(
                color: ecoGreen,

                borderRadius:
                BorderRadius.circular(11),
              ),

              child: const Icon(
                Icons.eco_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),

            const SizedBox(width: 10),

            const Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,

              children: [
                Text(
                  'EcoFix',

                  style: TextStyle(
                    color: ecoDark,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),

                Text(
                  'Sibu, Sarawak',

                  style: TextStyle(
                    fontSize: 10,
                    color: Colors.black54,
                  ),
                ),
              ],
            ),
          ],
        ),

        actions: [
          IconButton(
            tooltip: 'About EcoFix',

            onPressed: () => showAboutDialog(
              context: context,

              applicationName: 'EcoFix',

              applicationVersion:
              '1.0 prototype',

              children: const [
                Text(
                  'EcoFix is a community service '
                      'tracking application for '
                      'residents in Sibu, Sarawak.',
                ),

                SizedBox(height: 10),

                Text(
                  'The application uses Firebase '
                      'Authentication, a cloud REST API, '
                      'Firestore and protected cloud '
                      'image storage.',
                ),

                SizedBox(height: 10),

                Text(
                  'Available user profiles, report '
                      'information and selected data '
                      'are cached locally using SQLite '
                      'for offline access.',
                ),

                SizedBox(height: 10),

                Text(
                  'In-app notifications provide '
                      'report submission confirmations, '
                      'photo upload confirmations and '
                      'report status updates.',
                ),

                SizedBox(height: 10),

                Text(
                  'EcoFix is developed as an '
                      'academic prototype. Reports '
                      'are not sent directly to '
                      'the municipal council.',
                ),
              ],
            ),

            icon: const Icon(
              Icons.info_outline_rounded,
              color: ecoDark,
            ),
          ),
        ],
      ),

      // ======================================
      // Page Content
      // ======================================

      // Preserve the current tab and screen
      // states when the profile is updated.
      body: SafeArea(
        child: IndexedStack(
          index: _tab,

          children: pages,
        ),
      ),

      // ======================================
      // Bottom Navigation
      // ======================================

      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,

        selectedIndex: _tab,

        onDestinationSelected: _selectTab,

        indicatorColor:
        const Color(0xFFDCEEDF),

        destinations: const [
          NavigationDestination(
            icon: Icon(
              Icons.home_outlined,
            ),

            selectedIcon: Icon(
              Icons.home,
            ),

            label: 'Home',
          ),

          NavigationDestination(
            icon: Icon(
              Icons.add_a_photo_outlined,
            ),

            selectedIcon: Icon(
              Icons.add_a_photo,
            ),

            label: 'Submit',
          ),

          NavigationDestination(
            icon: Icon(
              Icons.receipt_long_outlined,
            ),

            selectedIcon: Icon(
              Icons.receipt_long,
            ),

            label: 'Reports',
          ),

          NavigationDestination(
            icon: Icon(
              Icons.map_outlined,
            ),

            selectedIcon: Icon(
              Icons.map,
            ),

            label: 'Facilities',
          ),

          NavigationDestination(
            icon: Icon(
              Icons.person_outline,
            ),

            selectedIcon: Icon(
              Icons.person,
            ),

            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

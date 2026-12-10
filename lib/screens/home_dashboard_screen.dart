
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../data/dashboard_cache_repository.dart';
import '../data/notification_store.dart';
import '../data/report_store.dart';
import '../models/dashboard_statistics.dart';
import '../models/ecofix_report.dart';
import '../services/api_service.dart';
import '../services/report_photo_cache.dart';
import '../widgets/report_ui.dart';
import 'report_details_screen.dart';

class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({
    super.key,
    required this.store,
    required this.notificationStore,
    required this.userName,
    required this.onOpenSubmit,
    required this.onOpenReports,
    required this.onOpenFacilities,
    required this.onOpenNotifications,
  });

  final ReportStore store;
  final NotificationStore notificationStore;

  final String userName;

  final VoidCallback onOpenSubmit;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenFacilities;
  final VoidCallback onOpenNotifications;

  @override
  State<HomeDashboardScreen> createState() =>
      _HomeDashboardScreenState();
}

class _HomeDashboardScreenState
    extends State<HomeDashboardScreen> {
  DashboardStatistics? _statistics;

  late final String? _uid;

  bool _loading = false;
  bool _cloudSynced = false;

  // Prevent cached statistics from being displayed
  // after authentication or access rejection.
  bool _cacheAccessBlocked = false;

  String? _error;
  String? _cacheWarning;

  DateTime? _savedAt;

  @override
  void initState() {
    super.initState();

    _uid = FirebaseAuth.instance.currentUser?.uid;

    _loadStatistics();
  }

  // Ensure statistics belong to the current session.
  bool get _sameUser =>
      mounted &&
          _uid != null &&
          FirebaseAuth.instance.currentUser?.uid == _uid &&
          widget.store.repository.userId == _uid;

  // Ensure notifications belong to the current session.
  bool get _sameNotificationUser =>
      _sameUser &&
          widget.notificationStore.expectedUid == _uid;

  // Retrieve cached and current cloud statistics.
  Future<void> _loadStatistics() async {
    if (_loading || !_sameUser) return;

    final uid = _uid!;

    setState(() {
      _loading = true;
      _cloudSynced = false;
      _error = null;
      _cacheWarning = null;
    });

    try {
      // Step 1: Read the current user's SQLite cache
      // only when cache access is permitted.
      if (!_cacheAccessBlocked) {
        try {
          final cached =
          await DashboardCacheRepository.read(uid);

          if (!_sameUser) return;

          if (cached != null) {
            debugPrint(
              'SQLite dashboard statistics loaded: '
                  '${cached.statistics.totalReports} reports.',
            );

            // Preserve newer in-memory statistics.
            if (_statistics == null) {
              setState(() {
                _statistics = cached.statistics;
                _savedAt = cached.savedAt;
              });
            }
          }
        } catch (_) {
          if (!_sameUser) return;

          setState(() {
            _cacheWarning =
            'Could not read the dashboard cache.';
          });
        }
      }

      if (!_sameUser) return;

      // Step 2: Retrieve statistics for the same UID.
      final response = await ApiService.get(
        ApiConfig.dashboardStats,
        expectedUid: uid,
      );

      if (!_sameUser) return;

      final data = response['statistics'];

      if (response['success'] != true ||
          data is! Map<String, dynamic>) {
        throw const ApiException(
          'Invalid dashboard response.',
          kind: ApiFailureKind.invalidResponse,
        );
      }

      final statistics =
      DashboardStatistics.fromJson(data);

      // Step 3: Restore normal access after
      // a successful verified cloud response.
      setState(() {
        _statistics = statistics;

        _cacheAccessBlocked = false;
        _cloudSynced = true;

        _error = null;
      });

      // Step 4: Update the current user's SQLite cache.
      try {
        final savedAt =
        await DashboardCacheRepository.save(
          uid,
          statistics,
        );

        if (!_sameUser) return;

        setState(() {
          _savedAt = savedAt;
          _cacheWarning = null;
        });

        debugPrint(
          'SQLite dashboard snapshot saved: '
              '${statistics.totalReports} reports.',
        );
      } catch (_) {
        if (!_sameUser) return;

        setState(() {
          _cacheWarning =
          'Cloud statistics loaded, but the '
              'offline cache could not be updated.';
        });
      }
    } catch (exception) {
      if (!_sameUser) return;

      final temporaryFailure =
      ReportPhotoCache.canUseCachedData(exception);

      final accessRejected =
          exception is ApiException &&
              (exception.isAccessDenied ||
                  exception.statusCode == 404);

      setState(() {
        _cloudSynced = false;

        _error = exception is ApiException
            ? exception.message
            : 'Could not load report statistics.';

        // Only temporary failures may retain statistics.
        if (!temporaryFailure) {
          _statistics = null;
          _savedAt = null;

          _cacheAccessBlocked = true;
        }
      });

      if (temporaryFailure) {
        debugPrint(
          'Temporary dashboard synchronisation failure. '
              'Available cache retained.',
        );
      } else {
        debugPrint(
          'Dashboard cache access blocked.',
        );
      }

      // Clear this user's saved statistics following
      // an explicit authentication or access rejection.
      if (accessRejected) {
        try {
          await DashboardCacheRepository.remove(uid);

          debugPrint(
            'Rejected dashboard cache cleared.',
          );
        } catch (_) {
          if (!_sameUser) return;

          setState(() {
            _cacheWarning =
            'Could not clear the rejected '
                'dashboard cache.';
          });
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // Refresh the unread notification count.
  Future<void> _refreshNotificationCount() async {
    if (!_sameNotificationUser) return;

    final notificationStore =
        widget.notificationStore;

    if (notificationStore.isLoading ||
        notificationStore.isLoadingMore ||
        notificationStore.isMarkingAllAsRead) {
      return;
    }

    await notificationStore.refreshUnreadCount();
  }

  // Refresh statistics, reports and unread notifications.
  Future<void> _refreshDashboard() async {
    if (!_sameUser) return;

    await Future.wait<void>([
      _loadStatistics(),
      widget.store.initialize(),
      _refreshNotificationCount(),
    ]);
  }

  // Format the latest successful cache save time.
  String _formatSavedAt(DateTime date) {
    final local = date.toLocal();

    final hour =
    local.hour.toString().padLeft(2, '0');

    final minute =
    local.minute.toString().padLeft(2, '0');

    return '${shortDate(local)} $hour:$minute';
  }

  // Open the shared Notification Centre.
  void _showNotifications() {
    if (!_sameNotificationUser) return;

    widget.onOpenNotifications();
  }

  // Notification bell with live shared-store unread count.
  Widget _buildNotificationButton() {
    return AnimatedBuilder(
      animation: widget.notificationStore,
      builder: (context, _) {
        final notificationStore =
            widget.notificationStore;

        final validUser = _sameNotificationUser;

        final unreadCount = validUser
            ? notificationStore.unreadCount
            : 0;

        final countUnavailable =
            validUser &&
                notificationStore.unreadCountError != null;

        final badgeText = unreadCount > 99
            ? '99+'
            : unreadCount.toString();

        final tooltip = countUnavailable
            ? 'Notifications - count may be out of date'
            : unreadCount > 0
            ? 'Notifications ($unreadCount unread)'
            : 'Notifications';

        return IconButton(
          tooltip: tooltip,
          onPressed: validUser
              ? _showNotifications
              : null,
          icon: Badge(
            isLabelVisible: unreadCount > 0,
            backgroundColor: const Color(0xFFD32F2F),
            textColor: Colors.white,
            label: Text(
              badgeText,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Icon(
              unreadCount > 0
                  ? Icons.notifications_rounded
                  : Icons.notifications_none_rounded,
              color: validUser
                  ? ecoDark
                  : Colors.black38,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_sameUser) {
      return const Center(
        child: Text('Please log in again.'),
      );
    }

    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final reports = widget.store.reports;
        final statistics = _statistics;
        final savedAt = _savedAt;

        return RefreshIndicator(
          onRefresh: _refreshDashboard,
          child: ListView(
            physics:
            const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              20, 20, 20, 30,
            ),
            children: [
              // EcoFix heading.
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDDF3E8),
                      borderRadius:
                      BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.eco_rounded,
                      color: ecoGreen,
                    ),
                  ),

                  const SizedBox(width: 11),

                  const Expanded(
                    child: Column(
                      crossAxisAlignment:
                      CrossAxisAlignment.start,
                      children: [
                        Text(
                          'EcoFix',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                            color: ecoDark,
                          ),
                        ),
                        Text(
                          'Sibu, Sarawak',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Real notification button.
                  _buildNotificationButton(),
                ],
              ),

              const SizedBox(height: 24),

              // Current user greeting.
              Text(
                'Good day, ${widget.userName}',
                style: const TextStyle(
                  color: Colors.black54,
                  fontSize: 14,
                ),
              ),

              const SizedBox(height: 5),

              const Text(
                "Let's care for our neighbourhood.",
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  color: ecoDark,
                  height: 1.15,
                ),
              ),

              const SizedBox(height: 19),

              // Submit report shortcut.
              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  borderRadius:
                  BorderRadius.circular(18),
                  gradient: const LinearGradient(
                    colors: [
                      ecoGreen,
                      Color(0xFF398760),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment:
                        CrossAxisAlignment.start,
                        children: [
                          Text(
                            'A cleaner Sibu starts here',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'See an issue?\n'
                                'Report it in a few steps.',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 19,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: ecoGreen,
                        fixedSize: const Size(52, 52),
                      ),
                      onPressed: widget.onOpenSubmit,
                      icon: const Icon(
                        Icons.add_a_photo_outlined,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 23),

              // Report statistics heading.
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Report statistics',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ecoDark,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _loading
                        ? null
                        : _refreshDashboard,
                    tooltip: 'Refresh',
                    icon: const Icon(
                      Icons.refresh_rounded,
                      size: 20,
                    ),
                  ),
                ],
              ),

              // Statistics data source.
              _buildStatisticsBanner(),

              if (_loading) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
              ],

              // Display the latest successful cache time.
              if (savedAt != null &&
                  statistics != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Last saved cache: '
                      '${_formatSavedAt(savedAt)}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Colors.black54,
                  ),
                ),
              ],

              // Display SQLite cache errors.
              if (_cacheWarning != null) ...[
                const SizedBox(height: 5),
                Text(
                  _cacheWarning!,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF8F5A00),
                  ),
                ),
              ],

              const SizedBox(height: 12),

              // Display cloud or permitted cached statistics.
              if (statistics != null) ...[
                Row(
                  children: [
                    Expanded(
                      child: _StatisticCard(
                        label: 'Pending',
                        count: statistics.pending,
                        tint: const Color(0xFFFFF1CC),
                        color: const Color(0xFF8F5A00),
                        icon: Icons.schedule_rounded,
                      ),
                    ),

                    const SizedBox(width: 9),

                    Expanded(
                      child: _StatisticCard(
                        label: 'In Progress',
                        count: statistics.inProgress,
                        tint: const Color(0xFFE6EEFF),
                        color: const Color(0xFF2457B2),
                        icon: Icons.autorenew_rounded,
                      ),
                    ),

                    const SizedBox(width: 9),

                    Expanded(
                      child: _StatisticCard(
                        label: 'Resolved',
                        count: statistics.resolved,
                        tint: const Color(0xFFE2F3E8),
                        color: const Color(0xFF26734D),
                        icon:
                        Icons.check_circle_outline_rounded,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),

                Text(
                  'Total reports: ${statistics.totalReports}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),
              ] else if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: CircularProgressIndicator(),
                  ),
                )
              else
                _DashboardMessage(
                  message: _error ??
                      'No dashboard statistics available.',
                  action: 'Retry',
                  onPressed: _refreshDashboard,
                ),

              const SizedBox(height: 22),

              // Recent reports heading.
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Recent reports',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ecoDark,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onOpenReports,
                    child: const Text('View all'),
                  ),
                ],
              ),

              // Report synchronisation status.
              Text(
                widget.store.loading
                    ? 'Synchronising recent reports...'
                    : widget.store.error != null
                    ? 'Cloud synchronisation failed. '
                    'Available reports may be out of date.'
                    : widget.store.cloudSynced
                    ? 'Recent reports from the cloud backend.'
                    : 'Showing available reports.',
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.black54,
                ),
              ),

              const SizedBox(height: 10),

              // Recent reports loading and error handling.
              if (widget.store.loading &&
                  reports.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (widget.store.error != null &&
                  reports.isEmpty)
                _DashboardMessage(
                  message: widget.store.error!,
                  action: 'Retry',
                  onPressed: widget.store.initialize,
                )
              else if (reports.isEmpty)
                  _DashboardMessage(
                    message: widget.store.cloudSynced
                        ? 'No reports yet. '
                        'Submit your first report.'
                        : 'No cached reports available.',
                  )
                else
                  ...reports.take(3).map(
                        (report) => Padding(
                      padding: const EdgeInsets.only(
                        bottom: 10,
                      ),
                      child: _RecentReportTile(
                        report: report,
                      ),
                    ),
                  ),

              const SizedBox(height: 7),

              // Nearby facilities shortcut.
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius:
                  BorderRadius.circular(16),
                  onTap: widget.onOpenFacilities,
                  child: const Padding(
                    padding: EdgeInsets.all(15),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor:
                          Color(0xFFDDF3E8),
                          child: Icon(
                            Icons.recycling_rounded,
                            color: ecoGreen,
                          ),
                        ),

                        SizedBox(width: 11),

                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                            CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Find nearby facilities',
                                style: TextStyle(
                                  fontWeight:
                                  FontWeight.w800,
                                  color: ecoDark,
                                ),
                              ),
                              SizedBox(height: 3),
                              Text(
                                'Recycling and disposal '
                                    'points around Sibu',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),

                        Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              const Text(
                'Dashboard data is retrieved from '
                    'the EcoFix cloud backend and cached '
                    'for offline access.',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.black54,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      },
    );
  }

  // Display the source of dashboard statistics.
  Widget _buildStatisticsBanner() {
    final hasStatistics = _statistics != null;

    final String message;
    final IconData icon;

    Color background;
    Color foreground;

    if (_loading) {
      message = hasStatistics
          ? 'Showing available statistics while '
          'checking the cloud backend...'
          : 'Loading statistics from the cloud...';

      icon = Icons.sync_rounded;
      background = const Color(0xFFE6F1E9);
      foreground = ecoGreen;
    } else if (_error != null) {
      message = hasStatistics
          ? 'Showing last known statistics. '
          'The information may be out of date.'
          : 'Unable to retrieve dashboard statistics.';

      icon = Icons.cloud_off_outlined;
      background = const Color(0xFFFFF1CC);
      foreground = const Color(0xFF8F5A00);
    } else if (_cloudSynced) {
      message = 'Statistics retrieved from '
          'the EcoFix cloud backend.';

      icon = Icons.cloud_done_outlined;
      background = const Color(0xFFE6F1E9);
      foreground = ecoGreen;
    } else {
      message = hasStatistics
          ? 'Showing available statistics.'
          : 'No dashboard statistics available yet.';

      icon = Icons.info_outline;
      background = const Color(0xFFE6F1E9);
      foreground = ecoGreen;
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: foreground,
          ),

          const SizedBox(width: 8),

          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 11,
                color: ecoDark,
              ),
            ),
          ),

          if (_error != null && hasStatistics)
            TextButton(
              onPressed: _loading
                  ? null
                  : _refreshDashboard,
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }
}

// Dashboard statistic card.
class _StatisticCard extends StatelessWidget {
  const _StatisticCard({
    required this.label,
    required this.count,
    required this.tint,
    required this.color,
    required this.icon,
  });

  final String label;
  final int count;
  final Color tint;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 5,
        vertical: 12,
      ),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            size: 18,
            color: color,
          ),

          const SizedBox(height: 4),

          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),

          const SizedBox(height: 2),

          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// Recent report card.
class _RecentReportTile extends StatelessWidget {
  const _RecentReportTile({
    required this.report,
  });

  final EcoFixReport report;

  @override
  Widget build(BuildContext context) {
    // Display the specific issue name for Other Issues.
    final displayName = report.displayCategory;

    final hasCustomName =
        report.isOtherIssue &&
            (report.customCategory?.trim().isNotEmpty ??
                false);

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ReportDetailsScreen(report: report),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ReportThumbnail(
                report: report,
                size: 50,
              ),

              const SizedBox(width: 10),

              Expanded(
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    // Display the custom name or
                    // the standard community issue category.
                    Text(
                      displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: ecoDark,
                      ),
                    ),

                    // Preserve the official category.
                    if (hasCustomName) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Category: ${report.category}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],

                    const SizedBox(height: 4),

                    Text(
                      report.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                      ),
                    ),

                    const SizedBox(height: 6),

                    StatusBadge(
                      status: report.status,
                    ),
                  ],
                ),
              ),

              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.black38,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Dashboard information and error message.
class _DashboardMessage extends StatelessWidget {
  const _DashboardMessage({
    required this.message,
    this.action,
    this.onPressed,
  });

  final String message;
  final String? action;
  final Future<void> Function()? onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black54,
            ),
          ),

          if (action != null && onPressed != null)
            TextButton(
              onPressed: () {
                onPressed?.call();
              },
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}


import 'package:flutter/material.dart';

import '../data/notification_store.dart';
import '../models/ecofix_notification.dart';

class NotificationScreen extends StatefulWidget {
  final NotificationStore store;

  final Future<void> Function(
      BuildContext context,
      String reportId,
      String expectedUid,
      ) onOpenReport;

  const NotificationScreen({
    super.key,
    required this.store,
    required this.onOpenReport,
  });

  @override
  State<NotificationScreen> createState() =>
      _NotificationScreenState();
}

class _NotificationScreenState
    extends State<NotificationScreen> {
  static const Color ecoGreen = Color(0xFF267747);
  static const Color ecoDark = Color(0xFF153B2D);
  static const Color ecoBackground = Color(0xFFF4F7F4);
  static const Color unreadBackground = Color(0xFFE7F3E9);
  static const Color borderColor = Color(0xFFE6ECE7);

  String? _openingNotificationId;

  NotificationStore get _store => widget.store;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_store.hasUser) return;

      if (!_store.isLoading) {
        _store.refresh();
      }
    });
  }

  Future<void> _refresh() async {
    if (_openingNotificationId != null ||
        _store.isMarkingAllAsRead) {
      return;
    }

    await _store.refresh();
  }

  Future<void> _markAllAsRead() async {
    if (_store.unreadCount == 0 ||
        _store.isMarkingAllAsRead ||
        _store.isLoading ||
        _openingNotificationId != null) {
      return;
    }

    await _store.markAllAsRead();
  }

  Future<void> _openNotification(
      EcoFixNotification notification,
      ) async {
    if (_openingNotificationId != null ||
        _store.isMarkingAllAsRead ||
        _store.isLoading ||
        !_store.hasUser) {
      return;
    }

    final store = _store;
    final uid = store.expectedUid;

    if (uid == null || uid.isEmpty) return;

    setState(() {
      _openingNotificationId = notification.id;
    });

    try {
      if (notification.isUnread) {
        await store.markAsRead(notification.id);

        if (!mounted ||
            !identical(widget.store, store) ||
            store.expectedUid != uid) {
          return;
        }

        final markedAsRead = store.notifications.any(
              (item) =>
          item.id == notification.id && item.isRead,
        );

        if (!markedAsRead) {
          _showMessage(
            store.errorMessage ??
                'Unable to mark notification as read.',
          );
          return;
        }
      }

      if (!mounted ||
          !identical(widget.store, store) ||
          store.expectedUid != uid) {
        return;
      }

      final reportId = notification.reportId;

      if (notification.hasReport &&
          reportId != null &&
          reportId.trim().isNotEmpty) {
        await widget.onOpenReport(
          context,
          reportId,
          uid,
        );
      }
    } catch (_) {
      if (mounted && store.expectedUid == uid) {
        _showMessage(
          'Unable to open notification. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _openingNotificationId = null;
        });
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  IconData _notificationIcon(
      EcoFixNotification notification,
      ) {
    if (notification.isWelcome) {
      return Icons.waving_hand_outlined;
    }

    if (notification.isReportSubmitted) {
      return Icons.assignment_turned_in_outlined;
    }

    if (notification.isPhotoUploaded) {
      return Icons.photo_camera_outlined;
    }

    if (notification.isStatusUpdated) {
      return Icons.update_outlined;
    }

    return Icons.notifications_outlined;
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '';

    final localDate = date.toLocal();

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final day = localDate.day;
    final month = months[localDate.month - 1];
    final year = localDate.year;

    final hour =
    localDate.hour.toString().padLeft(2, '0');

    final minute =
    localDate.minute.toString().padLeft(2, '0');

    return '$day $month $year, $hour:$minute';
  }

  Widget _buildHeader() {
    final unreadCount = _store.unreadCount;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Your notifications',
              style: TextStyle(
                color: ecoDark,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: unreadBackground,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$unreadCount unread',
              style: const TextStyle(
                color: ecoGreen,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationCard(
      EcoFixNotification notification,
      ) {
    final isUnread = notification.isUnread;

    final isOpening =
        _openingNotificationId == notification.id;

    final dateText = _formatDate(notification.createdAt);

    final canOpen =
        _openingNotificationId == null &&
            !_store.isMarkingAllAsRead &&
            !_store.isLoading;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: isUnread
            ? unreadBackground
            : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(17),
          side: BorderSide(
            color: isUnread
                ? const Color(0xFFC8E3CF)
                : borderColor,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: canOpen
              ? () => _openNotification(notification)
              : null,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD9EDDF),
                    borderRadius:
                    BorderRadius.circular(23),
                  ),
                  child: Icon(
                    _notificationIcon(notification),
                    color: ecoGreen,
                    size: 24,
                  ),
                ),

                const SizedBox(width: 13),

                Expanded(
                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,
                    children: [
                      Text(
                        notification.title,
                        style: TextStyle(
                          color: ecoDark,
                          fontSize: 15,
                          fontWeight: isUnread
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),

                      const SizedBox(height: 6),

                      Text(
                        notification.message,
                        style: const TextStyle(
                          color: Colors.black87,
                          fontSize: 13,
                          height: 1.5,
                        ),
                      ),

                      if (dateText.isNotEmpty) ...[
                        const SizedBox(height: 9),

                        Text(
                          dateText,
                          style: const TextStyle(
                            color: Colors.black54,
                            fontSize: 11,
                          ),
                        ),
                      ],

                      if (notification.hasReport) ...[
                        const SizedBox(height: 8),

                        const Text(
                          'View report details',
                          style: TextStyle(
                            color: ecoGreen,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                if (isOpening)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: ecoGreen,
                    ),
                  )
                else if (isUnread)
                  Container(
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: const BoxDecoration(
                      color: ecoGreen,
                      shape: BoxShape.circle,
                    ),
                  )
                else if (notification.hasReport)
                    const Icon(
                      Icons.chevron_right,
                      color: Colors.black38,
                      size: 20,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 70,
        horizontal: 20,
      ),
      child: Column(
        children: [
          Container(
            width: 85,
            height: 85,
            decoration: const BoxDecoration(
              color: unreadBackground,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.notifications_none_rounded,
              size: 42,
              color: ecoGreen,
            ),
          ),

          const SizedBox(height: 20),

          const Text(
            'No notifications yet',
            style: TextStyle(
              color: ecoDark,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 8),

          const Text(
            'Report confirmations and status updates '
                'will appear here.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.black54,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.error_outline,
            color: Colors.redAccent,
            size: 32,
          ),

          const SizedBox(height: 10),

          const Text(
            'Unable to complete request',
            style: TextStyle(
              color: ecoDark,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),

          const SizedBox(height: 8),

          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black54,
              fontSize: 13,
            ),
          ),

          const SizedBox(height: 12),

          OutlinedButton.icon(
            onPressed: _store.isLoading
                ? null
                : _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
            style: OutlinedButton.styleFrom(
              foregroundColor: ecoGreen,
              side: const BorderSide(
                color: ecoGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadMore() {
    if (_store.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(
          child: CircularProgressIndicator(
            color: ecoGreen,
          ),
        ),
      );
    }

    if (_store.hasMore) {
      return Padding(
        padding: const EdgeInsets.only(
          top: 4,
          bottom: 16,
        ),
        child: OutlinedButton.icon(
          onPressed: _store.canLoadMore &&
              _openingNotificationId == null &&
              !_store.isMarkingAllAsRead
              ? () async {
            await _store.loadMore();
          }
              : null,
          icon: const Icon(Icons.expand_more),
          label: const Text('Load more'),
          style: OutlinedButton.styleFrom(
            foregroundColor: ecoGreen,
            side: const BorderSide(
              color: ecoGreen,
            ),
            padding: const EdgeInsets.symmetric(
              vertical: 13,
            ),
          ),
        ),
      );
    }

    if (_store.notifications.isNotEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 15),
        child: Text(
          "You're all caught up",
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.black45,
            fontSize: 12,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildBody() {
    if (!_store.hasUser) {
      return const Center(
        child: Text(
          'Please sign in to view your notifications.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.black54,
          ),
        ),
      );
    }

    if (_store.isLoading &&
        _store.notifications.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(
          color: ecoGreen,
        ),
      );
    }

    final errorMessage = _store.errorMessage;

    return RefreshIndicator(
      color: ecoGreen,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          16,
          20,
          16,
          24,
        ),
        children: [
          _buildHeader(),

          if (errorMessage != null &&
              errorMessage.isNotEmpty)
            _buildErrorState(errorMessage),

          if (_store.notifications.isEmpty &&
              errorMessage == null)
            _buildEmptyState(),

          ..._store.notifications.map(
            _buildNotificationCard,
          ),

          _buildLoadMore(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _store,
      builder: (context, child) {
        final canMarkAll =
            _store.hasUser &&
                _store.unreadCount > 0 &&
                !_store.isLoading &&
                !_store.isLoadingMore &&
                !_store.isMarkingAllAsRead &&
                _openingNotificationId == null;

        return Scaffold(
          backgroundColor: ecoBackground,

          appBar: AppBar(
            backgroundColor: Colors.white,
            foregroundColor: ecoDark,
            surfaceTintColor: Colors.transparent,
            elevation: 0,

            title: const Text(
              'Notifications',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),

            actions: [
              if (_store.isMarkingAllAsRead)
                const Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20,
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ecoGreen,
                      ),
                    ),
                  ),
                )
              else
                TextButton(
                  onPressed: canMarkAll
                      ? _markAllAsRead
                      : null,
                  style: TextButton.styleFrom(
                    foregroundColor: ecoGreen,
                  ),
                  child: const Text(
                    'Mark all as read',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),

              const SizedBox(width: 5),
            ],
          ),

          body: SafeArea(
            child: _buildBody(),
          ),
        );
      },
    );
  }
}

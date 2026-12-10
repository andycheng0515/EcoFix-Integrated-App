
import 'package:flutter/foundation.dart';

import '../models/ecofix_notification.dart';
import '../services/notification_service.dart';

// ============================================
// EcoFix Notification Store
// Shared notification state management
// ============================================

class NotificationStore extends ChangeNotifier {
  String? _expectedUid;

  List<EcoFixNotification> _notifications = [];

  int _unreadCount = 0;

  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isMarkingAllAsRead = false;

  bool _hasMore = false;

  String? _nextCursor;

  String? _errorMessage;
  String? _unreadCountError;

  int _generation = 0;

  final Set<String> _updatingNotificationIds = {};

  // ==========================================
  // Getters
  // ==========================================

  String? get expectedUid => _expectedUid;

  List<EcoFixNotification> get notifications =>
      List<EcoFixNotification>.unmodifiable(
        _notifications,
      );

  int get unreadCount => _unreadCount;

  bool get isLoading => _isLoading;

  bool get isLoadingMore => _isLoadingMore;

  bool get isMarkingAllAsRead =>
      _isMarkingAllAsRead;

  bool get hasMore => _hasMore;

  bool get hasUser =>
      _expectedUid != null;

  bool get isEmpty =>
      _notifications.isEmpty;

  String? get errorMessage => _errorMessage;

  String? get unreadCountError =>
      _unreadCountError;

  bool get canLoadMore =>
      _hasMore &&
          !_isLoading &&
          !_isLoadingMore;

  bool isUpdating(String notificationId) {
    return _updatingNotificationIds.contains(
      notificationId,
    );
  }

  // ==========================================
  // Account Session Protection
  // ==========================================

  void setUser(String? uid) {
    final normalizedUid = uid?.trim();

    final newUid =
    normalizedUid == null ||
        normalizedUid.isEmpty
        ? null
        : normalizedUid;

    if (_expectedUid == newUid) {
      return;
    }

    // Invalidate requests belonging to the old account.
    _generation++;

    _expectedUid = newUid;

    // Clear previous account's notification data.
    _notifications = [];

    _unreadCount = 0;

    _isLoading = false;
    _isLoadingMore = false;
    _isMarkingAllAsRead = false;

    _hasMore = false;
    _nextCursor = null;

    _errorMessage = null;
    _unreadCountError = null;

    _updatingNotificationIds.clear();

    notifyListeners();
  }

  bool _isCurrent(
      String uid,
      int generation,
      ) {
    return _expectedUid == uid &&
        _generation == generation;
  }

  String? _currentUid() {
    return _expectedUid;
  }

  String _errorText(Object error) {
    return error
        .toString()
        .replaceFirst('Exception: ', '');
  }

  // ==========================================
  // Refresh Notification List
  // ==========================================

  Future<void> refresh() async {
    final uid = _currentUid();

    if (uid == null) {
      _errorMessage =
      'Please sign in to view notifications.';
      notifyListeners();
      return;
    }

    final generation = ++_generation;

    _isLoading = true;
    _isLoadingMore = false;

    _errorMessage = null;
    _unreadCountError = null;

    notifyListeners();

    try {
      final page =
      await NotificationService.getNotifications(
        expectedUid: uid,
        limit: NotificationService.pageSize,
      );

      if (!_isCurrent(uid, generation)) {
        return;
      }

      _notifications = List.from(
        page.notifications,
      );

      _unreadCount = page.unreadCount;

      _hasMore = page.hasMore;

      _nextCursor = page.nextCursor;

    } catch (error) {
      if (_isCurrent(uid, generation)) {
        _errorMessage = _errorText(error);
      }
    } finally {
      if (_isCurrent(uid, generation)) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  // ==========================================
  // Load More Notifications
  // ==========================================

  Future<void> loadMore() async {
    final uid = _currentUid();

    if (uid == null ||
        !_hasMore ||
        _isLoading ||
        _isLoadingMore ||
        _nextCursor == null) {
      return;
    }

    final generation = _generation;
    final cursor = _nextCursor!;

    _isLoadingMore = true;
    _errorMessage = null;

    notifyListeners();

    try {
      final page =
      await NotificationService.getNotifications(
        expectedUid: uid,
        cursor: cursor,
        limit: NotificationService.pageSize,
      );

      if (!_isCurrent(uid, generation)) {
        return;
      }

      // Prevent duplicate notifications across pages.
      final existingIds = _notifications
          .map((item) => item.id)
          .toSet();

      final merged = List<EcoFixNotification>.from(
        _notifications,
      );

      for (final notification in page.notifications) {
        if (existingIds.add(notification.id)) {
          merged.add(notification);
        }
      }

      _notifications = merged;

      _unreadCount = page.unreadCount;

      _hasMore = page.hasMore;

      _nextCursor = page.nextCursor;

    } catch (error) {
      if (_isCurrent(uid, generation)) {
        _errorMessage = _errorText(error);
      }
    } finally {
      if (_isCurrent(uid, generation)) {
        _isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  // ==========================================
  // Refresh Unread Count Only
  // ==========================================

  Future<void> refreshUnreadCount() async {
    final uid = _currentUid();

    if (uid == null) {
      return;
    }

    final generation = _generation;

    _unreadCountError = null;

    try {
      final count =
      await NotificationService.getUnreadCount(
        expectedUid: uid,
      );

      if (!_isCurrent(uid, generation)) {
        return;
      }

      _unreadCount = count;

    } catch (error) {
      if (_isCurrent(uid, generation)) {
        _unreadCountError = _errorText(error);
      }
    }

    if (_isCurrent(uid, generation)) {
      notifyListeners();
    }
  }

  // ==========================================
  // Convert Notification into Read State
  // ==========================================

  EcoFixNotification _asRead(
      EcoFixNotification notification,
      ) {
    return EcoFixNotification(
      id: notification.id,
      type: notification.type,
      title: notification.title,
      message: notification.message,
      reportId: notification.reportId,
      isRead: true,
      createdAt: notification.createdAt,
      readAt: notification.readAt ??
          DateTime.now().toUtc(),
    );
  }

  // ==========================================
  // Mark One Notification as Read
  // ==========================================

  Future<bool> markAsRead(
      String notificationId,
      ) async {
    final uid = _currentUid();

    if (uid == null ||
        notificationId.trim().isEmpty ||
        _updatingNotificationIds.contains(
          notificationId,
        )) {
      return false;
    }

    final generation = _generation;

    _updatingNotificationIds.add(
      notificationId,
    );

    _errorMessage = null;

    notifyListeners();

    try {
      final changed =
      await NotificationService.markAsRead(
        notificationId,
        expectedUid: uid,
      );

      if (!_isCurrent(uid, generation)) {
        return false;
      }

      final index = _notifications.indexWhere(
            (item) => item.id == notificationId,
      );

      bool wasUnread = false;

      if (index != -1) {
        final notification = _notifications[index];

        wasUnread = notification.isUnread;

        _notifications[index] = _asRead(
          notification,
        );
      }

      if (wasUnread && _unreadCount > 0) {
        _unreadCount--;
      }

      // Synchronise with the server if it was
      // already marked as read previously.
      if (!changed) {
        await refreshUnreadCount();
      }

      return true;

    } catch (error) {
      if (_isCurrent(uid, generation)) {
        _errorMessage = _errorText(error);
      }

      return false;

    } finally {
      if (_isCurrent(uid, generation)) {
        _updatingNotificationIds.remove(
          notificationId,
        );

        notifyListeners();
      }
    }
  }

  // ==========================================
  // Mark All Notifications as Read
  // ==========================================

  Future<bool> markAllAsRead() async {
    final uid = _currentUid();

    if (uid == null || _isMarkingAllAsRead) {
      return false;
    }

    final generation = _generation;

    _isMarkingAllAsRead = true;
    _errorMessage = null;

    notifyListeners();

    try {
      final result =
      await NotificationService.markAllAsRead(
        expectedUid: uid,
      );

      if (!_isCurrent(uid, generation)) {
        return false;
      }

      if (!result.complete) {
        _isMarkingAllAsRead = false;
        notifyListeners();

        // Reload the first page to synchronise
        // the notification list with the server.
        await refresh();

        return true;
      }

      final readAt = DateTime.now().toUtc();

      _notifications = _notifications.map(
            (notification) {
          return EcoFixNotification(
            id: notification.id,
            type: notification.type,
            title: notification.title,
            message: notification.message,
            reportId: notification.reportId,
            isRead: true,
            createdAt: notification.createdAt,
            readAt: notification.readAt ?? readAt,
          );
        },
      ).toList();

      _unreadCount = result.unreadCount;

      _errorMessage = null;

      return true;

    } catch (error) {
      if (_isCurrent(uid, generation)) {
        _errorMessage = _errorText(error);
      }

      return false;

    } finally {
      if (_isCurrent(uid, generation)) {
        _isMarkingAllAsRead = false;
        notifyListeners();
      }
    }
  }

  // ==========================================
  // Clear Errors
  // ==========================================

  void clearError() {
    _errorMessage = null;
    _unreadCountError = null;

    notifyListeners();
  }

  // ==========================================
  // Reset Notification State
  // ==========================================

  void reset() {
    setUser(null);
  }
}

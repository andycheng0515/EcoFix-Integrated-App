import '../config/api_config.dart';
import '../models/ecofix_notification.dart';
import 'api_service.dart';

// ============================================
// EcoFix Notification Service
// ============================================

class NotificationService {
  NotificationService._();

  // Number of notifications retrieved per page.
  static const int pageSize = 10;

  // ==========================================
  // Response Validation
  // ==========================================

  static Never _invalidResponse() {
    throw const ApiException(
      'Invalid notification response from the server.',
      kind: ApiFailureKind.invalidResponse,
    );
  }

  static void _requireSuccess(
      Map<String, dynamic> response,
      ) {
    if (response['success'] != true) {
      _invalidResponse();
    }
  }

  static int _readCount(dynamic value) {
    if (value is! int || value < 0) {
      _invalidResponse();
    }

    return value;
  }

  // ==========================================
  // GET: Notification List
  // ==========================================

  static Future<NotificationPage> getNotifications({
    required String expectedUid,
    String? cursor,
    int limit = pageSize,
  }) async {
    final response = await ApiService.get(
      ApiConfig.notificationList(
        limit: limit,
        cursor: cursor,
      ),
      expectedUid: expectedUid,
    );

    _requireSuccess(response);

    final rawNotifications =
    response['notifications'];

    final hasMore =
    response['hasMore'];

    final nextCursor =
    response['nextCursor'];

    if (rawNotifications is! List ||
        hasMore is! bool ||
        (nextCursor != null &&
            nextCursor is! String)) {
      _invalidResponse();
    }

    if (hasMore &&
        (nextCursor == null ||
            nextCursor.toString().isEmpty ||
            nextCursor == cursor)) {
      _invalidResponse();
    }

    final notifications =
    <EcoFixNotification>[];

    final notificationIds = <String>{};

    try {
      for (final item in rawNotifications) {
        if (item is! Map<String, dynamic>) {
          _invalidResponse();
        }

        final notification =
        EcoFixNotification.fromJson(item);

        // Reject duplicate IDs in the same page.
        if (!notificationIds.add(
          notification.id,
        )) {
          _invalidResponse();
        }

        notifications.add(notification);
      }
    } on FormatException {
      _invalidResponse();
    }

    final count = _readCount(
      response['count'],
    );

    if (count != notifications.length) {
      _invalidResponse();
    }

    return NotificationPage(
      notifications: List.unmodifiable(
        notifications,
      ),

      unreadCount: _readCount(
        response['unreadCount'],
      ),

      hasMore: hasMore,

      nextCursor: nextCursor as String?,
    );
  }

  // ==========================================
  // GET: Unread Notification Count
  // ==========================================

  static Future<int> getUnreadCount({
    required String expectedUid,
  }) async {
    final response = await ApiService.get(
      ApiConfig.notificationUnreadCount,
      expectedUid: expectedUid,
    );

    _requireSuccess(response);

    return _readCount(
      response['unreadCount'],
    );
  }

  // ==========================================
  // PATCH: Mark One Notification as Read
  // ==========================================

  static Future<bool> markAsRead(
      String notificationId, {
        required String expectedUid,
      }) async {
    if (notificationId.trim().isEmpty) {
      throw const ApiException(
        'Invalid notification ID.',
        kind: ApiFailureKind.validation,
        outcome: ApiRequestOutcome.notSent,
      );
    }

    final response = await ApiService.patch(
      ApiConfig.notificationRead(
        notificationId,
      ),

      <String, dynamic>{},

      expectedUid: expectedUid,
    );

    _requireSuccess(response);

    final changed = response['changed'];

    if (response['notificationId'] !=
        notificationId ||
        response['isRead'] != true ||
        changed is! bool) {
      _invalidResponse();
    }

    // True: notification was newly marked as read.
    // False: notification was already read.
    return changed;
  }

  // ==========================================
  // PATCH: Mark All Notifications as Read
  // ==========================================

  static Future<NotificationReadAllResult>
  markAllAsRead({
    required String expectedUid,
  }) async {
    final response = await ApiService.patch(
      ApiConfig.notificationReadAll,

      <String, dynamic>{},

      expectedUid: expectedUid,
    );

    _requireSuccess(response);

    final complete = response['complete'];

    if (complete is! bool) {
      _invalidResponse();
    }

    return NotificationReadAllResult(
      updatedCount: _readCount(
        response['updatedCount'],
      ),

      unreadCount: _readCount(
        response['unreadCount'],
      ),

      complete: complete,
    );
  }
}
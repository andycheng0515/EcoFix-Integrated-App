// ============================================
// EcoFix Notification Model
// ============================================

class EcoFixNotification {
  const EcoFixNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.reportId,
    required this.isRead,
    required this.createdAt,
    required this.readAt,
  });

  final String id;
  final String type;
  final String title;
  final String message;

  final String? reportId;

  final bool isRead;

  final DateTime? createdAt;
  final DateTime? readAt;

  // ==========================================
  // Notification Type Helpers
  // ==========================================

  bool get isUnread => !isRead;

  bool get hasReport =>
      reportId != null &&
          reportId!.trim().isNotEmpty;

  bool get isWelcome =>
      type == 'welcome';

  bool get isReportSubmitted =>
      type == 'report_submitted';

  bool get isPhotoUploaded =>
      type == 'photo_uploaded';

  bool get isStatusUpdated =>
      type == 'status_updated';

  // ==========================================
  // JSON Validation
  // ==========================================

  static String _requiredString(
      Map<String, dynamic> json,
      String key,
      ) {
    final value = json[key];

    if (value is! String ||
        value.trim().isEmpty) {
      throw FormatException(
        'Invalid notification field: $key',
      );
    }

    return value;
  }

  static String? _optionalString(
      dynamic value,
      ) {
    if (value == null) return null;

    if (value is! String) {
      throw const FormatException(
        'Invalid notification text field.',
      );
    }

    final text = value.trim();

    return text.isEmpty ? null : text;
  }

  static DateTime? _parseDate(
      dynamic value,
      ) {
    if (value == null) return null;

    if (value is! String) {
      throw const FormatException(
        'Invalid notification date.',
      );
    }

    final date = DateTime.tryParse(value);

    if (date == null) {
      throw const FormatException(
        'Invalid notification date.',
      );
    }

    return date;
  }

  // ==========================================
  // Convert Backend JSON into Notification
  // ==========================================

  factory EcoFixNotification.fromJson(
      Map<String, dynamic> json,
      ) {
    final readValue = json['isRead'];

    if (readValue is! bool) {
      throw const FormatException(
        'Invalid notification read status.',
      );
    }

    return EcoFixNotification(
      id: _requiredString(json, 'id'),

      type: _requiredString(json, 'type'),

      title: _requiredString(json, 'title'),

      message: _requiredString(json, 'message'),

      reportId: _optionalString(
        json['reportId'],
      ),

      isRead: readValue,

      createdAt: _parseDate(
        json['createdAt'],
      ),

      readAt: _parseDate(
        json['readAt'],
      ),
    );
  }
}

// ============================================
// Notification Pagination Model
// ============================================

class NotificationPage {
  const NotificationPage({
    required this.notifications,
    required this.unreadCount,
    required this.hasMore,
    required this.nextCursor,
  });

  final List<EcoFixNotification> notifications;

  final int unreadCount;

  final bool hasMore;

  final String? nextCursor;
}

// ============================================
// Mark All Notifications as Read Result
// ============================================

class NotificationReadAllResult {
  const NotificationReadAllResult({
    required this.updatedCount,
    required this.unreadCount,
    required this.complete,
  });

  final int updatedCount;

  final int unreadCount;

  final bool complete;
}
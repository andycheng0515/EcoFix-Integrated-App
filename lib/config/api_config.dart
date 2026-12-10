class ApiConfig {
  ApiConfig._();

  static const String baseUrl =
      'https://ecofix-backend.onrender.com';

  static const Duration requestTimeout =
  Duration(seconds: 90);

  // ==========================================
  // Public Endpoints
  // ==========================================

  static const String health = '/api/health';

  static const String facilities = '/api/facilities';

  // ==========================================
  // Authentication and Profile Endpoints
  // ==========================================

  static const String createProfile =
      '/api/auth/profile';

  static const String currentUser =
      '/api/auth/me';

  static const String updateProfile =
      '/api/auth/profile';

  static const String profileImage =
      '/api/auth/profile/image';

  // ==========================================
  // Report Endpoints
  // ==========================================

  static const String reports =
      '/api/reports';

  static const String myReports =
      '/api/reports/my';

  static const String dashboardStats =
      '/api/dashboard/stats';

  static String reportDetails(String reportId) {
    return '/api/reports/$reportId';
  }

  static String reportImage(String reportId) {
    return '/api/reports/$reportId/image';
  }

  // ==========================================
  // Notification Endpoints
  // NEW: Cloud Notification Integration
  // ==========================================

  static const String notifications =
      '/api/notifications';

  static const String notificationUnreadCount =
      '/api/notifications/unread-count';

  static const String notificationReadAll =
      '/api/notifications/read-all';

  // Retrieve notifications with pagination.
  static String notificationList({
    int limit = 10,
    String? cursor,
  }) {
    return Uri(
      path: notifications,
      queryParameters: {
        'limit': limit.toString(),
        if (cursor != null && cursor.isNotEmpty)
          'cursor': cursor,
      },
    ).toString();
  }

  // Mark an individual notification as read.
  static String notificationRead(
      String notificationId,
      ) {
    final encodedId =
    Uri.encodeComponent(notificationId);

    return '$notifications/$encodedId/read';
  }

  // ==========================================
  // Build API URI
  // ==========================================

  static Uri uri(String endpoint) {
    return Uri.parse('$baseUrl$endpoint');
  }
}
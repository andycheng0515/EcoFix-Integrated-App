class DashboardStatistics {
  const DashboardStatistics({
    required this.totalReports,
    required this.pending,
    required this.inProgress,
    required this.resolved,
  });

  final int totalReports;
  final int pending;
  final int inProgress;
  final int resolved;

  factory DashboardStatistics.fromJson(
      Map<String, dynamic> json,
      ) {
    return DashboardStatistics(
      totalReports: _readCount(json, 'totalReports'),
      pending: _readCount(json, 'pending'),
      inProgress: _readCount(json, 'inProgress'),
      resolved: _readCount(json, 'resolved'),
    );
  }

  static int _readCount(
      Map<String, dynamic> json,
      String key,
      ) {
    final value = json[key];

    if (value is! int || value < 0) {
      throw FormatException(
        'Invalid dashboard statistic: $key',
      );
    }

    return value;
  }
}
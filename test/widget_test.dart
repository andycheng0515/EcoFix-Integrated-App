import 'package:flutter_test/flutter_test.dart';
import 'package:ecofix_app/models/ecofix_report.dart';
import 'package:ecofix_app/models/dashboard_statistics.dart';

void main() {
  group('EcoFix Report Model Tests', () {
    test('Report data can be converted to SQLite format', () {
      final report = EcoFixReport(
        id: 'TEST_REPORT_001',
        category: 'Blocked Drain',
        description: 'Test report for a blocked drain.',
        status: 'Pending',
        createdAt: DateTime.utc(2026, 12, 6),
        latitude: 2.287,
        longitude: 111.827,
        imageUrl: '/api/reports/TEST_REPORT_001/image',
        isDemo: false,
      );

      final data = report.toMap();

      expect(data['id'], 'TEST_REPORT_001');
      expect(data['category'], 'Blocked Drain');
      expect(data['status'], 'Pending');
      expect(data['latitude'], 2.287);
      expect(data['longitude'], 111.827);
      expect(data['is_demo'], 0);
      expect(
        data['image_url'],
        '/api/reports/TEST_REPORT_001/image',
      );
    });

    test('Report data can be restored from SQLite format', () {
      final report = EcoFixReport.fromMap({
        'id': 'TEST_REPORT_002',
        'category': 'Illegal Dumping',
        'description': 'Test report for illegal dumping.',
        'status': 'In Progress',
        'created_at': '2026-12-06T08:00:00.000Z',
        'latitude': 2.287,
        'longitude': 111.827,
        'image_path': null,
        'image_url': null,
        'is_demo': 0,
      });

      expect(report.id, 'TEST_REPORT_002');
      expect(report.category, 'Illegal Dumping');
      expect(report.status, 'In Progress');
      expect(report.isDemo, false);
      expect(report.imageUrl, isNull);
    });
  });

  group('EcoFix Dashboard Statistics Tests', () {
    test('Dashboard statistics are parsed correctly', () {
      final statistics = DashboardStatistics.fromJson({
        'totalReports': 6,
        'pending': 3,
        'inProgress': 2,
        'resolved': 1,
      });

      expect(statistics.totalReports, 6);
      expect(statistics.pending, 3);
      expect(statistics.inProgress, 2);
      expect(statistics.resolved, 1);
    });

    test('Dashboard supports zero reports', () {
      final statistics = DashboardStatistics.fromJson({
        'totalReports': 0,
        'pending': 0,
        'inProgress': 0,
        'resolved': 0,
      });

      expect(statistics.totalReports, 0);
      expect(statistics.pending, 0);
      expect(statistics.inProgress, 0);
      expect(statistics.resolved, 0);
    });
  });
}
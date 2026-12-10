import 'dart:io';

import 'package:ecofix_app/models/ecofix_report.dart';
import 'package:ecofix_app/models/dashboard_statistics.dart';

int passed = 0;
int failed = 0;

// Compare actual and expected values.
void checkEqual(Object? actual, Object? expected) {
  if (actual != expected) {
    throw StateError(
      'Expected: $expected, Actual: $actual',
    );
  }
}

// Execute an individual model test.
void runCheck(String name, void Function() action) {
  try {
    action();

    passed++;

    stdout.writeln('[PASS] $name');
  } catch (error) {
    failed++;

    stdout.writeln('[FAIL] $name');
    stdout.writeln('       $error');
  }
}

void main() {
  stdout.writeln('================================');
  stdout.writeln('EcoFix Dart Model Testing');
  stdout.writeln('================================');

  // Test 1: Report to SQLite format.
  runCheck('Report to SQLite format', () {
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

    checkEqual(data['id'], 'TEST_REPORT_001');
    checkEqual(data['category'], 'Blocked Drain');
    checkEqual(data['status'], 'Pending');
    checkEqual(data['latitude'], 2.287);
    checkEqual(data['longitude'], 111.827);
    checkEqual(data['is_demo'], 0);

    checkEqual(
      data['image_url'],
      '/api/reports/TEST_REPORT_001/image',
    );
  });

  // Test 2: Restore report from SQLite format.
  runCheck('Restore report from SQLite format', () {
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

    checkEqual(report.id, 'TEST_REPORT_002');
    checkEqual(report.category, 'Illegal Dumping');
    checkEqual(report.status, 'In Progress');
    checkEqual(report.isDemo, false);
    checkEqual(report.imageUrl, null);
  });

  // Test 3: Dashboard statistics.
  runCheck('Parse dashboard statistics', () {
    final statistics = DashboardStatistics.fromJson({
      'totalReports': 6,
      'pending': 3,
      'inProgress': 2,
      'resolved': 1,
    });

    checkEqual(statistics.totalReports, 6);
    checkEqual(statistics.pending, 3);
    checkEqual(statistics.inProgress, 2);
    checkEqual(statistics.resolved, 1);
  });

  // Test 4: Dashboard with zero reports.
  runCheck('Dashboard with zero reports', () {
    final statistics = DashboardStatistics.fromJson({
      'totalReports': 0,
      'pending': 0,
      'inProgress': 0,
      'resolved': 0,
    });

    checkEqual(statistics.totalReports, 0);
    checkEqual(statistics.pending, 0);
    checkEqual(statistics.inProgress, 0);
    checkEqual(statistics.resolved, 0);
  });

  // Final test summary.
  stdout.writeln('================================');
  stdout.writeln('Total tests: ${passed + failed}');
  stdout.writeln('Passed: $passed');
  stdout.writeln('Failed: $failed');
  stdout.writeln('================================');

  if (failed == 0) {
    stdout.writeln('All model checks passed!');
  } else {
    stdout.writeln('Some model checks failed.');

    exitCode = 1;
  }
}
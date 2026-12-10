import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/ecofix_report.dart';
import '../services/api_service.dart';
import '../services/report_detail_service.dart';
import '../services/report_photo_cache.dart';
import '../widgets/report_ui.dart';

// Report details and their source.
class _ReportView {
  const _ReportView({
    required this.report,
    required this.isCached,
  });

  final EcoFixReport report;
  final bool isCached;
}

class ReportDetailsScreen extends StatefulWidget {
  const ReportDetailsScreen({
    super.key,
    required this.report,
  });

  final EcoFixReport report;

  @override
  State<ReportDetailsScreen> createState() =>
      _ReportDetailsScreenState();
}

class _ReportDetailsScreenState
    extends State<ReportDetailsScreen> {
  late Future<_ReportView> _reportFuture;
  late final String? _uid;
  late EcoFixReport _lastKnownReport;

  int _imageRevision = 0;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();

    _uid = FirebaseAuth.instance.currentUser?.uid;
    _lastKnownReport = widget.report;
    _reportFuture = _loadReport();
  }

  bool get _sameUser =>
      _uid != null &&
          FirebaseAuth.instance.currentUser?.uid == _uid;

  // Retrieve current cloud details.
  // Fall back to available data on network failure.
  Future<_ReportView> _loadReport() async {
    final uid = _uid;
    final request = ++_requestId;

    if (uid == null || !_sameUser) {
      throw const ApiException(
        'Please log in again.',
        statusCode: 401,
      );
    }

    try {
      final report = await ReportDetailService.getReport(
        widget.report.id,
        expectedUid: uid,
        localImagePath: _lastKnownReport.imagePath,
      );

      if (!_sameUser) {
        throw const ApiException(
          'Please log in again.',
          statusCode: 401,
        );
      }

      if (mounted && request == _requestId) {
        _lastKnownReport = report;
      }

      return _ReportView(
        report: report,
        isCached: false,
      );
    } catch (error) {
      if (!_sameUser) {
        throw const ApiException(
          'Please log in again.',
          statusCode: 401,
        );
      }

      // Never use cached details to bypass
      // explicit permission or ownership errors.
      if (!ReportPhotoCache.canUseCachedData(error)) {
        rethrow;
      }

      return _ReportView(
        report: _lastKnownReport,
        isCached: true,
      );
    }
  }

  // Refresh report details and image.
  Future<void> _refresh() async {
    if (!mounted || !_sameUser) return;

    final future = _loadReport();

    setState(() {
      _imageRevision++;
      _reportFuture = future;
    });

    try {
      await future;
    } catch (_) {
      // FutureBuilder displays the error.
    }
  }

  // Check whether a progress stage is reached.
  bool _isReached(String step, String currentStatus) {
    const statusOrder = [
      'Pending',
      'In Progress',
      'Resolved',
    ];

    final stepIndex = statusOrder.indexOf(step);
    final currentIndex = statusOrder.indexOf(currentStatus);

    return stepIndex >= 0 &&
        currentIndex >= 0 &&
        stepIndex <= currentIndex;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ReportView>(
      future: _reportFuture,
      builder: (context, snapshot) {
        final loading =
            snapshot.connectionState != ConnectionState.done;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Report details'),
            backgroundColor: Colors.white,
            actions: [
              IconButton(
                tooltip: 'Refresh report',
                onPressed: loading || !_sameUser
                    ? null
                    : _refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                const SectionHeading(
                  'Report details',
                  subtitle: 'Your community issue submission',
                ),
                const SizedBox(height: 18),

                if (!_sameUser)
                  const Padding(
                    padding: EdgeInsets.all(25),
                    child: Center(
                      child: Text('Please log in again.'),
                    ),
                  )
                else if (loading)
                  const Padding(
                    padding: EdgeInsets.all(35),
                    child: Column(
                      children: [
                        CircularProgressIndicator(
                          color: ecoGreen,
                        ),
                        SizedBox(height: 14),
                        Text(
                          'Checking cloud report details...',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else if (snapshot.hasError)
                    _buildError(snapshot.error)
                  else if (snapshot.hasData)
                      ..._buildReport(snapshot.data!)
                    else
                      _buildError(null),
              ],
            ),
          ),
        );
      },
    );
  }

  // Show whether the report is online or cached.
  Widget _buildSourceBanner(bool isCached) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: isCached
            ? const Color(0xFFFFF1CC)
            : const Color(0xFFE6F1E9),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          Icon(
            isCached
                ? Icons.cloud_off_outlined
                : Icons.cloud_done_outlined,
            color: isCached
                ? const Color(0xFF8F5A00)
                : ecoGreen,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              isCached
                  ? 'Showing cached report details. '
                  'The information may be out of date.'
                  : 'Report details retrieved from '
                  'the EcoFix cloud backend.',
              style: const TextStyle(
                fontSize: 12,
                color: ecoDark,
              ),
            ),
          ),
          if (isCached)
            TextButton(
              onPressed: _refresh,
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }

  // Build cloud or cached report information.
  List<Widget> _buildReport(_ReportView view) {
    final report = view.report;
    final latitude = report.latitude;
    final longitude = report.longitude;

    // Use the custom issue name as the report title.
    final displayName = report.displayCategory;

    final hasCustomName =
        report.isOtherIssue &&
            (report.customCategory?.trim().isNotEmpty ?? false);

    return [
      _buildSourceBanner(view.isCached),
      const SizedBox(height: 16),

      // Main report information.
      Container(
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(17),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Community issue name and status.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    displayName,
                    style: const TextStyle(
                      fontSize: 19,
                      color: ecoDark,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                StatusBadge(
                  status: report.status,
                ),
              ],
            ),

            // Show the official category separately
            // when a custom issue name is available.
            if (hasCustomName) ...[
              const SizedBox(height: 10),
              _InfoRow(
                icon: categoryIcon(report.category),
                title: 'Category',
                value: report.category,
              ),
            ],

            const SizedBox(height: 9),

            const Text(
              'Report ID',
              style: TextStyle(
                fontSize: 11,
                color: Colors.black54,
              ),
            ),
            const SizedBox(height: 3),
            SelectableText(
              report.id,
              style: const TextStyle(
                fontSize: 12,
                color: ecoDark,
              ),
            ),
            const SizedBox(height: 18),

            // Report photo.
            const Text(
              'Report photo',
              style: TextStyle(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: ReportThumbnail(
                key: ValueKey(
                  '${report.id}:$_imageRevision',
                ),
                report: report,
                size: 210,
                showImageStatus: true,

                // When cloud details cannot be
                // retrieved, use local photo data.
                allowCloudRequest: !view.isCached,
              ),
            ),

            if (report.imageUrl != null) ...[
              const SizedBox(height: 8),
              Center(
                child: Text(
                  view.isCached
                      ? 'Offline photo access'
                      : 'Protected cloud photo',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.black54,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 18),

            // Description.
            const Text(
              'Description',
              style: TextStyle(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              report.description,
              style: const TextStyle(height: 1.5),
            ),
            const Divider(height: 28),

            // Submission date.
            _InfoRow(
              icon: Icons.calendar_today_outlined,
              title: 'Submitted',
              value: shortDate(report.createdAt),
            ),
            const SizedBox(height: 13),

            // Report coordinates.
            _InfoRow(
              icon: Icons.location_on_outlined,
              title: 'Location',
              value: latitude == null || longitude == null
                  ? 'Not provided'
                  : '${latitude.toStringAsFixed(5)}, '
                  '${longitude.toStringAsFixed(5)}',
            ),
          ],
        ),
      ),

      const SizedBox(height: 17),

      // Report progress.
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(17),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Report progress',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: ecoDark,
              ),
            ),
            const SizedBox(height: 15),

            for (final step in [
              'Pending',
              'In Progress',
              'Resolved',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Icon(
                      _isReached(step, report.status)
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: _isReached(step, report.status)
                          ? ecoGreen
                          : Colors.black26,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      step,
                      style: TextStyle(
                        fontWeight:
                        _isReached(step, report.status)
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    if (step == report.status) ...[
                      const Spacer(),
                      Text(
                        view.isCached
                            ? 'Last known'
                            : 'Current',
                        style: const TextStyle(
                          color: ecoGreen,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            const Divider(),

            Row(
              children: [
                Expanded(
                  child: Text(
                    view.isCached
                        ? 'Connect to the internet '
                        'to check the latest status.'
                        : 'Refresh to check for the '
                        'latest report status.',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.black54,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    size: 17,
                  ),
                  label: const Text('Refresh'),
                ),
              ],
            ),
          ],
        ),
      ),

      const SizedBox(height: 16),

      const Text(
        'EcoFix is an academic community issue '
            'reporting prototype. Reports are not '
            'sent directly to the municipal council.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          color: Colors.black54,
        ),
      ),
    ];
  }

  // Display access or unexpected loading errors.
  Widget _buildError(Object? error) {
    final message = error is ApiException
        ? error.message
        : 'Could not load report details.';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1CC),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.cloud_off_outlined,
            size: 36,
            color: Color(0xFF8F5A00),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF8F5A00),
            ),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

// Reusable report information row.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 20,
          color: ecoGreen,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.black54,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 3),
              Text(value),
            ],
          ),
        ),
      ],
    );
  }
}
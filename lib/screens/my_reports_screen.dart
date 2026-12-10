import 'package:flutter/material.dart';

import '../data/report_store.dart';
import '../models/ecofix_report.dart';
import '../widgets/report_ui.dart';
import 'report_details_screen.dart';

class MyReportsScreen extends StatefulWidget {
  const MyReportsScreen({
    super.key,
    required this.store,
  });

  final ReportStore store;

  @override
  State<MyReportsScreen> createState() =>
      _MyReportsScreenState();
}

class _MyReportsScreenState
    extends State<MyReportsScreen> {
  String _filter = 'All';

  static const filters = [
    'All',
    'Pending',
    'In Progress',
    'Resolved',
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final store = widget.store;

        final reports = store.reports
            .where(
              (report) =>
          _filter == 'All' ||
              report.status == _filter,
        )
            .toList();

        return RefreshIndicator(
          onRefresh: store.initialize,

          child: ListView(
            physics:
            const AlwaysScrollableScrollPhysics(),

            padding: const EdgeInsets.fromLTRB(
              20,
              24,
              20,
              30,
            ),

            children: [
              // Page heading and refresh button.
              Row(
                children: [
                  const Expanded(
                    child: SectionHeading(
                      'My reports',
                      subtitle:
                      'Track the community issues '
                          'you have reported.',
                    ),
                  ),

                  IconButton(
                    tooltip: 'Refresh reports',

                    onPressed: store.loading
                        ? null
                        : store.initialize,

                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: ecoGreen,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 15),

              // Cloud synchronisation information.
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),

                decoration: BoxDecoration(
                  color: store.error != null
                      ? const Color(0xFFFFF1CC)
                      : const Color(0xFFE6F1E9),

                  borderRadius:
                  BorderRadius.circular(13),
                ),

                child: Row(
                  children: [
                    Icon(
                      store.error != null
                          ? Icons.cloud_off_outlined
                          : store.cloudSynced
                          ? Icons.cloud_done_outlined
                          : Icons.sync_rounded,

                      color: store.error != null
                          ? const Color(0xFF8F5A00)
                          : ecoGreen,
                    ),

                    const SizedBox(width: 9),

                    Expanded(
                      child: Text(
                        store.loading
                            ? 'Synchronising your reports...'
                            : store.error != null
                            ? 'Cloud synchronisation failed. '
                            'Available cached reports '
                            'may be out of date.'
                            : store.cloudSynced
                            ? 'Reports retrieved from '
                            'the EcoFix cloud backend.'
                            : 'Showing available reports.',

                        style: const TextStyle(
                          fontSize: 12,
                          color: ecoDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Local SQLite cache warning.
              // A cache error must not hide
              // successfully retrieved cloud reports.
              if (store.cacheWarning != null) ...[
                const SizedBox(height: 12),

                _buildCacheWarning(
                  store.cacheWarning!,
                ),
              ],

              // Loading progress indicator.
              if (store.loading) ...[
                const SizedBox(height: 10),

                const LinearProgressIndicator(),
              ],

              // Cloud synchronisation error.
              if (store.error != null) ...[
                const SizedBox(height: 8),

                Text(
                  store.error!,

                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),

                Align(
                  alignment: Alignment.centerRight,

                  child: TextButton(
                    onPressed: store.loading
                        ? null
                        : store.initialize,

                    child: const Text('Retry'),
                  ),
                ),
              ],

              const SizedBox(height: 13),

              // Number of currently loaded reports.
              Text(
                'Loaded reports: ${store.reports.length}',

                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.black54,
                ),
              ),

              const SizedBox(height: 10),

              // Report status filters.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,

                child: Row(
                  children: filters
                      .map(
                        (filter) => Padding(
                      padding:
                      const EdgeInsets.only(
                        right: 8,
                      ),

                      child: ChoiceChip(
                        label: Text(filter),

                        selected:
                        _filter == filter,

                        selectedColor:
                        const Color(0xFFD8EBDD),

                        onSelected: (_) {
                          setState(
                                () => _filter = filter,
                          );
                        },
                      ),
                    ),
                  )
                      .toList(),
                ),
              ),

              const SizedBox(height: 13),

              // Display an appropriate empty state.
              if (reports.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(40),

                  child: Column(
                    children: [
                      Icon(
                        store.error != null
                            ? Icons.cloud_off_outlined
                            : Icons.inbox_outlined,

                        size: 42,
                        color: ecoGreen,
                      ),

                      const SizedBox(height: 10),

                      Text(
                        store.loading
                            ? 'Loading reports...'
                            : store.error != null
                            ? 'No matching reports are '
                            'currently available. '
                            'Refresh to reconnect.'
                            : 'No reports in this category',

                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )

              // Display all matching reports,
              // including historical categories.
              else
                ...reports.map(
                      (report) => Padding(
                    padding:
                    const EdgeInsets.only(
                      bottom: 11,
                    ),

                    child: _ReportListCard(
                      report: report,
                    ),
                  ),
                ),

              // Backend result limit notice.
              if (store.cloudSynced &&
                  store.reports.length >= 50)
                const Padding(
                  padding: EdgeInsets.all(12),

                  child: Text(
                    'The current backend returns '
                        'up to 50 reports.',

                    textAlign: TextAlign.center,

                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.black54,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  // Display local SQLite errors independently
  // from cloud synchronisation errors.
  Widget _buildCacheWarning(
      String message,
      ) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(13),

      decoration: BoxDecoration(
        color: const Color(0xFFFFF1CC),

        borderRadius:
        BorderRadius.circular(12),
      ),

      child: Row(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
          const Icon(
            Icons.storage_outlined,
            color: Color(0xFF8F5A00),
            size: 20,
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,

              children: [
                const Text(
                  'Local cache warning',

                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8F5A00),
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  message,

                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8F5A00),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Individual report card.
class _ReportListCard extends StatelessWidget {
  const _ReportListCard({
    required this.report,
  });

  final EcoFixReport report;

  @override
  Widget build(BuildContext context) {
    // Display the specific issue name for Other Issues.
    // Standard and historical categories remain unchanged.
    final displayName = report.displayCategory;

    final hasCustomName =
        report.isOtherIssue &&
            (report.customCategory?.trim().isNotEmpty ??
                false);

    return Material(
      color: Colors.white,

      borderRadius:
      BorderRadius.circular(17),

      child: InkWell(
        borderRadius:
        BorderRadius.circular(17),

        // Open the selected report details.
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ReportDetailsScreen(
                  report: report,
                ),
          ),
        ),

        child: Padding(
          padding: const EdgeInsets.all(14),

          child: Row(
            children: [
              // Protected cloud or cached photo.
              // The thumbnail continues using
              // the official category for its icon.
              ReportThumbnail(
                report: report,
                size: 66,
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,

                  children: [
                    // Display the custom issue name
                    // when Other Issues is selected.
                    Text(
                      displayName,

                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: ecoDark,
                      ),

                      maxLines: 2,

                      overflow:
                      TextOverflow.ellipsis,
                    ),

                    // Display the official category
                    // below the custom issue name.
                    if (hasCustomName) ...[
                      const SizedBox(height: 4),

                      Text(
                        'Category: ${report.category}',

                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],

                    const SizedBox(height: 4),

                    // Report submission date.
                    Text(
                      shortDate(report.createdAt),

                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                      ),
                    ),

                    const SizedBox(height: 8),

                    // Report status.
                    StatusBadge(
                      status: report.status,
                    ),
                  ],
                ),
              ),

              const Icon(
                Icons.chevron_right,
                color: Colors.black38,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
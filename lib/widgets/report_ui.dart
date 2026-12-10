import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/ecofix_report.dart';
import '../services/report_photo_cache.dart';

// EcoFix theme colours.
const ecoGreen = Color(0xFF267747);
const ecoDark = Color(0xFF153B2D);
const ecoBackground = Color(0xFFF6F8F5);

// Report status colours.
Color reportStatusColor(String status) =>
    switch (status) {
      'Resolved' => const Color(0xFF218653),
      'In Progress' => const Color(0xFFE69C2F),
      _ => const Color(0xFF7F8C8D),
    };

// Community issue category icons.
// Always use the official category,
// not the user-defined custom issue name.
IconData categoryIcon(String category) =>
    switch (category) {
    // Waste management.
      'Overflowing Dustbin' =>
      Icons.delete_outline_rounded,

      'Illegal Dumping' =>
      Icons.warning_amber_rounded,

    // Drainage and water issues.
      'Blocked Drain' =>
      Icons.water_damage_outlined,

      'Water Leakage' =>
      Icons.water_drop_outlined,

    // Road and public infrastructure.
      'Potholes' =>
      Icons.construction,

      'Damaged Streetlights' =>
      Icons.lightbulb_outline,

      'Damaged Public Facilities' =>
      Icons.build_outlined,

    // Trees and vegetation.
      'Fallen Trees' =>
      Icons.park_outlined,

      'Overgrown Vegetation' =>
      Icons.grass,

    // Environmental and community issues.
      'Flooding' =>
      Icons.water,

      'Illegal Open Burning' =>
      Icons.local_fire_department_outlined,

      'Water Pollution' =>
      Icons.opacity,

      'Noise Pollution' =>
      Icons.volume_up_outlined,

    // User-defined community issues.
      otherIssueCategory =>
      Icons.assignment_outlined,

    // Historical categories.
    // These are not available for new reports.
      'Littering' =>
      Icons.delete_outline_rounded,

      'Uncollected Garbage' =>
      Icons.delete_sweep_outlined,

    // Fallback for unknown or historical categories.
      _ => Icons.eco_outlined,
    };

// Display date in DD/MM/YYYY format.
String shortDate(DateTime date) {
  String two(int value) =>
      value.toString().padLeft(2, '0');

  return '${two(date.day)}/'
      '${two(date.month)}/${date.year}';
}

// Report status badge.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.status,
  });

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = reportStatusColor(status);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontSize: 12,
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// Reusable section heading.
class SectionHeading extends StatelessWidget {
  const SectionHeading(
      this.title, {
        super.key,
        this.subtitle,
      });

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w800,
            color: ecoDark,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(
            subtitle!,
            style: TextStyle(
              color: Colors.grey.shade600,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}

// Report thumbnail with cloud and offline caching.
class ReportThumbnail extends StatefulWidget {
  const ReportThumbnail({
    super.key,
    required this.report,
    this.size = 56,
    this.showImageStatus = false,
    this.allowCloudRequest = true,
  });

  final EcoFixReport report;
  final double size;
  final bool showImageStatus;
  final bool allowCloudRequest;

  @override
  State<ReportThumbnail> createState() =>
      _ReportThumbnailState();
}

class _ReportThumbnailState
    extends State<ReportThumbnail> {
  Future<CachedReportPhoto?>? _imageFuture;

  late final String? _uid;

  @override
  void initState() {
    super.initState();

    _uid = FirebaseAuth.instance.currentUser?.uid;

    _loadImage();
  }

  @override
  void didUpdateWidget(
      covariant ReportThumbnail oldWidget,
      ) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.report != widget.report ||
        oldWidget.report.id != widget.report.id ||
        oldWidget.report.imageUrl !=
            widget.report.imageUrl ||
        oldWidget.report.imagePath !=
            widget.report.imagePath ||
        oldWidget.allowCloudRequest !=
            widget.allowCloudRequest) {
      _loadImage();
    }
  }

  // Verify that this widget belongs to the same user.
  bool get _sameUser =>
      _uid != null &&
          FirebaseAuth.instance.currentUser?.uid == _uid;

  // Load the cloud image or its cached copy.
  void _loadImage() {
    final uid = _uid;

    _imageFuture = null;

    if (uid == null || !_sameUser) {
      return;
    }

    if (widget.report.imageUrl == null &&
        widget.report.imagePath == null) {
      return;
    }

    _imageFuture = ReportPhotoCache.load(
      widget.report,
      expectedUid: uid,
      allowCloudRequest: widget.allowCloudRequest,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: widget.size,
        height: widget.size,
        color: const Color(0xFFE3EEE5),
        child: _buildImage(),
      ),
    );
  }

  Widget _buildImage() {
    if (!_sameUser) {
      return _fallback(
        message: 'Image unavailable.',
      );
    }

    final hasPhoto =
        widget.report.imageUrl != null ||
            widget.report.imagePath != null;

    if (!hasPhoto) {
      return _fallback(
        message: 'No photo attached.',
      );
    }

    return FutureBuilder<CachedReportPhoto?>(
      future: _imageFuture,
      builder: (context, snapshot) {
        if (!_sameUser) {
          return _fallback(
            message: 'Image unavailable.',
          );
        }

        if (snapshot.connectionState ==
            ConnectionState.waiting) {
          return Center(
            child: SizedBox(
              width: widget.size > 100 ? 28 : 18,
              height: widget.size > 100 ? 28 : 18,
              child: const CircularProgressIndicator(
                strokeWidth: 2,
                color: ecoGreen,
              ),
            ),
          );
        }

        if (snapshot.hasError) {
          return _fallback(
            message: 'Could not load report photo.',
          );
        }

        final photo = snapshot.data;

        if (photo == null) {
          return _fallback(
            message: 'Photo not available offline.',
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              photo.bytes,
              fit: BoxFit.cover,
              gaplessPlayback: false,
              errorBuilder: (
                  context,
                  error,
                  stackTrace,
                  ) {
                return _fallback(
                  message: 'Invalid image data.',
                );
              },
            ),

            // Identify locally cached images.
            if (photo.isCached &&
                widget.showImageStatus)
              const Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: ColoredBox(
                  color: Colors.black54,
                  child: Padding(
                    padding: EdgeInsets.all(7),
                    child: Text(
                      'Cached photo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // Display an icon when no image can be shown.
  Widget _fallback({String? message}) {
    final showMessage =
        widget.showImageStatus && message != null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Use the official community issue category.
            // Other Issues uses a generic report icon,
            // regardless of the custom issue name.
            Icon(
              categoryIcon(widget.report.category),
              color: ecoGreen,
              size: showMessage
                  ? widget.size * 0.28
                  : widget.size * 0.44,
            ),

            if (widget.showImageStatus &&
                message != null) ...[
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.black54,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
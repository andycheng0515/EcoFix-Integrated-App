class EcoFixReport {
  const EcoFixReport({
    required this.id,
    required this.category,
    required this.description,
    required this.status,
    required this.createdAt,
    this.customCategory,
    this.latitude,
    this.longitude,
    this.imagePath,
    this.imageUrl,
    this.isDemo = false,
  });

  final String id;
  final String category;
  final String description;
  final String status;
  final DateTime createdAt;

  // Specific issue name for Other Issues.
  final String? customCategory;

  final double? latitude;
  final double? longitude;

  // Local cached image file.
  final String? imagePath;

  // Protected backend image endpoint.
  final String? imageUrl;

  final bool isDemo;

  bool get isOtherIssue =>
      category == otherIssueCategory;

  // Display the specific issue name when available.
  String get displayCategory {
    final customName = customCategory?.trim();

    if (isOtherIssue &&
        customName != null &&
        customName.isNotEmpty) {
      return customName;
    }

    return category;
  }

  // Convert the report into SQLite data.
  Map<String, Object?> toMap() => {
    'id': id,
    'category': category,
    'custom_category': customCategory,
    'description': description,
    'status': status,
    'created_at':
    createdAt.toUtc().toIso8601String(),
    'latitude': latitude,
    'longitude': longitude,
    'image_path': imagePath,
    'image_url': imageUrl,
    'is_demo': isDemo ? 1 : 0,
  };

  // Restore a locally cached report.
  factory EcoFixReport.fromMap(
      Map<String, Object?> map,
      ) {
    return EcoFixReport(
      id: map['id'] as String,
      category: map['category'] as String,
      customCategory:
      map['custom_category'] as String?,
      description: map['description'] as String,
      status: map['status'] as String,
      createdAt: DateTime.parse(
        map['created_at'] as String,
      ).toLocal(),
      latitude:
      (map['latitude'] as num?)?.toDouble(),
      longitude:
      (map['longitude'] as num?)?.toDouble(),
      imagePath: map['image_path'] as String?,
      imageUrl: map['image_url'] as String?,
      isDemo: map['is_demo'] == 1,
    );
  }

  // Convert backend JSON into a report.
  factory EcoFixReport.fromJson(
      Map<String, dynamic> json, {
        String? localImagePath,
      }) {
    final id = json['id'];
    final category = json['category'];
    final customCategory = json['customCategory'];
    final description = json['description'];
    final status = json['status'];
    final createdAt = json['createdAt'];
    final imageUrl = json['imageUrl'];

    if (id is! String ||
        id.isEmpty ||
        category is! String ||
        description is! String ||
        status is! String ||
        createdAt is! String ||
        (customCategory != null &&
            customCategory is! String) ||
        (imageUrl != null && imageUrl is! String)) {
      throw const FormatException(
        'Invalid cloud report data.',
      );
    }

    return EcoFixReport(
      id: id,
      category: category,
      customCategory: customCategory as String?,
      description: description,
      status: status,
      createdAt:
      DateTime.parse(createdAt).toLocal(),
      latitude:
      (json['latitude'] as num?)?.toDouble(),
      longitude:
      (json['longitude'] as num?)?.toDouble(),
      imagePath:
      imageUrl == null ? null : localImagePath,
      imageUrl: imageUrl as String?,
      isDemo: false,
    );
  }
}

// Special category requiring a custom issue name.
const String otherIssueCategory = 'Other Issues';

// Custom issue name validation limits.
const int minCustomCategoryLength = 10;
const int maxCustomCategoryLength = 60;

// Validate the custom issue name.
bool isValidCustomCategory(String? value) {
  if (value == null) {
    return false;
  }

  final trimmed = value.trim();

  if (trimmed.length < minCustomCategoryLength ||
      trimmed.length > maxCustomCategoryLength) {
    return false;
  }

  // Reject control characters and multiline names.
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
    return false;
  }

  return true;
}

// Available categories for new community reports.
const issueCategories = [
  'Overflowing Dustbin',
  'Illegal Dumping',
  'Blocked Drain',
  'Water Leakage',
  'Potholes',
  'Damaged Streetlights',
  'Damaged Public Facilities',
  'Fallen Trees',
  'Overgrown Vegetation',
  'Flooding',
  'Illegal Open Burning',
  'Water Pollution',
  'Noise Pollution',
  otherIssueCategory,
];
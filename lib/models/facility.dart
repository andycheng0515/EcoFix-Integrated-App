import 'package:latlong2/latlong.dart';

class EcoFacility {
  const EcoFacility({
    required this.id,
    required this.name,
    required this.type,
    required this.location,
    required this.notes,
    required this.isDemo,
    required this.isActive,
  });

  final String id;
  final String name;
  final String type;
  final LatLng location;
  final String notes;

  final bool isDemo;
  final bool isActive;

  // Convert backend facility types into readable labels.
  String get category {
    return switch (type) {
      'recycling_center' => 'Recycling Centre',
      'recycling_point' => 'Recycling Point',
      'waste_disposal' => 'Waste Disposal',
      'waste_collection' => 'Waste Collection',
      'public_dustbin' => 'Public Dustbin',
      _ => type.replaceAll('_', ' '),
    };
  }

  // Convert backend JSON into a facility object.
  factory EcoFacility.fromJson(
      Map<String, dynamic> json,
      ) {
    final id = json['id'];
    final name = json['name'];
    final type = json['type'];
    final description = json['description'];

    final latitude = json['latitude'];
    final longitude = json['longitude'];

    final isDemo = json['isDemo'];
    final isActive = json['isActive'];

    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        type is! String ||
        type.trim().isEmpty ||
        description is! String ||
        latitude is! num ||
        longitude is! num ||
        isDemo is! bool ||
        isActive is! bool) {
      throw const FormatException(
        'Invalid facility data.',
      );
    }

    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      throw const FormatException(
        'Invalid facility coordinates.',
      );
    }

    return EcoFacility(
      id: id,
      name: name,
      type: type,
      location: LatLng(
        latitude.toDouble(),
        longitude.toDouble(),
      ),
      notes: description,
      isDemo: isDemo,
      isActive: isActive,
    );
  }
}
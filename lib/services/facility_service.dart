import '../config/api_config.dart';
import '../models/facility.dart';
import 'api_service.dart';

class FacilityService {
  FacilityService._();

  // Retrieve active facilities from the backend.
  static Future<List<EcoFacility>> getFacilities() async {
    final response = await ApiService.get(
      ApiConfig.facilities,
      authenticated: false,
    );

    final rawFacilities = response['facilities'];

    if (response['success'] != true ||
        rawFacilities is! List) {
      throw const ApiException(
        'Invalid facilities response.',
      );
    }

    final facilities = <EcoFacility>[];

    for (final item in rawFacilities) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
          'Invalid facility data.',
        );
      }

      final facility = EcoFacility.fromJson(item);

      // Only display active facilities.
      if (facility.isActive) {
        facilities.add(facility);
      }
    }

    facilities.sort(
          (a, b) => a.name.compareTo(b.name),
    );

    return facilities;
  }
}
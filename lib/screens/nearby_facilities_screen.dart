import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../data/facility_cache_repository.dart';
import '../models/facility.dart';
import '../services/api_service.dart';
import '../services/facility_service.dart';
import '../services/gps_service.dart';
import '../widgets/report_ui.dart';

class NearbyFacilitiesScreen extends StatefulWidget {
  const NearbyFacilitiesScreen({
    super.key,
  });

  @override
  State<NearbyFacilitiesScreen> createState() =>
      _NearbyFacilitiesScreenState();
}

class _NearbyFacilitiesScreenState
    extends State<NearbyFacilitiesScreen> {
  static const sibuCenter = LatLng(
    2.289,
    111.828,
  );

  final MapController _mapController =
  MapController();

  List<EcoFacility> _facilities = [];

  LatLng? _currentLocation;
  EcoFacility? _selected;

  bool _loading = false;
  bool _locating = false;

  bool _hasSnapshot = false;
  bool _cloudSynced = false;

  String? _error;
  String? _cacheWarning;

  DateTime? _savedAt;

  @override
  void initState() {
    super.initState();

    _loadFacilities();
  }

  @override
  void dispose() {
    _mapController.dispose();

    super.dispose();
  }

  // Load SQLite data before requesting cloud data.
  Future<void> _loadFacilities() async {
    if (_loading || !mounted) return;

    setState(() {
      _loading = true;
      _cloudSynced = false;
      _error = null;
      _cacheWarning = null;
    });

    try {
      // Step 1: Read the persistent SQLite cache.
      try {
        final cached =
        await FacilityCacheRepository.read();

        if (!mounted) return;

        if (cached != null) {
          debugPrint(
            'SQLite cached facilities loaded: '
                '${cached.facilities.length}',
          );

          if (!_hasSnapshot) {
            setState(() {
              _facilities = cached.facilities;
              _savedAt = cached.savedAt;
              _hasSnapshot = true;
            });
          }
        }
      } catch (_) {
        if (!mounted) return;

        setState(() {
          _cacheWarning =
          'Could not read the local facility cache.';
        });

        debugPrint(
          'Could not read facility cache.',
        );
      }

      if (!mounted) return;

      // Step 2: Retrieve the latest cloud facilities.
      final facilities =
      await FacilityService.getFacilities();

      if (!mounted) return;

      // Step 3: Display the cloud facilities.
      setState(() {
        _facilities = facilities;
        _selected = null;

        _hasSnapshot = true;
        _cloudSynced = true;

        _error = null;
      });

      // Step 4: Save the latest snapshot to SQLite.
      try {
        final savedAt =
        await FacilityCacheRepository.save(
          facilities,
        );

        if (!mounted) return;

        setState(() {
          _savedAt = savedAt;
          _cacheWarning = null;
        });

        debugPrint(
          'SQLite facility snapshot saved: '
              '${facilities.length} facilities.',
        );
      } catch (_) {
        if (!mounted) return;

        setState(() {
          _cacheWarning =
          'Cloud facilities loaded, but the '
              'offline cache could not be updated.';
        });

        debugPrint(
          'Could not save facility snapshot.',
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;

      // Preserve existing data on network failure.
      setState(() {
        _error = e.message;
        _cloudSynced = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _error =
        'Could not load nearby facilities.';

        _cloudSynced = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // Obtain the current GPS position through
  // the centralised GPS service.
  Future<void> _findMyLocation() async {
    if (_locating || !mounted) return;

    setState(() {
      _locating = true;

      // Clear the previous GPS coordinates.
      // Do not calculate distances using an
      // outdated location after a new request.
      _currentLocation = null;
    });

    try {
      // GPS service handles location services,
      // permission checks, timeout and validation.
      final position =
      await GpsService.getCurrentLocation();

      if (!mounted) return;

      final found = LatLng(
        position.latitude,
        position.longitude,
      );

      setState(() {
        _currentLocation = found;
        _selected = null;
      });

      // Move the map to the validated GPS location.
      try {
        _mapController.move(
          found,
          12.5,
        );
      } catch (_) {
        _message(
          'Location retrieved, but the map '
              'could not be centred.',
        );
      }
    } on GpsException catch (error) {
      // Display a user-friendly GPS error.
      _message(error.message);
    } catch (_) {
      // Handle unexpected GPS failures.
      _message(
        'Unable to retrieve your current location. '
            'Please try again.',
      );
    } finally {
      // Always release the GPS loading state.
      if (mounted) {
        setState(() {
          _locating = false;
        });
      }
    }
  }

  // Calculate straight-line distance in kilometres.
  double? _distanceTo(
      EcoFacility facility,
      ) {
    final location = _currentLocation;

    if (location == null) {
      return null;
    }

    final metres = Geolocator.distanceBetween(
      location.latitude,
      location.longitude,
      facility.location.latitude,
      facility.location.longitude,
    );

    return metres / 1000;
  }

  // Sort by distance when GPS is available.
  List<EcoFacility> _sortedFacilities() {
    final facilities = [..._facilities];

    if (_currentLocation != null) {
      facilities.sort(
            (a, b) => _distanceTo(a)!
            .compareTo(_distanceTo(b)!),
      );
    } else {
      // Sort alphabetically when GPS is unavailable.
      facilities.sort(
            (a, b) => a.name.compareTo(b.name),
      );
    }

    return facilities;
  }

  // Select and locate a facility.
  void _selectFacility(
      EcoFacility facility,
      ) {
    setState(() {
      _selected = facility;
    });

    _mapController.move(
      facility.location,
      15,
    );
  }

  // Return to the Sibu map centre.
  void _returnToSibu() {
    setState(() {
      _selected = null;
    });

    _mapController.move(
      sibuCenter,
      12.5,
    );
  }

  // Display an icon based on the facility type.
  IconData _facilityIcon(
      EcoFacility facility,
      ) {
    return switch (facility.type) {
      'recycling_center' =>
      Icons.recycling_rounded,
      'recycling_point' =>
      Icons.recycling_rounded,
      'waste_disposal' =>
      Icons.delete_outline_rounded,
      'waste_collection' =>
      Icons.local_shipping_outlined,
      'public_dustbin' =>
      Icons.delete_outline_rounded,
      _ => Icons.place_outlined,
    };
  }

  // Format the last successful cache save time.
  String _formatSavedAt(DateTime date) {
    final local = date.toLocal();

    final hour =
    local.hour.toString().padLeft(2, '0');

    final minute =
    local.minute.toString().padLeft(2, '0');

    return '${shortDate(local)} $hour:$minute';
  }

  // Display feedback messages.
  void _message(String text) {
    if (!mounted) return;

    final messenger =
    ScaffoldMessenger.of(context);

    messenger.hideCurrentSnackBar();

    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final facilities = _sortedFacilities();

    final selected = _selected;
    final savedAt = _savedAt;

    final hasDemoFacilities = facilities.any(
          (facility) => facility.isDemo,
    );

    return Column(
      children: [
        // Page heading and refresh button.
        Padding(
          padding: const EdgeInsets.fromLTRB(
            20,
            20,
            20,
            10,
          ),

          child: Column(
            crossAxisAlignment:
            CrossAxisAlignment.start,

            children: [
              Row(
                children: [
                  const Expanded(
                    child: SectionHeading(
                      'Nearby facilities',

                      subtitle:
                      'Explore recycling and '
                          'disposal points around Sibu.',
                    ),
                  ),

                  IconButton(
                    tooltip: 'Refresh facilities',

                    onPressed: _loading
                        ? null
                        : _loadFacilities,

                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: ecoGreen,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              _buildCloudStatus(),

              if (_loading) ...[
                const SizedBox(height: 8),

                const LinearProgressIndicator(),
              ],

              // Display the persistent cache timestamp.
              if (savedAt != null) ...[
                const SizedBox(height: 6),

                Text(
                  'Last saved cache: '
                      '${_formatSavedAt(savedAt)}',

                  style: const TextStyle(
                    fontSize: 10,
                    color: Colors.black54,
                  ),
                ),
              ],

              // Display SQLite cache warnings.
              if (_cacheWarning != null) ...[
                const SizedBox(height: 5),

                Text(
                  _cacheWarning!,

                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF8F5A00),
                  ),
                ),
              ],

              // Clearly identify demo facilities.
              if (hasDemoFacilities) ...[
                const SizedBox(height: 8),

                Container(
                  padding: const EdgeInsets.all(10),

                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF2D8),

                    borderRadius:
                    BorderRadius.circular(12),
                  ),

                  child: const Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: Color(0xFF9B6900),
                      ),

                      SizedBox(width: 8),

                      Expanded(
                        child: Text(
                          'Orange pins are demo facilities, '
                              'not verified real locations.',

                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF7D5400),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // OpenStreetMap.
        Expanded(
          flex: 3,

          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 20,
            ),

            child: ClipRRect(
              borderRadius:
              BorderRadius.circular(17),

              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,

                    options: const MapOptions(
                      initialCenter: sibuCenter,
                      initialZoom: 12.5,
                    ),

                    children: [
                      TileLayer(
                        urlTemplate:
                        'https://tile.openstreetmap.org/'
                            '{z}/{x}/{y}.png',

                        userAgentPackageName:
                        'com.example.ecofix_integrated_app',
                      ),

                      MarkerLayer(
                        markers: [
                          // Cloud or cached facilities.
                          for (final facility in facilities)
                            Marker(
                              point: facility.location,

                              width: 48,
                              height: 48,

                              child: GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selected = facility;
                                  });
                                },

                                child: Icon(
                                  Icons.location_on,

                                  color: facility.isDemo
                                      ? const Color(
                                    0xFFB7791F,
                                  )
                                      : ecoGreen,

                                  size: 41,
                                ),
                              ),
                            ),

                          // Current validated device location.
                          if (_currentLocation != null)
                            Marker(
                              point: _currentLocation!,

                              width: 40,
                              height: 40,

                              child: const Icon(
                                Icons.my_location,
                                color: Colors.blue,
                                size: 27,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),

                  // GPS button.
                  Positioned(
                    top: 10,
                    right: 10,

                    child: FloatingActionButton.small(
                      heroTag: 'facility_location',

                      backgroundColor: Colors.white,

                      tooltip: 'Find my location',

                      onPressed: _locating
                          ? null
                          : _findMyLocation,

                      child: _locating
                          ? const SizedBox(
                        width: 19,
                        height: 19,

                        child:
                        CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                          : const Icon(
                        Icons.my_location,
                        color: ecoGreen,
                      ),
                    ),
                  ),

                  // Return to Sibu button.
                  Positioned(
                    top: 62,
                    right: 10,

                    child: FloatingActionButton.small(
                      heroTag: 'facility_sibu',

                      backgroundColor: Colors.white,

                      tooltip: 'Return to Sibu',

                      onPressed: _returnToSibu,

                      child: const Icon(
                        Icons.home_outlined,
                        color: ecoGreen,
                      ),
                    ),
                  ),

                  // Selected facility information.
                  if (selected != null)
                    Positioned(
                      bottom: 25,
                      left: 10,
                      right: 10,

                      child: Card(
                        child: Padding(
                          padding:
                          const EdgeInsets.all(12),

                          child: Row(
                            children: [
                              Icon(
                                _facilityIcon(selected),

                                color: selected.isDemo
                                    ? Colors.orange
                                    : ecoGreen,
                              ),

                              const SizedBox(width: 8),

                              Expanded(
                                child: Column(
                                  mainAxisSize:
                                  MainAxisSize.min,

                                  crossAxisAlignment:
                                  CrossAxisAlignment.start,

                                  children: [
                                    Text(
                                      selected.name,

                                      maxLines: 2,

                                      overflow:
                                      TextOverflow.ellipsis,

                                      style: const TextStyle(
                                        fontWeight:
                                        FontWeight.w700,
                                      ),
                                    ),

                                    const SizedBox(
                                      height: 3,
                                    ),

                                    Text(
                                      selected.isDemo
                                          ? '${selected.category} - Demo'
                                          : selected.category,

                                      style: const TextStyle(
                                        fontSize: 11,
                                      ),
                                    ),

                                    if (selected.notes
                                        .isNotEmpty)
                                      Text(
                                        selected.notes,

                                        maxLines: 2,

                                        overflow:
                                        TextOverflow.ellipsis,

                                        style:
                                        const TextStyle(
                                          fontSize: 10,

                                          color:
                                          Colors.black54,
                                        ),
                                      ),
                                  ],
                                ),
                              ),

                              IconButton(
                                visualDensity:
                                VisualDensity.compact,

                                icon: const Icon(
                                  Icons.close,
                                ),

                                onPressed: () {
                                  setState(() {
                                    _selected = null;
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // OpenStreetMap attribution.
                  const Positioned(
                    bottom: 3,
                    right: 7,

                    child: ColoredBox(
                      color: Colors.white70,

                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),

                        child: Text(
                          '\u00A9 OpenStreetMap contributors',

                          style: TextStyle(
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Facility list heading.
        Padding(
          padding: const EdgeInsets.fromLTRB(
            20,
            12,
            20,
            7,
          ),

          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Facilities (${facilities.length})',

                  style: const TextStyle(
                    color: ecoDark,

                    fontWeight: FontWeight.w800,

                    fontSize: 17,
                  ),
                ),
              ),

              // Display the current GPS state.
              Text(
                _locating
                    ? 'Locating...'
                    : _currentLocation == null
                    ? 'Tap GPS for distance'
                    : 'Nearest first',

                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.black54,
                ),
              ),
            ],
          ),
        ),

        // Distance calculation notice.
        if (_currentLocation != null)
          const Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              7,
            ),

            child: Text(
              'Distances are straight-line estimates.',

              style: TextStyle(
                fontSize: 10,
                color: Colors.black54,
              ),
            ),
          ),

        // Facility list.
        Expanded(
          flex: 2,

          child: facilities.isEmpty
              ? _buildEmptyState()
              : ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              20,
              0,
              20,
              12,
            ),

            itemCount: facilities.length,

            itemBuilder: (context, index) {
              return _buildFacilityCard(
                facilities[index],
                index,
              );
            },
          ),
        ),
      ],
    );
  }

  // Display cloud and offline cache status.
  Widget _buildCloudStatus() {
    final hasError = _error != null;

    final String message;

    if (_loading) {
      message = _hasSnapshot
          ? 'Showing available facilities while '
          'checking the cloud backend...'
          : 'Loading facilities from the cloud...';
    } else if (hasError) {
      message = _hasSnapshot
          ? 'Showing previously loaded facilities. '
          'The information may be out of date. '
          'Map tiles may be unavailable.'
          : 'Unable to retrieve facilities. '
          'No local cache is available.';
    } else if (_cloudSynced) {
      message = 'Facilities retrieved from '
          'the EcoFix cloud backend.';
    } else {
      message = 'Showing available facility data.';
    }

    return Container(
      padding: const EdgeInsets.all(10),

      decoration: BoxDecoration(
        color: hasError
            ? const Color(0xFFFFF1CC)
            : const Color(0xFFE6F1E9),

        borderRadius:
        BorderRadius.circular(12),
      ),

      child: Row(
        children: [
          Icon(
            hasError
                ? Icons.cloud_off_outlined
                : _loading
                ? Icons.sync_rounded
                : Icons.cloud_done_outlined,

            size: 18,

            color: hasError
                ? const Color(0xFF8F5A00)
                : ecoGreen,
          ),

          const SizedBox(width: 8),

          Expanded(
            child: Text(
              message,

              style: const TextStyle(
                fontSize: 11,
                color: ecoDark,
              ),
            ),
          ),

          if (hasError)
            TextButton(
              onPressed: _loading
                  ? null
                  : _loadFacilities,

              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }

  // Display loading, error or empty facility state.
  Widget _buildEmptyState() {
    if (_loading && !_hasSnapshot) {
      return const Center(
        child: CircularProgressIndicator(
          color: ecoGreen,
        ),
      );
    }

    final String message;

    if (_hasSnapshot && !_cloudSynced) {
      message = 'No active facilities in the '
          'previously loaded data.';
    } else if (_error != null) {
      message = _error!;
    } else if (_cloudSynced) {
      message = 'No active facilities available.';
    } else {
      message = 'No facility data available yet.';
    }

    return ListView(
      padding: const EdgeInsets.all(12),

      children: [
        Icon(
          _error != null
              ? Icons.cloud_off_outlined
              : Icons.location_off_outlined,

          size: 36,
          color: ecoGreen,
        ),

        const SizedBox(height: 8),

        Text(
          message,

          textAlign: TextAlign.center,

          style: const TextStyle(
            fontSize: 12,
            color: Colors.black54,
          ),
        ),

        if (_error != null)
          TextButton(
            onPressed: _loading
                ? null
                : _loadFacilities,

            child: const Text('Retry'),
          ),
      ],
    );
  }

  // Display each facility in the list.
  Widget _buildFacilityCard(
      EcoFacility facility,
      int index,
      ) {
    final distance = _distanceTo(facility);

    final nearest =
        _currentLocation != null && index == 0;

    final colour = facility.isDemo
        ? const Color(0xFFB7791F)
        : ecoGreen;

    return Padding(
      padding: const EdgeInsets.only(
        bottom: 8,
      ),

      child: Material(
        color: Colors.white,

        borderRadius:
        BorderRadius.circular(13),

        clipBehavior: Clip.antiAlias,

        child: ListTile(
          leading: Icon(
            _facilityIcon(facility),
            color: colour,
          ),

          title: Text(
            facility.name,

            maxLines: 2,

            overflow: TextOverflow.ellipsis,

            style: const TextStyle(
              fontWeight: FontWeight.w700,

              fontSize: 13,
            ),
          ),

          subtitle: Column(
            mainAxisSize: MainAxisSize.min,

            crossAxisAlignment:
            CrossAxisAlignment.start,

            children: [
              const SizedBox(height: 3),

              Text(
                facility.category,

                style: const TextStyle(
                  fontSize: 11,
                ),
              ),

              // Identify demonstration facilities.
              if (facility.isDemo)
                const Text(
                  'Demo facility - test location only',

                  style: TextStyle(
                    fontSize: 10,

                    color: Color(0xFFB7791F),
                  ),
                ),

              // Display additional facility notes.
              if (facility.notes.isNotEmpty)
                Text(
                  facility.notes,

                  maxLines: 2,

                  overflow: TextOverflow.ellipsis,

                  style: const TextStyle(
                    fontSize: 10,

                    color: Colors.black54,
                  ),
                ),

              // Identify the nearest listed facility
              // only when validated GPS is available.
              if (nearest)
                Padding(
                  padding:
                  const EdgeInsets.only(top: 4),

                  child: Text(
                    facility.isDemo
                        ? 'Nearest listed demo facility'
                        : 'Nearest listed facility',

                    style: const TextStyle(
                      color: ecoGreen,

                      fontSize: 10,

                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),

          // Display distance only when GPS is available.
          trailing: distance == null
              ? const Icon(Icons.chevron_right)
              : Text(
            '${distance.toStringAsFixed(1)} km',

            style: const TextStyle(
              fontSize: 12,

              fontWeight: FontWeight.w600,
            ),
          ),

          onTap: () {
            _selectFacility(facility);
          },
        ),
      ),
    );
  }
}
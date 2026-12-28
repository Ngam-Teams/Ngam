import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'ngam_maps_dialog.dart';
import 'glass_toast.dart';

class MapPicker extends StatefulWidget {
  final LatLng initialCenter;
  final ValueChanged<LatLng> onLocationSelected;

  const MapPicker({
    super.key,
    required this.initialCenter,
    required this.onLocationSelected,
  });

  @override
  State<MapPicker> createState() => _MapPickerState();
}

class _MapPickerState extends State<MapPicker> {
  LatLng? _selectedLocation;
  final MapController _mapController = MapController();
  double _rotation = 0.0;
  bool _isLoadingLocation = false;


  @override
  void initState() {
    super.initState();
  }

  Future<void> _fetchCurrentLocation() async {
    if (mounted) {
      setState(() => _isLoadingLocation = true);
    }
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          showGlassToast(
            context,
            'Sila aktifkan servis lokasi (GPS).',
            isError: true,
          );
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            showGlassToast(
              context,
              'Keizinan lokasi ditolak.',
              isError: true,
            );
          }
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          showGlassToast(
            context,
            'Keizinan lokasi ditolak secara kekal. Sila tukar di tetapan peranti.',
            isError: true,
          );
        }
        return;
      }

      // Try to get last known position first (fast, doesn't hang emulators)
      Position? pos = await Geolocator.getLastKnownPosition();

      // If no last known position, try to get current position with low accuracy
      pos ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      ).timeout(const Duration(seconds: 5), onTimeout: () {
        throw 'Location timeout';
      });
      
      final latLng = LatLng(pos.latitude, pos.longitude);
      if (mounted) {
        _mapController.move(latLng, 15.0);
        setState(() {
          _selectedLocation = latLng;
        });
        widget.onLocationSelected(latLng);
      }
    } catch (e) {
      if (mounted) {
        showGlassToast(
          context,
          'Gagal mendapatkan lokasi semasa. Sila set lokasi anda di peranti.',
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoadingLocation = false);
      }
    }
  }

  Future<List<Map<String, dynamic>>> _searchPhoton(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];
    final results = <Map<String, dynamic>>[];

    // 1. Enjin Utama: Nominatim (Rasmi OpenStreetMap Malaysia)
    try {
      final nomUri = Uri.parse(
        'https://nominatim.openstreetmap.org/search?q=${Uri.encodeComponent(trimmed)}&format=json&addressdetails=1&limit=5&countrycodes=my',
      );
      final response = await http
          .get(
            nomUri,
            headers: kIsWeb ? null : const {'User-Agent': 'NgamApp/1.0 (contact@ngam.dev)'},
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List? ?? [];
        for (final item in list) {
          final lat = double.tryParse(item['lat']?.toString() ?? '') ?? 0.0;
          final lon = double.tryParse(item['lon']?.toString() ?? '') ?? 0.0;
          final name = item['name']?.toString() ?? '';
          final displayName = item['display_name']?.toString() ?? '';
          final addr = item['address'] as Map<String, dynamic>? ?? {};
          final subtitle = [
            addr['road'] ?? addr['suburb'],
            addr['city'] ?? addr['town'] ?? addr['county'],
            addr['state'],
          ].where((p) => p != null && p.toString().isNotEmpty).join(', ');

          if (lat != 0.0 && lon != 0.0) {
            results.add({
              'title': name.isNotEmpty ? name : (subtitle.isNotEmpty ? subtitle : displayName),
              'subtitle': subtitle.isNotEmpty ? subtitle : displayName,
              'lat': lat,
              'lng': lon,
            });
          }
        }
      }
    } catch (_) {}

    // 2. Sandaran (Fallback): Photon Komoot
    if (results.isEmpty) {
      try {
        final uri = Uri.parse(
          'https://photon.komoot.io/api/?q=${Uri.encodeComponent(trimmed)}&limit=5&lat=${widget.initialCenter.latitude}&lon=${widget.initialCenter.longitude}',
        );
        final response = await http.get(uri).timeout(const Duration(seconds: 4));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final features = data['features'] as List? ?? [];
          for (final f in features) {
            final props = f['properties'] as Map<String, dynamic>? ?? {};
            final geom = f['geometry'] as Map<String, dynamic>? ?? {};
            final coords = geom['coordinates'] as List? ?? [];
            if (coords.length >= 2) {
              final lon = (coords[0] as num).toDouble();
              final lat = (coords[1] as num).toDouble();
              final name = props['name'] ?? props['street'] ?? '';
              final parts = [
                props['street'],
                props['city'] ?? props['county'],
                props['state'],
              ].where((p) => p != null && p.toString().isNotEmpty && p != name).join(', ');

              results.add({
                'title': name.isNotEmpty ? name : (parts.isNotEmpty ? parts : 'Lokasi'),
                'subtitle': parts,
                'lat': lat,
                'lng': lon,
              });
            }
          }
        }
      } catch (_) {}
    }

    return results;
  }

  void _openSearchSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        String searchQuery = '';
        List<Map<String, dynamic>> results = [];
        bool isSearching = false;

        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.65,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Cari Alamat atau Kawasan',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Builder(
                    builder: (ctx) {
                      final isDark = Theme.of(ctx).brightness == Brightness.dark;
                      return Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(26),
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.white.withValues(alpha: 0.78),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.65),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedSearch01,
                              color: Color(0xFF38BDF8),
                              size: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                autofocus: true,
                                style: TextStyle(
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Taip nama tempat, jalan, atau poskod...',
                                  hintStyle: TextStyle(
                                    color: isDark ? Colors.white54 : Colors.grey.shade600,
                                    fontSize: 13.5,
                                  ),
                                  filled: false,
                                  fillColor: Colors.transparent,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  errorBorder: InputBorder.none,
                                  disabledBorder: InputBorder.none,
                                  focusedErrorBorder: InputBorder.none,
                                ),
                                onChanged: (val) async {
                                  searchQuery = val;
                                  if (val.trim().length >= 3) {
                                    setSheetState(() => isSearching = true);
                                    final res = await _searchPhoton(val);
                                    if (searchQuery == val) {
                                      setSheetState(() {
                                        results = res;
                                        isSearching = false;
                                      });
                                    }
                                  } else {
                                    setSheetState(() => results = []);
                                  }
                                },
                              ),
                            ),
                            if (isSearching)
                              const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: results.isEmpty
                        ? Center(
                            child: Text(
                              searchQuery.length < 3
                                  ? 'Taip sekurang-kurangnya 3 huruf untuk mula mencari.'
                                  : (isSearching ? 'Sedang mencari...' : 'Tiada lokasi dijumpai.'),
                              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                            ),
                          )
                        : ListView.separated(
                            itemCount: results.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final item = results[index];
                              return ListTile(
                                leading: const HugeIcon(icon: HugeIcons.strokeRoundedLocation01, color: Colors.blue, size: 20),
                                title: Text(item['title'] as String, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                                subtitle: (item['subtitle'] as String).isNotEmpty
                                    ? Text(item['subtitle'] as String, style: TextStyle(color: Colors.grey.shade600, fontSize: 12))
                                    : null,
                                onTap: () {
                                  final lat = item['lat'] as double;
                                  final lng = item['lng'] as double;
                                  final pos = LatLng(lat, lng);
                                  _mapController.move(pos, 16.0);
                                  setState(() {
                                    _selectedLocation = pos;
                                  });
                                  widget.onLocationSelected(pos);
                                  Navigator.pop(sheetContext);
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: 200,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.withValues(alpha: 0.3)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: widget.initialCenter,
              initialZoom: 13.0,
              onMapReady: _fetchCurrentLocation,
              onTap: (tapPosition, point) {
                setState(() {
                  _selectedLocation = point;
                });
                widget.onLocationSelected(point);
              },

              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onPositionChanged: (position, hasGesture) {
                if (position.rotation != _rotation) {
                  setState(() {
                    _rotation = position.rotation;
                  });
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
                subdomains: const ['0', '1', '2', '3'],
                userAgentPackageName: 'com.ngam.app',
                errorTileCallback: (tile, error, stackTrace) {},
                keepBuffer: 5,
                panBuffer: 3,
                maxNativeZoom: 19,
                tileBuilder: (context, tileWidget, tile) {
                  if (!isDark) return tileWidget;
                  return ColorFiltered(
                    colorFilter: const ColorFilter.matrix([
                      // Calibrated 1:1 Google Maps Dark Mode Color Matrix
                       0.489, -1.062, -0.418, 0.0, 272.461,
                      -0.201, -0.165, -0.604, 0.0, 273.593,
                      -0.155, -0.872,  0.174, 0.0, 270.512,
                       0.0,    0.0,    0.0,   1.0,   0.0,
                    ]),
                    child: tileWidget,
                  );
                },
              ),
              if (_selectedLocation != null) ...[
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: _selectedLocation!,
                      color: const Color(0xFF42A5F5).withValues(alpha: 0.15),
                      borderColor: const Color(0xFF42A5F5).withValues(alpha: 0.4),
                      borderStrokeWidth: 1.5,
                      radius: 80,
                      useRadiusInMeter: true,
                    ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _selectedLocation!,
                      width: 44,
                      height: 48,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedLocation01,
                            size: 44,
                            color: Color(0xFFE53935),
                          ),
                          Positioned(
                            top: 12,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          
          // NgamMaps Attribution Badge (Belah Kiri Bawah - Gaya Grab)
          Positioned(
            left: 10,
            bottom: 10,
            child: NgamMapsAttributionBadge(isDark: isDark),
          ),

          // Control untuk Map (Belah Kanan)
          Positioned(
            right: 12,
            bottom: 10,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Butang pusing Utara balik
                if (_rotation != 0.0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: FloatingActionButton.small(
                      heroTag: 'compass_btn',
                      backgroundColor: Theme.of(context).primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 4,
                      onPressed: () {
                        _mapController.rotate(0);
                      },
                      child: Transform.rotate(
                        angle: -_rotation * (3.1415926535897932 / 180),
                        child: const HugeIcon(icon: HugeIcons.strokeRoundedNavigation01, color: Colors.white, size: 20),
                      ),
                    ),
                  ),
                // Butang cari alamat / kawasan
                Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: FloatingActionButton.small(
                    heroTag: 'search_address_btn',
                    backgroundColor: Theme.of(context).primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 4,
                    tooltip: 'Cari Alamat',
                    onPressed: _openSearchSheet,
                    child: const HugeIcon(icon: HugeIcons.strokeRoundedSearch01, color: Colors.white, size: 20),
                  ),
                ),
                // Butang cari aku kat mana
                FloatingActionButton.small(
                  heroTag: 'gps_btn',
                  backgroundColor: Theme.of(context).primaryColor,
                  foregroundColor: Colors.white,
                  elevation: 4,
                  onPressed: _fetchCurrentLocation,
                  child: _isLoadingLocation 
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const HugeIcon(icon: HugeIcons.strokeRoundedLocation01, color: Colors.white, size: 20),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

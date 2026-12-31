import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_map_vector_tiles/flutter_map_vector_tiles.dart' as vt;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../design.dart';
import '../qa_mode.dart';
import 'api.dart';

/// OpenFreeMap provides keyless vector styles and commercial use. The
/// provider is configurable without hard-coding a paid service credential.
const radarDarkStyle = String.fromEnvironment(
  'RADAR_DARK_STYLE',
  defaultValue: 'https://tiles.openfreemap.org/styles/dark',
);
const radarLightStyle = String.fromEnvironment(
  'RADAR_LIGHT_STYLE',
  defaultValue: 'https://tiles.openfreemap.org/styles/positron',
);

class RadarMap extends StatefulWidget {
  const RadarMap({
    super.key,
    required this.center,
    required this.radius,
    required this.items,
    required this.selected,
    required this.onMove,
    required this.onPickCenter,
    required this.onTap,
    required this.dark,
    required this.onTheme,
    required this.dirty,
    required this.onSearch,
    required this.locked,
    required this.loading,
    this.initialZoom,
    this.onZoom,
  });
  final LatLng? center;
  final int radius;
  final List<RadarProspect> items;
  final Set<String> selected;
  final ValueChanged<LatLng> onMove, onPickCenter;
  final ValueChanged<RadarProspect> onTap;
  final bool dark, dirty, locked, loading;
  final VoidCallback onTheme;
  final VoidCallback? onSearch;
  final double? initialZoom;
  final ValueChanged<double>? onZoom;
  @override
  State<RadarMap> createState() => _RadarMapState();
}

class _RadarMapState extends State<RadarMap> {
  final _map = MapController();
  bool _ready = false;
  final _failedThemes = <bool>{};
  final _tileEpoch = <bool, int>{};
  bool get _tilesFailed => _failedThemes.contains(widget.dark);
  final _styles = <bool, vt.Style>{};
  final _themes = <bool, vt.Theme>{};
  final _styleLoads = <bool>{};
  @override
  void initState() {
    super.initState();
    _loadStyle(widget.dark);
  }

  Future<void> _loadStyle(bool dark) async {
    if (localQa) {
      if (mounted) setState(() => _failedThemes.add(dark));
      return;
    }
    if (_styles.containsKey(dark) || !_styleLoads.add(dark)) return;
    try {
      final style = await vt.StyleReader(
        uri: dark ? radarDarkStyle : radarLightStyle,
        language: 'pt',
        headers: kIsWeb
            ? const {}
            : const {
                'User-Agent': 'LeadCapture/0.1 (https://leadcapture.online)',
              },
      ).read();
      if (!mounted) {
        style.dispose();
        return;
      }
      setState(() {
        _styles[dark] = style;
        // OpenFreeMap styles can omit a name, resulting in identical cache
        // signatures in the renderer. Separate the raster caches by style.
        _themes[dark] = vt.Theme(
          id: style.theme.id + (dark ? '|lc-dark' : '|lc-light'),
          layers: style.theme.layers,
          light: style.theme.light,
        );
        _failedThemes.remove(dark);
      });
    } catch (_) {
      if (mounted) setState(() => _failedThemes.add(dark));
    } finally {
      _styleLoads.remove(dark);
      if (mounted) setState(() {});
    }
  }

  void _mapWarning(bool dark, int epoch, String message) {
    if (!message.toLowerCase().contains('tile') ||
        !message.toLowerCase().contains('failed')) {
      return;
    }
    if (mounted && !_failedThemes.contains(dark)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_tileEpoch[dark] ?? 0) == epoch &&
            !_failedThemes.contains(dark)) {
          setState(() => _failedThemes.add(dark));
        }
      });
    }
  }

  void _retryMap() {
    final dark = widget.dark;
    setState(() {
      _failedThemes.remove(dark);
      _tileEpoch[dark] = (_tileEpoch[dark] ?? 0) + 1;
    });
    if (!_styles.containsKey(dark)) _loadStyle(dark);
  }

  void _attribution() {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Fontes do mapa'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in const [
              ('OpenFreeMap', 'https://openfreemap.org'),
              ('© OpenMapTiles', 'https://www.openmaptiles.org/'),
              ('© OpenStreetMap', 'https://www.openstreetmap.org/copyright'),
            ])
              ListTile(
                title: Text(e.$1),
                trailing: const Icon(Icons.open_in_new, size: 16),
                onTap: () {
                  if (permitsQaNavigation(context)) launchUrl(Uri.parse(e.$2));
                },
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  LatLng? _lastGesture;
  Size _viewport = const Size(400, 400);
  double _zoomFor(int radius) {
    final lat = widget.center?.latitude ?? 0;
    final diameter = math.min(_viewport.width, _viewport.height) * 0.77;
    final metersPerPixel = 2 * radius / math.max(100, diameter);
    return (math.log(
              156543.03392 * math.cos(lat * math.pi / 180) / metersPerPixel,
            ) /
            math.ln2)
        .clamp(3.0, 19.0);
  }

  @override
  void didUpdateWidget(covariant RadarMap old) {
    super.didUpdateWidget(old);
    if (_ready &&
        widget.center != old.center &&
        widget.center != _lastGesture) {
      _map.move(
        widget.center ?? const LatLng(-14, -52),
        widget.center == null ? 4 : _zoomFor(widget.radius),
      );
    }
    if (_ready && widget.radius != old.radius && widget.center != null) {
      _map.move(widget.center!, _zoomFor(widget.radius));
    }
    if (old.dark != widget.dark) {
      _loadStyle(widget.dark);
    }
  }

  void _zoom(double delta) {
    if (_ready) {
      _map.move(_map.camera.center, (_map.camera.zoom + delta).clamp(3, 19));
    }
  }

  @override
  void dispose() {
    _map.dispose();
    for (final style in _styles.values) {
      style.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final center = widget.center ?? const LatLng(-14, -52);
    final pins = widget.items.where((x) => x.point != null).toList();
    final dark = widget.dark;
    final tileEpoch = _tileEpoch[dark] ?? 0;
    return LayoutBuilder(
      builder: (context, box) {
        _viewport = Size(box.maxWidth, box.maxHeight);
        return ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            children: [
              Positioned.fill(
                child: FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: center,
                    initialZoom: widget.center == null
                        ? 4
                        : widget.initialZoom ?? _zoomFor(widget.radius),
                    minZoom: 3,
                    maxZoom: 19,
                    backgroundColor: dark
                        ? const Color(0xff202929)
                        : const Color(0xffe7eae7),
                    interactionOptions: InteractionOptions(
                      flags: widget.locked
                          ? InteractiveFlag.none
                          : InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onMapReady: () => _ready = true,
                    onTap: (_, p) {
                      if (widget.center == null && !widget.locked) {
                        widget.onPickCenter(p);
                      }
                    },
                    onPositionChanged: (camera, gesture) {
                      widget.onZoom?.call(camera.zoom);
                      if (gesture && !widget.locked && widget.center != null) {
                        _lastGesture = camera.center;
                        widget.onMove(camera.center);
                      }
                    },
                  ),
                  children: [
                    if (_styles[dark] case final style?)
                      vt.VectorTileLayer(
                        key: ValueKey((dark, tileEpoch)),
                        theme: _themes[dark]!,
                        tileProviders: style.providers,
                        rasterSources: style.rasterSources,
                        sprites: style.sprites,
                        glyphs: style.glyphs,
                        concurrency: 3,
                        diskCacheMaximumSizeInBytes: 40 * 1024 * 1024,
                        logger: vt.Logger.custom(
                          onWarn: (message) =>
                              _mapWarning(dark, tileEpoch, message),
                        ),
                      ),
                    if (widget.center != null)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: center,
                            radius: widget.radius.toDouble(),
                            useRadiusInMeter: true,
                            color: const Color(
                              0xff40d8a0,
                            ).withValues(alpha: 0.10),
                            borderColor: const Color(0xff51d4a0),
                            borderStrokeWidth: 1.6,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        for (final p in pins)
                          Marker(
                            point: p.point!,
                            width: 42,
                            height: 42,
                            child: Semantics(
                              button: true,
                              label:
                                  '${p.name}, ${p.captured ? 'captado' : 'novo'}',
                              child: Tooltip(
                                message: p.name,
                                child: GestureDetector(
                                  onTap: () => widget.onTap(p),
                                  child: Center(
                                    child: Container(
                                      width: widget.selected.contains(p.id)
                                          ? 35
                                          : 28,
                                      height: widget.selected.contains(p.id)
                                          ? 35
                                          : 28,
                                      decoration: BoxDecoration(
                                        color: p.captured
                                            ? const Color(0xff4388cf)
                                            : const Color(0xffed776f),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: widget.selected.contains(p.id)
                                              ? green
                                              : Colors.white,
                                          width: widget.selected.contains(p.id)
                                              ? 4
                                              : 2,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: .3,
                                            ),
                                            blurRadius: 8,
                                          ),
                                        ],
                                      ),
                                      child: Icon(
                                        p.captured
                                            ? Icons.check
                                            : Icons.storefront_outlined,
                                        size: 15,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (widget.center != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: center,
                            width: 34,
                            height: 34,
                            child: IgnorePointer(
                              child: Icon(
                                Icons.my_location,
                                color: dark ? green : emerald,
                                size: 26,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              Positioned(
                top: 14,
                left: 14,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xff122321),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.loading ? Colors.amber : green,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        widget.loading
                            ? 'Buscando…'
                            : widget.dirty
                            ? 'Nova área'
                            : 'Radar de área',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 14,
                right: 14,
                child: Column(
                  children: [
                    _MapButton(
                      icon: dark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      label: 'Alternar tema do mapa',
                      onTap: widget.onTheme,
                    ),
                    const SizedBox(height: 8),
                    _MapButton(
                      icon: Icons.add,
                      label: 'Aproximar mapa',
                      onTap: () => _zoom(1),
                    ),
                    const SizedBox(height: 5),
                    _MapButton(
                      icon: Icons.remove,
                      label: 'Afastar mapa',
                      onTap: () => _zoom(-1),
                    ),
                  ],
                ),
              ),
              if (!_tilesFailed && !_styles.containsKey(dark))
                const Positioned(
                  top: 60,
                  left: 14,
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Carregando mapa…',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ),
              if (_tilesFailed)
                Positioned(
                  top: 60,
                  left: 14,
                  right: 66,
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Mapa indisponível. A lista continua acessível.',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                          TextButton(
                            onPressed: _retryMap,
                            child: const Text(
                              'Tentar novamente',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (widget.center == null)
                const Positioned(
                  bottom: 39,
                  left: 12,
                  right: 12,
                  child: Center(
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.all(Radius.circular(9)),
                      child: Padding(
                        padding: EdgeInsets.all(9),
                        child: Text(
                          'Toque no mapa para definir a área',
                          style: TextStyle(fontSize: 12, color: ink),
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.dirty && widget.center != null)
                Positioned(
                  bottom: 39,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: FilledButton.icon(
                      onPressed: widget.onSearch,
                      icon: const Icon(Icons.search, size: 18),
                      label: const Text('Buscar nesta área'),
                      style: FilledButton.styleFrom(
                        backgroundColor: emerald,
                        minimumSize: const Size(0, 40),
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 8,
                left: 12,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .92),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: InkWell(
                    onTap: _attribution,
                    child: const Text(
                      'OpenFreeMap · © OpenMapTiles · © OSM',
                      style: TextStyle(fontSize: 9, color: ink),
                    ),
                  ),
                ),
              ),
              if (widget.center != null)
                Positioned(
                  bottom: 8,
                  right: 12,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .92),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      'Raio ${(widget.radius / 1000).toStringAsFixed(widget.radius % 1000 == 0 ? 0 : 1)} km',
                      style: const TextStyle(
                        fontSize: 11,
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 2,
    borderRadius: BorderRadius.circular(10),
    child: IconButton(
      tooltip: label,
      icon: Icon(icon, color: ink),
      onPressed: onTap,
    ),
  );
}

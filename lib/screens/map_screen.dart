import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/facility.dart';
import '../services/database_helper.dart';
import '../services/emergency_service.dart';
import '../ui/category_style.dart';

/// Set to true after you add tiles under assets/tiles/{z}/{x}/{y}.png
/// (and list `assets/tiles/` in pubspec.yaml). Gives real offline basemaps.
const bool kUseBundledTiles = false;

/// Change to your app's real package name (see android/app/build.gradle).
const String kTileUserAgent = 'com.example.bantay_tabang';

final _coverage = LatLngBounds(
  const LatLng(10.67, 122.45),
  const LatLng(10.82, 122.62),
);
const _fallbackCenter = LatLng(10.72, 122.56);

/// A point other screens (e.g. Advisories) ask the map to show.
class MapFocus {
  final LatLng point;
  final String label;
  const MapFocus(this.point, this.label);
}

/// Set `mapFocus.value` to make the map jump to a point and drop a marker.
final ValueNotifier<MapFocus?> mapFocus = ValueNotifier<MapFocus?>(null);

/// True if the point lies inside the offline map's coverage box.
bool isInMapCoverage(double lat, double lng) =>
    _coverage.contains(LatLng(lat, lng));

/// Small tinted capsule used for sheet badges.
Widget _pill(String text, Color color, {IconData? icon}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withOpacity(0.16),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withOpacity(0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
        ],
        Text(text,
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

class MapScreen extends StatefulWidget {
  /// True while the Map tab is visible; used to refresh facilities on entry.
  final bool active;
  const MapScreen({super.key, this.active = true});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _service = EmergencyService.instance;
  final _controller = MapController();

  List<Facility> _facilities = [];
  EmergencyCategory? _filter; // null = show all
  bool _legendOpen = false;
  bool _online = true;
  bool _centeredOnce = false;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _loadFacilities();
    _initConnectivity();
    _centeredOnce = _service.currentFix.value != null;
    _service.currentFix.addListener(_onFix);
    mapFocus.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(covariant MapScreen old) {
    super.didUpdateWidget(old);
    if (!old.active && widget.active) _loadFacilities();
  }

  @override
  void dispose() {
    _service.currentFix.removeListener(_onFix);
    mapFocus.removeListener(_onFocus);
    _connSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadFacilities() async {
    final list = await DatabaseHelper.instance.getAllFacilities();
    if (mounted) setState(() => _facilities = list);
  }

  Future<void> _initConnectivity() async {
    final r = await Connectivity().checkConnectivity();
    _setOnline(r);
    _connSub = Connectivity().onConnectivityChanged.listen(_setOnline);
  }

  void _setOnline(List<ConnectivityResult> r) {
    if (!mounted) return;
    setState(() => _online = r.any((e) => e != ConnectivityResult.none));
  }

  /// Auto-center once when the first GPS fix arrives.
  void _onFix() {
    final fix = _service.currentFix.value;
    if (fix == null || _centeredOnce) return;
    _centeredOnce = true;
    try {
      _controller.move(LatLng(fix.lat, fix.lng), 14.5);
    } catch (_) {
      // Map not ready yet; initialCenter will pick the fix up on next build.
    }
  }

  /// Another screen asked us to show a point (e.g. an earthquake epicenter).
  void _onFocus() {
    final f = mapFocus.value;
    if (f == null) return;
    try {
      _controller.move(f.point, 12.5);
    } catch (_) {
      // Map not ready yet; ignore.
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _centerOnMe() {
    final fix = _service.currentFix.value;
    if (fix == null) {
      _snack('Waiting for a GPS fix…');
      return;
    }
    _controller.move(LatLng(fix.lat, fix.lng), 15.5);
  }

  Future<void> _call(String number) async {
    final ok = await _service.call(number);
    if (!ok) _snack('Could not open the dialer.');
  }

  Future<void> _sos(Facility f) async {
    final r = await _service.sendSos(
      category: f.category,
      fix: _service.currentFix.value,
      facility: f,
    );
    _snack(r.launched
        ? 'SMS app opened. Press Send. Report #${r.reportId} logged.'
        : 'Could not open the SMS app. Report #${r.reportId} was logged.');
  }

  // --- facility sheet --------------------------------------------------------

  void _showFacility(Facility f) {
    final fix = _service.currentFix.value;
    final withDist = fix == null
        ? f
        : f.withDistance(
            Geolocator.distanceBetween(fix.lat, fix.lng, f.lat, f.lng));
    final color = kCategoryColor[f.category]!;
    final address = f.address.isEmpty ? f.city : '${f.address}, ${f.city}';

    Widget infoRow(IconData icon, String text, {Color? iconColor}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: iconColor ?? Colors.white54),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(text,
                      style: const TextStyle(color: Colors.white70))),
            ],
          ),
        );

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // drag handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _pill(f.category.label.toUpperCase(), color,
                      icon: kCategoryIcon[f.category]),
                  withDist.distanceMeters == null
                      ? _pill('No GPS fix', Colors.white54, icon: Icons.gps_off)
                      : _pill('${withDist.distanceLabel} away', Colors.white70,
                          icon: Icons.near_me),
                ],
              ),
              const SizedBox(height: 10),
              Text(f.name,
                  style: const TextStyle(
                      fontSize: 21, fontWeight: FontWeight.w800)),
              infoRow(Icons.place_outlined, address),
              infoRow(
                Icons.call_outlined,
                f.phone == null
                    ? 'No number on file. Call dials 911.'
                    : f.phone!,
              ),
              infoRow(
                Icons.sms_outlined,
                f.sms == null
                    ? 'No SMS number on file. SMS app opens without a recipient.'
                    : f.sms!,
              ),
              if (!f.verified)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: _pill('Contact details not yet verified', Colors.amber,
                      icon: Icons.warning_amber_rounded),
                ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _call(f.dialNumber);
                      },
                      icon: const Icon(Icons.call),
                      label:
                          Text('CALL ${f.phone == null ? '911' : ''}'.trim()),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: color,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _sos(f);
                      },
                      icon: const Icon(Icons.sms),
                      label: const Text('SOS SMS'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- UI --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final initialFix = _service.currentFix.value;
    final TileProvider tileProvider =
        kUseBundledTiles ? AssetTileProvider() : NetworkTileProvider();
    final shown = _filter == null
        ? _facilities
        : _facilities.where((f) => f.category == _filter).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('MAP',
            style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _centerOnMe,
        icon: const Icon(Icons.my_location),
        label: const Text('Center on Me'),
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _controller,
            options: MapOptions(
              initialCenter: initialFix == null
                  ? _fallbackCenter
                  : LatLng(initialFix.lat, initialFix.lng),
              initialZoom: initialFix == null ? 12.5 : 14.5,
              minZoom: 11,
              maxZoom: 18,
              backgroundColor: const Color(0xFF0E1116),
              cameraConstraint: CameraConstraint.containCenter(bounds: _coverage),
              interactionOptions: InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              // Always-visible dark canvas with a lat/lng grid. Tiles draw over
              // it when available; in Airplane Mode the grid shows through.
              const _OfflineGridLayer(),
              TileLayer(
                urlTemplate: kUseBundledTiles
                    ? 'assets/tiles/{z}/{x}/{y}.png'
                    : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                tileProvider: tileProvider,
                userAgentPackageName: kTileUserAgent,
                maxNativeZoom: 19,
                errorTileCallback: (tile, error, stack) {}, // stay quiet offline
                evictErrorTileStrategy:
                    EvictErrorTileStrategy.notVisibleRespectMargin,
              ),
              // Accuracy circle
              ValueListenableBuilder<LocationFix?>(
                valueListenable: _service.currentFix,
                builder: (_, fix, __) => CircleLayer<Object>(
                  circles: fix == null
                      ? const []
                      : [
                          CircleMarker(
                            point: LatLng(fix.lat, fix.lng),
                            radius: fix.accuracy ?? 20,
                            useRadiusInMeter: true,
                            color: Colors.blue.withOpacity(0.15),
                            borderColor: Colors.blueAccent,
                            borderStrokeWidth: 1.5,
                          ),
                        ],
                ),
              ),
              // Facility markers (respecting the category filter)
              MarkerLayer(
                markers: [
                  for (final f in shown)
                    Marker(
                      point: LatLng(f.lat, f.lng),
                      width: 40,
                      height: 40,
                      child: GestureDetector(
                        onTap: () => _showFacility(f),
                        child: Container(
                          decoration: BoxDecoration(
                            color: kCategoryColor[f.category],
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: const [
                              BoxShadow(color: Colors.black54, blurRadius: 4),
                            ],
                          ),
                          child: Icon(kCategoryIcon[f.category],
                              color: Colors.white, size: 22),
                        ),
                      ),
                    ),
                ],
              ),
              // Point requested by another screen (e.g. earthquake epicenter).
              // Tap shows its label; long-press removes it.
              ValueListenableBuilder<MapFocus?>(
                valueListenable: mapFocus,
                builder: (_, focus, __) => MarkerLayer(
                  markers: focus == null
                      ? const []
                      : [
                          Marker(
                            point: focus.point,
                            width: 44,
                            height: 44,
                            alignment: Alignment.topCenter,
                            child: GestureDetector(
                              onTap: () => _snack(focus.label),
                              onLongPress: () => mapFocus.value = null,
                              child: const Icon(Icons.location_on,
                                  size: 44, color: Colors.purpleAccent),
                            ),
                          ),
                        ],
                ),
              ),
              // User dot (on top of facilities)
              ValueListenableBuilder<LocationFix?>(
                valueListenable: _service.currentFix,
                builder: (_, fix, __) => MarkerLayer(
                  markers: fix == null
                      ? const []
                      : [
                          Marker(
                            point: LatLng(fix.lat, fix.lng),
                            width: 24,
                            height: 24,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.blueAccent,
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: Colors.white, width: 3),
                                boxShadow: const [
                                  BoxShadow(
                                      color: Colors.black54, blurRadius: 6),
                                ],
                              ),
                            ),
                          ),
                        ],
                ),
              ),
              RichAttributionWidget(
                alignment: AttributionAlignment.bottomLeft,
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),
          // Overlays: offline banner, filter bar + legend toggle, legend card
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_online)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade800,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'OFFLINE · map tiles may be missing. GPS and pins still work.',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                _filterBar(),
                if (_legendOpen)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _legend(),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- filter bar + legend ---------------------------------------------------

  Widget _filterBar() {
    const cats = EmergencyCategory.values;
    return SizedBox(
      height: 46, // 38px pills + room for their drop shadow
      child: Row(
        children: [
          Expanded(
            // Soft right-edge fade so pills glide under the Legend button
            // instead of being cut off abruptly.
            child: LayoutBuilder(
              builder: (_, box) {
                final fadeStart = box.maxWidth <= 28
                    ? 0.0
                    : (box.maxWidth - 28) / box.maxWidth;
                return ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => LinearGradient(
                    colors: const [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, fadeStart, 1],
                  ).createShader(rect),
                  child: _SwipeChipRow(
                    chips: [
                      _SwipeChip('All', color: Colors.blueGrey.shade300),
                      for (final c in cats)
                        _SwipeChip(c.label,
                            icon: kCategoryIcon[c], color: kCategoryColor[c]!),
                    ],
                    selectedIndex:
                        _filter == null ? 0 : cats.indexOf(_filter!) + 1,
                    onSelected: (i) => setState(
                        () => _filter = i == 0 ? null : cats[i - 1]),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 6),
          _legendButton(),
        ],
      ),
    );
  }

  /// Pinned Legend toggle: same 38px height, fill and shadow as the pills.
  Widget _legendButton() {
    final open = _legendOpen;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        height: _kMapPillHeight,
        decoration: BoxDecoration(
          color: open ? const Color(0xFFE5E7EB) : _kMapPillFill,
          borderRadius: BorderRadius.circular(_kMapPillHeight / 2),
          border: Border.all(
              color: open ? Colors.black54 : _kMapPillHairline,
              width: open ? 1.6 : 1.2),
          boxShadow: _kMapPillShadow,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(_kMapPillHeight / 2),
            onTap: () => setState(() => _legendOpen = !_legendOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.layers, size: 18, color: _kMapPillText),
                  const SizedBox(width: 6),
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: open ? FontWeight.w800 : FontWeight.w600,
                      color: _kMapPillText,
                    ),
                    child: const Text('Legend', maxLines: 1, softWrap: false),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _legend() {
    Widget row(Color color, String label) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(label,
                  style: const TextStyle(fontSize: 12, color: _kMapPillText)),
            ],
          ),
        );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _kMapPillFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kMapPillHairline),
        boxShadow: _kMapPillShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in EmergencyCategory.values)
            row(kCategoryColor[c]!, c.label),
          row(Colors.blueAccent, 'You'),
          row(Colors.purpleAccent, 'Selected earthquake'),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Single-row swipeable pill bar for the map overlay (high contrast on the map)
// -----------------------------------------------------------------------------

const double _kMapPillHeight = 38;
const Color _kMapPillFill = Color(0xF7FFFFFF); // near-white surface
const Color _kMapPillText = Colors.black; // black text on the surface
const Color _kMapPillHairline = Color(0x1A000000); // 10% black, barely visible
const List<BoxShadow> _kMapPillShadow = [
  BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1)),
];

class _SwipeChip {
  final String label;
  final IconData? icon;
  final Color color;
  const _SwipeChip(this.label, {this.icon, required this.color});
}

class _SwipeChipRow extends StatefulWidget {
  final List<_SwipeChip> chips;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const _SwipeChipRow({
    required this.chips,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  State<_SwipeChipRow> createState() => _SwipeChipRowState();
}

class _SwipeChipRowState extends State<_SwipeChipRow> {
  // keepScrollOffset: false: never touch PageStorage (avoids key collisions).
  final _scroll = ScrollController(keepScrollOffset: false);
  late List<GlobalKey> _keys =
      List.generate(widget.chips.length, (_) => GlobalKey());

  @override
  void didUpdateWidget(covariant _SwipeChipRow old) {
    super.didUpdateWidget(old);
    if (old.chips.length != widget.chips.length) {
      _keys = List.generate(widget.chips.length, (_) => GlobalKey());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Smoothly scrolls chip [i] to the middle of the row (clamped at the ends).
  void _reveal(int i) {
    final ctx = _keys[i].currentContext;
    if (ctx == null || !_scroll.hasClients) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final target = viewport
        .getOffsetToReveal(box, 0.5)
        .offset
        .clamp(_scroll.position.minScrollExtent,
            _scroll.position.maxScrollExtent)
        .toDouble();
    _scroll.animateTo(target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic);
  }

  Widget _pill(int i) {
    final chip = widget.chips[i];
    final selected = i == widget.selectedIndex;
    const r = _kMapPillHeight / 2;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      height: _kMapPillHeight,
      decoration: BoxDecoration(
        color: selected
            ? Color.alphaBlend(chip.color.withAlpha(70), Colors.white)
            : _kMapPillFill,
        borderRadius: BorderRadius.circular(r),
        border: Border.all(
          color: selected ? chip.color : chip.color.withAlpha(150),
          width: selected ? 1.6 : 1.2,
        ),
        boxShadow: _kMapPillShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(r),
          onTap: () {
            widget.onSelected(i);
            _reveal(i);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chip.icon != null) ...[
                  TweenAnimationBuilder<Color?>(
                    tween: ColorTween(
                      end: selected ? _kMapPillText : chip.color,
                    ),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    builder: (_, color, __) => Icon(
                      chip.icon,
                      size: 18,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    color: _kMapPillText,
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                  child: Text(chip.label, maxLines: 1, softWrap: false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      // Right padding lets the last pill scroll fully clear of the edge fade.
      padding: const EdgeInsets.fromLTRB(0, 4, 28, 4),
      child: Row(
        children: [
          for (var i = 0; i < widget.chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            KeyedSubtree(key: _keys[i], child: _pill(i)),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Offline canvas: dark background + geographic lat/lng grid that pans/zooms
// with the map. Pure math (Web Mercator), no network, no tiles.
// -----------------------------------------------------------------------------

class _OfflineGridLayer extends StatelessWidget {
  const _OfflineGridLayer();

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    return SizedBox.expand(
      child: CustomPaint(painter: _GridPainter(cam.center, cam.zoom)),
    );
  }
}

class _GridPainter extends CustomPainter {
  final LatLng center;
  final double zoom;
  _GridPainter(this.center, this.zoom);

  static double _x(double lng, double world) => (lng + 180) / 360 * world;

  static double _y(double lat, double world) {
    final s = math.sin(lat * math.pi / 180);
    return (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * world;
  }

  static double _lng(double x, double world) => x / world * 360 - 180;

  static double _lat(double y, double world) {
    final n = math.pi - 2 * math.pi * y / world;
    final sinh = 0.5 * (math.exp(n) - math.exp(-n));
    return 180 / math.pi * math.atan(sinh);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0E1116));

    final world = 256 * math.pow(2, zoom).toDouble();
    final cx = _x(center.longitude, world);
    final cy = _y(center.latitude, world);
    final halfW = size.width / 2;
    final halfH = size.height / 2;

    final minLng = _lng(cx - halfW, world);
    final maxLng = _lng(cx + halfW, world);
    final maxLat = _lat(cy - halfH, world);
    final minLat = _lat(cy + halfH, world);

    // Pick a grid step that gives roughly 80+ px between lines.
    const steps = [0.0005, 0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2];
    final pxPerDeg = world / 360;
    final step = steps.firstWhere((s) => s * pxPerDeg >= 80, orElse: () => 0.2);
    final decimals = step < 0.001 ? 4 : (step < 0.01 ? 3 : 2);

    final line = Paint()
      ..color = const Color(0xFF263040)
      ..strokeWidth = 1;
    const labelStyle = TextStyle(color: Color(0xFF5B6B82), fontSize: 10);

    void label(String text, Offset at) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, at);
    }

    final i0 = (minLng / step).floor();
    final i1 = (maxLng / step).ceil();
    if (i1 - i0 < 200) {
      for (var i = i0; i <= i1; i++) {
        final lng = i * step;
        final x = _x(lng, world) - cx + halfW;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
        label(lng.toStringAsFixed(decimals), Offset(x + 3, 56)); // below filter bar
      }
    }

    final j0 = (minLat / step).floor();
    final j1 = (maxLat / step).ceil();
    if (j1 - j0 < 200) {
      for (var j = j0; j <= j1; j++) {
        final lat = j * step;
        final y = _y(lat, world) - cy + halfH;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        label(lat.toStringAsFixed(decimals), Offset(3, y + 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.center != center || old.zoom != zoom;
}
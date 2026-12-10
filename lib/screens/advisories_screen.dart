import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show getDatabasesPath;
import 'package:url_launcher/url_launcher.dart';

import '../services/database_helper.dart';
import '../services/emergency_service.dart';
import 'map_screen.dart';

// =============================================================================
// Earthquake model (stored in the existing `advisories` table)
// =============================================================================
//
// advisories columns: id, source, title, body, severity, issued_at, last_updated
//   id           'usgs-<event id>'
//   source       'USGS'
//   title        'M4.8 · 12 km NE of Example'
//   body         JSON: {mag, depth, place, lat, lng, url}
//   severity     minor | moderate | strong | major
//   issued_at    event time (UTC ISO-8601)
//   last_updated when we last synced it (UTC ISO-8601)

class Quake {
  final String id;
  final double mag;
  final double? depthKm;
  final String place;
  final double lat;
  final double lng;
  final DateTime time; // UTC
  final String? url;
  final String severity;

  const Quake({
    required this.id,
    required this.mag,
    required this.place,
    required this.lat,
    required this.lng,
    required this.time,
    required this.severity,
    this.depthKm,
    this.url,
  });

  static String severityFor(double m) => m >= 6
      ? 'major'
      : m >= 5
          ? 'strong'
          : m >= 4
              ? 'moderate'
              : 'minor';

  Color get color => switch (severity) {
        'major' => Colors.redAccent,
        'strong' => Colors.deepOrangeAccent,
        'moderate' => Colors.amber,
        _ => Colors.lightGreenAccent,
      };

  String get title => 'M${mag.toStringAsFixed(1)} · $place';

  /// USGS GeoJSON feature -> Quake (null if unusable).
  static Quake? fromFeature(Map<String, dynamic> f) {
    try {
      final props = f['properties'] as Map<String, dynamic>;
      final coords = (f['geometry'] as Map<String, dynamic>)['coordinates'] as List;
      final mag = (props['mag'] as num?)?.toDouble();
      final ms = props['time'] as int?;
      if (mag == null || ms == null) return null;
      return Quake(
        id: 'usgs-${f['id']}',
        mag: mag,
        place: (props['place'] as String?) ?? 'Philippine region',
        lng: (coords[0] as num).toDouble(),
        lat: (coords[1] as num).toDouble(),
        depthKm: coords.length > 2 ? (coords[2] as num?)?.toDouble() : null,
        time: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
        url: props['url'] as String?,
        severity: severityFor(mag),
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> toRow(DateTime syncedAt) => {
        'id': id,
        'source': 'USGS',
        'title': title,
        'body': jsonEncode({
          'mag': mag,
          'depth': depthKm,
          'place': place,
          'lat': lat,
          'lng': lng,
          'url': url,
        }),
        'severity': severity,
        'issued_at': time.toUtc().toIso8601String(),
        'last_updated': syncedAt.toUtc().toIso8601String(),
      };

  static Quake? fromRow(Map<String, Object?> r) {
    try {
      final b = jsonDecode(r['body'] as String) as Map<String, dynamic>;
      return Quake(
        id: r['id'] as String,
        mag: (b['mag'] as num).toDouble(),
        depthKm: (b['depth'] as num?)?.toDouble(),
        place: (b['place'] as String?) ?? 'Philippine region',
        lat: (b['lat'] as num).toDouble(),
        lng: (b['lng'] as num).toDouble(),
        time: DateTime.parse(r['issued_at'] as String),
        url: b['url'] as String?,
        severity: (r['severity'] as String?) ?? 'minor',
      );
    } catch (_) {
      return null;
    }
  }
}

// =============================================================================
// Checklists (bundled in code: 100% offline)
// =============================================================================

class _Section {
  final String title;
  final List<String> items;
  const _Section(this.title, this.items);
}

class _Checklist {
  final String id;
  final String label;
  final IconData icon;
  final List<_Section> sections;
  const _Checklist(this.id, this.label, this.icon, this.sections);
}

// NOTE: checked state is keyed by "<id>:<sectionIndex>:<itemIndex>". If you
// reorder or insert items later, previously saved ticks will shift.
const _checklists = <_Checklist>[
  _Checklist('typhoon', 'Typhoon / Flood', Icons.thunderstorm, [
    _Section('Go-Bag & documents', [
      'Drinking water (about 3 liters per person per day, enough for 3 days)',
      'Ready-to-eat food for 3 days and a can opener',
      'First-aid kit and your maintenance medicines',
      'Flashlight, battery radio, spare batteries, charged power bank',
      'Copies of IDs, insurance and land titles in a waterproof bag',
      'Whistle, face masks, and cash in small bills',
    ]),
    _Section('Before the storm', [
      'Monitor PAGASA bulletins and your CDRRMO / barangay advisories',
      'Charge phones and power banks; fill water containers',
      'Know your barangay evacuation center and the route to it',
      'Move valuables and documents to a higher floor',
      'Bring in or tie down loose outdoor items',
    ]),
    _Section('During', [
      'Stay indoors, away from windows',
      'If water is rising, switch off the main power only if you can do it safely and dry',
      'Do not wade or drive through floodwater; moving water can sweep you away',
      'Evacuate immediately when authorities order it',
    ]),
    _Section('After', [
      'Return home only when authorities say it is safe',
      'Avoid floodwater (contamination, leptospirosis risk); clean and cover any wounds',
      'Check for damage before turning electricity or gas back on',
    ]),
  ]),
  _Checklist('quake', 'Earthquake', Icons.vibration, [
    _Section('Before', [
      'Secure heavy furniture, shelves and appliances to walls',
      'Pick safe spots in each room (under a sturdy table, away from glass)',
      'Learn how to shut off electricity, gas and water',
      'Prepare a Go-Bag and agree on a family meeting point',
    ]),
    _Section('During shaking', [
      'DROP to your hands and knees, take COVER under a sturdy table, HOLD ON',
      'Stay away from windows, glass and heavy objects that can fall',
      'Outdoors: move to an open area away from buildings, poles and wires',
      'Do not use elevators',
      'Near the coast: if shaking is strong or lasts long, move to higher ground right away without waiting for a warning',
    ]),
    _Section('After', [
      'Expect aftershocks: Drop, Cover, Hold On again',
      'Check yourself and others for injuries; give first aid',
      'If you smell gas, open windows and leave; no flames or switches',
      'Leave damaged buildings; do not re-enter until declared safe',
      'Use text messages instead of calls to keep phone lines free',
      'Follow official PHIVOLCS and CDRRMO advisories',
    ]),
  ]),
  _Checklist('fire', 'Fire', Icons.local_fire_department, [
    _Section('Prevention', [
      'Install a smoke alarm and keep a fire extinguisher where you can reach it',
      'Do not overload sockets; replace damaged wires',
      'Keep exits and hallways clear; know two ways out of every room',
      'Agree on a family meeting point outside',
    ]),
    _Section('If there is a fire', [
      'Shout "Sunog!" to alert everyone, then get out immediately',
      'Do not stop for belongings',
      'Stay low under smoke and crawl if needed',
      'Feel closed doors with the back of your hand; if hot, do not open',
      'Close doors behind you to slow the fire',
      'If clothes catch fire: Stop, Drop, and Roll',
      'Once outside, call 911 (BFP) and never go back inside',
    ]),
    _Section('If trapped', [
      'Seal door gaps with wet cloth and stay near a window',
      'Signal rescuers with a light or bright cloth and shout for help',
    ]),
    _Section('After', [
      'Do not re-enter until the Bureau of Fire Protection says it is safe',
      'Get medical care for burns and smoke inhalation',
    ]),
  ]),
  _Checklist('medical', 'Medical', Icons.medical_services, [
    _Section('Be ready', [
      'Keep a list of your medicines, allergies and blood type on your phone or a wallet card',
      'Keep a stocked first-aid kit at home',
      'Know your nearest hospital (see the Map tab)',
    ]),
    _Section('When something happens', [
      'Check that the scene is safe for you first',
      'Call 911 or the nearest hospital; give your exact location (use the GPS coordinates on the SOS screen)',
      'Stay on the line and follow the dispatcher\'s instructions',
    ]),
    _Section('Basic first aid', [
      'Not responding and not breathing normally: start CPR (push hard and fast in the center of the chest) and use an AED if available',
      'Heavy bleeding: press firmly on the wound with a clean cloth; add more cloth instead of removing soaked layers',
      'Do not give food or drink to someone who is unconscious or badly hurt',
      'Do not move someone with a suspected neck or back injury unless they are in danger',
    ]),
  ]),
];

// =============================================================================
// Screen
// =============================================================================

enum _Sort { newest, nearest }

const _checklistColors = <String, Color>{
  'typhoon': Colors.lightBlueAccent,
  'quake': Colors.amber,
  'fire': Colors.deepOrangeAccent,
  'medical': Colors.redAccent,
};

class AdvisoriesScreen extends StatefulWidget {
  /// True while this tab is visible (used to auto-refresh stale data).
  final bool active;

  /// Called after the user chooses "View on map" so the shell can switch tabs.
  final VoidCallback? onViewOnMap;

  const AdvisoriesScreen({super.key, this.active = true, this.onViewOnMap});

  @override
  State<AdvisoriesScreen> createState() => _AdvisoriesScreenState();
}

class _AdvisoriesScreenState extends State<AdvisoriesScreen> {
  final _db = DatabaseHelper.instance;
  final _service = EmergencyService.instance;

  int _tab = 0; // 0 = earthquakes, 1 = checklists

  // Earthquakes
  List<Quake> _quakes = [];
  bool _loading = false;
  bool? _live; // null = no sync finished yet, true = live, false = cached
  DateTime? _lastUpdated; // UTC, newest `last_updated` in the cache
  DateTime? _lastAttempt;
  _Sort _sort = _Sort.newest;

  // Checklists
  int _catIndex = 0;
  final Set<String> _checked = {};

  @override
  void initState() {
    super.initState();
    _loadChecks();
    _init();
  }

  Future<void> _init() async {
    await _loadFromCache(); // show cache instantly, even offline
    await _refresh();
  }

  @override
  void didUpdateWidget(covariant AdvisoriesScreen old) {
    super.didUpdateWidget(old);
    final stale = _lastAttempt == null ||
        DateTime.now().difference(_lastAttempt!) > const Duration(minutes: 10);
    if (!old.active && widget.active && stale) _refresh();
  }

  // --- earthquake sync -------------------------------------------------------

  Future<List<Quake>> _fetchUsgs() async {
    final start = DateTime.now().toUtc().subtract(const Duration(days: 7));
    final uri = Uri.https('earthquake.usgs.gov', '/fdsnws/event/1/query', {
      'format': 'geojson',
      'minlatitude': '4.5',
      'maxlatitude': '21.5',
      'minlongitude': '116.0',
      'maxlongitude': '127.0',
      'minmagnitude': '2.5',
      'orderby': 'time',
      'limit': '60',
      'starttime': start.toIso8601String().substring(0, 19), // yyyy-MM-ddTHH:mm:ss
    });

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req =
          await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}', uri: uri);
      }
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      final json = jsonDecode(body) as Map<String, dynamic>;
      final features = (json['features'] as List).cast<Map<String, dynamic>>();
      return features.map(Quake.fromFeature).whereType<Quake>().toList();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    _lastAttempt = DateTime.now();
    _service.logDev('ADVISORY', 'Sync started (USGS, Philippines box, last 7 days)');
    try {
      final quakes = await _fetchUsgs();
      final now = DateTime.now().toUtc();
      await _db.upsertAdvisories(quakes.map((q) => q.toRow(now)).toList());
      _service.logDev('ADVISORY', 'Sync OK: ${quakes.length} earthquakes cached');
      await _loadFromCache();
      if (mounted) setState(() => _live = true);
    } catch (e) {
      _service.logDev('ADVISORY', 'Sync failed, using cache: $e', level: 'WARN');
      await _loadFromCache();
      if (mounted) setState(() => _live = false);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadFromCache() async {
    try {
      final rows = await _db.getAdvisories(); // newest first
      final usgs = rows.where((r) => r['source'] == 'USGS').toList();
      final quakes =
          usgs.map(Quake.fromRow).whereType<Quake>().take(50).toList();

      DateTime? newest;
      for (final r in usgs) {
        final t = DateTime.tryParse('${r['last_updated']}');
        if (t != null && (newest == null || t.isAfter(newest))) newest = t;
      }
      if (!mounted) return;
      setState(() {
        _quakes = quakes;
        _lastUpdated = newest;
      });
    } catch (e) {
      _service.logDev('ADVISORY', 'Cache read failed: $e', level: 'ERROR');
    }
  }

  // --- checklist persistence (small JSON file next to the databases) ---------

  Future<File> _stateFile() async =>
      File(p.join(await getDatabasesPath(), 'checklist_state.json'));

  Future<void> _loadChecks() async {
    try {
      final f = await _stateFile();
      if (await f.exists()) {
        final list = (jsonDecode(await f.readAsString()) as List).cast<String>();
        if (mounted) setState(() => _checked.addAll(list));
      }
    } catch (e) {
      _service.logDev('ADVISORY', 'Checklist load failed: $e', level: 'WARN');
    }
  }

  Future<void> _saveChecks() async {
    try {
      await (await _stateFile()).writeAsString(jsonEncode(_checked.toList()));
    } catch (e) {
      _service.logDev('ADVISORY', 'Checklist save failed: $e', level: 'WARN');
    }
  }

  // --- helpers ---------------------------------------------------------------

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  String _fmt(DateTime t) {
    final l = t.toLocal();
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '${_months[l.month - 1]} ${l.day}, ${l.year} $hh:$mm';
  }

  String _ago(DateTime t) {
    final d = DateTime.now().toUtc().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  double? _distKm(Quake q, LocationFix? fix) => fix == null
      ? null
      : Geolocator.distanceBetween(fix.lat, fix.lng, q.lat, q.lng) / 1000;

  String _kmLabel(double km) =>
      km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';

  List<Quake> _sorted(LocationFix? fix) {
    final list = [..._quakes]; // already newest first
    if (_sort == _Sort.nearest && fix != null) {
      list.sort((a, b) => _distKm(a, fix)!.compareTo(_distKm(b, fix)!));
    }
    return list;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // --- UI --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ADVISORIES',
            style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
        actions: [
          if (_tab == 0)
            _loading
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh),
                    onPressed: _refresh,
                  ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                      value: 0,
                      icon: Icon(Icons.public),
                      label: Text('Earthquakes')),
                  ButtonSegment(
                      value: 1,
                      icon: Icon(Icons.checklist),
                      label: Text('Checklists')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
              ),
            ),
          ),
          Expanded(child: _tab == 0 ? _quakesTab() : _checklistTab()),
        ],
      ),
    );
  }

  // --- earthquakes tab ---------------------------------------------------------

  Widget _banner() {
    if (_live == null) return const SizedBox.shrink();
    if (_live == true) {
      return _bannerBox(
        Colors.green,
        Icons.cloud_done,
        'Live data · Synced ${_lastUpdated == null ? '' : _fmt(_lastUpdated!)}',
      );
    }
    if (_quakes.isEmpty) {
      return _bannerBox(Colors.blueGrey, Icons.cloud_off,
          'No cached advisories yet. Connect to the internet once to download earthquake data.');
    }
    return _bannerBox(
      Colors.orange,
      Icons.cloud_off,
      'Showing cached advisories · Last updated '
      '${_lastUpdated == null ? 'unknown' : _fmt(_lastUpdated!)}',
    );
  }

  Widget _bannerBox(Color color, IconData icon, String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.18),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }

  Widget _quakesTab() {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ValueListenableBuilder<LocationFix?>(
        valueListenable: _service.currentFix,
        builder: (_, fix, __) {
          final items = _sorted(fix);
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              if (_loading) const LinearProgressIndicator(),
              _banner(),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<_Sort>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<_Sort>(
                      value: _Sort.newest,
                      icon: Icon(Icons.schedule_rounded, size: 18),
                      label: Text('Newest'),
                    ),
                    ButtonSegment<_Sort>(
                      value: _Sort.nearest,
                      icon: Icon(Icons.near_me_rounded, size: 18),
                      label: Text('Nearest to me'),
                    ),
                  ],
                  selected: {_sort},
                  onSelectionChanged: (selection) =>
                      setState(() => _sort = selection.first),
                  style: ButtonStyle(
                    padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
                      EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                    ),
                    textStyle: const WidgetStatePropertyAll<TextStyle>(
                      TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    backgroundColor: WidgetStateProperty.resolveWith<Color>((states) {
                      if (states.contains(WidgetState.selected)) {
                        return const Color(0xFF24483F);
                      }
                      return const Color(0xFF1B1B1B);
                    }),
                    foregroundColor: WidgetStateProperty.resolveWith<Color>((states) {
                      if (states.contains(WidgetState.selected)) {
                        return const Color(0xFFE7FFF6);
                      }
                      return Colors.white70;
                    }),
                    side: const WidgetStatePropertyAll<BorderSide>(
                      BorderSide(color: Colors.white12, width: 1),
                    ),
                    shape: const WidgetStatePropertyAll<OutlinedBorder>(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(Radius.circular(12)),
                      ),
                    ),
                    visualDensity: VisualDensity.standard,
                  ),
                ),
              ),
              if (_sort == _Sort.nearest && fix == null)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('No GPS fix yet, so the list stays sorted by newest.',
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                ),
              const SizedBox(height: 8),
              if (items.isEmpty && _live == true)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                      'No earthquakes of magnitude 2.5+ reported in the Philippine region in the last 7 days.',
                      style: TextStyle(color: Colors.white70)),
                ),
              for (final q in items) _quakeCard(q, fix),
              const SizedBox(height: 12),
              const Text(
                'Source: USGS earthquake catalog (Philippine region, magnitude 2.5+, last 7 days). '
                'Values can differ from official PHIVOLCS bulletins. For official information visit '
                'phivolcs.dost.gov.ph.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _quakeCard(Quake q, LocationFix? fix) {
    final km = _distKm(q, fix);
    return Card(
      color: const Color(0xFF161616),
      child: ListTile(
        onTap: () => _showDetail(q),
        leading: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: q.color,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(q.mag.toStringAsFixed(1),
              style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                  fontSize: 18)),
        ),
        title: Text(q.place, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${_ago(q.time)}'
          '${q.depthKm == null ? '' : ' · depth ${q.depthKm!.round()} km'}\n'
          '${km == null ? 'Distance unknown (no GPS fix)' : '${_kmLabel(km)} from you'}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  void _showDetail(Quake q) {
    final fix = _service.currentFix.value;
    final km = _distKm(q, fix);
    final inCoverage = isInMapCoverage(q.lat, q.lng);

    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                  width: 90,
                  child: Text(k, style: const TextStyle(color: Colors.white54))),
              Expanded(child: Text(v)),
            ],
          ),
        );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('M${q.mag.toStringAsFixed(1)}',
                      style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                          color: q.color)),
                  const SizedBox(width: 12),
                  Text(q.severity.toUpperCase(),
                      style: TextStyle(
                          color: q.color,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5)),
                ],
              ),
              const SizedBox(height: 8),
              row('Location', q.place),
              row('Epicenter',
                  '${q.lat.toStringAsFixed(3)}, ${q.lng.toStringAsFixed(3)}'),
              row('Depth',
                  q.depthKm == null ? 'Unknown' : '${q.depthKm!.toStringAsFixed(1)} km'),
              row('Time', '${_fmt(q.time)} (${_ago(q.time)})'),
              row(
                  'From you',
                  km == null
                      ? 'Unknown (no GPS fix)'
                      : '${_kmLabel(km)} straight-line'),
              row('Source', 'USGS'),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14)),
                onPressed: inCoverage
                    ? () {
                        mapFocus.value = MapFocus(
                          LatLng(q.lat, q.lng),
                          'M${q.mag.toStringAsFixed(1)} · ${q.place}',
                        );
                        _service.logDev('ADVISORY', 'View on map: ${q.id}');
                        Navigator.pop(ctx);
                        widget.onViewOnMap?.call();
                      }
                    : null,
                icon: const Icon(Icons.map),
                label: const Text('View on Bantay Tabang map'),
              ),
              if (!inCoverage)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'This epicenter is outside the offline map area (Metro Iloilo).',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final uri = Uri.parse(
                      'https://www.google.com/maps/search/?api=1&query=${q.lat},${q.lng}');
                  Navigator.pop(ctx);
                  bool ok = false;
                  try {
                    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } catch (_) {}
                  if (!ok) _snack('Could not open a maps app (needs internet).');
                },
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open in Maps app (needs internet)'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- checklists tab ----------------------------------------------------------

  String _key(_Checklist c, int s, int i) => '${c.id}:$s:$i';

  Widget _checklistTab() {
    final c = _checklists[_catIndex];
    var total = 0;
    var done = 0;
    for (var s = 0; s < c.sections.length; s++) {
      for (var i = 0; i < c.sections[s].items.length; i++) {
        total++;
        if (_checked.contains(_key(c, s, i))) done++;
      }
    }

    // The pill row sits outside the ListView so it can run edge-to-edge
    // (its own 12px side padding) and stays pinned while the list scrolls.
    return Column(
      children: [
        const SizedBox(height: 4),
        _SwipeChipRow(
          chips: [
            for (final cl in _checklists)
              _SwipeChip(
                cl.label,
                icon: cl.icon,
                color: _checklistColors[cl.id] ?? Colors.lightBlueAccent,
              ),
          ],
          selectedIndex: _catIndex,
          onSelected: (i) => setState(() => _catIndex = i),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        minHeight: 8,
                        value: total == 0 ? 0 : done / total,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text('$done / $total',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextButton(
                    onPressed: done == 0
                        ? null
                        : () {
                            setState(() =>
                                _checked.removeWhere((k) => k.startsWith('${c.id}:')));
                            _saveChecks();
                          },
                    child: const Text('Reset'),
                  ),
                ],
              ),
              for (var s = 0; s < c.sections.length; s++) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Text(c.sections[s].title.toUpperCase(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, letterSpacing: 1.3)),
                ),
                Card(
                  color: const Color(0xFF161616),
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < c.sections[s].items.length; i++)
                        CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _checked.contains(_key(c, s, i)),
                          onChanged: (v) {
                            setState(() {
                              final k = _key(c, s, i);
                              v == true ? _checked.add(k) : _checked.remove(k);
                            });
                            _saveChecks();
                          },
                          title: Text(
                            c.sections[s].items[i],
                            style: TextStyle(
                              decoration: _checked.contains(_key(c, s, i))
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: _checked.contains(_key(c, s, i))
                                  ? Colors.white54
                                  : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'General guidance only. It does not replace first-aid training, '
                'professional medical advice, or instructions from local authorities.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Single-row, swipeable pill selector (shared look for filters / categories)
// -----------------------------------------------------------------------------

class _SwipeChip {
  final String label;
  final IconData? icon;
  final Color color;
  const _SwipeChip(this.label, {this.icon, this.color = Colors.lightBlueAccent});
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
  static const _height = 38.0;
  final _scroll = ScrollController();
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
    final fg = selected ? Colors.white : Colors.white70;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      height: _height,
      decoration: BoxDecoration(
        color: selected ? chip.color.withAlpha(56) : const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(_height / 2),
        border: Border.all(
            color: selected ? chip.color : Colors.white24, width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(_height / 2),
          onTap: () {
            widget.onSelected(i);
            _reveal(i);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: fg),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (_, color, __) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (chip.icon != null) ...[
                    Icon(chip.icon, size: 18, color: color),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    chip.label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: color,
                      fontSize: 14,
                      fontWeight:
                          selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            for (var i = 0; i < widget.chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              KeyedSubtree(key: _keys[i], child: _pill(i)),
            ],
          ],
        ),
      ),
    );
  }
}

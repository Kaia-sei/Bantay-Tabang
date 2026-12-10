import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, HapticFeedback;

import 'models/facility.dart';
import 'screens/advisories_screen.dart';
import 'screens/map_screen.dart';
import 'services/database_helper.dart';
import 'services/emergency_service.dart';
import 'ui/category_style.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DatabaseHelper.instance.database; // opens DB, seeds on first boot
  runApp(const ResqnetApp());
}

class ResqnetApp extends StatelessWidget {
  const ResqnetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bantay Tabang',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.red,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0B0B),
      ),
      home: const AppShell(),
    );
  }
}

const _catColor = kCategoryColor;
const _catIcon = kCategoryIcon;

const _catSubtitle = <EmergencyCategory, String>{
  EmergencyCategory.medical: 'Ambulance & Trauma',
  EmergencyCategory.fire: 'BFP & Structural Fire',
  EmergencyCategory.police: 'PNP & Crime Response',
  EmergencyCategory.rescue: 'MDRRMO & Rescue',
  EmergencyCategory.evacuation: 'Shelters & Evacuation Centers',
};

// -----------------------------------------------------------------------------
// App shell: bottom navigation (SOS / Map / Advisories)
// -----------------------------------------------------------------------------

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps all tabs alive, so GPS state, map position and
      // advisory data survive tab switches.
      body: IndexedStack(
        index: _index,
        children: [
          const HomeScreen(),
          MapScreen(active: _index == 1),
          AdvisoriesScreen(
            active: _index == 2,
            onViewOnMap: () => setState(() => _index = 1),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.warning_amber_rounded), label: 'SOS'),
          NavigationDestination(icon: Icon(Icons.map), label: 'Map'),
          NavigationDestination(
              icon: Icon(Icons.campaign), label: 'Advisories'),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Small shared helpers / widgets
// -----------------------------------------------------------------------------

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear')),
      ],
    ),
  );
  return r ?? false;
}

/// Small tinted capsule used for category / distance tags.
Widget _pill(String text, Color color, {IconData? icon}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withOpacity(0.16),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withOpacity(0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
        ],
        Text(text,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

/// Drag-handle pill shown at the top of bottom sheets.
class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Live status dot: a solid core with a pulsing halo.
class _StatusDot extends StatefulWidget {
  final Color color;
  final Duration period;
  const _StatusDot({required this.color, required this.period});

  @override
  State<_StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<_StatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.period)..repeat();

  @override
  void didUpdateWidget(covariant _StatusDot old) {
    super.didUpdateWidget(old);
    if (old.period != widget.period) {
      _c
        ..duration = widget.period
        ..reset()
        ..repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final t = _c.value;
        return SizedBox(
          width: 22,
          height: 22,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 10 + 12 * t,
                height: 10 + 12 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withOpacity(0.35 * (1 - t)),
                ),
              ),
              Container(
                width: 10,
                height: 10,
                decoration:
                    BoxDecoration(shape: BoxShape.circle, color: widget.color),
              ),
            ],
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Dialogs: Friend / Family contact + Medical ID (ICE)
// Each dialog owns (and disposes) its own TextEditingControllers.
// -----------------------------------------------------------------------------

/// Returns the contact to save, or null if the user cancelled or removed it
/// (in which case [onRemoved] has already fired).
Future<FriendContact?> _showFriendDialog(
  BuildContext context, {
  FriendContact? existing,
  VoidCallback? onRemoved,
}) {
  return showDialog<FriendContact>(
    context: context,
    builder: (_) => _FriendDialog(existing: existing, onRemoved: onRemoved),
  );
}

class _FriendDialog extends StatefulWidget {
  final FriendContact? existing;
  final VoidCallback? onRemoved;
  const _FriendDialog({this.existing, this.onRemoved});

  @override
  State<_FriendDialog> createState() => _FriendDialogState();
}

class _FriendDialogState extends State<_FriendDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: widget.existing?.phone ?? '');

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Friend / Family Contact'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name (optional)',
              hintText: 'e.g. Jade / Mama',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Mobile Number',
              hintText: 'e.g. 09171234567',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: () async {
              await EmergencyService.instance.saveFriendContact(null);
              widget.onRemoved?.call();
              if (mounted) Navigator.pop(context);
            },
            child: const Text('Remove',
                style: TextStyle(color: Colors.redAccent)),
          ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final phone = _phone.text.trim();
            if (phone.isEmpty) return;
            final name = _name.text.trim();
            Navigator.pop(
              context,
              FriendContact(name: name.isEmpty ? 'Friend' : name, phone: phone),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _MedicalIdDialog extends StatefulWidget {
  final MedicalProfile? existing;
  final VoidCallback? onRemoved;
  const _MedicalIdDialog({this.existing, this.onRemoved});

  @override
  State<_MedicalIdDialog> createState() => _MedicalIdDialogState();
}

class _MedicalIdDialogState extends State<_MedicalIdDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.fullName ?? '');
  late final TextEditingController _allergies =
      TextEditingController(text: widget.existing?.allergies ?? '');
  late final TextEditingController _conditions =
      TextEditingController(text: widget.existing?.conditions ?? '');
  late final TextEditingController _barangay =
      TextEditingController(text: widget.existing?.barangay ?? '');
  late String _blood = widget.existing?.bloodType ?? 'Unknown';

  @override
  void dispose() {
    _name.dispose();
    _allergies.dispose();
    _conditions.dispose();
    _barangay.dispose();
    super.dispose();
  }

  InputDecoration _dec(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        counterText: '',
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Row(
        children: [
          Icon(Icons.medical_information, color: Colors.redAccent),
          SizedBox(width: 10),
          Flexible(child: Text('Medical ID (ICE)')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Saved only on this phone. A short version is added to every SOS SMS you send.',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: _dec('Full name', hint: 'e.g. Juan Dela Cruz'),
          ),
          const SizedBox(height: 12),
          InputDecorator(
            decoration: _dec('Blood type'),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: MedicalProfile.bloodTypes.contains(_blood)
                    ? _blood
                    : 'Unknown',
                isExpanded: true,
                isDense: true,
                items: [
                  for (final b in MedicalProfile.bloodTypes)
                    DropdownMenuItem(value: b, child: Text(b)),
                ],
                onChanged: (v) => setState(() => _blood = v ?? 'Unknown'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _allergies,
            maxLength: 60,
            textCapitalization: TextCapitalization.sentences,
            decoration: _dec('Allergies', hint: 'e.g. Penicillin, shellfish'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _conditions,
            maxLength: 60,
            textCapitalization: TextCapitalization.sentences,
            decoration:
                _dec('Medical conditions', hint: 'e.g. Asthma, diabetes'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _barangay,
            maxLength: 30,
            textCapitalization: TextCapitalization.words,
            decoration: _dec('Home barangay', hint: 'e.g. Jaro'),
          ),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: () async {
              await EmergencyService.instance.saveMedicalProfile(null);
              widget.onRemoved?.call();
              if (mounted) Navigator.pop(context);
            },
            child: const Text('Remove',
                style: TextStyle(color: Colors.redAccent)),
          ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            MedicalProfile(
              fullName: _name.text.trim(),
              bloodType: _blood,
              allergies: _allergies.text.trim(),
              conditions: _conditions.text.trim(),
              barangay: _barangay.text.trim(),
            ),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Home screen
// -----------------------------------------------------------------------------

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _service = EmergencyService.instance;
  final _db = DatabaseHelper.instance;

  LocationFix? _fix;
  String? _locError;
  bool _locating = true;
  bool _online = false;
  EmergencyCategory? _filter; // null = all
  List<Facility> _ranked = []; // ALL facilities, nearest first
  FriendContact? _friend;
  MedicalProfile? _medical;

  // 5-tap secret on the title
  final List<DateTime> _titleTaps = [];

  StreamSubscription<LocationFix>? _posSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _initConnectivity();
    _acquireLocation();
    _loadFriend();
    _loadMedical();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _connSub?.cancel();
    super.dispose();
  }

  // --- friend contact --------------------------------------------------------

  Future<void> _loadFriend() async {
    final f = await _service.getFriendContact();
    if (mounted) setState(() => _friend = f);
  }

  Future<void> _editFriend() async {
    final saved = await _showFriendDialog(
      context,
      existing: _friend,
      onRemoved: () {
        if (mounted) setState(() => _friend = null);
      },
    );
    if (saved == null) return;
    await _service.saveFriendContact(saved);
    if (mounted) setState(() => _friend = saved);
  }

  /// Home-screen friend button: use the tapped filter if it is one of the four
  /// dispatch categories, otherwise default to Flood/Rescue.
  EmergencyCategory get _defaultFriendCategory {
    final f = _filter;
    return (f != null && kDispatchCategories.contains(f))
        ? f
        : EmergencyCategory.rescue;
  }

  Future<void> _sendSosToFriend(
    FriendContact friend, {
    EmergencyCategory? category,
    String notes = '',
  }) async {
    final r = await _service.sendFriendSos(
      category: category ?? _defaultFriendCategory,
      friend: friend,
      fix: _fix,
      notes: notes,
    );
    final who = friend.name.trim().isEmpty ? friend.phone : friend.name;
    _snack(r.launched
        ? 'SMS to $who opened. Press Send. Report #${r.reportId} logged.'
        : 'Could not open the SMS app. Report #${r.reportId} was logged.');
  }

  // --- medical ID (ICE) --------------------------------------------------------

  Future<void> _loadMedical() async {
    final m = await _service.getMedicalProfile();
    if (mounted) setState(() => _medical = m);
  }

  Future<void> _editMedical() async {
    final saved = await showDialog<MedicalProfile>(
      context: context,
      builder: (_) => _MedicalIdDialog(
        existing: _medical,
        onRemoved: () {
          if (mounted) setState(() => _medical = null);
        },
      ),
    );
    if (saved == null) return;
    await _service.saveMedicalProfile(saved);
    if (!mounted) return;
    setState(() => _medical = saved.isEmpty ? null : saved);
    _service.logDev('MEDICAL', 'Medical ID updated');
    _snack(saved.isEmpty
        ? 'Medical ID cleared.'
        : 'Medical ID saved. It will be added to your SOS SMS.');
  }

  // --- connectivity ----------------------------------------------------------

  Future<void> _initConnectivity() async {
    final r = await Connectivity().checkConnectivity();
    _setOnline(r);
    _connSub = Connectivity().onConnectivityChanged.listen(_setOnline);
  }

  void _setOnline(List<ConnectivityResult> r) {
    if (!mounted) return;
    setState(() => _online = r.any((e) => e != ConnectivityResult.none));
  }

  // --- location --------------------------------------------------------------

  Future<void> _acquireLocation() async {
    setState(() {
      _locating = true;
      _locError = null;
    });
    try {
      final fix = await _service.getLocation();
      if (!mounted) return;
      setState(() {
        _fix = fix;
        _locating = false;
      });
      _service.currentFix.value = fix; // shared with MapScreen
      await _refreshNearest();
      _posSub?.cancel();
      _posSub = _service.positionStream().listen(
        (f) {
          if (!mounted) return;
          setState(() => _fix = f);
          _service.currentFix.value = f; // shared with MapScreen
          _refreshNearest();
        },
        onError: (_) {},
      );
    } on LocationException catch (e) {
      if (!mounted) return;
      setState(() {
        _locError = e.message;
        _locating = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _locError = 'Could not get your location: $e';
        _locating = false;
      });
    }
  }

  /// One DB read ranks every facility; the category filter is applied in
  /// memory (see [_visible]), so changing the filter is instant.
  Future<void> _refreshNearest() async {
    final fix = _fix;
    if (fix == null) return;
    final list = await _db.getNearestFacilities(lat: fix.lat, lng: fix.lng);
    if (mounted) setState(() => _ranked = list);
  }

  List<Facility> get _visible => (_filter == null
          ? _ranked
          : _ranked.where((f) => f.category == _filter))
      .take(10)
      .toList();

  // --- actions ---------------------------------------------------------------

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _sendSos(EmergencyCategory c, String notes,
      {Facility? facility}) async {
    final r = await _service.sendSos(
      category: c,
      fix: _fix,
      notes: notes,
      facility: facility,
    );
    _snack(r.launched
        ? 'SMS app opened. Press Send. Report #${r.reportId} logged.'
        : 'Could not open the SMS app. Report #${r.reportId} was logged.');
  }

  Future<void> _call(String number) async {
    final ok = await _service.call(number);
    if (!ok) _snack('Could not open the dialer.');
  }

  void _openSosSheet(EmergencyCategory c) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _SosSheet(
        category: c,
        fix: _fix,
        friend: _friend,
        medical: _medical,
        onSend: (notes) {
          Navigator.pop(ctx);
          _sendSos(c, notes);
        },
        onSendFriend: (friend, notes) {
          Navigator.pop(ctx);
          _sendSosToFriend(friend, category: c, notes: notes);
        },
        onFriendSaved: (friend) {
          if (mounted) setState(() => _friend = friend);
        },
        onCall: (number, {Facility? facility}) {
          Navigator.pop(ctx);
          if (facility != null) {
            _service.logDev(
              'CALL',
              'SOS sheet: ${c.label} -> ${facility.name} ($number) '
                  'instead of 911',
            );
          }
          _call(number); // EmergencyService.call() logs the dial to dev_logs
        },
      ),
    );
  }

  Future<void> _reseed() async {
    try {
      await _db.reseedFacilities();
      final n = (await _db.getAllFacilities()).length;
      await _refreshNearest();
      _service.logDev('DEV', 'Re-seeded $n facilities from JSON');
      _snack('Re-seeded $n facilities from JSON.');
    } catch (e) {
      _service.logDev('DEV', 'Re-seed failed: $e', level: 'ERROR');
      _snack('Re-seed failed: $e');
    }
  }

  // --- secret dev menu (5 taps on the title within 2 seconds) ----------------

  void _onTitleTap() {
    final now = DateTime.now();
    _titleTaps
      ..add(now)
      ..removeWhere((t) => now.difference(t) > const Duration(seconds: 2));
    if (_titleTaps.length >= 5) {
      _titleTaps.clear();
      _openDevMenu();
    }
  }

  void _openDevMenu() {
    _service.logDev('DEV', 'Developer menu opened');
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('DEVELOPER TOOLS',
                    style: TextStyle(
                        fontWeight: FontWeight.w900, letterSpacing: 1.5)),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Emergency Response History'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const ReportsScreen()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.bug_report),
              title: const Text('Dev Debug Logs'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const DevLogsScreen()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('Re-seed Facilities from JSON'),
              onTap: () {
                Navigator.pop(ctx);
                _reseed();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // --- UI --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTitleTap,
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('BANTAY TABANG',
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh GPS',
            icon: const Icon(Icons.my_location),
            onPressed: _acquireLocation,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _statusCard(),
          const SizedBox(height: 12),
          _medicalCard(),
          const SizedBox(height: 20),
          const Text('EMERGENCY',
              style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          _categoryGrid(),
          const SizedBox(height: 12),
          _hotlineBanner(),
          const SizedBox(height: 16),
          _nearestCard(),
        ],
      ),
    );
  }

  // --- location card ---------------------------------------------------------

  ({Color color, String label, Duration period}) get _gpsStatus {
    final fix = _fix;
    if (fix == null && _locError != null) {
      return (
        color: Colors.redAccent,
        label: 'NO GPS',
        period: const Duration(milliseconds: 1400)
      );
    }
    if (fix == null) {
      return (
        color: Colors.amber,
        label: 'SEARCHING…',
        period: const Duration(milliseconds: 1000)
      );
    }
    if (fix.isLastKnown) {
      return (
        color: Colors.amber,
        label: 'LAST KNOWN',
        period: const Duration(milliseconds: 1000)
      );
    }
    return (
      color: Colors.greenAccent,
      label: 'GPS LOCKED',
      period: const Duration(milliseconds: 2400)
    );
  }

  Widget _statusCard() {
    final fix = _fix;
    final gps = _gpsStatus;
    final badgeColor = _online ? Colors.green : Colors.orange;
    final badgeText = _online ? 'ONLINE' : 'OFFLINE · SMS READY';

    String gpsText;
    if (_locating && fix == null) {
      gpsText = 'Getting GPS fix…';
    } else if (fix != null) {
      gpsText = fix.coords;
    } else {
      gpsText = 'No GPS';
    }

    return Card(
      color: const Color(0xFF161616),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _StatusDot(color: gps.color, period: gps.period),
                const SizedBox(width: 6),
                Text(gps.label,
                    style: TextStyle(
                        color: gps.color,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        letterSpacing: 1.2)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.2),
                    border: Border.all(color: badgeColor),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(badgeText,
                      style: TextStyle(
                          color: badgeColor,
                          fontWeight: FontWeight.w800,
                          fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(gpsText,
                  style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ),
            if (fix != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  'Accuracy ±${fix.accuracy?.round() ?? '?'} m'
                  '${fix.isLastKnown ? '  ·  LAST KNOWN (${_hhmm(fix.timestamp)})' : ''}',
                  style: TextStyle(
                      color: fix.isLastKnown ? Colors.amber : Colors.white70),
                ),
              ),
            if (fix != null && _ranked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(Icons.place, size: 16, color: Colors.white54),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text('Area: ${_ranked.first.city}, Iloilo',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 15)),
                    ),
                  ],
                ),
              ),
            if (_locError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_locError!,
                    style: const TextStyle(color: Colors.redAccent)),
              ),
          ],
        ),
      ),
    );
  }

  // --- Medical ID (ICE) card -------------------------------------------------

  Widget _medicalCard() {
    final m = _medical ?? const MedicalProfile();
    final has = !m.isEmpty;
    const accent = Colors.redAccent;

    final lines = <String>[
      if (has && (m.hasBloodType || m.barangay.isNotEmpty))
        [
          if (m.hasBloodType) 'Blood: ${m.bloodType}',
          if (m.barangay.isNotEmpty) 'Brgy: ${m.barangay}',
        ].join('  ·  '),
      if (has && m.allergies.isNotEmpty) 'Allergies: ${m.allergies}',
      if (has && m.conditions.isNotEmpty) 'Conditions: ${m.conditions}',
    ];

    return Card(
      color: const Color(0xFF161616),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _editMedical,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withOpacity(0.16),
                  border: Border.all(color: accent.withOpacity(0.5)),
                ),
                child: const Icon(Icons.medical_information,
                    color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('MY EMERGENCY ID (ICE)',
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            fontSize: 13)),
                    const SizedBox(height: 3),
                    if (!has)
                      const Text(
                        'Tap to add blood type, allergies & conditions. Added to every SOS SMS.',
                        style: TextStyle(color: Colors.white60, fontSize: 12),
                      )
                    else ...[
                      if (m.fullName.isNotEmpty)
                        Text(m.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 15)),
                      for (final l in lines)
                        Text(l,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(has ? Icons.edit : Icons.add_circle_outline,
                  color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }

  // --- emergency grid + hotline ----------------------------------------------

  Widget _categoryGrid() {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.15,
      children: [for (final c in kDispatchCategories) _categoryTile(c)],
    );
  }

  Widget _categoryTile(EmergencyCategory c) {
    final base = _catColor[c]!;
    final radius = BorderRadius.circular(18);
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: base,
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(Colors.white.withOpacity(0.14), base),
              base,
            ],
          ),
          // subtle inner highlight border
          border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.5),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: () {
            HapticFeedback.mediumImpact();
            _openSosSheet(c);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_catIcon[c], size: 44, color: Colors.white),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(c.label.toUpperCase(),
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: Colors.white)),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_catSubtitle[c]!,
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withOpacity(0.85))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hotlineBanner() {
    final radius = BorderRadius.circular(14);
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: Colors.red.withOpacity(0.12),
          borderRadius: radius,
          border: Border.all(color: Colors.redAccent, width: 1.5),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: () {
            HapticFeedback.heavyImpact();
            _call('911');
          },
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.call, color: Colors.redAccent),
                SizedBox(width: 10),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('EMERGENCY HOTLINE · CALL 911',
                        style: TextStyle(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                            fontSize: 15)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --- collapsible NEAREST FACILITIES card ------------------------------------

  String get _closestPreview {
    if (_fix == null) return 'Waiting for GPS fix…';
    if (_ranked.isEmpty) return 'No facilities loaded';
    final f = _ranked.first; // closest overall, regardless of filter
    return 'Closest: ${f.name} · ${f.distanceLabel}';
  }

  Widget _nearestCard() {
    final nearbyCount = _ranked.length > 10 ? 10 : _ranked.length;
    return Card(
      color: const Color(0xFF161616),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: const PageStorageKey('nearest_facilities'),
        initiallyExpanded: false,
        shape: const Border(), // no divider lines when expanded
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        leading: const Icon(Icons.near_me, color: Colors.lightBlueAccent),
        title: Row(
          children: [
            const Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('NEAREST FACILITIES',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                        fontWeight: FontWeight.w800, letterSpacing: 1.5)),
              ),
            ),
            if (_fix != null && nearbyCount > 0) ...[
              const SizedBox(width: 8),
              _pill('$nearbyCount nearby', Colors.lightBlueAccent),
            ],
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            _closestPreview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        children: [
          _friendRow(),
          const Divider(
              height: 1, indent: 16, endIndent: 16, color: Colors.white12),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _filterChips(),
          ),
          ..._facilityRows(),
        ],
      ),
    );
  }

  Widget _friendRow() {
    final friend = _friend;
    const accent = Colors.purpleAccent;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withOpacity(0.18),
              border: Border.all(color: accent.withOpacity(0.5)),
            ),
            child: const Icon(Icons.person_pin_circle, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: _editFriend,
              borderRadius: BorderRadius.circular(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    friend == null
                        ? 'Add Friend / Family Contact'
                        : (friend.name.trim().isEmpty
                            ? friend.phone
                            : friend.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _pill('Personal Contact', accent),
                      _pill(friend == null ? 'Tap to set' : 'Tap to edit',
                          Colors.white70,
                          icon: Icons.edit),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    friend == null
                        ? 'Save a mobile number for 1-tap SOS SMS with GPS link'
                        : friend.phone,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (friend == null)
            _roundAction(Icons.person_add, accent, 'Add Friend', _editFriend)
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _roundAction(Icons.call, Colors.greenAccent, 'Call Friend',
                    () => _call(friend.phone)),
                const SizedBox(height: 8),
                _roundAction(Icons.sms, Colors.lightBlueAccent,
                    'Send SOS SMS to Friend', () => _sendSosToFriend(friend)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _filterChips() {
    const cats = EmergencyCategory.values;
    return _SwipeChipRow(
      chips: [
        const _SwipeChip('All', color: Colors.lightBlueAccent),
        for (final c in cats)
          _SwipeChip(c.label, color: _catColor[c] ?? Colors.lightBlueAccent),
      ],
      selectedIndex: _filter == null ? 0 : cats.indexOf(_filter!) + 1,
      onSelected: (i) => setState(() => _filter = i == 0 ? null : cats[i - 1]),
    );
  }

  List<Widget> _facilityRows() {
    if (_fix == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(16),
          child: Text('Waiting for a GPS fix to rank facilities by distance.',
              style: TextStyle(color: Colors.white70)),
        ),
      ];
    }
    final items = _visible;
    if (items.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.all(16),
          child: Text('No facilities in this category.',
              style: TextStyle(color: Colors.white70)),
        ),
      ];
    }
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      rows.add(_facilityRow(items[i]));
      if (i < items.length - 1) {
        rows.add(const Divider(
            height: 1, indent: 16, endIndent: 16, color: Colors.white10));
      }
    }
    return rows;
  }

  Widget _facilityRow(Facility f) {
    final color = _catColor[f.category]!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withOpacity(0.18),
              border: Border.all(color: color.withOpacity(0.5)),
            ),
            child: Icon(_catIcon[f.category], color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _pill(f.category.label, color),
                    _pill(f.distanceLabel, Colors.white70, icon: Icons.near_me),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${f.city} · ${f.phone ?? 'No number on file (Call dials 911)'}'
                  '${f.sms == null ? ' · No SMS number' : ''}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _roundAction(Icons.call, Colors.greenAccent, 'Call',
                  () => _call(f.dialNumber)),
              if (f.category != EmergencyCategory.evacuation || f.sms != null)
                const SizedBox(height: 8),
              if (f.category != EmergencyCategory.evacuation || f.sms != null)
                _roundAction(Icons.sms, Colors.lightBlueAccent, 'Send SOS SMS',
                    () => _sendSos(f.category, '', facility: f)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _roundAction(
      IconData icon, Color color, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withOpacity(0.14),
            border: Border.all(color: color.withOpacity(0.5)),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Icon(icon, color: color, size: 20),
          ),
        ),
      ),
    );
  }

  String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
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
  // keepScrollOffset: false so this row never reads/writes PageStorage. Inside
  // the ExpansionTile (PageStorageKey) it would otherwise collide with the
  // tile's saved bool and throw "bool is not a subtype of double?".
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

// -----------------------------------------------------------------------------
// SOS confirmation sheet (notes + send)
// -----------------------------------------------------------------------------

class _SosSheet extends StatefulWidget {
  final EmergencyCategory category;
  final LocationFix? fix;
  final FriendContact? friend;
  final MedicalProfile? medical;
  final void Function(String notes) onSend;
  final void Function(FriendContact friend, String notes) onSendFriend;
  final void Function(FriendContact friend) onFriendSaved;
  /// Dials [number]. [facility] is set when a matched facility (not 911)
  /// was chosen, so the caller can log which one.
  final void Function(String number, {Facility? facility}) onCall;

  const _SosSheet({
    required this.category,
    required this.fix,
    required this.friend,
    required this.medical,
    required this.onSend,
    required this.onSendFriend,
    required this.onFriendSaved,
    required this.onCall,
  });

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  final _notes = TextEditingController();
  late final Future<Facility?> _recipient;
  late final Future<List<Facility>> _callTargets;
  late FriendContact? _friend = widget.friend;
  int _callIdx = 0;
  bool _showCallPicker = false;

  @override
  void initState() {
    super.initState();
    final fix = widget.fix;
    _recipient = fix == null
        ? Future.value(null)
        : DatabaseHelper.instance.getNearestSmsUnit(
            lat: fix.lat, lng: fix.lng, category: widget.category);

    // Nearest facilities in this category that can be called (landline first,
    // SMS mobile as fallback). Index 0 is the default "CALL [FACILITY]" target.
    _callTargets = fix == null
        ? Future.value(const <Facility>[])
        : DatabaseHelper.instance
            .getNearestFacilities(
                lat: fix.lat, lng: fix.lng, category: widget.category)
            .then((all) =>
                all.where((f) => f.callNumber != null).take(5).toList())
            .catchError((_) => <Facility>[]);
  }

  static const _callTypeLabels = <EmergencyCategory, String>{
    EmergencyCategory.medical: 'HOSPITAL',
    EmergencyCategory.fire: 'FIRE',
    EmergencyCategory.police: 'POLICE',
    EmergencyCategory.rescue: 'RESCUE',
    EmergencyCategory.evacuation: 'EVAC CENTER',
  };

  Widget _callButtonChild(IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4)),
            ),
          ),
        ],
      );

  /// Bottom call area: [CALL FACILITY | CALL 911] when a number is on file,
  /// otherwise a single full-width CALL 911.
  Widget _buildCallSection() {
    final c = widget.category;
    const compactPad = EdgeInsets.symmetric(horizontal: 10);
    final button911 = OutlinedButton(
      style: OutlinedButton.styleFrom(padding: compactPad),
      onPressed: () => widget.onCall('911'),
      child: _callButtonChild(Icons.call, 'CALL 911'),
    );

    return FutureBuilder<List<Facility>>(
      future: _callTargets,
      builder: (_, snap) {
        final options = snap.data ?? const <Facility>[];
        if (options.isEmpty) return button911; // no number on file -> 911 only

        final sel = options[_callIdx.clamp(0, options.length - 1)];
        final number = sel.callNumber!;
        final color = _catColor[c] ?? Colors.white;
        final distance = sel.distanceLabel;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: color,
                      side: BorderSide(color: color),
                      padding: compactPad,
                    ),
                    onPressed: () => widget.onCall(number, facility: sel),
                    child: _callButtonChild(
                        Icons.call, 'CALL ${_callTypeLabels[c] ?? c.label.toUpperCase()}'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(flex: 4, child: button911),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Calls ${sel.name}${distance.isEmpty ? '' : ' · $distance'} · $number',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            if (options.length > 1)
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: Colors.white70,
                  ),
                  onPressed: () =>
                      setState(() => _showCallPicker = !_showCallPicker),
                  icon: Icon(
                      _showCallPicker ? Icons.expand_less : Icons.expand_more,
                      size: 18),
                  label: Text(_showCallPicker
                      ? 'Hide call options'
                      : 'More call options (${options.length})'),
                ),
              ),
            if (_showCallPicker && options.length > 1)
              for (var i = 0; i < options.length; i++)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    _callIdx = i;
                    _showCallPicker = false;
                  }),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: Row(
                      children: [
                        Icon(
                          i == _callIdx
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 18,
                          color: i == _callIdx ? color : Colors.white38,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(options[i].name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              Text(
                                '${options[i].distanceLabel} · ${options[i].callNumber}',
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  /// Sends to the saved friend; if none is saved yet, opens the setup dialog
  /// first, saves the contact, then sends.
  Future<void> _alertFriend() async {
    var friend = _friend;
    if (friend == null) {
      final saved = await _showFriendDialog(context);
      if (saved == null || !mounted) return;
      await EmergencyService.instance.saveFriendContact(saved);
      if (!mounted) return;
      friend = saved;
      setState(() => _friend = saved);
      widget.onFriendSaved(saved);
    }
    widget.onSendFriend(friend, _notes.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.category;
    final friend = _friend;
    final medical = widget.medical;
    final friendLabel = friend == null
        ? 'SET FRIEND CONTACT & SEND'
        : 'SEND SOS TO ${(friend.name.trim().isEmpty ? friend.phone : friend.name).toUpperCase()}';

    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetHandle(),
            Text('${c.label.toUpperCase()} EMERGENCY',
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: _catColor[c])),
            const SizedBox(height: 8),
            FutureBuilder<Facility?>(
              future: _recipient,
              builder: (_, snap) {
                final f = snap.data;
                final text = f != null
                    ? 'SMS goes to: ${f.name}'
                    : 'No SMS number on file. The SMS app will open without a '
                        'recipient. Pick a contact, then press Send.';
                return Text(text,
                    style: const TextStyle(color: Colors.white70));
              },
            ),
            if (medical != null && !medical.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Icon(Icons.medical_information,
                        size: 14, color: Colors.greenAccent),
                    SizedBox(width: 6),
                    Text('Your Medical ID will be included',
                        style:
                            TextStyle(color: Colors.greenAccent, fontSize: 12)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                hintText: 'e.g. 2 injured, trapped on roof',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _catColor[c],
                padding: const EdgeInsets.symmetric(vertical: 18),
              ),
              onPressed: () => widget.onSend(_notes.text),
              icon: const Icon(Icons.sms),
              label: const Text('SEND SOS SMS',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              onPressed: _alertFriend,
              icon: Icon(friend == null ? Icons.person_add : Icons.sms),
              label: Text(
                friendLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 8),
            _buildCallSection(),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Emergency Response History (logged reports)
// -----------------------------------------------------------------------------

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late Future<List<Map<String, Object?>>> _future;

  @override
  void initState() {
    super.initState();
    _future = DatabaseHelper.instance.getReports();
  }

  Future<void> _clear() async {
    final ok = await _confirm(context, 'Clear history?',
        'This permanently deletes all logged emergency reports on this phone.');
    if (!ok) return;
    final n = await DatabaseHelper.instance.clearReports();
    EmergencyService.instance
        .logDev('DEV', 'Cleared report history ($n rows)', level: 'WARN');
    if (!mounted) return;
    setState(() => _future = DatabaseHelper.instance.getReports());
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Cleared $n reports.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Emergency Response History'),
        actions: [
          TextButton.icon(
            onPressed: _clear,
            icon: const Icon(Icons.delete_sweep),
            label: const Text('Clear History'),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _future,
        builder: (_, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snap.data!;
          if (rows.isEmpty) {
            return const Center(child: Text('No reports yet.'));
          }
          return ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final r = rows[i];
              return ListTile(
                title: Text(r['message'] as String),
                subtitle: Text(
                  '${r['created_at']}\n'
                  'To: ${r['facility_name'] ?? '(no recipient)'}',
                ),
                isThreeLine: true,
              );
            },
          );
        },
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Dev Debug Logs (offline, SQLite `dev_logs`, capped at 300 rows)
// -----------------------------------------------------------------------------

class DevLogsScreen extends StatefulWidget {
  const DevLogsScreen({super.key});

  @override
  State<DevLogsScreen> createState() => _DevLogsScreenState();
}

class _DevLogsScreenState extends State<DevLogsScreen> {
  late Future<List<Map<String, Object?>>> _future;

  @override
  void initState() {
    super.initState();
    _future = DatabaseHelper.instance.getDevLogs();
  }

  void _reload() =>
      setState(() => _future = DatabaseHelper.instance.getDevLogs());

  Color _levelColor(String level) => switch (level) {
        'ERROR' => Colors.redAccent,
        'WARN' => Colors.amber,
        _ => Colors.lightBlueAccent,
      };

  String _ts(Object? iso) {
    final s = '$iso';
    return s.length >= 19 ? s.substring(0, 19).replaceFirst('T', ' ') : s;
  }

  Future<void> _copyAll() async {
    final rows = await DatabaseHelper.instance.getDevLogs();
    if (rows.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No logs to copy.')));
      return;
    }
    // Stored newest-first; copy oldest-first so it reads chronologically.
    final text = rows.reversed
        .map((r) =>
            '[${_ts(r['created_at'])}] ${r['level']} ${r['tag']}: ${r['message']}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Copied ${rows.length} log lines.')));
  }

  Future<void> _clear() async {
    final ok = await _confirm(
        context, 'Clear logs?', 'This deletes all dev debug logs on this phone.');
    if (!ok) return;
    await DatabaseHelper.instance.clearDevLogs();
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Logs cleared.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dev Debug Logs'),
        actions: [
          IconButton(
              tooltip: 'Copy All',
              icon: const Icon(Icons.copy_all),
              onPressed: _copyAll),
          IconButton(
              tooltip: 'Clear Logs',
              icon: const Icon(Icons.delete_sweep),
              onPressed: _clear),
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _future,
        builder: (_, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snap.data!;
          if (rows.isEmpty) {
            return const Center(child: Text('No logs yet.'));
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              itemCount: rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final r = rows[i];
                final level = r['level'] as String;
                final color = _levelColor(level);
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.18),
                              border: Border.all(color: color),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(level,
                                style: TextStyle(
                                    color: color,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 8),
                          Text('${r['tag']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12)),
                          const Spacer(),
                          Text(_ts(r['created_at']),
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 11)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('${r['message']}',
                          style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
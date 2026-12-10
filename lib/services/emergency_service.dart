import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show getDatabasesPath;
import 'package:url_launcher/url_launcher.dart';

import '../models/facility.dart';
import 'database_helper.dart';

class LocationFix {
  final double lat;
  final double lng;
  final double? accuracy;
  final DateTime timestamp;
  final bool isLastKnown;

  const LocationFix({
    required this.lat,
    required this.lng,
    required this.timestamp,
    this.accuracy,
    this.isLastKnown = false,
  });

  String get coords => '${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';
}

class LocationException implements Exception {
  final String message;
  const LocationException(this.message);
  @override
  String toString() => message;
}

class SosResult {
  final bool launched;
  final String message;
  final Facility? recipient;
  final int reportId;

  const SosResult({
    required this.launched,
    required this.message,
    required this.recipient,
    required this.reportId,
  });
}

class FriendContact {
  final String name;
  final String phone;
  const FriendContact({required this.name, required this.phone});
}

/// Emergency Medical ID ("ICE" = In Case of Emergency). Stored only on this
/// phone (medical_profile.json) and appended to outgoing SOS SMS text.
class MedicalProfile {
  static const bloodTypes = <String>[
    'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-', 'Unknown',
  ];

  final String fullName;
  final String bloodType; // one of [bloodTypes]
  final String allergies;
  final String conditions;
  final String barangay;

  const MedicalProfile({
    this.fullName = '',
    this.bloodType = 'Unknown',
    this.allergies = '',
    this.conditions = '',
    this.barangay = '',
  });

  bool get hasBloodType => bloodType.isNotEmpty && bloodType != 'Unknown';

  bool get isEmpty =>
      fullName.trim().isEmpty &&
      !hasBloodType &&
      allergies.trim().isEmpty &&
      conditions.trim().isEmpty &&
      barangay.trim().isEmpty;

  Map<String, Object?> toJson() => {
        'fullName': fullName.trim(),
        'bloodType': bloodType,
        'allergies': allergies.trim(),
        'conditions': conditions.trim(),
        'barangay': barangay.trim(),
      };

  factory MedicalProfile.fromJson(Map<String, dynamic> m) {
    final blood = (m['bloodType'] as String? ?? 'Unknown').trim();
    return MedicalProfile(
      fullName: (m['fullName'] as String? ?? '').trim(),
      bloodType: bloodTypes.contains(blood) ? blood : 'Unknown',
      allergies: (m['allergies'] as String? ?? '').trim(),
      conditions: (m['conditions'] as String? ?? '').trim(),
      barangay: (m['barangay'] as String? ?? '').trim(),
    );
  }
}

class EmergencyService {
  EmergencyService._();
  static final EmergencyService instance = EmergencyService._();

  final _db = DatabaseHelper.instance;

  /// Latest GPS fix shared across screens (HomeScreen updates it; MapScreen
  /// listens so it can draw the user dot and calculate distances).
  final ValueNotifier<LocationFix?> currentFix =
      ValueNotifier<LocationFix?>(null);

  // ---------------------------------------------------------------------------
  // Dev logging (SQLite `dev_logs`, silent if DB is unavailable)
  // ---------------------------------------------------------------------------

  Future<void> logDev(String tag, String message,
      {String level = 'INFO'}) async {
    debugPrint('[$level][$tag] $message');
    try {
      await _db.insertDevLog(level: level, tag: tag, message: message);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // GPS (works 100% offline — hardware GNSS + cached last-known position)
  // ---------------------------------------------------------------------------

  Future<LocationFix> getLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      unawaited(logDev('GPS', 'Location services disabled', level: 'WARN'));
      throw const LocationException(
        'Location services are off. Turn on GPS in phone settings.',
      );
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied) {
      unawaited(logDev('GPS', 'Location permission denied', level: 'WARN'));
      throw const LocationException('Location permission denied.');
    }
    if (perm == LocationPermission.deniedForever) {
      unawaited(logDev('GPS', 'Location permission permanently denied',
          level: 'ERROR'));
      throw const LocationException(
        'Location permission permanently denied. Enable it in App Settings.',
      );
    }

    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      final fix = _fromPosition(pos);
      unawaited(logDev(
        'GPS',
        'Live fix ${fix.coords} (±${fix.accuracy?.round() ?? '?'} m)',
      ));
      return fix;
    } catch (e) {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        final fix = _fromPosition(last, isLastKnown: true);
        unawaited(logDev(
          'GPS',
          'Live fix timed out; using cached fix ${fix.coords}',
          level: 'WARN',
        ));
        return fix;
      }
      unawaited(
          logDev('GPS', 'No fix and no cached position: $e', level: 'ERROR'));
      throw const LocationException(
        'Could not get a GPS fix yet. Move near a window or outdoors and retry.',
      );
    }
  }

  Stream<LocationFix> positionStream() {
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      ),
    ).map(_fromPosition);
  }

  LocationFix _fromPosition(Position p, {bool isLastKnown = false}) =>
      LocationFix(
        lat: p.latitude,
        lng: p.longitude,
        accuracy: p.accuracy,
        timestamp: p.timestamp,
        isLastKnown: isLastKnown,
      );

  // ---------------------------------------------------------------------------
  // Friend / Family Emergency Contact (stored offline next to resqnet.db)
  // ---------------------------------------------------------------------------

  Future<File> _friendFile() async =>
      File(p.join(await getDatabasesPath(), 'friend_contact.json'));

  Future<FriendContact?> getFriendContact() async {
    try {
      final f = await _friendFile();
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final phone = (m['phone'] as String? ?? '').trim();
      if (phone.isEmpty) return null;
      final name = (m['name'] as String? ?? 'Friend').trim();
      return FriendContact(name: name.isEmpty ? 'Friend' : name, phone: phone);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveFriendContact(FriendContact? contact) async {
    final f = await _friendFile();
    if (contact == null || contact.phone.trim().isEmpty) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.writeAsString(jsonEncode({
      'name': contact.name.trim().isEmpty ? 'Friend' : contact.name.trim(),
      'phone': contact.phone.trim(),
    }));
  }

  // ---------------------------------------------------------------------------
  // Medical ID / ICE profile (stored offline next to resqnet.db)
  // ---------------------------------------------------------------------------

  Future<File> _medicalFile() async =>
      File(p.join(await getDatabasesPath(), 'medical_profile.json'));

  Future<MedicalProfile?> getMedicalProfile() async {
    try {
      final f = await _medicalFile();
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final profile = MedicalProfile.fromJson(m);
      return profile.isEmpty ? null : profile;
    } catch (_) {
      return null;
    }
  }

  /// Pass null (or an empty profile) to delete the saved Medical ID.
  Future<void> saveMedicalProfile(MedicalProfile? profile) async {
    final f = await _medicalFile();
    if (profile == null || profile.isEmpty) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.writeAsString(jsonEncode(profile.toJson()));
  }

  // ---------------------------------------------------------------------------
  // Offline SOS SMS + Voice Call
  // ---------------------------------------------------------------------------

  /// Compact single-segment SMS (<160 chars in typical use) so it travels
  /// reliably over weak cellular signal.
  String buildSosMessage({
    required EmergencyCategory category,
    LocationFix? fix,
    String? notes,
    MedicalProfile? medical,
  }) {
    final loc = fix == null
        ? 'GPS:UNAVAILABLE'
        : 'GPS:${fix.coords}${fix.isLastKnown ? '(cached)' : ''}';
    final clean = (notes ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    final notePart = clean.isEmpty ? '' : ' | $clean';
    return 'SOS ${category.label.toUpperCase()} | $loc$notePart'
        '${_iceSuffix(medical)}';
  }

  /// Collapses whitespace and hard-limits length. Uses a plain '.' (not '…')
  /// because non-GSM characters force UCS-2 and shrink an SMS segment to 70 chars.
  static String _clip(String s, int max) {
    final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= max ? t : '${t.substring(0, max - 1).trimRight()}.';
  }

  /// Compact Medical ID tail, e.g.
  /// ` | ICE: Juan Dela Cruz | Blood: O+ | Brgy: Jaro | Alg: Penicillin | Med: Asthma`
  /// Empty fields are skipped; each field is length-capped to keep the SMS short.
  static String _iceSuffix(MedicalProfile? m) {
    if (m == null || m.isEmpty) return '';
    final parts = <String>[
      if (m.fullName.trim().isNotEmpty) 'ICE: ${_clip(m.fullName, 28)}',
      if (m.hasBloodType) 'Blood: ${m.bloodType}',
      if (m.barangay.trim().isNotEmpty) 'Brgy: ${_clip(m.barangay, 20)}',
      if (m.allergies.trim().isNotEmpty) 'Alg: ${_clip(m.allergies, 24)}',
      if (m.conditions.trim().isNotEmpty) 'Med: ${_clip(m.conditions, 30)}',
    ];
    return parts.isEmpty ? '' : ' | ${parts.join(' | ')}';
  }

  /// Opens the phone's SMS app pre-filled (offline; cellular radio sends it).
  /// Always logs the attempt to SQLite before launching.
  Future<SosResult> sendSos({
    required EmergencyCategory category,
    LocationFix? fix,
    String? notes,
    Facility? facility,
  }) async {
    final target = facility ??
        (fix == null
            ? null
            : await _db.getNearestSmsUnit(
                lat: fix.lat, lng: fix.lng, category: category));

    final medical = await getMedicalProfile();
    final message = buildSosMessage(
        category: category, fix: fix, notes: notes, medical: medical);

    final reportId = await _db.insertReport(
      category: category,
      message: message,
      lat: fix?.lat,
      lng: fix?.lng,
      accuracy: fix?.accuracy,
      notes: notes,
      facility: target,
    );

    final launched = await _launch(smsUri(target?.sms, message));

    unawaited(logDev(
      'SOS',
      'Report #$reportId ${category.label} -> '
          '${target?.name ?? 'no recipient'} | GPS ${fix?.coords ?? 'none'} | '
          'SMS app ${launched ? 'opened' : 'FAILED to open'}',
      level: launched ? 'INFO' : 'ERROR',
    ));

    return SosResult(
      launched: launched,
      message: message,
      recipient: target,
      reportId: reportId,
    );
  }

  /// Sends an SOS SMS with live GPS + Google Maps link to a saved friend/family
  /// number and logs it to SQLite `reports`.
  Future<SosResult> sendFriendSos({
    required EmergencyCategory category,
    required FriendContact friend,
    LocationFix? fix,
    String? notes,
  }) async {
    final medical = await getMedicalProfile();
    final base = buildSosMessage(
        category: category, fix: fix, notes: notes, medical: medical);
    final mapsLink = fix == null
        ? ''
        : ' | Map: https://maps.google.com/?q=${fix.coords}';
    final message = '$base$mapsLink';

    final reportId = await _db.insertReport(
      category: category,
      message: message,
      lat: fix?.lat,
      lng: fix?.lng,
      accuracy: fix?.accuracy,
      notes: notes,
      recipientName: '${friend.name} (friend)',
      recipientNumber: friend.phone,
    );

    final launched = await _launch(smsUri(friend.phone, message));

    unawaited(logDev(
      'SOS',
      'Report #$reportId ${category.label} -> Friend ${friend.name} '
          '(${friend.phone}) | GPS ${fix?.coords ?? 'none'} | '
          'SMS app ${launched ? 'opened' : 'FAILED to open'}',
      level: launched ? 'INFO' : 'ERROR',
    ));

    return SosResult(
      launched: launched,
      message: message,
      recipient: null,
      reportId: reportId,
    );
  }

  /// Opens the phone dialer with [number] (e.g. '911' or a station landline).
  Future<bool> call(String number) async {
    final clean = number.replaceAll(RegExp(r'[^0-9+*#]'), '');
    if (clean.isEmpty) return false;
    final ok = await _launch(Uri(scheme: 'tel', path: clean));
    unawaited(logDev(
      'CALL',
      'Dial $clean -> ${ok ? 'opened dialer' : 'FAILED'}',
      level: ok ? 'INFO' : 'ERROR',
    ));
    return ok;
  }

  /// Android/iOS-compatible `sms:` URI with percent-encoded body (`%20`, not `+`).
  static Uri smsUri(String? number, String body) {
    final clean = (number ?? '').replaceAll(RegExp(r'\s'), '');
    final encoded = Uri.encodeComponent(body);
    return Uri.parse('sms:$clean?body=$encoded');
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
/// Emergency categories used across the app (SOS buttons, DB filter, SMS text).
enum EmergencyCategory {
  medical('Medical'),
  fire('Fire'),
  police('Police'),
  rescue('Flood/Rescue'),

  /// Evacuation centers / shelters. NOT one of the four dispatch tiles on the
  /// home grid (see kDispatchCategories); it appears in filters, lists and map.
  evacuation('Evacuation');

  final String label;
  const EmergencyCategory(this.label);

  /// Stored in SQLite / JSON as the enum name ("medical", "fire", ...).
  String get key => name;

  static EmergencyCategory fromKey(String key) =>
      EmergencyCategory.values.firstWhere((c) => c.name == key);
}

class Facility {
  final String id;
  final String name;
  final EmergencyCategory category;
  final String city;
  final String address;
  final double lat;
  final double lng;
  final String? phone; // null until verified
  final String? sms; // null = not SMS-enabled / unknown
  final bool verified;

  /// Filled in at query time, in meters. Not stored in the DB.
  final double? distanceMeters;

  const Facility({
    required this.id,
    required this.name,
    required this.category,
    required this.city,
    required this.address,
    required this.lat,
    required this.lng,
    this.phone,
    this.sms,
    this.verified = false,
    this.distanceMeters,
  });

  factory Facility.fromJson(Map<String, dynamic> j) => Facility(
        id: j['id'] as String,
        name: j['name'] as String,
        category: EmergencyCategory.fromKey(j['category'] as String),
        city: j['city'] as String,
        address: (j['address'] ?? '') as String,
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        phone: j['phone'] as String?,
        sms: j['sms'] as String?,
        verified: j['verified'] == true,
      );

  factory Facility.fromMap(Map<String, Object?> m, {double? distanceMeters}) =>
      Facility(
        id: m['id'] as String,
        name: m['name'] as String,
        category: EmergencyCategory.fromKey(m['category'] as String),
        city: m['city'] as String,
        address: (m['address'] ?? '') as String,
        lat: (m['lat'] as num).toDouble(),
        lng: (m['lng'] as num).toDouble(),
        phone: m['phone'] as String?,
        sms: m['sms'] as String?,
        verified: (m['verified'] as int? ?? 0) == 1,
        distanceMeters: distanceMeters,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'category': category.key,
        'city': city,
        'address': address,
        'lat': lat,
        'lng': lng,
        'phone': phone,
        'sms': sms,
        'verified': verified ? 1 : 0,
      };

  Facility withDistance(double meters) => Facility(
        id: id,
        name: name,
        category: category,
        city: city,
        address: address,
        lat: lat,
        lng: lng,
        phone: phone,
        sms: sms,
        verified: verified,
        distanceMeters: meters,
      );

  /// Number to dial: the facility's own line, or national 911 as fallback.
  String get dialNumber => phone ?? '911';

  /// Best direct-call number: voice/landline first, then the SMS mobile
  /// number. Null when the facility has neither (caller should use 911).
  /// If a field lists several numbers ("337-1234 / 337-5678"), only the
  /// first one is returned so the dialer isn't handed a run-together string.
  String? get callNumber => _firstNumber(phone) ?? _firstNumber(sms);

  static String? _firstNumber(String? raw) {
    if (raw == null) return null;
    final first = raw.split(RegExp(r'[/,;]')).first.trim();
    return first.replaceAll(RegExp(r'[^0-9+*#]'), '').isEmpty ? null : first;
  }

  String get distanceLabel {
    final d = distanceMeters;
    if (d == null) return '';
    return d < 1000 ? '${d.round()} m' : '${(d / 1000).toStringAsFixed(1)} km';
  }
}

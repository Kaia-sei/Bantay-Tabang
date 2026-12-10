import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/facility.dart';

/// Single access point to the local SQLite database.
///
/// Usage:
///   WidgetsFlutterBinding.ensureInitialized();
///   await DatabaseHelper.instance.database; // seeds on first boot
class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  static const _dbName = 'resqnet.db';

  /// v1: facilities, reports, advisories
  /// v2: + dev_logs
  static const _dbVersion = 2;
  static const _seedAsset = 'assets/data/facilities_iloilo.json';
  static const _maxDevLogs = 300;

  // Cache the *Future*, not the Database, so two callers that hit this getter
  // at the same time share one open() instead of racing to open it twice.
  Future<Database>? _opening;

  Future<Database> get database => _opening ??= _open();

  Future<Database> _open() async {
    final path = p.join(await getDatabasesPath(), _dbName);
    return openDatabase(
      path,
      version: _dbVersion,
      onCreate: (db, version) async {
        await _createTables(db);
        await _createDevLogsTable(db);
        // Facilities are seeded in onOpen, which always runs right after
        // onCreate/onUpgrade, so seeding here too would just do it twice.
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createDevLogsTable(db);
        }
      },
      onOpen: (db) async {
        // Automatically sync bundled JSON changes on every app launch without
        // touching reports, advisories, or dev_logs.
        await _seedFacilities(db);
      },
    );
  }

  Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE facilities (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        city TEXT NOT NULL,
        address TEXT,
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        phone TEXT,
        sms TEXT,
        verified INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('CREATE INDEX idx_facilities_category ON facilities(category)');

    await db.execute('''
      CREATE TABLE reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category TEXT NOT NULL,
        lat REAL,
        lng REAL,
        accuracy REAL,
        notes TEXT,
        message TEXT NOT NULL,
        facility_id TEXT,
        facility_name TEXT,
        sent_to TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE advisories (
        id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        severity TEXT,
        issued_at TEXT NOT NULL,
        last_updated TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createDevLogsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dev_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        level TEXT NOT NULL,
        tag TEXT NOT NULL,
        message TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }

  // ---------------------------------------------------------------------------
  // Seeding
  // ---------------------------------------------------------------------------

  Future<void> _seedFacilities(Database db) async {
    final raw = await rootBundle.loadString(_seedAsset);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final list = (decoded['facilities'] as List)
        .map((e) => Facility.fromJson(e as Map<String, dynamic>))
        .toList();

    final ids = list.map((f) => f.id).toList();
    final batch = db.batch();

    // Remove any old facility rows that were deleted from the JSON
    if (ids.isNotEmpty) {
      final placeholders = List.filled(ids.length, '?').join(',');
      batch.delete('facilities', where: 'id NOT IN ($placeholders)', whereArgs: ids);
    }

    // Insert new facilities or update existing ones in place
    for (final f in list) {
      batch.insert('facilities', f.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Dev helper: wipe and re-import facilities after editing the JSON.
  Future<void> reseedFacilities() async {
    final db = await database;
    await db.delete('facilities');
    await _seedFacilities(db);
  }

  // ---------------------------------------------------------------------------
  // Facilities
  // ---------------------------------------------------------------------------

  Future<List<Facility>> getAllFacilities({EmergencyCategory? category}) async {
    final db = await database;
    final rows = await db.query(
      'facilities',
      where: category == null ? null : 'category = ?',
      whereArgs: category == null ? null : [category.key],
    );
    return rows.map((r) => Facility.fromMap(r)).toList();
  }

  /// Facilities sorted by straight-line distance from ([lat], [lng]).
  /// Works fully offline: pure GPS math, no network.
  Future<List<Facility>> getNearestFacilities({
    required double lat,
    required double lng,
    EmergencyCategory? category,
    bool smsEnabledOnly = false,
    int? limit,
  }) async {
    final all = await getAllFacilities(category: category);

    final ranked = all
        .where((f) => !smsEnabledOnly || (f.sms != null && f.sms!.isNotEmpty))
        .map((f) => f.withDistance(
              Geolocator.distanceBetween(lat, lng, f.lat, f.lng),
            ))
        .toList()
      ..sort((a, b) => a.distanceMeters!.compareTo(b.distanceMeters!));

    return limit == null ? ranked : ranked.take(limit).toList();
  }

  /// Nearest SMS-enabled unit for a category, or null if none has a
  /// verified SMS number yet (UI should then fall back to dial 911 / call).
  Future<Facility?> getNearestSmsUnit({
    required double lat,
    required double lng,
    required EmergencyCategory category,
  }) async {
    final r = await getNearestFacilities(
      lat: lat,
      lng: lng,
      category: category,
      smsEnabledOnly: true,
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  // ---------------------------------------------------------------------------
  // Incident reports (logged when the SMS app is opened)
  // ---------------------------------------------------------------------------

  Future<int> insertReport({
    required EmergencyCategory category,
    required String message,
    double? lat,
    double? lng,
    double? accuracy,
    String? notes,
    Facility? facility,
    // For recipients that aren't a facility (e.g. a saved friend contact).
    String? recipientName,
    String? recipientNumber,
  }) async {
    final db = await database;
    return db.insert('reports', {
      'category': category.key,
      'lat': lat,
      'lng': lng,
      'accuracy': accuracy,
      'notes': notes,
      'message': message,
      'facility_id': facility?.id,
      'facility_name': facility?.name ?? recipientName,
      'sent_to': facility?.sms ?? recipientNumber,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, Object?>>> getReports() async {
    final db = await database;
    return db.query('reports', orderBy: 'created_at DESC');
  }

  /// Deletes every logged report. Returns the number of rows removed.
  Future<int> clearReports() async {
    final db = await database;
    return db.delete('reports');
  }

  // ---------------------------------------------------------------------------
  // Dev logs (capped at 300 rows, oldest dropped first)
  // ---------------------------------------------------------------------------

  Future<void> insertDevLog({
    required String level, // INFO | WARN | ERROR
    required String tag,
    required String message,
  }) async {
    final db = await database;
    await db.insert('dev_logs', {
      'level': level,
      'tag': tag,
      'message': message,
      'created_at': DateTime.now().toIso8601String(),
    });
    await db.rawDelete(
      'DELETE FROM dev_logs WHERE id NOT IN '
      '(SELECT id FROM dev_logs ORDER BY id DESC LIMIT ?)',
      [_maxDevLogs],
    );
  }

  /// Newest first.
  Future<List<Map<String, Object?>>> getDevLogs({int limit = _maxDevLogs}) async {
    final db = await database;
    return db.query('dev_logs', orderBy: 'id DESC', limit: limit);
  }

  Future<int> clearDevLogs() async {
    final db = await database;
    return db.delete('dev_logs');
  }

  // ---------------------------------------------------------------------------
  // Cached advisories
  // ---------------------------------------------------------------------------

  Future<void> upsertAdvisories(List<Map<String, Object?>> advisories) async {
    final db = await database;
    final batch = db.batch();
    for (final a in advisories) {
      batch.insert('advisories', a, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, Object?>>> getAdvisories() async {
    final db = await database;
    return db.query('advisories', orderBy: 'issued_at DESC');
  }
}
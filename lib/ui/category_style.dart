import 'package:flutter/material.dart';

import '../models/facility.dart';

const kCategoryColor = <EmergencyCategory, Color>{
  EmergencyCategory.medical: Color(0xFFD32F2F),
  EmergencyCategory.fire: Color(0xFFE65100),
  EmergencyCategory.police: Color(0xFF1565C0),
  EmergencyCategory.rescue: Color(0xFF00796B),
  // Deep violet: distinct from rescue teal and police blue on the map.
  EmergencyCategory.evacuation: Color(0xFF5E35B1),
};

const kCategoryIcon = <EmergencyCategory, IconData>{
  EmergencyCategory.medical: Icons.medical_services,
  EmergencyCategory.fire: Icons.local_fire_department,
  EmergencyCategory.police: Icons.local_police,
  EmergencyCategory.rescue: Icons.flood,
  EmergencyCategory.evacuation: Icons.night_shelter,
};

/// The four SOS dispatch tiles on the home screen (2x2 grid). Evacuation
/// centers are deliberately left out: you go to them, you don't dispatch them.
const kDispatchCategories = <EmergencyCategory>[
  EmergencyCategory.medical,
  EmergencyCategory.fire,
  EmergencyCategory.police,
  EmergencyCategory.rescue,
];

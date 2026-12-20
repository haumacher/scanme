import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../scan/camera_scanner.dart';
import 'scan_profile.dart';

/// The profiles the user has set up and the one in use, kept between runs of the application.
class ProfileStore extends ChangeNotifier {
  ProfileStore(this._preferences);

  static const _profilesKey = 'profiles';
  static const _selectedKey = 'selected';

  final SharedPreferences _preferences;

  final _profiles = <ScanProfile>[];
  String? _selectedId;

  /// Reads what has been kept. On the first run of a phone, its camera is set up already.
  static Future<ProfileStore> load() async {
    final store = ProfileStore(await SharedPreferences.getInstance());
    final kept = store._preferences.getString(_profilesKey);
    if (kept == null) {
      if (CameraScanner.supported) {
        store._profiles.add(ScanProfile.of(const CameraScanner()));
      }
    } else {
      store._profiles.addAll(decode(kept));
    }
    store._selectedId = store._preferences.getString(_selectedKey);
    return store;
  }

  /// The profiles written by [encode]. One that cannot be read is left out.
  static List<ScanProfile> decode(String json) {
    final profiles = <ScanProfile>[];
    for (final entry in jsonDecode(json) as List) {
      try {
        final profile = ScanProfile.fromJson((entry as Map).cast<String, Object?>());
        if (profile != null) {
          profiles.add(profile);
        }
      } on Object {
        // Written by another version of the application.
      }
    }
    return profiles;
  }

  static String encode(List<ScanProfile> profiles) => jsonEncode([for (final p in profiles) p.toJson()]);

  List<ScanProfile> get profiles => List.unmodifiable(_profiles);

  /// The profile in use: the one chosen, or the first as long as none is chosen.
  ScanProfile? get selected =>
      _profiles.where((p) => p.id == _selectedId).firstOrNull ?? _profiles.firstOrNull;

  void select(ScanProfile profile) {
    _selectedId = profile.id;
    _changed();
  }

  /// Keeps [profile], in place of the one with the same identifier if there is one.
  void save(ScanProfile profile) {
    final index = _profiles.indexWhere((p) => p.id == profile.id);
    if (index < 0) {
      _profiles.add(profile);
      // What has just been set up is what the user wants to scan with.
      _selectedId = profile.id;
    } else {
      _profiles[index] = profile;
    }
    _changed();
  }

  void remove(ScanProfile profile) {
    _profiles.removeWhere((p) => p.id == profile.id);
    _changed();
  }

  void _changed() {
    _preferences.setString(_profilesKey, encode(_profiles));
    final selected = _selectedId;
    if (selected != null) {
      _preferences.setString(_selectedKey, selected);
    }
    notifyListeners();
  }
}

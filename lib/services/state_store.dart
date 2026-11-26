/// 本地状态持久化（shared_preferences）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class StateStore {
  static const _kProfiles = 'xrf.profiles';
  static const _kTargets = 'xrf.targets';
  static const _kDomains = 'xrf.domains';
  static const _kTheme = 'xrf.themeMode';

  SharedPreferences? _cached;

  Future<SharedPreferences> _prefs() async =>
      _cached ??= await SharedPreferences.getInstance();

  Future<AppState> load() async {
    final sp = await _prefs();
    final profilesRaw = sp.getString(_kProfiles);
    final targetsRaw = sp.getString(_kTargets);
    final domainsRaw = sp.getString(_kDomains);
    final profiles = profilesRaw == null
        ? <ConnectionProfile>[]
        : (jsonDecode(profilesRaw) as List)
            .map((e) => ConnectionProfile.fromJson(e as Map<String, dynamic>))
            .toList();
    final targets = targetsRaw == null
        ? <BlockTarget>[]
        : (jsonDecode(targetsRaw) as List)
            .map((e) => BlockTarget.fromJson(e as Map<String, dynamic>))
            .toList();
    final domains = domainsRaw == null
        ? <DomainBlock>[]
        : (jsonDecode(domainsRaw) as List)
            .map((e) => DomainBlock.fromJson(e as Map<String, dynamic>))
            .toList();
    return AppState(profiles: profiles, targets: targets, domains: domains);
  }

  Future<void> save(AppState state) async {
    final sp = await _prefs();
    await sp.setString(_kProfiles, jsonEncode(state.profiles.map((e) => e.toJson()).toList()));
    await sp.setString(_kTargets, jsonEncode(state.targets.map((e) => e.toJson()).toList()));
    await sp.setString(_kDomains, jsonEncode(state.domains.map((e) => e.toJson()).toList()));
  }

  Future<String> loadTheme() async =>
      (await _prefs()).getString(_kTheme) ?? 'system';

  Future<void> saveTheme(String v) async {
    final sp = await _prefs();
    await sp.setString(_kTheme, v);
  }
}

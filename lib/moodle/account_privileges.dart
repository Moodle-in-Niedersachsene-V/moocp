// Which instance-wide rights the signed-in account has (#328), so that the app
// can warn and mark the profile. Nothing is ever blocked because of it.
//
// Two read-only checks, both only answering "may this account do that": the
// course search by activity module needs `moodle/site:config` at system level,
// and the form for a new top-level course category needs
// `moodle/category:manage` there. Everything but success and error code is
// dropped. Anything else than a clear yes or no is "unknown", which is never
// shown as checked or safe.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;

import '../protokoll.dart';
import 'course_badge_pages.dart' show moodleErrorCodes;
import 'moodle_zugang.dart';

enum AccountPrivilege {
  /// Not checked, or a check did not give a clear answer.
  unknown,

  /// Both checks said no.
  none,

  /// `moodle/site:config` at system level.
  siteAdmin,

  /// `moodle/category:manage` at system level, without established
  /// site administration.
  systemManager,
}

const siteAdminWarning = 'Dieses Konto hat Website-Administrationsrechte.';
const systemManagerNotice = 'Dieses Konto darf Kursbereiche auf Systemebene verwalten.';

/// The status of one instance profile. It is kept in memory only, reset at
/// every sign-in and sign-out, and refreshed after a silent new login.
class AccountPrivilegeChecker {
  AccountPrivilegeChecker(this._moodle) {
    _moodle.anmeldeHoererHinzufuegen(_onSignIn);
    _moodle.abmeldeHoererHinzufuegen(_onSignOut);
    _moodle.sessionRenewed = () => unawaited(_check());
  }

  final MoodleZugang _moodle;

  ValueListenable<AccountPrivilege> get state => _state;
  final _state = ValueNotifier(AccountPrivilege.unknown);

  /// Counts sign-ins, sign-outs and checks: a late answer of an earlier one is
  /// dropped.
  int _generation = 0;
  bool _warned = false;

  /// True once per sign-in, when site administration is established: the
  /// caller then shows the warning. A silent new login is no new sign-in.
  bool takeWarning() {
    if (_warned || _state.value != AccountPrivilege.siteAdmin) return false;
    return _warned = true;
  }

  void _onSignIn() {
    _warned = false;
    _state.value = AccountPrivilege.unknown;
    unawaited(_check());
  }

  void _onSignOut() {
    _generation++;
    _warned = false;
    _state.value = AccountPrivilege.unknown;
  }

  Future<void> _check() async {
    final generation = ++_generation;
    final found = await _detect();
    if (generation != _generation) return;
    final line = switch (found) {
      AccountPrivilege.siteAdmin => siteAdminWarning,
      AccountPrivilege.systemManager => systemManagerNotice,
      AccountPrivilege.unknown => 'Kontorechte nicht feststellbar',
      AccountPrivilege.none => null,
    };
    if (line != null) _moodle.protokoll.eintrag(Art.info, line);
    _state.value = found;
  }

  Future<AccountPrivilege> _detect() async {
    final siteAdmin = await _maySearchByModule();
    if (siteAdmin == true) return AccountPrivilege.siteAdmin;
    final manager = await _mayCreateTopCategory();
    if (manager == true) return AccountPrivilege.systemManager;
    return siteAdmin == false && manager == false ? AccountPrivilege.none : AccountPrivilege.unknown;
  }

  /// Null: no clear answer.
  Future<bool?> _maySearchByModule() async {
    try {
      final data = await _moodle.probeSystemSearch();
      return data is Map && data['courses'] is List ? true : null;
    } on MoodleFehler catch (e) {
      return e.dienstFehlercode == 'nopermissions' ? false : null;
    } catch (_) {
      return null;
    }
  }

  /// Null: no clear answer.
  Future<bool?> _mayCreateTopCategory() async {
    try {
      final r = await _moodle.probeRead(Uri.parse('/course/editcategory.php?parent=0'));
      final form = html_parser.parse(r.text).querySelector('input[name="_qf__core_course_editcategory_form"]');
      if (r.status == 200 && form != null) return true;
      return moodleErrorCodes(r.text).contains('nopermissions') ? false : null;
    } catch (_) {
      return null;
    }
  }
}

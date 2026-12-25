// Prüfer der Druckaufbereitung auf einer Moodle-Instanz (E44): liest Skript
// und Schullogo aus der Anmeldeseite, ruft das Theme-Stylesheet und auf Wunsch
// das Schullogo in Originalauflösung über MoodleZugang ab und hält die
// reaktiven UI-Zustände für Hauptfenster und Einstellungen.
//
// Ausgelagert aus MoodleZugang, damit das Zugangsmodul frei von Flutter-UI-
// Zuständen und Druckaufbereitungs-Logik bleibt.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../moodle/moodle_antwort.dart' show AntwortZuGross;
import '../moodle/moodle_zugang.dart' show EingebauterAufrufer, MoodleZugang;
import '../protokoll.dart';
import 'logo.dart'
    show MoodleLogo, MoodleLogoCheck, MoodleLogoUnavailable, checkMoodleLogoImage, moodleLogoIn, moodleLogoMaxBytes, moodleLogoPattern;
import 'state.dart'
    show CssCheck, CssMissingPath, CssRead, CssUnreadable, PrintPreparationState, ScriptFinding, cssFindingIn, evaluate, logLine, scriptFindingIn;
import 'version.dart' show printPreparationVersion;

class PrintPreparationChecker {
  PrintPreparationChecker(this._moodle) {
    _moodle.anmeldeHoererHinzufuegen(_onLogin);
    _moodle.abmeldeHoererHinzufuegen(_onLogout);
  }

  final MoodleZugang _moodle;

  /// The app reads at most this many bytes of the theme stylesheet.
  static const stylesheetMaxBytes = 16 * 1024 * 1024;

  /// What the login page shows of the print preparation script (E44); null
  /// before the login.
  ScriptFinding? _script;

  /// The logo of the Moodle site in original resolution, from the same page
  /// as [_script]; null if none was seen.
  MoodleLogo? _moodleLogo;

  /// The state of the print preparation on this instance, checked after the
  /// explicit login ([check]) and by "Erneut prüfen"; null while nothing is
  /// checked and after logging out.
  ValueListenable<PrintPreparationState?> get state => _state;
  final ValueNotifier<PrintPreparationState?> _state = ValueNotifier(null);

  /// Whether a check of the print preparation is running.
  ValueListenable<bool> get checking => _checking;
  final ValueNotifier<bool> _checking = ValueNotifier(false);

  /// Counts the checks and logouts: the result of an overtaken check no longer
  /// counts.
  int _counter = 0;

  void _onLogin() {
    _readFromLoginHtml();
    // Nur nach der ausdrücklichen Anmeldung, nie bei der stillen Neuanmeldung
    // (E44). Bremst die Anmeldung nicht.
    unawaited(check());
  }

  void _onLogout() {
    _script = null;
    _moodleLogo = null;
    _counter++;
    _state.value = null;
    _checking.value = false;
  }

  void _readFromLoginHtml() {
    final html = _moodle.anmeldeseiteHtml;
    final instanz = _moodle.instanz;
    if (html == null || instanz == null) return;
    _script = scriptFindingIn(html);
    _moodleLogo = moodleLogoIn(html, instanz);
  }

  /// Checks what is set up of the print preparation on the instance (E44): the
  /// script on the login page and the theme stylesheet. With [rereadLoginPage]
  /// it reads the login page again first (the "Erneut prüfen" button; the
  /// administration may have changed it meanwhile). Even the login page of an
  /// expired session counts: it carries the additional HTML like any page.
  /// Exactly one log line per check, plus the requests themselves. Nothing
  /// happens without a login. Never throws: what cannot be read shows in the
  /// state as "stylesheet not checkable", and a failure of the check itself
  /// goes to the log as its type, without any content.
  Future<void> check({bool rereadLoginPage = false}) async {
    final instanz = _moodle.instanz;
    if (!_moodle.anmeldungBesteht || instanz == null) return;
    final counter = ++_counter;
    _checking.value = true;
    try {
      if (rereadLoginPage) {
        final r = await _moodle.anmeldeseiteAbrufen();
        if (counter != _counter) return;
        if (r.status != 200) {
          _moodle.protokoll.eintrag(
            Art.info,
            'Druckaufbereitung nicht geprüft: Moodle antwortet auf die Anmeldeseite mit Status ${r.status}.',
          );
          return;
        }
        _script = scriptFindingIn(r.text);
        // Like the stylesheet: the login page of a logged-in session may be a
        // confirmation page without the logo; then the one seen stays.
        _moodleLogo = moodleLogoIn(r.text, instanz) ?? _moodleLogo;
      } else if (_script == null && _moodle.anmeldeseiteHtml != null) {
        _readFromLoginHtml();
      }
      final script = _script ?? const ScriptFinding.absent();
      final path = _moodle.themeStylesheet;
      final CssCheck css;
      if (path == null || path.contains('?')) {
        css = const CssMissingPath();
      } else {
        css = await _readStylesheet(path);
      }
      if (counter != _counter) return;
      final result = evaluate(script, css, printPreparationVersion, moodleLogo: _moodleLogo);
      _state.value = result;
      _moodle.protokoll.eintrag(Art.info, logLine(result));
    } on Object catch (e) {
      if (counter == _counter) {
        _moodle.protokoll.eintrag(Art.info, 'Druckaufbereitung nicht geprüft (${e.runtimeType}).');
      }
    } finally {
      if (counter == _counter) _checking.value = false;
    }
  }

  /// Reads the theme stylesheet [path] (the allowlist lets only this script
  /// through) and looks for the marks of the print preparation in it. Any
  /// failure becomes the reason "not checkable"; the reason holds only a type.
  Future<CssCheck> _readStylesheet(String path) async {
    try {
      final r = await _moodle.lesenAls(EingebauterAufrufer(_moodle), Uri.parse(path), hoechstens: stylesheetMaxBytes);
      if (r.status != 200) return CssUnreadable('Status ${r.status}');
      final finding = cssFindingIn(r.text);
      // Without a cache Moodle is building the stylesheet right now (for
      // instance in the theme's design mode): it may be incomplete.
      if (!finding.present && r.notCacheable) return const CssUnreadable('vorläufiges Stylesheet');
      return CssRead(finding);
    } on AntwortZuGross {
      return const CssUnreadable('Antwort zu groß');
    } on Object catch (e) {
      return CssUnreadable(e.runtimeType.toString());
    }
  }

  /// Loads the Moodle logo [logo] in original resolution for the preview in
  /// the settings, through the allowlist and into the log like every request.
  /// Only a path of [moodleLogoPattern], at most [moodleLogoMaxBytes]. Never
  /// throws: what cannot be loaded comes back as [MoodleLogoUnavailable] with
  /// its reason.
  Future<MoodleLogoCheck> fetchMoodleLogo(MoodleLogo logo) async {
    if (!_moodle.anmeldungBesteht || _moodle.instanz == null) {
      return const MoodleLogoUnavailable('Ohne Anmeldung lädt moocp das Moodle-Logo nicht.');
    }
    if (!RegExp(moodleLogoPattern).hasMatch(logo.path)) {
      return const MoodleLogoUnavailable('Die Adresse ist kein Logo der Moodle-Seite.');
    }
    try {
      final r = await _moodle.lesenAls(EingebauterAufrufer(_moodle), Uri.parse(logo.path), hoechstens: moodleLogoMaxBytes);
      if (r.status != 200) {
        return MoodleLogoUnavailable('Moodle liefert das Logo nicht (Status ${r.status}).');
      }
      return checkMoodleLogoImage(r.bytes);
    } on AntwortZuGross {
      return const MoodleLogoUnavailable(
        'Das Logo ist für die Vorschau zu groß (über ${moodleLogoMaxBytes ~/ (1024 * 1024)} MB); moocp zeigt es deshalb nicht an.',
      );
    } on Object catch (e) {
      return MoodleLogoUnavailable('Das Logo ließ sich nicht laden (${e.runtimeType}).');
    }
  }

  void dispose() {
    _moodle.anmeldeHoererEntfernen(_onLogin);
    _moodle.abmeldeHoererEntfernen(_onLogout);
    _state.dispose();
    _checking.dispose();
  }
}

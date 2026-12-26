// Verdrahtung und Abbau der Instanz-Haken (SSO, stille Neuanmeldung,
// Plugins, Druckaufbereitung, Kontorechte).

import '../moodle/sso_anmeldung.dart' show SsoStand;
import '../plugin/laufende_plugins.dart';
import '../profil.dart';
import 'passwort_zustand.dart';
import 'ports.dart';
import 'sso_steuerung.dart';
import 'typen.dart';

/// Meldet alle Haken einer [Instanz] an und räumt sie beim Entfernen oder
/// Beenden vollständig wieder ab.
class InstanzHaken {
  InstanzHaken({
    required this.rueckfragen,
    required this.passwortZustand,
    required this.ssoSteuerung,
    required this.profilFuer,
    required this.profilStaende,
    required this.aufBenachrichtigen,
    required this.aufSitzungGeaendert,
    required this.aufSsoAbgelaufen,
    required this.aufNeuanmeldungWarnung,
    this.laufendePlugins,
  });

  final SitzungsRueckfragen rueckfragen;
  final PasswortZustand passwortZustand;
  final SsoSteuerung ssoSteuerung;
  final LaufendePlugins? laufendePlugins;
  final Profil Function(Instanz instanz) profilFuer;
  final String Function() profilStaende;
  final void Function() aufBenachrichtigen;
  final void Function(Instanz instanz, SsoStand? stand) aufSitzungGeaendert;
  final Future<void> Function(Instanz instanz, String grund, Future<void> erledigt) aufSsoAbgelaufen;
  final void Function(Instanz instanz, Object fehler) aufNeuanmeldungWarnung;

  final _pluginProfilHoerer = <Instanz, void Function()>{};
  final _printHoerer = <Instanz, void Function()>{};
  final _privilegeListeners = <Instanz, void Function()>{};

  void anmelden(Instanz instanz) {
    _ssoHaken(instanz);
    _neuanmeldungHaken(instanz);
    _pluginProfilHaken(instanz);
    _printNoticeHook(instanz);
    _privilegeHook(instanz);
    instanz.dienst.profilStaende = profilStaende;
  }

  void entfernen(Instanz instanz) {
    _pluginProfilHoerer.remove(instanz)?.call();
    final printHoerer = _printHoerer.remove(instanz);
    if (printHoerer != null) instanz.printPreparation.state.removeListener(printHoerer);
    final privilegeListener = _privilegeListeners.remove(instanz);
    if (privilegeListener != null) instanz.privileges.state.removeListener(privilegeListener);
    instanz.moodle.ssoStandGeaendert = null;
    instanz.moodle.ssoWarnung = null;
    instanz.moodle.ssoAbgelaufenHinweis = null;
    instanz.moodle.neuanmeldungAbgelehnt = null;
  }

  void alleEntfernen(Iterable<Instanz> instanzen) {
    for (final i in List<Instanz>.of(instanzen)) {
      entfernen(i);
    }
  }

  void _ssoHaken(Instanz instanz) {
    instanz.moodle.ssoAufrechterhalten = profilFuer(instanz).anmeldungAufrechterhalten;
    instanz.moodle.ssoStandGeaendert = (stand) => aufSitzungGeaendert(instanz, stand);
    instanz.moodle.ssoWarnung = (rest, abbruch) => ssoSteuerung.warnen(instanz, rest, abbruch);
    instanz.moodle.ssoAbgelaufenHinweis = (grund, erledigt) => aufSsoAbgelaufen(instanz, grund, erledigt);
  }

  void _pluginProfilHaken(Instanz instanz) {
    final laufende = laufendePlugins;
    if (laufende == null || _pluginProfilHoerer.containsKey(instanz)) return;
    _pluginProfilHoerer[instanz] = laufende.profilAnmeldungBinden(() => instanz.dienst.profil, instanz.moodle);
  }

  void _printNoticeHook(Instanz instanz) {
    if (_printHoerer.containsKey(instanz)) return;
    void listener() => rueckfragen.aufPrintHinweis?.call(instanz);
    _printHoerer[instanz] = listener;
    instanz.printPreparation.state.addListener(listener);
  }

  void _privilegeHook(Instanz instanz) {
    if (_privilegeListeners.containsKey(instanz)) return;
    void listener() {
      aufBenachrichtigen();
      rueckfragen.onPrivilege?.call(instanz);
    }

    _privilegeListeners[instanz] = listener;
    instanz.privileges.state.addListener(listener);
  }

  void _neuanmeldungHaken(Instanz instanz) {
    instanz.moodle.neuanmeldungAbgelehnt = (benutzer, passwort, instanzadresse) async {
      final p = instanz.dienst.profil;
      final r = await passwortZustand.passwortVerwerfen(
        instanz: instanz,
        profil: p,
        adresse: p.adresse,
        benutzer: benutzer,
        passwort: passwort,
        instanzadresse: instanzadresse,
      );
      if (r.fehler != null) aufNeuanmeldungWarnung(instanz, r.fehler!);
    };
  }
}

// Positivliste, Bereich Voraussetzungen (E3): nur für den Aufrufer von
// `voraussetzungen_setzen`.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> voraussetzungenRegeln = List.unmodifiable([
  // ---- Voraussetzungen (#566): an jeder Aktivität, nur für
  // voraussetzungen_setzen. Nur eine bestehende Aktivität (update, kein add)
  // mit dem Feld der Voraussetzungen; dass alle übrigen Werte die des
  // frischen Formulars sind, prüft das Werkzeug vor und nach dem Speichern.
  Erlaubt(
    'POST',
    r'^/course/modedit\.php$',
    'Voraussetzungen einer bestehenden Aktivität speichern',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final modul = wertIn(f, 'modulename') ?? '';
      return RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(modul) &&
          wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
          istZahl(wertIn(f, 'course')) &&
          istNummer(wertIn(f, 'update')) &&
          const {null, '', '0'}.contains(wertIn(f, 'add')) &&
          wertIn(f, 'availabilityconditionsjson') != null;
    },
    nurVoraussetzungen: true,
  ),
]);

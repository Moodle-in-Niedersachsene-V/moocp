// Safe Exam Browser (#567, quizaccess_seb): Moodle speichert Werte, die zum
// gewählten Modus nicht passen, ohne sie zu verwenden (bei „Nein" löscht es
// alles). Die Rückleseprobe meldete dann Erfolg für etwas ohne Wirkung; darum
// weist die App solche Werte vor dem Speichern ab. Die Regeln sind die
// hideIf-Regeln des Testformulars (settings_provider::get_quiz_hideifs).
import 'moodle_antwort.dart';

const _modusFeld = 'seb_requiresafeexambrowser';
const _konfigurationsdatei = 'filemanager_sebconfigfile';
const _modusText = {'1': 'manuell', '2': 'Vorlage', '3': 'Konfigurationsdatei', '4': 'Client-Konfiguration'};

/// Feld -> (Modi, in denen Moodle es verwendet; Schalter, der dafür an sein muss).
const _regeln = <String, (Set<String>, String?)>{
  'seb_templateid': ({'2'}, null),
  _konfigurationsdatei: ({'3'}, null),
  'seb_showsebdownloadlink': ({'1', '2', '3', '4'}, null),
  'seb_allowedbrowserexamkeys': ({'3', '4'}, null),
  'seb_allowuserquitseb': ({'1', '2'}, null),
  'seb_quitpassword': ({'1', '2'}, 'seb_allowuserquitseb'),
  'seb_linkquitseb': ({'1'}, null),
  'seb_userconfirmquit': ({'1'}, null),
  'seb_allowreloadinexam': ({'1'}, null),
  'seb_showsebtaskbar': ({'1'}, null),
  'seb_showreloadbutton': ({'1'}, 'seb_showsebtaskbar'),
  'seb_showtime': ({'1'}, 'seb_showsebtaskbar'),
  'seb_showkeyboardlayout': ({'1'}, 'seb_showsebtaskbar'),
  'seb_showwificontrol': ({'1'}, 'seb_showsebtaskbar'),
  'seb_enableaudiocontrol': ({'1'}, null),
  'seb_muteonstartup': ({'1'}, 'seb_enableaudiocontrol'),
  'seb_allowcapturecamera': ({'1'}, null),
  'seb_allowcapturemicrophone': ({'1'}, null),
  'seb_allowspellchecking': ({'1'}, null),
  'seb_activateurlfiltering': ({'1'}, null),
  'seb_filterembeddedcontent': ({'1'}, 'seb_activateurlfiltering'),
  'seb_expressionsallowed': ({'1'}, 'seb_activateurlfiltering'),
  'seb_regexallowed': ({'1'}, 'seb_activateurlfiltering'),
  'seb_expressionsblocked': ({'1'}, 'seb_activateurlfiltering'),
  'seb_regexblocked': ({'1'}, 'seb_activateurlfiltering'),
};

/// Prüft die [gesetzt]en Felder (Einstellungen oder Dateibereiche) gegen die
/// Werte, mit denen das Formular [f] gespeichert würde.
void sebPruefen(Felder f, Iterable<String> gesetzt) {
  for (final feld in gesetzt) {
    final regel = _regeln[feld];
    if (regel == null) continue;
    final (modi, schalter) = regel;
    final modus = wertIn(f, _modusFeld);
    if (modus == null) throw MoodleFehler(sebFehltText(feld));
    if (!modi.contains(modus)) {
      throw MoodleFehler('$feld wirkt nur, wenn $_modusFeld ${modi.map((m) => '$m (${_modusText[m]})').join(' oder ')} '
          'ist, nicht $modus. Nichts gespeichert; $_modusFeld im selben Aufruf setzen oder das Feld weglassen.');
    }
    if (schalter != null && wertIn(f, schalter) == '0') {
      throw MoodleFehler('$feld wirkt nur, wenn $schalter an (1) ist. Nichts gespeichert.');
    }
  }
}

/// Ob Moodle beim Speichern die hochgeladene Konfigurationsdatei löscht: Der
/// Modus wechselt von 3 weg, und im Dateibereich liegt eine.
bool sebDateiEntfaellt(Felder vorher, Felder nachher, Map<String, Map<String, Object?>> bereiche) =>
    wertIn(vorher, _modusFeld) == '3' &&
    wertIn(nachher, _modusFeld) != '3' &&
    ((bereiche[_konfigurationsdatei]?['list'] as List?)?.isNotEmpty ?? false);

/// Meldung für ein SEB-Feld, das im Formular keine Eingabe hat.
String sebFehltText(String feld) => 'Einstellung „$feld" lässt sich in diesem Formular nicht setzen. Die Felder des '
    'Safe Exam Browsers sind gesperrt, sobald der Test Versuche hat; sie fehlen auch, wenn die Instanz ihn nicht '
    'anbietet oder dem Konto das Recht für das Feld fehlt.';

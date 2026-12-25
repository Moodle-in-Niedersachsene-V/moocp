import 'package:html/parser.dart' as html_parser;
import '../../freigabe.dart';
import '../formular.dart';
import '../instanzadresse.dart';
import '../moodle_zugang.dart';
import '../wiederherstellung_regeln.dart';
import '../formular_transport.dart';

/// Bau der Antwort auf den Wiederherstellungsstart, nur als Aufbau: Status,
/// Ziel der Umleitung (Pfad ohne Query), Seitenkennung, Art der Meldungen und
/// Feldnamen. Nie Texte oder Werte (E11). Zeigt, ob Moodle die Wiederherstellung
/// asynchron geplant, im Aufruf selbst ausgeführt oder abgelehnt hat.
String startDiagnose(Antwort r) {
  final doc = html_parser.parse(r.text);
  final koerper = doc.body;
  final kennung = koerper?.attributes['id'] ?? 'ohne';
  final meldungen = {
    for (final e in doc.querySelectorAll('.alert, .notifyproblem, .notifysuccess'))
      e.classes.where((c) => c.startsWith('alert-') || c.startsWith('notify')).join('+'),
  }.where((c) => c.isNotEmpty).toList()
    ..sort();
  final felder = {
    for (final f in doc.querySelectorAll('form'))
      for (final e in formularFelder(f)) e.key,
  }.where((k) => !k.startsWith('sesskey')).take(15).toList();
  final umleitung = r.ort == null ? 'keine' : Uri.parse(r.ort!).path;
  return 'HTTP ${r.status}, Umleitung $umleitung, Seite $kennung, '
      'Meldungen ${meldungen.isEmpty ? 'keine' : meldungen.join(',')}, '
      'Fortschrittsbalken ${doc.querySelectorAll('.progress, progress').length}, '
      'Felder ${felder.isEmpty ? 'keine' : felder.join(',')}';
}

/// Bietet Moodle den Weg für den aktuellen Kurs nicht an, aber den für einen bestehenden Kurs,
/// führt dieser mit derselben Kurs-ID zum selben Ergebnis. Gemessen: Ein Konto, das Aktivitäten,
/// aber keine ganzen Kurse wiederherstellen darf, sieht den Abschnitt „in diesen Kurs" nicht.
/// Die App wechselt den Weg nicht selbst -- er ist eine ausdrückliche Wahl --, sie nennt ihn.
String? whErsatzweg(Zielweg gewollt, Set<String> angeboten) {
  final ersatz = switch (gewollt) {
    Zielweg.aktuellerKursVerschmelzen => Zielweg.anderKursVerschmelzen,
    Zielweg.aktuellerKursErsetzen => Zielweg.anderKursErsetzen,
    _ => null,
  };
  if (ersatz == null || !angeboten.contains('${ersatz.moodle}')) return null;
  return 'Dieses Konto darf nicht in „diesen Kurs" wiederherstellen, wohl aber in einen bestehenden Kurs: '
      '„${ersatz.nennung}" mit derselben Kurs-ID wirkt gleich. Nach Rückfrage mit diesem Weg erneut aufrufen.';
}

/// Aufbau aller Formulare einer Seite: Adresse (ohne Query) und Namen der Eingabefelder, beim
/// Feld `target` mit Typ und Wert (ein Zielweg ist eine Zahl). Sonst keine Werte (E11). Zeigt,
/// warum ein Zielweg nicht erkannt wurde.
String formularAufbau(Antwort r) {
  final doc = html_parser.parse(r.text);
  final teile = <String>[];
  for (final f in doc.querySelectorAll('form')) {
    final aktion = Uri.tryParse(f.attributes['action'] ?? '')?.path ?? '?';
    final namen = <String>{
      for (final e in f.querySelectorAll('input, select'))
        if ((e.attributes['name'] ?? '').isNotEmpty && e.attributes['name'] != 'sesskey')
          e.attributes['name'] == 'target'
              ? 'target(${e.attributes['type'] ?? '?'}=${RegExp(r'^\d+$').hasMatch(e.attributes['value'] ?? '') ? e.attributes['value'] : '?'})'
              : e.attributes['name']!,
    }.take(20);
    teile.add('Formular „${aktion.isEmpty ? '(leer)' : aktion}": ${namen.join(',')}');
  }
  return teile.isEmpty ? 'keine Formulare' : teile.join('; ');
}

/// Rohwerte der Fortschrittsabfrage als Zahlen und Formangaben, ohne Texte (E11):
/// zeigt, ob Moodle den Vorgang unter dieser Kennung führt und mit welchem Status.
String fortschrittDiagnose(Object? antwort, String backupid) {
  final form = antwort is List ? 'Liste(${antwort.length})' : antwort.runtimeType.toString();
  Map? eintrag;
  for (final x in antwort is List ? antwort : [antwort]) {
    if (x is Map && '${x['backupid']}' == backupid) eintrag = x;
  }
  if (eintrag == null) return 'Antwort $form, kein Eintrag zu dieser Kennung';
  String zahl(Object? v) => v is num ? '$v' : (v == null ? '-' : v.runtimeType.toString());
  return 'Antwort $form, status ${zahl(eintrag['status'])}, '
      'progress ${zahl(eintrag['progress'])}, '
      'Felder ${(eintrag.keys.map((k) => '$k').toList()..sort()).join(',')}';
}

/// Setzt Kursname und Kurzname des neuen Kurses im Schema. Die Feldnamen sind
/// gemessen nur als Präfix (`setting_course_course_fullname…`); fehlen sie, bricht
/// das ab. Gibt zurück, ob die Sichtbarkeit auf verborgen gesetzt wurde.
bool whNeuerKursFelder(Felder f, String name, String kurzname) {
  final schluessel = {for (final e in f) e.key};
  final voll = schluessel.where((k) => k.startsWith('setting_course_course_fullname')).toList();
  final kurz = schluessel.where((k) => k.startsWith('setting_course_course_shortname')).toList();
  if (voll.isEmpty || kurz.isEmpty) {
    throw MoodleFehler('Das Schema nennt keine Felder für Kursname und Kurzname (UNGEMESSEN). Nichts weiter gestartet.');
  }
  for (final k in voll) {
    setze(f, k, name);
  }
  for (final k in kurz) {
    setze(f, k, kurzname);
  }
  final sichtbar = schluessel.where((k) => k.startsWith('setting_course_course_visible')).toList();
  for (final k in sichtbar) {
    setze(f, k, '0');
  }
  return sichtbar.isNotEmpty;
}

/// Das Formular des Wiederherstellungsassistenten: Er hat auf manchen Seiten
/// kein `form.mform`; dann ist es das Formular mit Ziel /backup/restore.php
/// (gemessen auf der Seite „Sicherungsdetails").
({String aktion, Felder felder, Seitenangaben seite}) restoreSeite(Antwort r) {
  final form = restoreFormulare(r).firstOrNull;
  if (form == null) {
    final doc = html_parser.parse(r.text);
    final haupt = hauptformular(doc);
    if (haupt == null) throw MoodleFehler('Moodle liefert kein Formular des Wiederherstellungsassistenten.');
    return (aktion: r.pfad.split('?').first, felder: formularFelder(haupt), seite: Seitenangaben.aus(r.text));
  }
  return (aktion: form.aktion, felder: form.felder, seite: Seitenangaben.aus(r.text));
}

/// Alle Formulare des Assistenten auf einer Seite (Ziel /backup/restore.php), mit
/// Aktion, Feldern und den Zielwegen (`target`), die das Formular anbietet. Die Aktion
/// ist ein Moodle-Pfad (ohne Host und Basispfad), wie die Positivliste ihn prüft.
///
/// Die Zielwege stehen nicht immer als gesetzter Wert in den Feldern: Für den aktuellen
/// Kurs bietet Moodle „einfügen" und „ersetzen" in einem Formular als Optionsfelder ohne
/// Vorwahl an (gemessen mit einem Lehrkraftkonto); ein nicht gewähltes Optionsfeld fehlt
/// in den Feldern. Darum zählen hier alle `input[name=target]` mit ihrem Wert.
List<({String aktion, Felder felder, Set<String> ziele})> restoreFormulare(Antwort r) {
  final doc = html_parser.parse(r.text);
  return [
    for (final form in doc.querySelectorAll('form'))
      if ((form.attributes['action'] ?? '').contains('/backup/restore.php'))
        (
          // Der Filter oben lässt nur Formulare mit action durch.
          aktion: aktionsPfad(r, form.attributes['action']!),
          felder: formularFelder(form),
          ziele: {
            for (final e in form.querySelectorAll('input'))
              if (e.attributes['name'] == 'target' && (e.attributes['value'] ?? '').isNotEmpty)
                e.attributes['value']!,
          },
        ),
  ];
}

/// Die Einstellungen „Aktuelle Rollen und Einschreibungen behalten" und
/// „Aktuelle Gruppen und Gruppierungen behalten" des Assistenten. Moodle bietet sie
/// nur an, wenn der Kurs vor der Wiederherstellung geleert wird (Ersetzen). Ohne sie
/// würde das Leeren Einschreibungen, Rollen und Gruppen mitlöschen, deshalb setzt die
/// App sie beim Ersetzen immer und bricht ab, wo sie fehlen.
///
/// UNGEMESSEN: die Namen. Moodle nennt Einstellungen des Wurzelschritts
/// `setting_root_<Name>`; gesucht wird nach dem Namensteil, damit eine andere
/// Vorsilbe nicht stumm zum Abbruch führt. Gefunden wird nach dem Namen im Quelltext
/// der Seite, nicht in den Feldern: Ein nicht angekreuztes Kontrollkästchen steht
/// nicht in den Feldern, ist aber angeboten. Ist eines der gleichnamigen Felder
/// gesperrt (`disabled`, etwa weil die Verwaltung die Einstellung festlegt), gilt
/// die Einstellung als nicht angeboten: Moodle würde den Wert nicht annehmen.
({String? rollen, String? gruppen}) behaltenFelder(Antwort r) {
  String? finde(RegExp muster) {
    for (final form in html_parser.parse(r.text).querySelectorAll('form')) {
      if (!(form.attributes['action'] ?? '').contains('/backup/restore.php')) continue;
      final felder = [
        for (final e in form.querySelectorAll('input'))
          if (muster.hasMatch(e.attributes['name'] ?? '')) e,
      ];
      if (felder.isNotEmpty && !felder.any((e) => e.attributes.containsKey('disabled'))) {
        return felder.first.attributes['name'];
      }
    }
    return null;
  }

  return (
    rollen: finde(RegExp(r'^setting_[a-z]+_keep_roles_and_enrolments$')),
    gruppen: finde(RegExp(r'^setting_[a-z]+_keep_groups_and_groupings$')),
  );
}

/// Die Liste der Aktivitäten, die ein löschender Weg entfernt, für die Freigabe:
/// Zuerst, hervorgehoben, was genauer hinsehen verlangt (kann Daten von Lernenden
/// enthalten, oder moocp zeigt den Inhalt nicht), darunter der Rest. Jede Zeile
/// ist ein Link zur Aktivität in Moodle. Nur Name, Art und Nummer, nichts
/// Personenbezogenes (A1).
List<FreigabeLinkGruppe> loeschGruppenBauen(Instanzadresse instanz, List<LoeschAktivitaet> liste, int kurs) {
  final auffaellig = <FreigabeLink>[];
  final uebrige = <FreigabeLink>[];
  for (final a in liste) {
    final h = loeschHinweis(a.modul);
    final zeile = FreigabeLink(
      '„${a.name}" (${typName(a.modul)})',
      aktivitaetsAdresse(instanz, a, kurs),
      warnung: h.auffaellig ? h.text : null,
    );
    (h.auffaellig ? auffaellig : uebrige).add(zeile);
  }
  return [
    if (auffaellig.isNotEmpty)
      FreigabeLinkGruppe(
        'Zuerst ansehen (${auffaellig.length}): kann Daten von Lernenden enthalten oder wird von moocp nicht unterstützt',
        auffaellig,
        warnung: true,
      ),
    if (uebrige.isNotEmpty)
      FreigabeLinkGruppe('Weitere Aktivitäten, die gelöscht werden (${uebrige.length})', uebrige),
  ];
}

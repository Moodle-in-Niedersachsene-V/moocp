// Name and group mode of an activity moocp has no description for (E50):
// `aendern` uses Moodle's actions that change that one value and never saves
// the settings form of such an activity.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'artbeschreibung/arten.dart' show gemeinsam;
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'kurs_aendern.dart' show kursAktion;
import 'moodle_zugang.dart';
import 'positivliste/dienste.dart' show groupModeActions, renameService;
import 'profilfeld_werte.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'senden.dart';

const _offen = ['name', 'groupmode'];

class _NichtsZuAendern implements Exception {
  const _NichtsZuAendern();
}

typedef _Geplant = ({int kurs, List<Gesetzt> gesetzt, Map<String, String> soll, int? modus});

/// [quelle] is the folder `aktivitaet_lesen` wrote, [inhaltGeaendert] whether
/// its texts or files differ from the read state (or a plain re-save is asked).
Future<(String, bool)> nameUndGruppenmodusAendern(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String quelle,
  required Formularziel ziel,
  required String modul,
  required String arbeitsordner,
  required Map<String, Object?> einstellungen,
  required bool inhaltGeaendert,
}) async {
  final stand = p.join(quelle, '.stand');
  final gelesen = {
    for (final e in jsonDecode(File(p.join(stand, 'einstellungen.json')).readAsStringSync()) as List)
      '${(e as Map)['schluessel']}': e,
  };
  final art = typName(modul);
  final regel = '$art: moocp kennt diese Art nicht und ändert nur Name und Gruppenmodus (name, groupmode).';
  final inMoodle = 'In Moodle selbst: Bearbeitungsformular der Aktivität, '
      '${moodle.basis}/course/modedit.php?update=${ziel.id}';
  final fremd = einstellungen.keys.where((k) => !_offen.contains(k)).toList();
  if (inhaltGeaendert || fremd.isNotEmpty) {
    throw MoodleFehler([
      regel,
      if (inhaltGeaendert) 'Texte, Dateien und unverändertes Neuspeichern gehen hier nicht.',
      if (fremd.isNotEmpty) 'Nicht geändert: ${fremd.map((k) => '„${gelesen[k]?['label'] ?? k}" ($k)').join(', ')}.',
      if (fremd.contains('availabilityconditionsjson')) 'Voraussetzungen setzt voraussetzungen_setzen.',
      'Nichts gespeichert.',
      inMoodle,
    ].join(' '));
  }
  final soll = {...einstellungen};
  if (soll.containsKey('name')) {
    final name = soll['name'];
    if (name is! String || name.trim().isEmpty) {
      throw MoodleFehler('Der Name darf nicht leer sein. Nichts gespeichert.');
    }
    soll['name'] = name.trim();
  }
  if (soll.isEmpty) return ('Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.', true);

  Future<_Geplant> lesen() async {
    final f = await formularHolen(moodle, ziel.adresse);
    final kurs = f.kurs;
    if (f.modul != modul || kurs == null) {
      throw MoodleFehler('Die Aktivitätsart wurde in Moodle seit dem Lesen geändert. Nichts geändert; neu lesen.');
    }
    // Name check and check of the read state, right before the question and
    // again before sending (A3).
    final jetzt = {for (final e in einstellungenLesen(f.form)) e.schluessel: e.wert};
    for (final k in _offen) {
      if (jetzt[k] != gelesen[k]?['wert']) {
        throw MoodleFehler('${k == 'name' ? 'Der Name' : 'Der Gruppenmodus'} wurde in Moodle seit dem Lesen geändert. '
            'Nichts geändert; neu lesen und auf dem neuen Stand aufbauen.');
      }
    }
    if (soll.containsKey('groupmode')) {
      // Moodle's action checks neither, so the form has to say it.
      final wahl = f.form.querySelector('select[name="groupmode"]');
      if (wahl == null || wahl.attributes.containsKey('disabled')) {
        throw MoodleFehler(f.form.querySelector('#fitem_id_groupmode') == null
            ? '$art: Diese Aktivität hat keine Gruppen, also keinen Gruppenmodus. Nichts gespeichert.'
            : '$art: Der Gruppenmodus ist vom Kurs vorgegeben (Kurseinstellungen, Gruppen: erzwungen). Nichts gespeichert.');
      }
      if ((await kursLesen(moodle, kurs)).nachCmid[ziel.id]?.gruppenmodus == null) {
        throw MoodleFehler('$art: Diese Moodle-Version (vor 4.3) kann den Gruppenmodus nicht einzeln ändern. '
            'Nichts gespeichert. $inMoodle');
      }
    }
    final felder = [...f.felder];
    final gesetzt = [
      for (final g in einstellungenSetzen(f.form, felder, soll))
        if (g.vorher != g.nachher) g,
    ];
    if (gesetzt.isEmpty) throw const _NichtsZuAendern();
    return (
      kurs: kurs,
      gesetzt: gesetzt,
      soll: {for (final k in _offen) if (jetzt[k] != null) k: jetzt[k]!, for (final g in gesetzt) g.schluessel: g.nachher},
      modus: int.tryParse(felder.where((e) => e.key == 'groupmode').lastOrNull?.value ?? ''),
    );
  }

  String kopf(int kurs) => '$art „${gelesen['name']?['wert']}" (${ziel.bezeichnung}, Kurs $kurs)';

  try {
    final ergebnis = await schreibvorgang<_Geplant>(
      moodle,
      freigaben,
      Schreibauftrag(
        ziel: ziel,
        name: const OhneNamenspruefung('lesen() vergleicht den Namen mit dem gelesenen Stand'),
        ordnerSperrpfad: ordnerSchluessel(ziel, arbeitsordner),
        fertigePruefsummen: true,
        lesen: lesen,
        // The same form as for every read folder, so aendern_status can tell.
        stand: (_) => schreibStand(stand),
        zielstand: (s) => {
          ...schreibStand(stand),
          for (final g in s.gesetzt) 'einstellung:${g.schluessel}': schreibPruefsumme(ohneMarken(g.auswahlwert ?? g.nachher)),
        },
        anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [s.kurs]),
          titel: 'Änderung speichern?',
          punkte: [
            '$art „${gelesen['name']?['wert']}" (${ziel.bezeichnung}, ${await kursBezeichnung(moodle, s.kurs)})',
            for (final g in s.gesetzt) 'Einstellung ${g.freigabe}',
            if (s.gesetzt.any((g) => g.schluessel == 'groupmode')) gemeinsam['groupmode']!.folge!,
            'Alles andere bleibt, wie es ist.',
          ],
          vergleich: const [],
          ab: await fuellenAb(moodle, s.kurs, [ziel.id]),
        ),
        aktionen: (s) => [
          for (final g in s.gesetzt)
            Schreibaktion(
              '${kopf(s.kurs)}: ${g.label}',
              () async => () async {
                if (g.schluessel == 'name') {
                  await dienstSchreiben(moodle, renameService,
                      {'component': 'core_course', 'itemtype': 'activityname', 'itemid': ziel.id, 'value': g.nachher});
                } else {
                  await kursAktion(moodle, s.kurs, groupModeActions[s.modus!], [ziel.id]);
                }
              },
            ),
        ],
        pruefen: (s) async {
          final g = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
          final ist = {for (final e in g.einstellungen) e.schluessel: e.wert};
          return Rueckprobe(abweichungen: [
            for (final e in s.soll.entries)
              if (ist[e.key] != e.value) e.key == 'name' ? 'Name' : 'Gruppenmodus',
          ]);
        },
        meldung: (s, wieGeplant) => '${wieGeplant ? 'Gespeichert' : 'Gesendet'}: ${kopf(s.kurs)}. '
            'Einstellungen: ${s.gesetzt.join('; ')}.',
      ),
    );
    return (ergebnis.text, ergebnis.verified);
  } on _NichtsZuAendern {
    return ('Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.', true);
  }
}

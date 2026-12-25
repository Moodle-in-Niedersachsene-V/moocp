// kategorie_aendern (E9, E20, E37): eine Fragenkategorie umbenennen oder mit
// ihren Unterkategorien und Fragen unter eine andere Kategorie verschieben,
// im selben Kurs, auch in eine andere Fragensammlung. Nichts wird gelöscht.
//
// Zwei Wege, wie ihn der Browser geht (E2):
//  - Umbenennen über das dynamische Bearbeitungsformular der Kategorie. Die
//    App schickt das Formular so zurück, wie sie es geladen hat, nur mit dem
//    neuen Namen: Beschreibung (roh, `info[text]`), Sachnummer und Eltern
//    bleiben, wie Moodle sie lieferte. Moodle schickt die Beschreibung beim
//    Speichern durch format_text und speichert das Ergebnis; ob sich dadurch
//    etwas ändert, zeigt das Zurücklesen (nicht gemessen, Befund wird genannt).
//  - Verschieben über den Dienst qbank_managecategories_move_category, den die
//    Verwaltungsoberfläche per Ziehen und Ablegen aufruft: Name, Beschreibung
//    und Sachnummer bleiben dabei unverändert. Wer beides verlangt, verschiebt
//    zuerst und benennt danach um (zwei Rücklesungen).
//
// Moodle schützt nicht vor Zyklen, nicht vor gleichen Namen unter einem
// Elternteil und ignoriert den Elternwechsel still, wenn die Kategorie das
// einzige Kind der obersten Kategorie ist; die App prüft das vorher und liest
// danach zurück. Nicht aus dem Quelltext von Moodle 5.1 belegt (questionlib.php
// liegt nicht vor) und am Testkurs zu messen, hier mit "nicht gemessen" markiert:
//  - dass die Top-Kategorie einer Sammlung als zusätzliche Option im Exportformular
//    steht (`select[name=category]`, Eintrag, der im Importformular fehlt);
//    sonst ist "oberste Ebene" nicht zu ermitteln und das Werkzeug bricht ab;
//  - dass `question_move_category_to_context` Dateien der Fragen und alle
//    Unterkategorien mitnimmt, dass Zufallsplätze von Tests, die aus einer
//    Unterkategorie ziehen, mitziehen und dass Quiz-Verweise (feste Fragen)
//    halten: die Antwort nennt das "nicht geprüft";
//  - dass Moodle bei einem Wechsel der Sammlung die Sachnummern der
//    Unterkategorien im Zielkontext prüft: die App prüft sie vorab selbst
//    (nur lesbar über das Formular jeder Kategorie).

import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

import '../freigabe.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart' show FormularAbgelehnt;
import 'fragen.dart';
import 'kurs.dart';
import 'mbz_archiv.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'senden.dart';
import 'sicherung.dart';

const _formMarke = '_qf__qbank_managecategories_form_question_category_edit_form';

/// Die Kategorie samt ihrem Teilbaum, wie ihn die Liste der Sammlung zeigt.
class _Baum {
  _Baum(this.alle, this.index);
  final List<Kategorie> alle;
  final int index;
  Kategorie get wurzel => alle[index];

  /// Die Wurzel und alles darunter (Einträge der Liste mit größerer Tiefe).
  List<Kategorie> get teil {
    final aus = [wurzel];
    for (var i = index + 1; i < alle.length && alle[i].tiefe > wurzel.tiefe; i++) {
      aus.add(alle[i]);
    }
    return aus;
  }

  /// Der Elternteil in der Liste; null: die oberste Ebene (Top-Kategorie).
  Kategorie? get eltern {
    for (var i = index - 1; i >= 0; i--) {
      if (alle[i].tiefe == wurzel.tiefe - 1) return alle[i];
    }
    return null;
  }

  /// Namen der Kinder des Elternteils [eltern] (null: der obersten Ebene).
  static List<Kategorie> kinder(List<Kategorie> alle, Kategorie? eltern) {
    final aus = <Kategorie>[];
    var i = eltern == null ? 0 : alle.indexWhere((k) => k.id == eltern.id) + 1;
    final tiefe = eltern == null ? 0 : eltern.tiefe + 1;
    for (; i < alle.length; i++) {
      if (eltern != null && alle[i].tiefe <= eltern.tiefe) break;
      if (alle[i].tiefe == tiefe) aus.add(alle[i]);
    }
    return aus;
  }
}

String _pfad(List<Kategorie> alle, Kategorie? k, String bank) {
  if (k == null) return 'oberste Ebene von „$bank"';
  final namen = <String>[k.name];
  var tiefe = k.tiefe;
  for (var i = alle.indexWhere((x) => x.id == k.id) - 1; i >= 0 && tiefe > 0; i--) {
    if (alle[i].tiefe == tiefe - 1) {
      namen.insert(0, alle[i].name);
      tiefe--;
    }
  }
  return '„$bank" › ${namen.join(' › ')}';
}

/// Das Bearbeitungsformular einer Kategorie, wie Moodle es liefert.
Future<Felder> _formular(MoodleZugang moodle, int sammlung, Kategorie k) async {
  final r = await moodle.dienst('core_form_dynamic_form', {
    'form': kategorieFormular,
    'formdata': 'cmid=$sammlung&contextid=${k.kontext}&courseid=0&categoryid=${k.id}&actiontype=edit',
  });
  final html = (r is Map ? r['html'] : null) as String? ?? '';
  if (html.isEmpty) throw MoodleFehler('Das Formular der Kategorie „${k.name}" (id ${k.id}) ließ sich nicht laden.');
  final d = html_parser.parse(html);
  return formularFelder(d.querySelector('form') ?? d.body!);
}

String? _feld(Felder f, String name) => f.where((e) => e.key == name).map((e) => e.value).lastOrNull;

/// Die oberste Kategorie einer Sammlung, ohne Namen zu raten: Das Exportformular
/// bietet sie (mit `top: true`) zusätzlich an, das Importformular nicht.
/// Nicht gemessen: ob Moodle 5.1 das so tut; sonst Abbruch.
Future<String> _topWert(MoodleZugang moodle, int sammlung, List<Kategorie> kats) async {
  final r = await moodle.lesen('/question/bank/exportquestions/export.php?cmid=$sammlung');
  final sel = html_parser.parse(r.text).querySelector('select[name="category"]');
  final bekannt = {for (final k in kats) k.wert};
  final mehr = [
    for (final o in sel?.querySelectorAll('option') ?? const [])
      if (o.attributes['value'] != null && !bekannt.contains(o.attributes['value'])) o.attributes['value']!
  ];
  if (mehr.length != 1) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Die oberste Ebene der Sammlung $sammlung ist nicht zu ermitteln '
        '(das Exportformular nennt sie nicht eindeutig). Eine Kategorie der Sammlung als Ziel nennen, oder in Moodle '
        'verschieben.');
  }
  return mehr.single;
}

/// Alles, was vor der Freigabe und noch einmal danach feststehen muss.
class _Plan {
  _Plan({
    required this.baum,
    required this.neuerName,
    required this.verschieben,
    required this.sammlung,
    required this.zielSammlung,
    required this.zielKats,
    required this.zielEltern,
    required this.zielWert,
    required this.banken,
    required this.formular,
  });
  final _Baum baum;
  final String? neuerName;
  final bool verschieben;
  final int sammlung, zielSammlung;
  final List<Kategorie> zielKats;

  /// Der neue Elternteil; null: die oberste Ebene der Zielsammlung.
  final Kategorie? zielEltern;

  /// `<id>,<kontext>` des neuen Elternteils (bei der obersten Ebene der Top-Kategorie).
  final String zielWert;
  final List<Fragensammlung> banken;

  /// Das Formular der Kategorie, wie es vor dem Schreiben geladen wurde.
  final Felder formular;

  Kategorie get k => baum.wurzel;
  String get endName => neuerName ?? k.name;
  String bank(int cmid) => banken.firstWhere((b) => b.cmid == cmid).name;
}

/// Liest den aktuellen Stand aus Moodle, ohne fachliche Kollisionsprüfungen
/// vorwegzunehmen, damit [schreibvorgang] nach der Freigabe eine Änderung am
/// Baum sauber als geänderten Stand erkennt.
Future<_Plan> _lesen(
  MoodleZugang moodle, {
  required int kurs,
  required int sammlung,
  required int kategorie,
  required String? neuerName,
  required int zielSammlung,
  required String? zielEltern,
  required bool wirdVerschoben,
}) async {
  final banken = await fragensammlungenLesen(moodle, kurs);
  for (final (s, was) in [(sammlung, 'Die Sammlung'), (zielSammlung, 'Die Zielsammlung')]) {
    if (!banken.any((b) => b.cmid == s)) {
      throw MoodleFehler('Abgebrochen, nichts geändert: $was (cmid $s) gehört nicht zu Kurs $kurs. '
          'Verschoben wird nur innerhalb eines Kurses; die Sammlungen mit fragensammlungen nachsehen.');
    }
  }

  final kats = await kategorienLesen(moodle, sammlung);
  final i = kats.indexWhere((k) => k.id == kategorie);
  if (i < 0) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Kategorie $kategorie gibt es in Sammlung $sammlung nicht. Die oberste '
        'Kategorie einer Sammlung lässt sich weder umbenennen noch verschieben. Vorhanden:\n'
        '${kats.map((k) => '  ${k.id} „${k.name}" (${k.anzahl})').join('\n')}');
  }
  final baum = _Baum(kats, i);
  final k = baum.wurzel;
  if (k.kontext == null) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Der Kontext der Kategorie „${k.name}" ist nicht erkennbar.');
  }
  final umbenennen = neuerName != null && neuerName != k.name;

  var zielKats = kats;
  Kategorie? zielK;
  var zielWert = '';
  if (wirdVerschoben) {
    zielKats = zielSammlung == sammlung ? kats : await kategorienLesen(moodle, zielSammlung);
    final istEinzig = k.tiefe == 0 && kats.where((x) => x.tiefe == 0).length == 1;
    if (zielEltern == null || zielEltern.isEmpty) {
      if (!istEinzig) zielWert = await _topWert(moodle, zielSammlung, zielKats);
    } else {
      final treffer =
          zielKats.where((x) => x.wert == zielEltern || '${x.id}' == zielEltern || x.name == zielEltern).toList();
      if (treffer.length == 1) {
        zielK = treffer.single;
        zielWert = zielK.wert;
      }
    }
  }

  final formular = await _formular(moodle, sammlung, k);
  if (_feld(formular, 'name') == null) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Das Formular der Kategorie „${k.name}" hat kein Feld „name".');
  }

  return _Plan(
    baum: baum,
    neuerName: umbenennen ? neuerName : null,
    verschieben: wirdVerschoben,
    sammlung: sammlung,
    zielSammlung: zielSammlung,
    zielKats: zielKats,
    zielEltern: zielK,
    zielWert: zielWert,
    banken: banken,
    formular: formular,
  );
}

/// Kollisionsprüfungen vor der Freigabe und vor dem ersten Senden.
Future<void> _vorabPruefen(MoodleZugang moodle, _Plan p, {required String? zielEltern}) async {
  final k = p.k;
  final umbenennen = p.neuerName != null;
  if (!umbenennen && !p.verschieben) {
    throw MoodleFehler('Nichts zu ändern: Weder ein neuer Name noch ein neuer Elternteil genannt (oder der Name ist schon so).');
  }

  // Namen unter dem jetzigen Elternteil (Umbenennen ohne Verschieben).
  if (umbenennen && !p.verschieben) {
    final geschwister = _Baum.kinder(p.baum.alle, p.baum.eltern).where((x) => x.id != k.id);
    if (geschwister.any((x) => x.name == p.endName)) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Unter „${p.baum.eltern?.name ?? 'der obersten Ebene'}" gibt es schon eine '
          'Kategorie „${p.endName}".');
    }
  }

  if (p.verschieben) {
    if (k.tiefe == 0 && p.baum.alle.where((x) => x.tiefe == 0).length == 1) {
      throw MoodleFehler('Abgebrochen, nichts geändert: „${k.name}" ist die einzige Kategorie unter der obersten Ebene der '
          'Sammlung und lässt sich nicht verschieben (Moodle ließe die Sammlung ohne Kategorie). Umbenennen geht.');
    }
    if (zielEltern != null && zielEltern.isNotEmpty && p.zielEltern == null) {
      kategorieWaehlen(p.zielKats, zielEltern);
    }
    final zielK = p.zielEltern;
    if (zielK != null && p.zielSammlung == p.sammlung && p.baum.teil.any((x) => x.id == zielK.id)) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Eine Kategorie lässt sich nicht in sich selbst oder in eine ihrer '
          'Unterkategorien verschieben („${zielK.name}" liegt darin).');
    }
    final schon = p.zielSammlung == p.sammlung && (zielK == null ? k.tiefe == 0 : p.baum.eltern?.id == zielK.id);
    if (schon) {
      throw MoodleFehler('Abgebrochen, nichts geändert: „${k.name}" steht schon unter '
          '„${zielK?.name ?? 'der obersten Ebene'}". Soll nur der Name wechseln, ohne Ziel aufrufen.');
    }
    if (_Baum.kinder(p.zielKats, zielK).any((x) => x.name == p.endName)) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Unter „${zielK?.name ?? 'der obersten Ebene'}" gibt es schon eine '
          'Kategorie „${p.endName}". Moodle erlaubt das, aber die Kategorien wären nicht mehr zu unterscheiden; einen anderen Namen wählen.');
    }
    // Sachnummern sind je Fragensammlung (Kontext) eindeutig. Beim Wechsel der Sammlung prüft Moodle das für die
    // Kategorie selbst, für ihre Unterkategorien nicht (nicht gemessen): Die App liest sie vorab und vergleicht.
    if (p.zielSammlung != p.sammlung) {
      final meine = <String, String>{};
      for (final x in p.baum.teil) {
        final n = x.id == k.id ? _feld(p.formular, 'idnumber') : _feld(await _formular(moodle, p.sammlung, x), 'idnumber');
        if (n != null && n.isNotEmpty) meine[n] = x.name;
      }
      if (meine.isNotEmpty) {
        for (final x in p.zielKats) {
          final n = _feld(await _formular(moodle, p.zielSammlung, x), 'idnumber');
          if (n != null && meine.containsKey(n)) {
            throw MoodleFehler('Abgebrochen, nichts geändert: Die Sachnummer „$n" von „${meine[n]}" ist in der Zielsammlung '
                'schon an „${x.name}" vergeben. Eine der beiden Kategorien in Moodle umnummerieren.');
          }
        }
      }
    }
  }
}

List<String> _nichtGeprueft(_Plan p, List<String> ausFormular) => [
      ...ausFormular,
      'Zufallsplätze und feste Fragen in Tests',
      if (p.verschieben && p.zielSammlung != p.sammlung)
        'Dateien der Fragen (Bilder in Fragetexten) nach dem Wechsel der Sammlung',
      'die Reihenfolge unter den Geschwistern',
    ];

/// Liest zurück, wo die Kategorie jetzt steht. [sammlung]: wo sie stehen soll;
/// [name]: wie sie heißen soll; [eltern]: unter wem (null: oberste Ebene).
/// Wirft, wenn sich die Kategorieliste nicht lesen lässt ([Schreibauftrag.pruefen]).
Future<Rueckprobe> _zuruecklesen(
  MoodleZugang moodle,
  _Plan p, {
  required int sammlung,
  required String name,
  required Kategorie? eltern,
  required String elternWert,
}) async {
  final abweichungen = <String>[], nicht = <String>[];
  final kats = await kategorienLesen(moodle, sammlung);
  final i = kats.indexWhere((x) => x.id == p.k.id);
  if (i < 0) {
    return Rueckprobe(
      abweichungen: ['Die Kategorie steht nicht (mehr) in Sammlung $sammlung.'],
      nichtGeprueft: _nichtGeprueft(p, nicht),
    );
  }
  final jetzt = _Baum(kats, i);
  if (jetzt.wurzel.name != name) {
    abweichungen.add('Der Name ist „${jetzt.wurzel.name}", verlangt war „$name".');
  }
  if (eltern == null ? jetzt.wurzel.tiefe != 0 : jetzt.eltern?.id != eltern.id) {
    abweichungen.add('Sie steht unter „${jetzt.eltern?.name ?? 'der obersten Ebene'}", nicht dort, wo sie hin sollte.');
  }
  // Teilbaum: gleiche Unterkategorien in gleicher Anordnung und mit gleicher Fragenzahl.
  String form(List<Kategorie> t, int basis, String wurzelName) => [
        for (final (n, x) in t.indexed) '${x.tiefe - basis}|${n == 0 ? wurzelName : x.name}|${x.anzahl}'
      ].join('\n');
  if (form(jetzt.teil, jetzt.wurzel.tiefe, name) != form(p.baum.teil, p.k.tiefe, name)) {
    abweichungen.add('Die Unterkategorien oder ihre Fragenzahlen weichen ab (jetzt: '
        '${jetzt.teil.map((x) => '„${x.name}" (${x.anzahl})').join(', ')}).');
  }
  if (sammlung != p.sammlung) {
    final quelle = await kategorienLesen(moodle, p.sammlung);
    if (quelle.any((x) => p.baum.teil.any((t) => t.id == x.id))) {
      abweichungen.add('In der Quellsammlung steht noch mindestens eine der Kategorien.');
    }
  }
  // Das Formular: Eltern exakt, Beschreibung und Sachnummer unverändert.
  try {
    final f = await _formular(moodle, sammlung, jetzt.wurzel);
    if (_feld(f, 'name') != name) {
      abweichungen.add('Das Formular zeigt den Namen „${_feld(f, 'name')}".');
    }
    final eltern0 = _feld(f, 'parent');
    if (eltern0 == null) {
      nicht.add('der Elternteil im Formular (es zeigt ihn nicht)');
    } else if (eltern0.split(',').first != elternWert.split(',').first) {
      abweichungen.add('Das Formular zeigt einen anderen Elternteil ($eltern0).');
    }
    if ((_feld(f, 'idnumber') ?? '') != (_feld(p.formular, 'idnumber') ?? '')) {
      abweichungen.add('Die Sachnummer der Kategorie hat sich geändert.');
    }
    if ((_feld(f, 'info[text]') ?? '') != (_feld(p.formular, 'info[text]') ?? '')) {
      abweichungen.add('Die Beschreibung der Kategorie hat sich geändert (Moodle bereitet sie beim Speichern auf).');
    }
  } on MoodleFehler catch (e) {
    nicht.add('Elternteil, Beschreibung und Sachnummer im Formular (${e.meldung})');
  }
  return Rueckprobe(abweichungen: abweichungen, nichtGeprueft: _nichtGeprueft(p, nicht));
}

Future<String> kategorieAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    required int sammlung,
    required int kategorie,
    required String name,
    String? neuerName,
    int? zielSammlung,
    String? zielEltern}) async {
  final wirdVerschoben = zielSammlung != null || (zielEltern != null && zielEltern.isNotEmpty);
  if (neuerName != null && neuerName.trim().isEmpty) throw MoodleFehler('Der neue Name ist leer.');
  final ziel = zielSammlung ?? sammlung;

  Object? verschiebeFehler;
  Object? umbenennFehler;
  var verschoben = false;
  var sendenBegonnen = false;

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Plan>(
      ziel: Formularziel.kategorie(sammlung, kategorie),
      name: NameGeprueft(genannt: name, inMoodle: (p) => p.k.name, was: 'Kategorie $kategorie'),
      lesen: () => _lesen(
        moodle,
        kurs: kurs,
        sammlung: sammlung,
        kategorie: kategorie,
        neuerName: neuerName,
        zielSammlung: ziel,
        zielEltern: zielEltern,
        wirdVerschoben: wirdVerschoben,
      ),
      stand: (p) => {
        'kategorie': '${p.k.id}|${p.baum.eltern?.id}|${p.zielEltern?.id ?? p.zielWert}',
        'kats': [for (final x in p.baum.alle) '${x.id}/${x.name}/${x.anzahl}/${x.tiefe}'].join('\n'),
        if (p.zielSammlung != p.sammlung)
          'zielKats': [for (final x in p.zielKats) '${x.id}/${x.name}/${x.anzahl}/${x.tiefe}'].join('\n'),
        'idnumber': _feld(p.formular, 'idnumber') ?? '',
        'info': _feld(p.formular, 'info[text]') ?? '',
      },
      zielstand: (p) => {
        'ort': '${p.zielEltern?.id ?? p.zielWert}|${p.endName}',
      },
      anfrage: (p) async {
        await _vorabPruefen(moodle, p, zielEltern: zielEltern);
        final k = p.k;
        final von = _pfad(p.baum.alle, p.baum.eltern, p.bank(sammlung));
        final nach = _pfad(p.zielKats, p.zielEltern, p.bank(p.zielSammlung));
        final teil = p.baum.teil.skip(1).toList();
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [sammlung, p.zielSammlung]),
          titel: p.verschieben
              ? (p.neuerName == null ? 'Kategorie verschieben?' : 'Kategorie verschieben und umbenennen?')
              : 'Kategorie umbenennen?',
          punkte: [
            'Kategorie „${k.name}" (id ${k.id}, ${k.anzahl} Fragen) in Sammlung „${p.bank(sammlung)}" (cmid $sammlung)',
            if (p.verschieben) 'Von: $von' else 'Lage: $von',
            if (p.verschieben) 'Nach: $nach',
            if (p.neuerName != null) 'Neuer Name: „${p.neuerName}" (bisher „${k.name}")',
            teil.isEmpty
                ? 'Keine Unterkategorien.'
                : 'Mit ihren Unterkategorien: ${teil.map((x) => '„${x.name}" (${x.anzahl} Fragen)').join(', ')}',
            'Nichts wird gelöscht; Fragen und Unterkategorien bleiben in der Kategorie.',
            if (p.verschieben && p.zielSammlung != sammlung)
              'Andere Fragensammlung: Die Kategorien und ihre Fragen gehören danach zu „${p.bank(p.zielSammlung)}".',
            if (p.verschieben)
              'Zieht ein Zufallsplatz eines Tests Fragen aus dieser Kategorie oder einer Unterkategorie, kann er sich ändern: '
                  'nicht geprüft.',
          ],
          vergleich: const [],
          knopf: p.verschieben ? 'Verschieben' : 'Umbenennen',
        );
      },
      aktionen: (p) {
        final k = p.k;
        final nach = _pfad(p.zielKats, p.zielEltern, p.bank(p.zielSammlung));
        return [
          if (p.verschieben)
            Schreibaktion('Kategorie „${k.name}" verschieben nach $nach', () async {
              await _vorabPruefen(moodle, p, zielEltern: zielEltern);
              await moodle.sesskey();
              return () async {
                sendenBegonnen = true;
                try {
                  await dienstSchreiben(moodle, 'qbank_managecategories_move_category', {
                    'pagecontextid': k.kontext,
                    'categoryid': k.id,
                    'targetparentid': int.parse(p.zielWert.split(',').first),
                    // Ganz oben unter dem neuen Elternteil; die Reihenfolge der Geschwister ist nicht Sache dieses Werkzeugs.
                    'precedingsiblingid': null,
                  });
                  verschoben = true;
                } catch (x) {
                  verschiebeFehler = x;
                  rethrow;
                }
              };
            }),
          if (p.neuerName != null)
            Schreibaktion('Kategorie „${k.name}" umbenennen in „${p.neuerName}"', () async {
              if (!p.verschieben) await _vorabPruefen(moodle, p, zielEltern: zielEltern);
              final bank = p.verschieben ? p.zielSammlung : sammlung;
              // Das Formular der Kategorie dort, wo sie jetzt steht; Beschreibung, Sachnummer und Eltern bleiben, wie geliefert.
              final felder = await _formular(moodle, bank, (await kategorienLesen(moodle, bank)).firstWhere((x) => x.id == k.id));
              setze(felder, 'name', p.neuerName!);
              setze(felder, _formMarke, '1');
              final daten =
                  felder.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&');
              return () async {
                sendenBegonnen = true;
                try {
                  final r = await dienstSchreiben(
                    moodle,
                    'core_form_dynamic_form',
                    {'form': kategorieFormular, 'formdata': daten},
                  );
                  // Nur das erneut gezeigte Formular belegt, dass nichts gespeichert ist.
                  if (r is Map && r['submitted'] == false) {
                    throw FormularAbgelehnt('Moodle hat das Formular nicht angenommen.');
                  }
                  if (r is! Map || r['submitted'] != true) {
                    throw MoodleFehler('Moodle hat das Speichern nicht bestätigt.');
                  }
                } catch (x) {
                  umbenennFehler = x;
                  rethrow;
                }
              };
            }),
        ];
      },
      pruefen: (p) async {
        if (!sendenBegonnen) {
          return Rueckprobe(nichtGeprueft: _nichtGeprueft(p, const []));
        }
        // Wurde schon die erste Aktion eindeutig abgelehnt oder vor dem Senden
        // weitergereicht (Sitzung/Schutzdienst), hat Moodle nichts geändert:
        // keine falschen Abweichungen gegen den Zielstand melden.
        final ersterFehler = p.verschieben ? verschiebeFehler : umbenennFehler;
        final ersteFolge = ersterFehler == null ? null : fehlerfolge(ersterFehler);
        final abgelehntOhneWirkung = (!p.verschieben || !verschoben) &&
            (ersteFolge == Fehlerfolge.verwerfen || ersteFolge == Fehlerfolge.weiterreichen);
        if (abgelehntOhneWirkung) {
          return Rueckprobe(nichtGeprueft: _nichtGeprueft(p, const []));
        }
        final elternVorher = _feld(p.formular, 'parent') ?? '';
        return _zuruecklesen(
          moodle,
          p,
          sammlung: p.verschieben ? p.zielSammlung : sammlung,
          name: p.endName,
          eltern: p.verschieben ? p.zielEltern : p.baum.eltern,
          elternWert: p.verschieben ? p.zielWert : elternVorher,
        );
      },
      meldung: (p, wieGeplant) {
        if (!sendenBegonnen) return 'Abgebrochen, nichts geändert: Kategorie „${p.k.name}" (id ${p.k.id}).';
        final letzterFehler = umbenennFehler ?? verschiebeFehler;
        final unklar = letzterFehler != null && fehlerfolge(letzterFehler) == Fehlerfolge.offenHalten;
        final von = _pfad(p.baum.alle, p.baum.eltern, p.bank(sammlung));
        final nach = _pfad(p.zielKats, p.zielEltern, p.bank(p.zielSammlung));
        final alt = p.verschieben ? ' (vorher: $von)' : '';
        if (wieGeplant && letzterFehler == null) {
          return 'Geändert: Kategorie „${p.endName}" (id ${p.k.id})${p.verschieben ? ' nach $nach' : ''}$alt.';
        }
        if (unklar) {
          return 'Ausgang unklar: Kategorie „${p.k.name}" (id ${p.k.id})${p.verschieben ? ' nach $nach' : ''}$alt.';
        }
        return 'Nicht wie freigegeben geändert: Kategorie „${p.endName}" (id ${p.k.id})${p.verschieben ? ' nach $nach' : ''}$alt.';
      },
    ),
  );
  return ergebnis.text;
}

// ---------------------------------------------------------------------------
// kategorie_loeschen (#391): nur eine leere Kategorie, nie mit Umzug von Fragen
// ---------------------------------------------------------------------------
//
// Nach dem Quelltext von Moodle 5.1 (question/bank/managecategories/category.php,
// core_question\category_manager), auf der Instanz nicht gemessen:
//  - Die Anfrage ist ein GET `category.php?cmid=<Sammlung>&delete=<id>&sesskey=…`;
//    Moodle löscht und leitet um (ohne Umleitung zu folgen: moodle.aufrufen).
//  - Enthält die Kategorie Fragen (jeder Status), zeigt Moodle stattdessen das
//    Formular zum Umziehen der Fragen. Es wird nie abgesendet.
//  - Vor jeder Prüfung räumt Moodle bei dieser Anfrage die Fragen der Kategorie
//    weg, die verborgen (in einem Test benutzt und gelöscht) oder Zufallsplätze
//    sind, soweit sie nirgends mehr benutzt werden. Eine verborgene Frage kann
//    noch gebraucht werden, und die Kategorieliste zählt sie nicht. Darum sichert
//    die App die Sammlung nach der Freigabe und unmittelbar vor dem Senden ohne
//    Nutzerdaten und liest aus questions.xml je Frage der Kategorie nur Name und
//    Status (A1: nie ownerid, createdby, modifiedby). Steht dort eine Frage,
//    gleich welcher Status, oder lässt sich das nicht sicher sagen, wird nichts
//    gesendet. Die Sicherung nimmt den Lauf nicht zurück, den Moodle erst beim
//    Löschen macht: Was zwischen beidem dazukommt, sieht die App nicht.
//  - Unterkategorien setzt Moodle eine Ebene höher; die App löscht nur Kategorien
//    ohne sie. Die einzige oberste Kategorie einer Sammlung lässt Moodle nicht
//    löschen; die App meldet es vorher.

/// Die Gründe, aus denen eine Kategorie nicht gelöscht wird; leer: sie ist leer.
void _loeschenPruefen(_Baum b, String bank) {
  final k = b.wurzel;
  if (k.tiefe == 0 && b.alle.where((x) => x.tiefe == 0).length == 1) {
    throw MoodleFehler('Abgebrochen, nichts gelöscht: „${k.name}" ist die einzige oberste Kategorie der Sammlung „$bank". '
        'Moodle lässt sie nicht löschen, die Sammlung bliebe ohne Kategorie. Zuerst eine andere Kategorie anlegen '
        '(kategorie_anlegen), oder die ganze Sammlung löschen (loeschen).');
  }
  final unter = b.teil.skip(1).toList();
  final gruende = <String>[
    if (unter.isNotEmpty)
      'Unterkategorien: ${unter.map((x) => '„${x.name}" (id ${x.id})').join(', ')}. Sie zuerst löschen (von unten nach '
          'oben, wenn sie leer sind) oder mit kategorie_aendern verschieben',
    if (k.anzahl > 0)
      '${k.anzahl} ${k.anzahl == 1 ? 'Frage' : 'Fragen'}. Sie zuerst mit fragen_verschieben verschieben oder mit '
          'fragen_loeschen löschen; dieses Werkzeug verschiebt nie selbst',
  ];
  if (gruende.isNotEmpty) {
    throw MoodleFehler('Abgebrochen, nichts gelöscht: Kategorie „${k.name}" (id ${k.id}) ist nicht leer. ${gruende.join('. ')}.');
  }
}

typedef _LoeschStand = ({_Baum baum, List<Fragensammlung> banken});

/// Die Fragen, die [questionsXml] in Kategorie [kategorie] führt, jeder Status.
/// Gelesen werden nur Kategorie, Fragenname und Status, nie Personenfelder (A1).
/// Wirft, wenn die Datei die Kategorie nicht vollständig nennt.
List<({String name, String status})> _fragenInSicherung(String questionsXml, int kategorie) {
  const nichts = 'Abgebrochen, nichts gelöscht: ';
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(questionsXml);
  } on XmlException {
    throw MoodleFehler('${nichts}questions.xml der Sicherung ist nicht lesbar.');
  }
  final treffer = doc.findAllElements('question_category').where((k) => k.getAttribute('id') == '$kategorie').toList();
  if (treffer.length != 1 || treffer.single.getElement('question_bank_entries') == null) {
    throw MoodleFehler('${nichts}Die Sicherung der Sammlung nennt die Kategorie nicht vollständig; ob Fragen darin '
        'stehen, ist nicht sicher festzustellen.');
  }
  final eintraege = {
    ...treffer.single.findAllElements('question_bank_entry'),
    for (final e in doc.findAllElements('question_bank_entry'))
      if (e.getElement('questioncategoryid')?.innerText.trim() == '$kategorie') e,
  };
  final alle = <({String name, String status, bool teil})>[];
  for (final e in eintraege) {
    var nummer = -1;
    var name = '(ohne Namen)', status = '';
    var teil = false;
    for (final v in e.findAllElements('question_versions')) {
      final n = int.tryParse(v.getElement('version')?.innerText.trim() ?? '') ?? 0;
      if (n < nummer) continue;
      nummer = n;
      status = v.getElement('status')?.innerText.trim() ?? '';
      final frage = v.findAllElements('question').firstOrNull;
      name = frage?.getElement('name')?.innerText.trim() ?? name;
      teil = (frage?.getElement('parent')?.innerText.trim() ?? '0') != '0';
    }
    alle.add((name: name, status: status, teil: teil));
  }
  // Teilfragen (Lückentext) nennt die Meldung nicht extra, außer es gibt nur sie.
  final haupt = alle.where((f) => !f.teil);
  return [for (final f in haupt.isEmpty ? alle : haupt) (name: f.name, status: f.status)];
}

/// Sichert die Sammlung und bricht ab, wenn in der Kategorie eine Frage steht.
/// Gibt den Hinweis auf die Kopie zurück, die Moodle behält.
Future<String> _keineFrageLautSicherung(MoodleZugang moodle, Vorgaenge vorgaenge,
    {required int kurs, required int sammlung, required Kategorie k}) async {
  final ({Uint8List archiv, String id, String dateiname}) s;
  try {
    s = await pruefSicherung(moodle, vorgaenge, kurs: kurs, cmid: sammlung);
  } on MoodleFehler catch (x) {
    throw MoodleFehler('Abgebrochen, nichts gelöscht: Die Sammlung ließ sich nicht sichern, ob verborgene Fragen in '
        '„${k.name}" stehen, ist damit offen. ${x.meldung}');
  }
  final kopie = 'Die Prüfsicherung liegt noch im Sicherungsbereich in Moodle: ${s.dateiname} '
      '(sicherung_loeschen ${s.id}).';
  try {
    final MbzArchiv archiv;
    try {
      archiv = MbzArchiv.oeffnen(s.archiv);
    } on MbzArchivFehler catch (x) {
      throw MoodleFehler('Abgebrochen, nichts gelöscht: Die Sicherung ließ sich nicht lesen (${x.meldung}).');
    }
    final questionsXml = archiv.questionsXml;
    if (questionsXml == null) {
      throw MoodleFehler('Abgebrochen, nichts gelöscht: In der Sicherung fehlt questions.xml.');
    }
    final fragen = _fragenInSicherung(questionsXml, k.id);
    if (fragen.isNotEmpty) {
      const wort = {'hidden': 'verborgen', 'draft': 'Entwurf', 'ready': 'bereit'};
      throw MoodleFehler('Abgebrochen, nichts gelöscht: Kategorie „${k.name}" (id ${k.id}) ist nicht leer. Laut '
          'Sicherung der Sammlung steht darin ${fragen.length} ${fragen.length == 1 ? 'Frage' : 'Fragen'}: '
          '${fragen.map((f) => '„${f.name}" (${wort[f.status] ?? 'Status unbekannt'})').join(', ')}. Verborgene '
          'Fragen zeigt die Fragensammlung in Moodle erst, wenn der Filter auch alte (verborgene) Fragen '
          'einblendet; dort im Menü der Frage wiederherstellen und sie dann mit fragen_verschieben verschieben oder '
          'mit fragen_loeschen löschen.');
    }
  } on MoodleFehler catch (x) {
    throw MoodleFehler('${x.meldung} $kopie');
  }
  return kopie;
}

String _listenStand(Iterable<Kategorie> l) => [for (final x in l) '${x.id}/${x.name}/${x.anzahl}/${x.tiefe}'].join('\n');

Future<String> kategorieLoeschen(MoodleZugang moodle, Freigaben freigaben, Vorgaenge vorgaenge,
    {required int kurs, required int sammlung, required int kategorie, required String name}) async {
  Object? sendeFehler;
  var sendenBegonnen = false;
  var kopie = '';
  String bank(_LoeschStand s) => s.banken.firstWhere((b) => b.cmid == sammlung).name;

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_LoeschStand>(
      ziel: Formularziel.kategorie(sammlung, kategorie),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.baum.wurzel.name, was: 'Kategorie $kategorie'),
      lesen: () async {
        final banken = await fragensammlungenLesen(moodle, kurs);
        if (!banken.any((b) => b.cmid == sammlung)) {
          throw MoodleFehler('Abgebrochen, nichts gelöscht: Die Sammlung (cmid $sammlung) gehört nicht zu Kurs $kurs. '
              'Die Sammlungen mit fragensammlungen nachsehen.');
        }
        final kats = await kategorienLesen(moodle, sammlung);
        final i = kats.indexWhere((k) => k.id == kategorie);
        if (i < 0) {
          throw MoodleFehler('Abgebrochen, nichts gelöscht: Kategorie $kategorie gibt es in Sammlung $sammlung nicht. '
              'Vorhanden:\n${kats.map((k) => '  ${k.id} „${k.name}" (${k.anzahl})').join('\n')}');
        }
        return (baum: _Baum(kats, i), banken: banken);
      },
      // Die ganze Liste: Wird die Kategorie nach der Freigabe gefüllt oder
      // bekommt sie Unterkategorien, ändert sich der Stand, und nichts wird gelöscht.
      stand: (s) => {'kats': _listenStand(s.baum.alle)},
      zielstand: (s) => {'kats': _listenStand(s.baum.alle.where((x) => x.id != kategorie))},
      anfrage: (s) async {
        _loeschenPruefen(s.baum, bank(s));
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [sammlung], loescht: [s.baum.wurzel.name]),
          titel: 'Leere Fragenkategorie löschen?',
          punkte: [
            'Kategorie „${s.baum.wurzel.name}" (id $kategorie) in Sammlung „${bank(s)}" (cmid $sammlung)',
            'Lage: ${_pfad(s.baum.alle, s.baum.eltern, bank(s))}',
            'Sie ist leer: keine Fragen, keine Unterkategorien. Es werden keine Fragen verschoben oder gelöscht.',
            'Vor dem Löschen sichert die App die Sammlung ohne Nutzerdaten und bricht ab, wenn darin eine Frage steht, '
                'auch eine verborgene oder ein Entwurf. Die Kopie im Sicherungsbereich in Moodle bleibt '
                '(sicherung_loeschen).',
          ],
          vergleich: const [],
          knopf: 'Löschen',
        );
      },
      aktionen: (s) => [
        Schreibaktion('Kategorie „${s.baum.wurzel.name}" löschen', () async {
          _loeschenPruefen(s.baum, bank(s));
          kopie = await _keineFrageLautSicherung(moodle, vorgaenge, kurs: kurs, sammlung: sammlung, k: s.baum.wurzel);
          // Die Sicherung dauert: Der Stand muss noch der freigegebene sein.
          if (_listenStand(await kategorienLesen(moodle, sammlung)) != _listenStand(s.baum.alle)) {
            throw MoodleFehler('Abgebrochen, nichts gelöscht: Die Kategorien der Sammlung haben sich während der '
                'Sicherung geändert. Bitte neu lesen. $kopie');
          }
          final sk = await moodle.sesskey();
          return () async {
            sendenBegonnen = true;
            try {
              final r = await moodle.aufrufen(
                  '/question/bank/managecategories/category.php?cmid=$sammlung&delete=$kategorie&sesskey=$sk');
              if (r.status == 403) throw FormularAbgelehnt('Moodle hat das Löschen der Kategorie nicht erlaubt (HTTP 403).');
              if (r.status >= 400) throw MoodleFehler('Moodle antwortete beim Löschen mit HTTP ${r.status}.');
              // Statt zu löschen zeigt Moodle das Formular zum Umziehen der Fragen: Es wird nicht abgesendet.
              if (r.status == 200 && r.text.contains('question_move_form')) {
                throw FormularAbgelehnt('Moodle zeigte das Formular zum Umziehen der Fragen statt zu löschen: Die Kategorie '
                    'enthält noch Fragen (etwa verborgene, die in einem Test benutzt werden). Das Formular wurde nicht '
                    'abgesendet, nichts gelöscht.');
              }
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
      ],
      pruefen: (s) async {
        final danach = await kategorienLesen(moodle, sammlung);
        final abweichungen = <String>[
          if (danach.any((x) => x.id == kategorie)) 'Die Kategorie steht noch in Sammlung $sammlung.',
        ];
        if (_listenStand(danach.where((x) => x.id != kategorie)) !=
            _listenStand(s.baum.alle.where((x) => x.id != kategorie))) {
          abweichungen.add('Die übrigen Kategorien oder ihre Fragenzahlen weichen ab (jetzt: '
              '${danach.map((x) => '„${x.name}" (${x.anzahl})').join(', ')}).');
        }
        return Rueckprobe(abweichungen: abweichungen);
      },
      meldung: (s, wieGeplant) {
        final k = s.baum.wurzel;
        if (!sendenBegonnen) return 'Abgebrochen, nichts gelöscht: Kategorie „${k.name}" (id ${k.id}).';
        if (wieGeplant && sendeFehler == null) {
          return 'Gelöscht: Kategorie „${k.name}" (id ${k.id}) in Sammlung ${bank(s)}. $kopie';
        }
        final unklar = sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten;
        return unklar
            ? 'Ausgang unklar: Kategorie „${k.name}" (id ${k.id}).'
            : 'NICHT gelöscht: Kategorie „${k.name}" (id ${k.id}).';
      },
    ),
  );
  return ergebnis.text;
}

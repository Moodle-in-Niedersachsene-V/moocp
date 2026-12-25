// #349: Dateiverweise in freiem Feld-HTML.
//
// Anhangsprüfung (zielAufnahmeLesen, verweiseAus): Nur Verweise, die zur
// Instanz gehören, werden gelesen. Ein fremder Rechner, ein anderer Port, ein
// anderes Schema, eine Benutzerkennung oder (unter einem Basispfad) ein
// Nachbarordner wird nicht als gleichnamige eigene Datei gelesen; die Prüfung
// ist dann nicht vollständig.
//
// Lesen des Formulars (formularLesen): Dateien kommen nur aus echten src- und
// href-Attributen, wie der HTML-Parser sie sieht (auch groß geschrieben oder
// ohne Anführungszeichen), nicht aus data-src.
//
// Abgeleitet aus den Beobachtungstests von Matthias Grünwald in #349. Nur die
// Moodle-Grenze ist ersetzt; es gibt keine HTTP-Anfragen.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/wiederherstellung_anhaenge.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';

const _formular = '/course/modedit.php?update=2';
const _bild = '/pluginfile.php/9/mod_page/content/1/bild.png';
const _zweitbild = '/pluginfile.php/9/mod_page/content/1/zweitbild.png';
const _entwurf = '/draftfile.php/9/user/draft/1/bild.png';
final _bytes = utf8.encode('Inhalt der eigenen Datei');
final _sha = sha1.convert(_bytes).toString();

String _formularHtml(String inhalt) =>
    '<form class="mform">'
    '<input name="name" value="ZZ Infoblatt">'
    '<input name="modulename" value="page">'
    '<textarea name="page[text]">${const HtmlEscape().convert(inhalt)}</textarea>'
    '</form>';

/// Moodle mit dem Formular [inhalt] und den eigenen Dateien. [adressen] hält
/// jede angefragte Adresse fest, so wie lesen sie unter der Instanz bildet.
class _Moodle extends MoodleZugang {
  _Moodle(this.i, this.inhalt) : super(Protokoll());
  final Instanzadresse i;
  final String inhalt;
  final adressen = <String>[];

  @override
  Instanzadresse get instanz => i;
  @override
  Uri get basis => i.wurzel;

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    final adresse = i.absolut(pfadMitQuery);
    adressen.add(adresse);
    final pfad = i.relativ(adresse);
    if (pfad == null) throw AnfrageGesperrt('Fremde Testadresse');
    final istFormular = pfad == _formular;
    final istDatei = pfad == _bild || pfad == _zweitbild || pfad == _entwurf;
    return Antwort(
      istFormular || istDatei ? 200 : 404,
      Uri.parse(adresse),
      Uint8List.fromList(istFormular ? utf8.encode(_formularHtml(inhalt)) : _bytes),
      istFormular ? 'text/html' : 'image/png',
      pfad: pfad,
      instanz: i,
    );
  }
}

void main() {
  for (final b in basispfade) {
    final i = instanzUnter(b);
    final formen = adressformen(b, _bild);

    group(unterBasispfad(b), () {
      group('Anhangsprüfung', () {
        for (final form in fremdeFormen(b)) {
          test('fremd ($form): kein Abruf einer eigenen Datei, Prüfung nicht vollständig', () async {
            final adresse = formen[form]!;
            expect(i.relativImInhalt(adresse), isNull, reason: 'Vorbedingung: $adresse ist fremd');
            final moodle = _Moodle(i, '<img src="$adresse">');

            final ziel = await zielAufnahmeLesen(moodle, 2);
            final probe = vergleicheAnhaenge(
              quelle: [(name: 'bild.png', sha1: _sha, dateimanager: false)],
              ziel: ziel.abrufe,
              formularFehler: ziel.fehler,
            );

            expect(moodle.adressen, [i.absolut(_formular)]);
            expect(ziel.abrufe, isEmpty);
            expect(probe.vollstaendig, isFalse);
            expect(probe.befunde, contains('„bild.png": fehlend im Ziel'));
          });
        }

        // Gegenstück: Jede eigene Form wird weiter gelesen und verglichen.
        for (final form in eigeneFormen) {
          test('eigen ($form): abgerufen und vollständig verglichen', () async {
            final moodle = _Moodle(i, '<img src="${formen[form]}">');

            final ziel = await zielAufnahmeLesen(moodle, 2);

            expect(moodle.adressen, [i.absolut(_formular), i.absolut(_bild)]);
            expect(
              vergleicheAnhaenge(
                quelle: [(name: 'bild.png', sha1: _sha, dateimanager: false)],
                ziel: ziel.abrufe,
              ).vollstaendig,
              isTrue,
            );
          });
        }

        // Wo die Adresse vor /pluginfile.php beginnt: am Textanfang, nach einem
        // Anführungszeichen (auch escapet), nach Leerraum (srcset) und in url('…').
        final eigen = i.absolut(_bild);
        final zweit = i.absolut(_zweitbild);
        for (final fall in <({String name, String html, List<String> pfade})>[
          (name: 'Entwurfsdatei', html: '<img src="${i.absolut(_entwurf)}">', pfade: [_entwurf]),
          (name: 'Adresse am Textanfang', html: eigen, pfade: [_bild]),
          (name: 'zusätzlich escapetes HTML', html: '&lt;img src=&quot;$eigen&quot;&gt;', pfade: [_bild]),
          (name: 'srcset mit Breitenangaben', html: '<img srcset="$eigen 400w, $zweit 800w">', pfade: [_bild, _zweitbild]),
          (name: "CSS url('…')", html: '<div style="background-image:url(\'$eigen\')"></div>', pfade: [_bild]),
        ]) {
          test('eigen, ${fall.name}: abgerufen', () async {
            final moodle = _Moodle(i, fall.html);

            final ziel = await zielAufnahmeLesen(moodle, 2);

            expect(moodle.adressen, [i.absolut(_formular), ...fall.pfade.map(i.absolut)]);
            expect(ziel.abrufe.map((a) => a.name), fall.pfade.map((a) => a.split('/').last));
            expect(ziel.abrufe.every((a) => a.status == 200 && a.sha1 == _sha), isTrue);
          });
        }
      });

      group('Formular lesen', () {
        final eigen = i.absolut(_bild);
        for (final fall in <({String name, String html, List<String> dateien})>[
          (name: 'src', html: '<img src="$eigen">', dateien: [_bild]),
          (name: 'SRC groß geschrieben', html: '<img SRC="$eigen">', dateien: [_bild]),
          (name: 'src ohne Anführungszeichen', html: '<img src=$eigen>', dateien: [_bild]),
          (name: 'data-src', html: '<img data-src="$eigen">', dateien: []),
          (
            name: 'data-src neben src',
            html: '<img data-src="${i.absolut(_zweitbild)}" src="$eigen">',
            dateien: [_bild],
          ),
        ]) {
          test('${fall.name}: abgerufene und gespeicherte Dateien', () async {
            final ordner = await Directory.systemTemp.createTemp('freie-html-');
            addTearDown(() => ordner.delete(recursive: true));
            final moodle = _Moodle(i, fall.html);

            final gelesen = await formularLesen(moodle, Formularziel.aktivitaet(2), ordner.path);

            expect(moodle.adressen, [i.absolut(_formular), ...fall.dateien.map(i.absolut)]);
            expect(gelesen.dateien.map((d) => d.name), fall.dateien.map((a) => a.split('/').last));
            expect(gelesen.fehlend, isEmpty);
            for (final datei in fall.dateien) {
              expect(await File('${gelesen.ordner}/dateien/${datei.split('/').last}').readAsBytes(), _bytes);
            }
          });
        }
      });
    });
  }
}

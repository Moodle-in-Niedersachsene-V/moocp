// Die Handler von mod_book für das [MoodleDoppel] (Vorbild: board_doppel.dart):
// ein Buch im Testkurs, cmid [buchCmid]. Verschieben und Löschen verhalten sich
// wie in Moodle (siehe den Kopf von lib/moodle/buch.dart). Nach jedem Schreiben
// leitet das Doppel wie Moodle auf die Buchansicht um.
import 'dart:convert';
import 'dart:io';

import 'moodle_doppel.dart';

const buchCmid = 104;
const buchName = 'ZZ Buch';

String _ansicht([Object? kapitel]) => '/mod/book/view.php?id=$buchCmid${kapitel == null ? '' : '&chapterid=$kapitel'}';

typedef BuchKapitel = ({int id, String titel, bool unter, String html});

class BuchDoppel extends MoodleDoppel {
  /// Die Kapitel in ihrer Reihenfolge: „ZZ Eins" mit einem Unterkapitel, dann
  /// drei weitere Hauptkapitel.
  final kapitel = <BuchKapitel>[
    neuesKapitel(11, 'ZZ Eins'),
    neuesKapitel(12, 'ZZ Eins a', unter: true),
    neuesKapitel(13, 'ZZ Zwei'),
    neuesKapitel(14, 'ZZ Drei'),
    neuesKapitel(15, 'ZZ Vier'),
  ];
  int _naechste = 100;
  final verborgeneKapitel = <int>{};
  bool fehlerNachAnlegen = false;
  void Function()? beiAbgelehntemAnlegen;

  static BuchKapitel neuesKapitel(int id, String titel, {bool unter = false}) =>
      (id: id, titel: titel, unter: unter, html: '<p>ZZ Text</p>');

  BuchDoppel({super.basispfad, bool sichtbar = true}) {
    aktivitaet(buchCmid, 'book', buchName, sichtbar: sichtbar);
    // Wie die Druckansicht in Moodle (booktool_print): der Buchtitel, dann je
    // Kapitel Überschrift und Inhalt im selben Kasten.
    seiten['/mod/book/tool/print/index.php'] = (_) => [
          '<div class="book p-4"><div class="text-center pb-3 book_title"><h1>$buchName</h1></div>',
          for (final k in kapitel)
            if (!verborgeneKapitel.contains(k.id))
              '<div class="book_chapter pt-3" id="ch${k.id}"><${k.unter ? 'h3' : 'h2'}>${k.titel}</${k.unter ? 'h3' : 'h2'}>'
                  '${k.html}</div>',
          '</div>',
        ].join();
    seiten['/mod/book/view.php'] = (_) => '<div id="region-main">ZZ Buchansicht</div>';
    seiten['/mod/book/edit.php'] = (q) => _formular(int.tryParse(q['id'] ?? ''), int.tryParse(q['pagenum'] ?? ''));
    formulare['/mod/book/edit.php'] = SeitenFormular((_, f) {
      kapitel.insert(int.parse(f['pagenum']!.single) - 1, (
        id: _naechste++,
        titel: f['title']!.single,
        unter: f['subchapter']!.single == '1',
        html: fehlerNachAnlegen ? '' : f['content_editor[text]']!.single,
      ));
      if (fehlerNachAnlegen) throw const SeitenFehler(HttpStatus.notFound, 'ZZ Fehler nach dem Einfügen');
    },
        // Das Ziel steht fest, bevor gespeichert wird.
        ziel: (_) => _ansicht(_naechste),
        abgelehnt: (_) {
          beiAbgelehntemAnlegen?.call();
          return _formular(null, null, fehler: true);
        });
    schreibseiten['/mod/book/delete.php'] = SchreibSeite((q) {
      final i = _stelle(int.parse(q['chapterid']!));
      kapitel.removeRange(i, kapitel[i].unter ? i + 1 : _blockende(i));
    }, ziel: (_) => _ansicht());
    schreibseiten['/mod/book/move.php'] = SchreibSeite((q) => _verschieben(int.parse(q['chapterid']!), q['up'] == '1'),
        ziel: (q) => _ansicht(q['chapterid']));
  }

  List<int> get ids => [for (final k in kapitel) k.id];

  /// Benennt ein Kapitel um, auch „von Hand" während einer Freigabe.
  void umbenennenKapitel(int id, String titel) {
    final i = _stelle(id);
    final k = kapitel[i];
    kapitel[i] = (id: id, titel: titel, unter: k.unter, html: k.html);
  }

  /// Ändert den Inhalt eines Kapitels, auch „von Hand" während einer Freigabe.
  void inhaltAendern(int id, String html) {
    final i = _stelle(id);
    final k = kapitel[i];
    kapitel[i] = (id: id, titel: k.titel, unter: k.unter, html: html);
  }

  /// Ein Hauptkapitel einen Schritt nach oben, „von Hand".
  void hochVonHand(int id) => _verschieben(id, true);

  int _stelle(int id) => kapitel.indexWhere((k) => k.id == id);

  /// Die Stelle hinter dem Block des Hauptkapitels an [i].
  int _blockende(int i) {
    var j = i + 1;
    while (j < kapitel.length && kapitel[j].unter) {
      j++;
    }
    return j;
  }

  void _verschieben(int id, bool hoch) {
    final i = _stelle(id);
    final k = kapitel[i];
    if (k.unter) {
      final ziel = hoch ? i - 1 : i + 1;
      if (ziel < 0 || ziel >= kapitel.length) return;
      kapitel
        ..removeAt(i)
        ..insert(ziel, k);
      if (kapitel.first.unter) {
        final erstes = kapitel.first;
        kapitel[0] = (id: erstes.id, titel: erstes.titel, unter: false, html: erstes.html);
      }
      return;
    }
    final ende = _blockende(i);
    if (hoch ? i == 0 : ende == kapitel.length) return;
    var davor = i - 1;
    while (davor > 0 && kapitel[davor].unter) {
      davor--;
    }
    final block = kapitel.sublist(i, ende);
    final ziel = hoch ? davor : _blockende(ende) - block.length;
    kapitel
      ..removeRange(i, ende)
      ..insertAll(ziel, block);
  }

  /// Das Formular eines Kapitels ([id]) oder eines neuen hinter der Stelle
  /// [pagenum]. Das versteckte Feld pagenum ist wie in Moodle die Stelle des
  /// Kapitels selbst, ab 1: bei einem neuen also pagenum + 1.
  String _formular(int? id, int? pagenum, {bool fehler = false}) {
    final k = id == null ? null : kapitel[_stelle(id)];
    final seite = id == null ? (pagenum ?? 0) + 1 : _stelle(id) + 1;
    final vorgaenger = seite > 1 && seite - 2 < kapitel.length ? kapitel[seite - 2] : null;
    const maske = HtmlEscape();
    return '<form class="mform" method="post" action="$basis/mod/book/edit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="_qf__book_chapter_edit_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="cmid" value="$buchCmid">'
        '<input type="hidden" name="id" value="${id ?? 0}">'
        '<input type="hidden" name="pagenum" value="$seite">'
        '${vorgaenger == null ? '' : '<div id="fitem_id_details">${maske.convert(vorgaenger.titel)}</div>'}'
        '<div class="fitem${fehler ? ' has-danger' : ''}"><input type="text" name="title" value="${k?.titel ?? ''}">'
        '${fehler ? '<div class="invalid-feedback" id="id_error_title">ZZ Prüffehler</div>' : ''}</div>'
        '<input type="hidden" name="subchapter" value="0">'
        '<input type="checkbox" name="subchapter" value="1"${k?.unter == true ? ' checked' : ''}>'
        '<textarea name="content_editor[text]">${maske.convert(k?.html ?? '')}</textarea>'
        '<input type="hidden" name="content_editor[format]" value="1">'
        '<input type="hidden" name="content_editor[itemid]" value="${900 + (id ?? 0)}">'
        '<input type="submit" name="submitbutton" value="Speichern"></form>';
  }
}

// Die Handler von mod_checklist für das [MoodleDoppel] (Vorbild:
// board_doppel.dart): die Seite edit.php mit der Eintragsliste, ihre
// Formulare zum Anlegen und Ändern und die Aktionslinks, die per GET
// schreiben.
import 'dart:convert';

import 'moodle_doppel.dart';

const listeCmid = 103;
const listeName = 'ZZ Liste';

/// Ein Eintrag; [zustand] ist pflicht, optional oder ueberschrift.
typedef ListenEintrag = ({int id, String text, String zustand, int tiefe, String link, String? faellig});

const _monatsnamenDe = [
  '',
  'Januar',
  'Februar',
  'März',
  'April',
  'Mai',
  'Juni',
  'Juli',
  'August',
  'September',
  'Oktober',
  'November',
  'Dezember',
];

class FortschrittslisteDoppel extends MoodleDoppel {
  static const _seite = '/mod/checklist/edit.php';

  /// Die Einträge in ihrer Reihenfolge.
  final eintraege = <ListenEintrag>[
    (id: 1, text: 'ZZ Planen', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
    (id: 2, text: 'ZZ Bauen', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
    (id: 3, text: 'ZZ Prüfen', zustand: 'optional', tiefe: 0, link: '', faellig: null),
  ];
  int _naechste = 100;

  FortschrittslisteDoppel({super.basispfad}) {
    aktivitaet(listeCmid, 'checklist', listeName);
    seiten[_seite] = (_) => _html();
    // edit.php zeigt nach Formularen und Aktionslinks direkt die Bearbeitungsseite.
    formulare[_seite] = SeitenFormular((_, felder) {
      String? wert(String name) => felder[name]?.last;
      final editdates = wert('editdates') == '1' || wert('editdates') == 'on';
      String? gelesenesDatum() {
        if (wert('duetimedisable') == '1') return null;
        final jahr = int.tryParse(wert('duetime[year]') ?? '');
        final monat = int.tryParse(wert('duetime[month]') ?? '');
        final tag = int.tryParse(wert('duetime[day]') ?? '');
        if (jahr == null || monat == null || tag == null) return null;
        return '${jahr.toString().padLeft(4, '0')}-${monat.toString().padLeft(2, '0')}-${tag.toString().padLeft(2, '0')}';
      }

      if (wert('additem') != null) {
        eintraege.add((
          id: _naechste++,
          text: wert('displaytext')!,
          zustand: 'pflicht',
          tiefe: int.parse(wert('indent')!),
          link: wert('linkurl')!,
          faellig: editdates ? gelesenesDatum() : null,
        ));
      } else {
        final id = int.parse(wert('itemid')!);
        if (editdates) {
          aendern(id, text: wert('displaytext'), link: wert('linkurl'), faellig: gelesenesDatum(), faelligSetzen: true);
        } else {
          aendern(id, text: wert('displaytext'), link: wert('linkurl'));
        }
      }
    }, zeigtSeite: true);
    schreibseiten[_seite] = SchreibSeite((q) {
      final id = int.parse(q['itemid']!);
      final i = _stelle(id);
      final e = eintraege[i];
      switch (q['action']) {
        case 'deleteitem':
          eintraege.removeAt(i);
        case 'moveitemup':
          eintraege.insert(i - 1, eintraege.removeAt(i));
        case 'moveitemdown':
          eintraege.insert(i + 1, eintraege.removeAt(i));
        case 'indentitem':
          aendern(id, tiefe: e.tiefe + 1);
        case 'unindentitem':
          aendern(id, tiefe: e.tiefe - 1);
        case 'makerequired':
          aendern(id, zustand: 'pflicht');
        case 'makeoptional':
          aendern(id, zustand: 'optional');
        case 'makeheading':
          aendern(id, zustand: 'ueberschrift');
      }
    }, wenn: (q) => q.containsKey('action'), zeigtSeite: true);
  }

  int _stelle(int id) => eintraege.indexWhere((e) => e.id == id);

  ListenEintrag eintrag(int id) => eintraege[_stelle(id)];

  /// Ändert einen Eintrag, auch „von Hand" während einer Freigabe.
  void aendern(
    int id, {
    String? text,
    String? zustand,
    int? tiefe,
    String? link,
    String? faellig,
    bool faelligSetzen = false,
  }) {
    final i = _stelle(id);
    final e = eintraege[i];
    eintraege[i] = (
      id: id,
      text: text ?? e.text,
      zustand: zustand ?? e.zustand,
      tiefe: tiefe ?? e.tiefe,
      link: link ?? e.link,
      faellig: faelligSetzen ? faellig : (faellig ?? e.faellig),
    );
  }

  String _datumAnzeige(String iso) {
    final teile = iso.split('-');
    if (teile.length != 3) return iso;
    final jahr = int.tryParse(teile[0]);
    final monat = int.tryParse(teile[1]);
    final tag = int.tryParse(teile[2]);
    if (jahr == null || monat == null || tag == null || monat < 1 || monat > 12) return iso;
    return '$tag. ${_monatsnamenDe[monat]} $jahr';
  }

  /// Die Seite wie in Moodle: Jede Einrückstufe ist ein weiteres ol um das li,
  /// den Zustand zeigt nur der angebotene Wechsel zum nächsten.
  String _html() {
    const maske = HtmlEscape();
    String link(int id, String aktion) =>
        '<a href="$basis$_seite?id=$listeCmid&amp;sesskey=${MoodleDoppel.sesskey}&amp;itemid=$id&amp;action=$aktion">x</a>';
    String zeile(ListenEintrag e) {
      final wechsel = switch (e.zustand) {
        'pflicht' => 'makeoptional',
        'optional' => 'makeheading',
        _ => 'makerequired',
      };
      final datum = e.faellig == null
          ? ''
          : '<span class="checklist-itemdue"> ${maske.convert(_datumAnzeige(e.faellig!))}</span>';
      var li = '<li><label>${maske.convert(e.text)}</label>'
          '${link(e.id, 'edititem')}${link(e.id, wechsel)}$datum'
          '${e.link.isEmpty ? '' : '<a href="${maske.convert(e.link)}">Link</a>'}</li>';
      for (var i = 0; i < e.tiefe; i++) {
        li = '<ol class="checklist">$li</ol>';
      }
      return li;
    }

    return '<ol class="checklist checklist-extendedit">${eintraege.map(zeile).join()}</ol>';
  }
}

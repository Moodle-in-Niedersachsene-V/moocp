// Die Handler von mod_checklist für das [MoodleDoppel] (Vorbild:
// board_doppel.dart): die Seite edit.php mit der Eintragsliste, ihre
// Formulare zum Anlegen und Ändern und die Aktionslinks, die per GET
// schreiben.
import 'dart:convert';

import 'moodle_doppel.dart';

const listeCmid = 103;
const listeName = 'ZZ Liste';

/// Ein Eintrag; [zustand] ist pflicht, optional oder ueberschrift.
typedef ListenEintrag = ({
  int id,
  String text,
  String zustand,
  int tiefe,
  String link,
  String? faellig,
});

/// Zusätzliche Eigenschaften einzelner Einträge für Randfall-Tests.
typedef EintragExtras = ({bool neuesFenster, bool hatKurslink, bool hatGruppierung});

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

const _monatsnamenFr = [
  '',
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

class FortschrittslisteDoppel extends MoodleDoppel {
  static const _seite = '/mod/checklist/edit.php';

  /// Die Einträge in ihrer Reihenfolge.
  final eintraege = <ListenEintrag>[
    (id: 1, text: 'ZZ Planen', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
    (id: 2, text: 'ZZ Bauen', zustand: 'pflicht', tiefe: 0, link: '', faellig: null),
    (id: 3, text: 'ZZ Prüfen', zustand: 'optional', tiefe: 0, link: '', faellig: null),
  ];

  /// Optionale Zusatzeigenschaften je Eintrag-ID (target="_blank", Kurslink, Gruppierung).
  final extras = <int, EintragExtras>{};

  /// Optionaler automatischer Eintrag (autopopulate, ohne edititem-Link).
  bool hatAutomatischenEintrag = false;

  /// Aus Kursaktivitäten übernommene Einträge (autopopulate): Nummer -> Sichtbarkeit
  /// (`sichtbar`, `ausgeblendet`, `moodle` = die Aktivität ist in Moodle verborgen).
  /// Wie in mod_checklist wechseln deleteitem und showhideitems ihren Zustand,
  /// und die Art wechselt bei jedem der drei Aufrufe zwischen Pflicht und optional.
  final uebernommen = <int, String>{};

  /// Legt einen übernommenen Eintrag an (hinter den vorhandenen).
  void uebernommenAnlegen(int id, String text,
      {String zustand = 'pflicht', String sicht = 'sichtbar', int tiefe = 0, int? cmid}) {
    eintraege.add((id: id, text: text, zustand: zustand, tiefe: tiefe, link: cmid == null ? '' : '/mod/page/view.php?id=$cmid', faellig: null));
    uebernommen[id] = sicht;
  }

  void _umschalten(int id) {
    final alt = uebernommen[id];
    if (alt == null || alt == 'moodle') return;
    final neu = alt == 'sichtbar' ? 'ausgeblendet' : 'sichtbar';
    uebernommen[id] = neu;
    if (eintrag(id).zustand != 'ueberschrift') return;
    for (final e in eintraege.skipWhile((x) => x.id != id).skip(1)) {
      if (e.zustand == 'ueberschrift') break;
      if (!uebernommen.containsKey(e.id)) continue;
      if (neu == 'ausgeblendet' && uebernommen[e.id] == 'sichtbar') uebernommen[e.id] = 'ausgeblendet';
      if (neu == 'sichtbar' && uebernommen[e.id] == 'ausgeblendet') uebernommen[e.id] = 'sichtbar';
    }
  }

  /// Sprache für die Datumsanzeige auf edit.php ('de' oder 'fr').
  String datumsSprache = 'de';

  int _naechste = 100;

  FortschrittslisteDoppel({super.basispfad}) {
    aktivitaet(listeCmid, 'checklist', listeName);
    seiten[_seite] = (q) => _html(q);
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

      String moodleLink(String? roh) {
        final s = roh?.trim() ?? '';
        if (s.isEmpty) return '';
        // Simuliert PARAM_URL + mod_checklist::validate_links: ungültige Links
        // (Leerzeichen oder unzulässige Schemata wie javascript:) verwirft Moodle
        // still; fehlendem Schema stellt es http:// voran.
        if (RegExp(r'\s').hasMatch(s)) return '';
        final schema = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(s)?.group(1)?.toLowerCase();
        if (schema != null && !s.contains('://')) return '';
        if (schema != null && !const {'http', 'https', 'ftp'}.contains(schema)) return '';
        return schema == null ? 'http://$s' : s;
      }

      if (wert('showhideitems') != null) {
        for (final e in felder.entries) {
          if (e.key.startsWith('items[')) _umschalten(int.parse(e.value.last));
        }
      } else if (wert('additem') != null) {
        eintraege.add((
          id: _naechste++,
          text: wert('displaytext')!,
          zustand: 'pflicht',
          tiefe: int.parse(wert('indent')!),
          link: moodleLink(wert('linkurl')),
          faellig: editdates ? gelesenesDatum() : null,
        ));
      } else {
        final id = int.parse(wert('itemid')!);
        final altExtra = extras[id];
        if (altExtra != null) {
          extras[id] = (
            neuesFenster: wert('openlinkinnewwindow') == '1',
            hatKurslink: false,
            hatGruppierung: false,
          );
        }
        final gespeicherterLink = moodleLink(wert('linkurl'));
        if (editdates) {
          aendern(id, text: wert('displaytext'), link: gespeicherterLink, faellig: gelesenesDatum(), faelligSetzen: true);
        } else {
          aendern(id, text: wert('displaytext'), link: gespeicherterLink);
        }
      }
    }, zeigtSeite: true);
    schreibseiten[_seite] = SchreibSeite((q) {
      final id = int.parse(q['itemid']!);
      final i = _stelle(id);
      final e = eintraege[i];
      if (uebernommen.containsKey(id)) {
        switch (q['action']) {
          case 'deleteitem':
            _umschalten(id);
          case 'makerequired' || 'makeoptional' || 'makeheading':
            if (e.zustand != 'ueberschrift') aendern(id, zustand: e.zustand == 'pflicht' ? 'optional' : 'pflicht');
        }
        return;
      }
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
    }, wenn: (q) => q.containsKey('action') && q['action'] != 'edititem', zeigtSeite: true);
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
    if (datumsSprache == 'fr') return '$tag ${_monatsnamenFr[monat]} $jahr';
    return '$tag. ${_monatsnamenDe[monat]} $jahr';
  }

  /// Simuliert Moodles format_string auf <label>: Multilang-Filter (de) und
  /// zusammengezogener Leerraum, während der Rohtext im Bearbeitungsformular bleibt.
  String _anzeigeText(String roh) {
    final multilang = RegExp(r'<span\s+lang="de"\s+class="multilang">(.*?)</span>', dotAll: true).firstMatch(roh);
    if (multilang != null) return multilang.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim();
    return roh.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Die Seite wie in Moodle: Jede Einrückstufe ist ein weiteres ol um das li,
  /// den Zustand zeigt nur der angebotene Wechsel zum nächsten. Bei
  /// `action=edititem` wird für den gewählten Eintrag das Bearbeitungsformular
  /// mit Rohtext und (bei `editdates=on`/`1`) den Datumsfeldern gerendert.
  String _html([Map<String, String> query = const {}]) {
    const maske = HtmlEscape();
    final editId = query['action'] == 'edititem' ? int.tryParse(query['itemid'] ?? '') : null;
    final mitDatum = query['editdates'] == 'on' || query['editdates'] == '1';
    String link(int id, String aktion) =>
        '<a href="$basis$_seite?id=$listeCmid&amp;sesskey=${MoodleDoppel.sesskey}&amp;itemid=$id&amp;action=$aktion">x</a>';
    String optionen(String name, int von, int bis, int? gewaehlt) =>
        '<select name="$name">'
        '${[for (var n = von; n <= bis; n++) '<option value="$n"${n == gewaehlt ? ' selected="selected"' : ''}>$n</option>'].join()}'
        '</select>';
    String zeile(ListenEintrag e) {
      if (e.id == editId) {
        final teile = e.faellig?.split('-');
        final jahr = teile != null && teile.length == 3 ? int.tryParse(teile[0]) : null;
        final monat = teile != null && teile.length == 3 ? int.tryParse(teile[1]) : null;
        final tag = teile != null && teile.length == 3 ? int.tryParse(teile[2]) : null;
        final datumForm = mitDatum
            ? '${optionen('duetime[day]', 1, 31, tag ?? 1)}'
                '${optionen('duetime[month]', 1, 12, monat ?? 1)}'
                '${optionen('duetime[year]', 2020, 2035, jahr ?? 2026)}'
                '<input type="checkbox" name="duetimedisable" value="1"${e.faellig == null ? ' checked="checked"' : ''} />'
            : '';
        var li = '<li class="checklist-edititem">'
            '<form method="post" action="$basis$_seite">'
            '<input type="hidden" name="id" value="$listeCmid" />'
            '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}" />'
            '<input type="hidden" name="itemid" value="${e.id}" />'
            '<input type="text" name="displaytext" value="${maske.convert(e.text)}" id="updateitembox" />'
            '<input type="text" name="linkurl" value="${maske.convert(e.link)}" />'
            '$datumForm'
            '<input type="submit" name="updateitem" value="Aktualisieren" />'
            '</form></li>';
        for (var i = 0; i < e.tiefe; i++) {
          li = '<ol class="checklist">$li</ol>';
        }
        return li;
      }
      if (uebernommen.containsKey(e.id)) {
        final sicht = uebernommen[e.id]!;
        final aus = sicht != 'sichtbar';
        final symbol = switch (e.zustand) {
          'pflicht' => 'tick_box',
          'optional' => 'empty_box',
          _ => 'no_box',
        };
        final wechsel = e.zustand == 'optional' ? 'makeheading' : (e.zustand == 'pflicht' && !aus ? 'makeoptional' : null);
        final bild = '<img src="$basis/theme/image.php/boost/mod_checklist/1/$symbol" alt="" />';
        var li = '<li><span>${sicht == 'moodle' ? '' : '<input type="checkbox" name="items[${e.id}]" value="${e.id}" />'}</span>'
            '${wechsel == null ? bild : '${link(e.id, wechsel).replaceFirst('>x</a>', '>$bild</a>')}'}'
            '<label for="item${e.id}" class="itemauto${e.zustand == 'ueberschrift' && !aus ? ' itemheading' : ''}">${maske.convert(e.text)}</label>'
            '${sicht == 'moodle' ? '' : link(e.id, 'deleteitem').replaceFirst('>x</a>', '><i class="icon fa ${aus ? 'fa-eye-slash' : 'fa-eye'}"></i></a>')}'
            '${link(e.id, 'startadditem')}'
            '${e.link.isEmpty ? '' : '<a href="$basis${e.link}"><img src="$basis/theme/image.php/boost/mod_checklist/1/follow_link" alt="" /></a>'}'
            '</li>';
        for (var i = 0; i < e.tiefe; i++) {
          li = '<ol class="checklist">$li</ol>';
        }
        return li;
      }
      final wechsel = switch (e.zustand) {
        'pflicht' => 'makeoptional',
        'optional' => 'makeheading',
        _ => 'makerequired',
      };
      final datum = e.faellig == null
          ? ''
          : '<span class="checklist-itemdue"> ${maske.convert(_datumAnzeige(e.faellig!))}</span>';
      final extra = extras[e.id];
      final gruppierung = extra?.hatGruppierung == true ? ' <span class="checklist-groupingname">(Gruppe A)</span> ' : '';
      final linkHtml = extra?.hatKurslink == true
          ? '<a href="$basis/course/view.php?id=9"><i class="icon fa fa-graduation-cap"></i></a>'
          : e.link.isEmpty
              ? ''
              : '<a href="${maske.convert(e.link)}"${extra?.neuesFenster == true ? ' target="_blank"' : ''}>Link</a>';
      var li = '<li><label>${maske.convert(_anzeigeText(e.text))}</label>$gruppierung'
          '${link(e.id, 'edititem')}${link(e.id, wechsel)}$datum$linkHtml</li>';
      for (var i = 0; i < e.tiefe; i++) {
        li = '<ol class="checklist">$li</ol>';
      }
      return li;
    }

    final auto = hatAutomatischenEintrag
        ? '<li><label class="itemauto">ZZ Auto-Aktivität</label>'
            '${link(999, 'startadditem')}'
            '<a href="$basis$_seite?id=$listeCmid&amp;sesskey=${MoodleDoppel.sesskey}&amp;itemid=999&amp;action=deleteitem"><i class="icon fa fa-eye"></i></a></li>'
        : '';
    return '<ol class="checklist checklist-extendedit">${eintraege.map(zeile).join()}$auto</ol>';
  }
}

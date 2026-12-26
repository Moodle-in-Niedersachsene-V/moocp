// Datenmodell, Datumsangaben und Link-Normalisierung für Fortschrittslisten
// (mod_checklist).

import '../moodle_antwort.dart';

class Eintrag {
  Eintrag(
    this.id,
    this.text,
    this.zustand,
    this.tiefe,
    this.link, [
    this.faellig,
    this.neuesFenster = false,
    this.hatKurslink = false,
    this.hatGruppierung = false,
    this.uebernommen = false,
    this.sicht,
    this.aktivitaet,
  ]);
  final int id;
  final String text;

  /// pflicht, optional, ueberschrift -- abgelesen an den angebotenen Aktionen.
  final String zustand;
  final int tiefe;
  final String? link;

  /// Fälligkeitsdatum als JJJJ-MM-TT (oder Rohanzeige bei unbekanntem Datumsformat).
  final String? faellig;

  /// Link öffnet in neuem Fenster (`target="_blank"` -> `openlinkinnewwindow=1`).
  final bool neuesFenster;

  /// Verknüpfung auf einen Kurs (`linkcourseid`); wird beim Ändern abgelehnt,
  /// weil `updateitem` ohne `linkcourseid` sie zurücksetzt und bei automatischer
  /// Aktualisierung Lernenden-Häkchen löschen kann.
  final bool hatKurslink;

  /// Gruppierung (`groupingid`, sichtbar als `.checklist-groupingname`); wird
  /// beim Ändern abgelehnt, damit sie nicht zurückgesetzt wird.
  final bool hatGruppierung;

  /// Aus einer Kursaktivität übernommen (Klasse `itemauto` am `<label>`).
  final bool uebernommen;

  /// Nur bei übernommenen Einträgen: [sichtSichtbar], [sichtAusgeblendet]
  /// (von Hand in der Liste), [sichtDurchMoodle] (die Aktivität ist in Moodle
  /// verborgen) oder [sichtUnbekannt] (das Symbol ließ sich nicht deuten).
  final String? sicht;

  /// Die Nummer der Aktivität (cmid), soweit der Link sie nennt.
  final int? aktivitaet;

  Eintrag mit({String? zustand, String? sicht}) => Eintrag(id, text, zustand ?? this.zustand, tiefe, link, faellig,
      neuesFenster, hatKurslink, hatGruppierung, uebernommen, sicht ?? this.sicht, aktivitaet);
}

const sichtSichtbar = 'sichtbar';
const sichtAusgeblendet = 'ausgeblendet';
const sichtDurchMoodle = 'durch_moodle_verborgen';
const sichtUnbekannt = 'unbekannt';

/// Aktionen, die Moodle als Link anbietet (gemessen), mit ihrem Namen im Werkzeug.
const Map<String, String> listenAktionen = {
  'loeschen': 'deleteitem',
  'hoch': 'moveitemup',
  'runter': 'moveitemdown',
  'einruecken': 'indentitem',
  'ausruecken': 'unindentitem',
  'pflicht': 'makerequired',
  'optional': 'makeoptional',
  'ueberschrift': 'makeheading',
};

const Map<String, int> _monate = {
  'januar': 1,
  'jan': 1,
  'jänner': 1,
  'jän': 1,
  'january': 1,
  'februar': 2,
  'feb': 2,
  'february': 2,
  'märz': 3,
  'mär': 3,
  'mrz': 3,
  'maerz': 3,
  'march': 3,
  'mar': 3,
  'april': 4,
  'apr': 4,
  'mai': 5,
  'may': 5,
  'juni': 6,
  'jun': 6,
  'june': 6,
  'juli': 7,
  'jul': 7,
  'july': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sep': 9,
  'sept': 9,
  'oktober': 10,
  'okt': 10,
  'october': 10,
  'oct': 10,
  'november': 11,
  'nov': 11,
  'dezember': 12,
  'dez': 12,
  'december': 12,
  'dec': 12,
};

String? isoDatum(int jahr, int monat, int tag) {
  if (monat < 1 || monat > 12 || tag < 1 || tag > 31) return null;
  final d = DateTime.utc(jahr, monat, tag);
  if (d.year != jahr || d.month != monat || d.day != tag) return null;
  return '${jahr.toString().padLeft(4, '0')}-${monat.toString().padLeft(2, '0')}-${tag.toString().padLeft(2, '0')}';
}

/// Liest ein von Moodle angezeigtes Fälligkeitsdatum (strftimedate, z. B.
/// „15. Mai 2026", „15 May 2026", „15.05.2026", „2026-05-15") und normiert es
/// auf JJJJ-MM-TT. Unbekannte Sprachformate bleiben als getrimmter Rohtext.
String? datumAusAnzeige(String? roh) {
  final s = roh?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  if (s.isEmpty) return null;
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
  if (iso != null) {
    return isoDatum(int.parse(iso.group(1)!), int.parse(iso.group(2)!), int.parse(iso.group(3)!)) ?? s;
  }
  final punkt = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$').firstMatch(s);
  if (punkt != null) {
    return isoDatum(int.parse(punkt.group(3)!), int.parse(punkt.group(2)!), int.parse(punkt.group(1)!)) ?? s;
  }
  final dmy = RegExp(r'^(\d{1,2})\.?\s+([A-Za-zÄÖÜäöüß]+)\.?\s+(\d{4})$').firstMatch(s);
  if (dmy != null) {
    final m = _monate[dmy.group(2)!.toLowerCase()];
    if (m != null) {
      return isoDatum(int.parse(dmy.group(3)!), m, int.parse(dmy.group(1)!)) ?? s;
    }
  }
  final mdy = RegExp(r'^([A-Za-zÄÖÜäöüß]+)\.?\s+(\d{1,2}),?\s+(\d{4})$').firstMatch(s);
  if (mdy != null) {
    final m = _monate[mdy.group(1)!.toLowerCase()];
    if (m != null) {
      return isoDatum(int.parse(mdy.group(3)!), m, int.parse(mdy.group(2)!)) ?? s;
    }
  }
  return s;
}

typedef DatumTeile = ({int jahr, int monat, int tag, String iso});

/// Prüft die Eingabe `faellig` einer Aktion: null oder leer bedeutet „kein Datum"
/// (bzw. „Datum entfernen" bei aendern); sonst JJJJ-MM-TT als gültiges Datum.
DatumTeile? faelligPruefen(Object? wert) {
  if (wert == null) return null;
  if (wert is! String) throw MoodleFehler('faellig „$wert" ist kein Datum der Form JJJJ-MM-TT.');
  final s = wert.trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
  if (m == null) throw MoodleFehler('faellig „$s" ist kein Datum der Form JJJJ-MM-TT.');
  final jahr = int.parse(m.group(1)!);
  final monat = int.parse(m.group(2)!);
  final tag = int.parse(m.group(3)!);
  final iso = isoDatum(jahr, monat, tag);
  if (iso == null) throw MoodleFehler('faellig „$s" ist kein gültiges Kalenderdatum.');
  return (jahr: jahr, monat: monat, tag: tag, iso: iso);
}

List<MapEntry<String, String>> datumFelder(Map<String, Object?> a, {required bool istNeu}) {
  if (!a.containsKey('faellig')) return const [];
  final d = faelligPruefen(a['faellig']);
  if (d == null) {
    return istNeu ? const [] : const [MapEntry('editdates', '1'), MapEntry('duetimedisable', '1')];
  }
  return [
    const MapEntry('editdates', '1'),
    MapEntry('duetime[day]', '${d.tag}'),
    MapEntry('duetime[month]', '${d.monat}'),
    MapEntry('duetime[year]', '${d.jahr}'),
  ];
}

final _isoMuster = RegExp(r'^\d{4}-\d{2}-\d{2}$');
bool istIsoDatum(String? s) => s != null && _isoMuster.hasMatch(s);

final _schemaMuster = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

/// Normiert einen Link wie `mod_checklist::validate_links`: trimmt Leerraum,
/// liefert `null` bei leerem Wert und stellt `http://` voran, wenn kein
/// Schema (`scheme://`) angegeben ist.
String? linkNormalisieren(String? roh) {
  final s = roh?.trim() ?? '';
  if (s.isEmpty) return null;
  if (_schemaMuster.hasMatch(s)) return s;
  return 'http://$s';
}

typedef EintragsFormular = ({String displaytext, String? faellig});

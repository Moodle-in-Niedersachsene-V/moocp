// Einheitliches, unveränderliches Modul für .mbz-Sicherungsdateien (E29 #8, #10; A1).
//
// Einziger begrenzter Entpacker (gzip + Tar) über alle Konsumenten:
// - 200-MB-Obergrenze für die Sicherungsdatei, Entpack- und Verhältnisgrenze gegen Zip-Bomben,
// - RFC-1952-Prüfsumme am Ende der gzip-Datei gegen abgeschnittene Downloads,
// - Tar-Köpfe Feld für Feld (Prüfsumme, nur reguläre Dateien und Ordner, Pfad-Traversal-Schutz),
// - optionale SHA-256-Prüfung,
// - einmalige Indizierung von moodle_backup.xml und files.xml (ohne personenbezogene Felder, A1),
// - byte-identischer Roh-Tar-Ersatz für das Entfernen manueller Badge-Verleihungen (E29 #10).
//
// Fehlermeldungen nennen nie Inhalte aus dem Archiv (E11).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

/// Obergrenze für eine Sicherung. Fest 200 MB; der Wert aus dem Upload-Formular
/// (maxbytes) wird nicht gelesen. Sie gilt für alles, was aus dem Sicherungsordner
/// kommt, und schon für das Herunterladen (`MoodleZugang.herunterladen` setzt sie
/// während des Ladens durch, nicht erst danach).
const int archivGrenzeStandard = 200 * 1024 * 1024;

/// Obergrenze für den entpackten Inhalt (Schutz vor Gzip-Bomben).
const int entpacktGrenzeStandard = 1024 * 1024 * 1024;

/// Obergrenze für die Zahl der Einträge im Archiv.
const int eintragGrenzeStandard = 20000;

/// Das Verhältnis entpackt zu gepackt, ab dem das Archiv als verdächtig gilt.
const int verhaeltnisGrenze = 200;

/// Art eines Fehlers beim Öffnen oder Bearbeiten einer `.mbz`-Sicherungsdatei.
enum MbzFehlerArt {
  zuGross,
  sha256Abweichung,
  format,
  beschaedigt,
  pfadUnsicher,
  zuVieleEintraege,
  sonderdatei,
  verlaengerterName,
}

/// Fehler beim Öffnen, Prüfen oder Umschreiben einer `.mbz`-Sicherungsdatei.
/// [meldung] enthält nie Inhalte aus dem Archiv (E11).
class MbzArchivFehler implements Exception {
  const MbzArchivFehler(this.art, this.meldung);

  final MbzFehlerArt art;
  final String meldung;

  @override
  String toString() => 'MbzArchivFehler(${art.name}): $meldung';
}

/// Eine Aktivität aus `moodle_backup.xml`: Modulname, Titel und Verzeichnis im Archiv.
typedef MbzAktivitaet = ({String modul, String titel, String verzeichnis});

/// Ein Dateieintrag aus `files.xml`. Personenbezogene Felder (`userid`, `author`)
/// werden nie gelesen (A1).
typedef MbzDateiEintrag = ({
  String id,
  String contenthash,
  String filename,
  String filepath,
  String component,
  String filearea,
});

/// Ein Pfad ist unsicher, wenn er absolut ist, Trennzeichen fremder Systeme
/// enthält oder „..“ als Abschnitt hat. Gibt den Grund zurück, sonst null.
/// Den Pfad selbst nennt der Grund nicht.
String? pfadFehler(String pfad) {
  if (pfad.isEmpty) return 'leer';
  if (pfad.startsWith('/') || pfad.contains('\\') || pfad.contains(':') || pfad.contains('\u0000')) {
    return 'absolut oder mit fremdem Trennzeichen';
  }
  for (final s in pfad.split('/')) {
    if (s == '..') return 'Pfad mit „..“';
  }
  return null;
}

/// Unveränderliches, einmalig und begrenzt entpacktes `.mbz`-Archiv.
class MbzArchiv {
  MbzArchiv._({
    required this.dateien,
    required this.moodleBackup,
    required this.aktivitaeten,
    required this.originalWwwroot,
    required this.filesEintraege,
  });

  /// Alle regulären Dateien im Archiv (normalisierter Pfad -> unveränderliche Ansicht auf die Bytes).
  final Map<String, Uint8List> dateien;

  /// Geparstes `moodle_backup.xml`, oder null, wenn es fehlt oder kein gültiges XML ist.
  final XmlDocument? moodleBackup;

  /// Aktivitäten laut `moodle_backup.xml` (nur Elemente mit `<modulename>`).
  final List<MbzAktivitaet> aktivitaeten;

  /// `<original_wwwroot>` aus `moodle_backup.xml`, oder null, wenn leer oder nicht vorhanden.
  final String? originalWwwroot;

  /// Nicht-personenbezogene Dateieinträge aus `files.xml`, oder null, wenn `files.xml`
  /// fehlt oder kein gültiges XML ist.
  final List<MbzDateiEintrag>? filesEintraege;

  /// Ob das Archiv eine `moodle_backup.xml` enthält (unabhängig davon, ob sie gültiges XML ist).
  bool get hatMoodleBackup => dateien.containsKey('moodle_backup.xml');

  /// Ob das Archiv eine `files.xml` enthält (unabhängig davon, ob sie gültiges XML ist).
  bool get hatFilesXml => dateien.containsKey('files.xml');

  /// Inhalt von `questions.xml` als UTF-8-Text, oder null, wenn die Datei fehlt.
  String? get questionsXml => text('questions.xml');

  /// Rohbytes einer Datei im Archiv, oder null.
  Uint8List? datei(String pfad) => dateien[_pfadNormalisiert(pfad)];

  /// UTF-8-Text einer Datei im Archiv, oder null.
  String? text(String pfad) {
    final bytes = datei(pfad);
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  /// Eine Inhaltsdatei unter `files/<ab>/<sha1>`, oder null.
  Uint8List? inhaltsDatei(String sha1) =>
      sha1.length < 3 ? null : datei('files/${sha1.substring(0, 2)}/$sha1');

  /// Eindeutiges, sicheres Verzeichnis der Aktivität ([modul], [titel]) laut `moodle_backup.xml`.
  /// Null, wenn die Aktivität nicht genau einmal vorkommt oder ihr Verzeichnis leer/unsicher ist.
  String? aktivitaetsVerzeichnis({required String modul, required String titel}) {
    final treffer = [
      for (final a in aktivitaeten)
        if (a.modul == modul && a.titel == titel) a.verzeichnis,
    ];
    if (treffer.length != 1) return null;
    final verz = treffer.single;
    if (verz.isEmpty || pfadFehler(verz) != null) return null;
    return _pfadNormalisiert(verz).replaceFirst(RegExp(r'/+$'), '');
  }

  /// Datei-IDs aus `<verzeichnis>/inforef.xml`, oder null, wenn die Datei fehlt oder unlesbar ist.
  Set<String>? inforefDateiIds(String verzeichnis) {
    final xml = text('$verzeichnis/inforef.xml');
    if (xml == null) return null;
    try {
      return {
        for (final f in XmlDocument.parse(xml).findAllElements('file'))
          if ((f.getElement('id')?.innerText.trim() ?? '').isNotEmpty)
            f.getElement('id')!.innerText.trim(),
      };
    } on XmlException {
      return null;
    }
  }

  /// Öffnet eine `.mbz`-Sicherungsdatei aus dem Speicher in einem Durchgang.
  /// Prüft Größen- und Entpackgrenzen, optional [erwarteterSha256], RFC-1952-Trailer,
  /// Tar-Köpfe und Pfad-Traversal.
  static MbzArchiv oeffnen(
    Uint8List bytes, {
    String? erwarteterSha256,
    int maxBytes = archivGrenzeStandard,
    int maxEntpackt = entpacktGrenzeStandard,
    int maxEintraege = eintragGrenzeStandard,
  }) {
    if (bytes.length > maxBytes) {
      throw MbzArchivFehler(
        MbzFehlerArt.zuGross,
        'Die Datei ist größer als die erlaubten ${maxBytes ~/ (1024 * 1024)} MB.',
      );
    }
    if (erwarteterSha256 != null &&
        sha256.convert(bytes).toString() != erwarteterSha256.toLowerCase()) {
      throw const MbzArchivFehler(
        MbzFehlerArt.sha256Abweichung,
        'Quellaufnahme hat seit dem Start einen anderen Inhalt',
      );
    }
    final tar = _gzipEntpacken(bytes, maxBytes: maxBytes, maxEntpackt: maxEntpackt);
    final rohDateien = <String, Uint8List>{};
    _tarDurchlaufen(tar, maxEintraege: maxEintraege, beiEintrag: (e) {
      if (e.istDatei) {
        rohDateien[_pfadNormalisiert(e.pfad)] = Uint8List.sublistView(tar, e.datenStart, e.datenEnde);
      }
    });
    final dateien = Map<String, Uint8List>.unmodifiable(rohDateien);

    XmlDocument? moodleBackup;
    final backupBytes = dateien['moodle_backup.xml'];
    if (backupBytes != null) {
      try {
        moodleBackup = XmlDocument.parse(utf8.decode(backupBytes, allowMalformed: true));
      } on XmlException {
        moodleBackup = null;
      }
    }
    final aktivitaeten = moodleBackup == null
        ? const <MbzAktivitaet>[]
        : List<MbzAktivitaet>.unmodifiable([
            for (final a in _aktivitaetsElemente(moodleBackup))
              (
                modul: a.getElement('modulename')?.innerText.trim() ?? '',
                titel: a.getElement('title')?.innerText.trim() ?? '',
                verzeichnis: a.getElement('directory')?.innerText.trim() ?? '',
              ),
          ]);
    final rootText = moodleBackup?.findAllElements('original_wwwroot').firstOrNull?.innerText.trim();
    final originalWwwroot = (rootText == null || rootText.isEmpty) ? null : rootText;

    List<MbzDateiEintrag>? filesEintraege;
    final filesBytes = dateien['files.xml'];
    if (filesBytes != null) {
      try {
        final fdoc = XmlDocument.parse(utf8.decode(filesBytes, allowMalformed: true));
        filesEintraege = List<MbzDateiEintrag>.unmodifiable([
          for (final f in fdoc.findAllElements('file'))
            (
              id: f.getAttribute('id') ?? '',
              contenthash: f.getElement('contenthash')?.innerText.trim() ?? '',
              filename: f.getElement('filename')?.innerText.trim() ?? '',
              filepath: f.getElement('filepath')?.innerText.trim() ?? '/',
              component: f.getElement('component')?.innerText.trim() ?? '',
              filearea: f.getElement('filearea')?.innerText.trim() ?? '',
            ),
        ]);
      } on XmlException {
        filesEintraege = null;
      }
    }

    return MbzArchiv._(
      dateien: dateien,
      moodleBackup: moodleBackup,
      aktivitaeten: aktivitaeten,
      originalWwwroot: originalWwwroot,
      filesEintraege: filesEintraege,
    );
  }

  /// Öffnet eine `.mbz`-Sicherungsdatei von Platte. Prüft die Dateigröße vor dem Einlesen.
  static Future<MbzArchiv> ausDatei(
    File datei, {
    String? erwarteterSha256,
    int maxBytes = archivGrenzeStandard,
    int maxEntpackt = entpacktGrenzeStandard,
    int maxEintraege = eintragGrenzeStandard,
  }) async {
    final laenge = await datei.length();
    if (laenge > maxBytes) {
      throw MbzArchivFehler(
        MbzFehlerArt.zuGross,
        'Die Datei ist größer als die erlaubten ${maxBytes ~/ (1024 * 1024)} MB.',
      );
    }
    final bytes = await datei.readAsBytes();
    return oeffnen(
      bytes,
      erwarteterSha256: erwarteterSha256,
      maxBytes: maxBytes,
      maxEntpackt: maxEntpackt,
      maxEintraege: maxEintraege,
    );
  }

  /// Ersetzt ausgewählte Einträge im Roh-Tar von [mbz] und erhält jeden übrigen
  /// Tar-Eintrag (Kopf und gepaddete Daten) byte-identisch (E29 #10).
  /// Gibt null zurück, wenn [ersetzen] für keinen Eintrag neue Bytes liefert.
  static Uint8List? tarEintraegeErsetzen(
    Uint8List mbz,
    Uint8List? Function(String pfad, Uint8List inhalt) ersetzen, {
    int maxBytes = archivGrenzeStandard,
    int maxEntpackt = entpacktGrenzeStandard,
    int maxEintraege = eintragGrenzeStandard,
  }) {
    final tar = _gzipEntpacken(mbz, maxBytes: maxBytes, maxEntpackt: maxEntpackt);
    if (tar.length < 512) {
      throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist abgeschnitten.');
    }
    final out = BytesBuilder(copy: false);
    var kopiert = 0;
    _tarDurchlaufen(tar, maxEintraege: maxEintraege, beiEintrag: (e) {
      if (e.naechsterStart > tar.length) {
        throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist abgeschnitten.');
      }
      if (!e.istDatei) return;
      final neu = ersetzen(_pfadNormalisiert(e.pfad), Uint8List.sublistView(tar, e.datenStart, e.datenEnde));
      if (neu == null) return;
      out.add(Uint8List.sublistView(tar, kopiert, e.kopfStart));
      out.add(_kopfMitGroesse(e.kopf, neu.length));
      out.add(neu);
      out.add(Uint8List((512 - neu.length % 512) % 512));
      kopiert = e.naechsterStart;
    });
    if (kopiert == 0) return null;
    out.add(Uint8List.sublistView(tar, kopiert));
    return Uint8List.fromList(gzip.encode(out.takeBytes()));
  }
}

typedef _TarEintrag = ({
  int kopfStart,
  int datenStart,
  int datenEnde,
  int naechsterStart,
  Uint8List kopf,
  String pfad,
  bool istDatei,
});

class _BegrenzterSink implements Sink<List<int>> {
  _BegrenzterSink(this._beiStueck);
  final void Function(List<int>) _beiStueck;

  @override
  void add(List<int> data) => _beiStueck(data);

  @override
  void close() {}
}

Uint8List _gzipEntpacken(Uint8List bytes, {required int maxBytes, required int maxEntpackt}) {
  if (bytes.length > maxBytes) {
    throw MbzArchivFehler(
      MbzFehlerArt.zuGross,
      'Die Datei ist größer als die erlaubten ${maxBytes ~/ (1024 * 1024)} MB.',
    );
  }
  if (bytes.length < 18 || bytes[0] != 0x1f || bytes[1] != 0x8b) {
    throw const MbzArchivFehler(
      MbzFehlerArt.format,
      'Keine gepackte Sicherung (.mbz mit gzip-Tar). Andere Formate werden nicht angenommen.',
    );
  }

  final out = BytesBuilder(copy: false);
  var n = 0;
  final sink = _BegrenzterSink((stueck) {
    n += stueck.length;
    if (n > maxEntpackt) {
      throw const MbzArchivFehler(MbzFehlerArt.zuGross, 'Der entpackte Inhalt ist zu groß.');
    }
    if (n > 10 * 1024 * 1024 && n > verhaeltnisGrenze * bytes.length) {
      throw const MbzArchivFehler(
        MbzFehlerArt.zuGross,
        'Das Verhältnis von gepackter zu entpackter Größe ist verdächtig.',
      );
    }
    out.add(stueck);
  });
  try {
    final eingang = gzip.decoder.startChunkedConversion(sink);
    const schritt = 64 * 1024;
    for (var i = 0; i < bytes.length; i += schritt) {
      final ende = i + schritt < bytes.length ? i + schritt : bytes.length;
      eingang.add(Uint8List.sublistView(bytes, i, ende));
    }
    eingang.close();
  } on MbzArchivFehler {
    rethrow;
  } on FormatException {
    throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist beschädigt (gzip).');
  } on FileSystemException {
    throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist beschädigt (gzip).');
  }
  final tar = out.takeBytes();

  // The last eight bytes of a gzip file name the CRC-32 and the length of its
  // content (RFC 1952). The decoder above does not report a file that ends
  // early; without this check a truncated download could pass as a whole backup.
  final trailer = ByteData.sublistView(bytes, bytes.length - 8);
  if (trailer.getUint32(4, Endian.little) != (tar.length & 0xffffffff) ||
      trailer.getUint32(0, Endian.little) != getCrc32(tar)) {
    throw const MbzArchivFehler(
      MbzFehlerArt.beschaedigt,
      'Die Sicherung ist abgeschnitten oder beschädigt (Prüfsumme am Ende der Datei).',
    );
  }
  return tar;
}

void _tarDurchlaufen(
  Uint8List tar, {
  required int maxEintraege,
  required void Function(_TarEintrag) beiEintrag,
}) {
  var pos = 0;
  var eintraege = 0;
  while (pos + 512 <= tar.length) {
    final kopf = Uint8List.sublistView(tar, pos, pos + 512);
    if (kopf.every((b) => b == 0)) break;
    if (!_kopfOk(kopf)) {
      throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist beschädigt (Tar-Kopf).');
    }
    eintraege++;
    if (eintraege > maxEintraege) {
      throw const MbzArchivFehler(MbzFehlerArt.zuVieleEintraege, 'Das Archiv hat zu viele Einträge.');
    }

    final typ = kopf[156];
    final ustar = _tarText(kopf, 257, 263) == 'ustar';
    final name = _tarText(kopf, 0, 100);
    final prefix = ustar ? _tarText(kopf, 345, 500) : '';
    final pfad = prefix.isNotEmpty ? '$prefix/$name' : name;
    final groesse = _oktal(kopf, 124, 136);
    if (groesse == null) {
      throw const MbzArchivFehler(
        MbzFehlerArt.beschaedigt,
        'Die Sicherung ist beschädigt (Größe im Tar-Kopf).',
      );
    }

    // Nur einfache Dateien und Ordner. Links, Geräte und Erweiterungsköpfe
    // (verlängerte Namen) lehnt die Prüfung ab, weil sie aus dem Zielordner
    // hinausführen oder Inhalte verbergen können.
    final istDatei = typ == 0x30 || typ == 0x00 || typ == 0x37;
    final istOrdner = typ == 0x35;
    if (!istDatei && !istOrdner) {
      if (typ == 0x78 || typ == 0x67 || typ == 0x4c || typ == 0x4b) {
        throw const MbzArchivFehler(
          MbzFehlerArt.verlaengerterName,
          'Das Archiv nutzt verlängerte Namen; nicht angenommen.',
        );
      }
      throw const MbzArchivFehler(
        MbzFehlerArt.sonderdatei,
        'Das Archiv enthält Links oder Sonderdateien; nicht angenommen.',
      );
    }
    final fehler = pfadFehler(pfad);
    if (fehler != null) {
      throw MbzArchivFehler(MbzFehlerArt.pfadUnsicher, 'Unsicherer Pfad im Archiv ($fehler).');
    }

    final anfang = pos + 512;
    final ende = anfang + groesse;
    if (ende > tar.length) {
      throw const MbzArchivFehler(MbzFehlerArt.beschaedigt, 'Die Sicherung ist abgeschnitten.');
    }
    final naechster = anfang + ((groesse + 511) ~/ 512) * 512;
    beiEintrag((
      kopfStart: pos,
      datenStart: anfang,
      datenEnde: ende,
      naechsterStart: naechster,
      kopf: kopf,
      pfad: pfad,
      istDatei: istDatei,
    ));
    pos = naechster;
  }
}

/// Aktivitäten in `moodle_backup.xml` (ohne Einstellungs-Kennungen `<activity>quiz_1</activity>`).
Iterable<XmlElement> _aktivitaetsElemente(XmlDocument doc) =>
    doc.findAllElements('activity').where((a) => a.getElement('modulename') != null);

String _pfadNormalisiert(String pfad) => pfad.replaceFirst(RegExp(r'^(?:\./)+'), '');

bool _kopfOk(Uint8List kopf) {
  final soll = _oktal(kopf, 148, 156);
  if (soll == null) return false;
  var summe = 0;
  for (var i = 0; i < 512; i++) {
    summe += (i >= 148 && i < 156) ? 0x20 : kopf[i];
  }
  return summe == soll;
}

Uint8List _kopfMitGroesse(Uint8List kopf, int groesse) {
  final kopie = Uint8List.fromList(kopf);
  kopie.setRange(124, 135, latin1.encode(groesse.toRadixString(8).padLeft(11, '0')));
  kopie.fillRange(148, 156, 0x20);
  final summe = kopie.fold(0, (a, b) => a + b);
  kopie.setRange(148, 155, [...latin1.encode(summe.toRadixString(8).padLeft(6, '0')), 0]);
  return kopie;
}

String _tarText(Uint8List b, int von, int bis) {
  var ende = von;
  while (ende < bis && b[ende] != 0) {
    ende++;
  }
  return latin1.decode(b.sublist(von, ende));
}

int? _oktal(Uint8List b, int von, int bis) {
  if ((b[von] & 0x80) != 0) return null;
  final s = _tarText(b, von, bis).trim();
  if (s.isEmpty) return 0;
  if (!RegExp(r'^[0-7]+$').hasMatch(s)) return null;
  return int.parse(s, radix: 8);
}

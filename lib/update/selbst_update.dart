// Linux: die installierte App ersetzt sich nach dem Klick selbst (E24, E39).
// Je Paket ein Weg; wofür es keinen gibt (Mac, .deb ohne pkexec), sagt die
// Update-Prüfung wie bisher Bescheid und öffnet die Datei im Browser.
//
//  - Installer je Benutzer (.run): Der Installer weigert sich, solange die App
//    läuft (E15). Ein Hilfsskript wartet auf ihr reguläres Ende, installiert
//    mit --still in den bisherigen Ordner und startet moocp wieder. Scheitert
//    das, legt es die alten Programmdateien zurück.
//  - AppImage: die Datei unter APPIMAGE atomar ersetzen.
//  - .deb: apt über pkexec. Das Passwort fragt das System ab, nie moocp (A2).
//
// Geladen wird nur in einen privaten Ordner und nur mit passender Prüfsumme
// (update.dart, Update.ablage).

import 'dart:io';

import 'package:path/path.dart' as p;

import '../installer/installer_logik.dart' show markeDatei, programmDateien, programmOrdner;
import '../plattform/kindprozess.dart';
import '../plattform/neustart.dart';
import '../plattform/privater_ordner.dart';
import 'update.dart';

/// Was nach [SelbstUpdate.installieren] geschieht.
enum SelbstUpdateErgebnis {
  /// Die App beendet sich regulär; die neue Version startet von selbst.
  beenden,

  /// Die Passwortabfrage wurde abgebrochen: die Datei im Browser öffnen.
  browser,
}

const _pkexec = ['/usr/bin/pkexec', '/bin/pkexec'];
const _debProgramm = '/opt/moocp/moocp';

/// Der Name ($0) des Hilfsskripts; an ihm ist sein Prozess zu erkennen.
const _helferName = 'moocp-update';

/// Darin steht die Nummer des Hilfsskripts, solange es arbeitet.
const _helferDatei = 'helfer.pid';

/// Das Hilfsskript des .run-Pakets. $1 Prozessnummer der App, $2 das geladene
/// Paket, $3 der Zielordner, $4 das Programm. Läuft die App nach 60 Sekunden
/// noch, geschieht nichts. Die Sicherung (`$2.alt.…`) bleibt nur liegen, wenn
/// sich die alten Dateien nicht zurücklegen ließen.
final _helfer = () {
  final namen = [markeDatei, ...programmDateien, ...programmOrdner].join(' ');
  return '''
marke="\${2%/*}/$_helferDatei"
echo \$\$ > "\$marke"
i=0
while kill -0 "\$1" 2>/dev/null; do
  [ "\$i" -ge 300 ] && { rm -f "\$marke"; exit 0; }
  sleep 0.2; i=\$((i+1))
done
gesichert=1
behalten=0
alt=\$(mktemp -d "\$2.alt.XXXXXX") || gesichert=0
for n in $namen; do
  if [ -e "\$3/\$n" ]; then cp -a "\$3/\$n" "\$alt/" || gesichert=0; fi
done
# Ohne vollständige Sicherung nichts anfassen.
if [ "\$gesichert" = 1 ] && ! sh "\$2" --still --ziel="\$3"; then
  for n in $namen; do
    [ -e "\$alt/\$n" ] || continue
    rm -rf "\$3/\$n" && cp -a "\$alt/\$n" "\$3/" || behalten=1
  done
fi
[ "\$behalten" = 1 ] || rm -rf "\$alt"
rm -f "\$2" "\$marke"
exec "\$4"
''';
}();

/// Wie ein Programm ausgeführt wird, auf dessen Ende gewartet wird; Tests
/// setzen ein Double ein, damit nie etwas installiert wird.
typedef ProgrammAusfuehren = Future<ProcessResult> Function(String programm, List<String> argumente);

Future<ProcessResult> _ausfuehren(String programm, List<String> argumente) =>
    prozessAusfuehren(programm, argumente, stdoutEncoding: null);

Future<Process> _starten(
  String programm,
  List<String> argumente, {
  ProcessStartMode modus = ProcessStartMode.detached,
  Map<String, String> dazu = const {},
}) => prozessStarten(programm, argumente, modus: modus, dazu: dazu);

class SelbstUpdate {
  SelbstUpdate._(this.paket, this._ziel, this._umgebung, this._starter, this._ausfuehrenMit, this._prozess);

  final UpdatePaket paket;

  /// .run: das Programm; AppImage: die Datei; .deb: das Programm unter /opt.
  final String _ziel;
  final Map<String, String> _umgebung;
  final NeustartStarter _starter;
  final ProgrammAusfuehren _ausfuehrenMit;
  final int _prozess;

  /// Der Weg für [paket] (update.dart, updatePaket), oder null: Dann bleibt es
  /// beim Hinweis mit Download im Browser. Die übrigen Angaben sind für Tests.
  static SelbstUpdate? fuer(
    UpdatePaket? paket, {
    Map<String, String>? umgebung,
    String? programm,
    bool? linux,
    bool Function(String pfad)? gibtEs,
    bool Function(String ordner)? beschreibbar,
    int? prozess,
    NeustartStarter starter = _starten,
    ProgrammAusfuehren ausfuehren = _ausfuehren,
  }) {
    if (!(linux ?? Platform.isLinux)) return null;
    final env = umgebung ?? Platform.environment;
    // Vor dem Ersetzen festhalten: Danach zeigt /proc auf „… (deleted)“.
    final exe = programm ?? Platform.resolvedExecutable;
    final vorhanden = gibtEs ?? (String pfad) => File(pfad).existsSync();
    final ziel = switch (paket) {
      UpdatePaket.run => exe,
      UpdatePaket.appImage => _ersetzbar(eigenesAppImage(env, exe), beschreibbar ?? _beschreibbar),
      UpdatePaket.deb => exe == _debProgramm && _pkexec.any(vorhanden) ? exe : null,
      UpdatePaket.dmg || null => null,
    };
    if (ziel == null) return null;
    return SelbstUpdate._(paket!, ziel, env, starter, ausfuehren, prozess ?? pid);
  }

  /// Ohne Schreibrecht im Ordner ließe sich die Datei nicht ersetzen; dann
  /// gar nicht erst anbieten.
  static String? _ersetzbar(String? datei, bool Function(String ordner) beschreibbar) =>
      datei != null && beschreibbar(p.dirname(datei)) ? datei : null;

  static bool _beschreibbar(String ordner) => prozessAusfuehrenSync('test', ['-w', ordner]).exitCode == 0;

  /// Ob gerade das Hilfsskript eines .run-Updates arbeitet. Dann muss eine neu
  /// gestartete App sofort enden: Sie räumte sonst das Paket weg, meldete das
  /// Update als gescheitert und hielte den Installer auf. Geglaubt wird nur
  /// dem eigenen privaten Ordner und nur, wenn die Nummer noch dem Skript
  /// gehört (/proc).
  static bool helferLaeuft({Map<String, String>? umgebung, String proc = '/proc'}) {
    try {
      final ordner = p.join(privatesBasisPfad(umgebung: umgebung), 'moocp_update');
      privaterOrdnerPruefen(ordner);
      final nr = int.parse(File(p.join(ordner, _helferDatei)).readAsStringSync().trim());
      return File(p.join(proc, '$nr', 'cmdline')).readAsStringSync().split('\x00').contains(_helferName);
    } catch (_) {
      return false; // Kein Ordner, keine Nummer oder kein Prozess.
    }
  }

  /// Der private Ordner für die geladene Datei; legt ihn an und prüft ihn.
  Directory ablage() => Directory(
        privaterOrdnerAnlegen(
          p.join(privatesBasisverzeichnis(umgebung: _umgebung), 'moocp_update'),
          bezeichnung: 'Der Ordner für das Update',
        ),
      );

  /// Reste früherer Updates wegräumen. Nur beim Start und nie von einer
  /// zweiten Instanz.
  void aufraeumen() {
    try {
      for (final e in ablage().listSync(followLinks: false)) {
        // Eine behaltene Sicherung ist vielleicht die einzige heile Fassung.
        if (!_istSicherung(e)) e.deleteSync(recursive: true);
      }
    } catch (_) {
      // Dann bleibt es liegen.
    }
  }

  static bool _istSicherung(FileSystemEntity e) => e is Directory && p.basename(e.path).contains('.run.alt.');

  /// Die Sicherung eines Updates, bei dem sich die alten Programmdateien nicht
  /// zurücklegen ließen; null, wenn es keine gibt.
  String? sicherung() {
    try {
      return ablage().listSync(followLinks: false).where(_istSicherung).firstOrNull?.path;
    } catch (_) {
      return null;
    }
  }

  /// Installiert die geladene und geprüfte [datei]. Wirft [UpdateFehler], wenn
  /// die bisherige Version bleibt und die App weiterläuft. Beim .run-Paket
  /// steht das Ergebnis erst nach dem Neustart fest (updateStandMelden).
  Future<SelbstUpdateErgebnis> installieren(File datei) async {
    switch (paket) {
      case UpdatePaket.run:
        await _starter(
          '/bin/sh',
          ['-c', _helfer, _helferName, '$_prozess', datei.path, p.dirname(_ziel), _ziel],
          modus: ProcessStartMode.detached,
        );
        return SelbstUpdateErgebnis.beenden;
      case UpdatePaket.appImage:
        _appImageErsetzen(datei);
      case UpdatePaket.deb:
        final r = await _ausfuehrenMit(_pkexec.first, [
          '/usr/bin/apt-get',
          'install',
          '-y',
          '--no-remove', // Nie andere Pakete entfernen.
          '--allow-downgrades', // Rückkehr zur stabilen Version (E39).
          datei.path,
        ]);
        // pkexec: 126 Abfrage geschlossen, 127 keine Berechtigung möglich.
        if (r.exitCode == 126 || r.exitCode == 127) return SelbstUpdateErgebnis.browser;
        if (r.exitCode != 0) {
          throw UpdateFehler('Das Paket ließ sich nicht installieren (apt, Code ${r.exitCode}). '
              'Vielleicht läuft gerade eine andere Installation.');
        }
      case UpdatePaket.dmg:
        throw StateError('Für den Mac gibt es keinen Selbst-Update.');
    }
    await appNeustartVorbereiten(prozess: _prozess, programm: _ziel, windows: false, starter: _starter);
    return SelbstUpdateErgebnis.beenden;
  }

  /// Nachbardatei schreiben, ausführbar machen, umbenennen: Die alte Datei
  /// bleibt bis zum letzten Schritt heil, und die laufende App behält sie offen.
  void _appImageErsetzen(File datei) {
    final neben = File('$_ziel.moocp-neu');
    try {
      datei.copySync(neben.path);
      if (prozessAusfuehrenSync('chmod', ['755', neben.path]).exitCode != 0) {
        throw FileSystemException('chmod', neben.path);
      }
      neben.renameSync(_ziel);
    } on FileSystemException {
      if (neben.existsSync()) neben.deleteSync();
      throw UpdateFehler('Die AppImage-Datei ließ sich nicht ersetzen. Die bisherige Version bleibt. '
          'Liegt sie in einem Ordner, in den Sie schreiben dürfen?');
    }
  }
}

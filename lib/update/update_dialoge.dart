// Die Oberfläche der Update-Prüfung: die Frage beim ersten Start, die
// Anzeige während der Prüfung und das Angebot mit dem Download -- für moocp
// und, mit denselben Dialogen, für Plugins (PluginPruefDialogeUi, dazu der
// Dialog, wenn die Schnittstelle eines Plugins nicht passt).
//
// Beim Start läuft das vor allem anderen (main.dart, _starten): Ein Update
// ersetzt auch die Skills, und würde die App vorher einrichten, installierte
// sie die Version, die gleich überschrieben wird (E13). Weil der MCP-Server
// zuletzt startet, reißt ein Update zu diesem Zeitpunkt auch keiner
// Sitzung eines KI-Werkzeugs die Verbindung ab.
//
// Die Anzeige „Prüfe auf Updates" erscheint erst nach einer kurzen Weile:
// Bei flottem Netz ist die Prüfung vorher durch, und niemand soll bei jedem
// Start ein Fenster aufblitzen sehen.

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../einstellungen.dart';
import '../einstellungen_ort.dart' as einstellungen_ort;
import '../nur_maus.dart';
import '../plugin/plugin_update.dart';
import '../plugin/plugins.dart';
import '../plugin/pruefsumme.dart';
import '../plugin/schnittstelle.dart';
import '../protokoll.dart';
import 'neuerungen.dart';
import 'selbst_update.dart';
import 'update.dart';

/// Wie lange die Prüfung dauern darf, bevor die App sie anzeigt.
const Duration _anzeigeAb = Duration(milliseconds: 800);

/// Why a search was started on behalf of something other than the teacher's
/// own request (E44: the print preparation on the instance is newer than the
/// one moocp knows). With an occasion the search counts as one done by hand:
/// no daily mark applies, the [reason] stands above the offer, and when nothing
/// is found (or the search fails) the teacher is told under [noUpdateTitle].
class UpdateOccasion {
  const UpdateOccasion({required this.reason, required this.noUpdateTitle, required this.noUpdateText});

  /// One sentence that says why moocp looks for an update now.
  final String reason;

  /// Title of the message when there is no newer moocp (or the search failed).
  final String noUpdateTitle;

  /// Text of that message when there is no newer moocp.
  final String noUpdateText;
}

/// Fragen (einmalig), prüfen und anbieten. Rückgabe: true, wenn ein
/// Installer gestartet wurde -- dann beendet der Aufrufer die App.
///
/// Mit [paket] (Mac, Linux, update.dart: updatePaket) und ohne [selfUpdate] bietet
/// die App nichts zum Installieren an, sondern sagt nur Bescheid: „Update
/// herunterladen" öffnet die Datei des Pakets mit [imBrowserOeffnen], und die
/// Lehrkraft spielt sie ein wie bei der Installation. Dann ist die Rückgabe
/// immer false. Mit [selfUpdate] (Linux) lädt und installiert sie nach einem Klick;
/// Rückgabe true, wenn die App sich dafür beenden muss.
///
/// [manuell] ist der Weg über „Jetzt nach Updates suchen" in den
/// Einstellungen: Dann sagt die App auch, wenn es nichts Neues gibt oder
/// die Abfrage scheitert. Beim Start bleibt beides still im Protokoll --
/// wer die App öffnet, will arbeiten, nicht von GitHub hören.
/// [occasion] (E44) searches like a search by hand, names the reason in the
/// offer and also reports when there is nothing new. With [agreedOnce] the
/// teacher has already agreed to this one search (button "Jetzt suchen" in
/// the notice): the question "Automatisch nach Updates suchen?" is skipped and
/// the setting stays as it is.
/// [rueckkehrStabil] gilt bei der Wahl von Stabil aus einer Nightly und beim
/// ausdrücklichen Wiederholen dieser Rückkehr; ohne bestehende Zustimmung
/// fragt dieser Schritt einmal nach.
Future<bool> updateSchritt(
  BuildContext context, {
  required Einstellungen einstellungen,
  required Protokoll protokoll,
  required String eigene,
  bool manuell = false,
  bool rueckkehrStabil = false,
  bool sitzungLaeuft = false,
  UpdateOccasion? occasion,
  bool agreedOnce = false,
  UpdatePaket? paket,
  SelfUpdate? selfUpdate,
  Future<void> Function(Uri adresse)? imBrowserOeffnen,
}) async {
  if (rueckkehrStabil && einstellungen.updatePruefen != true) {
    final ja = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => NurMaus(
        child: AlertDialog(
          title: const Text('Stabile Version suchen?'),
          content: const Text('moocp fragt einmal bei GitHub nach der letzten stabilen Version. '
              'GitHub erfährt Ihre IP-Adresse und den Zeitpunkt. Nichts aus Moodle wird übertragen.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Jetzt suchen')),
          ],
        ),
      ),
    );
    if (ja != true || !context.mounted) return false;
  } else if (einstellungen.updatePruefen == null && !agreedOnce) {
    final ja = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const UpdateFrageDialog(),
    );
    einstellungen.updatePruefen = ja == true;
    await _speichern(einstellungen, protokoll);
    protokoll.eintrag(
        Art.info,
        ja == true
            ? 'Update-Prüfung eingeschaltet: einmal täglich bei GitHub'
            : 'Update-Prüfung ausgeschaltet');
  }
  // „Jetzt nach Updates suchen" ist für sich eine Zustimmung: Es sucht
  // auch, wenn die tägliche Suche aus ist, aber nur dieses eine Mal.
  if (!manuell && occasion == null && !rueckkehrStabil && einstellungen.updatePruefen != true) return false;
  final jetzt = DateTime.now();
  if (!manuell && occasion == null && !rueckkehrStabil && heuteSchonGeprueft(einstellungen, jetzt)) return false;
  einstellungen.updateZuletzt = tagesdatum(jetzt);
  await _speichern(einstellungen, protokoll);

  final update = Update(protokoll, paket: paket, ablage: selfUpdate?.downloadFolder, kanal: einstellungen.updateKanal,
      etags: einstellungen.updateEtags, seiten: einstellungen.updateSeiten);
  NeueVersion? neu;
  String? fehler;
  var abgebrochen = false;
  var adressenWeg = false;
  BuildContext? anzeige;
  final uhr = Timer(_anzeigeAb, () {
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) {
        anzeige = c;
        return _PruefAnzeige(update.abbrechen);
      },
    );
  });
  try {
    neu = await update.pruefen(eigene, rueckkehrStabil: rueckkehrStabil);
  } on UpdateAbgebrochen {
    abgebrochen = true;
    protokoll.eintrag(Art.info, 'Update: Prüfung abgebrochen');
  } on UpdateAdressenWeg catch (e) {
    adressenWeg = true;
    protokoll.eintrag(Art.fehler, 'Update: ${e.meldung}');
  } on UpdateFehler catch (e) {
    fehler = e.meldung;
    protokoll.eintrag(Art.info, 'Update: Prüfung nicht möglich -- ${e.meldung}');
  } finally {
    uhr.cancel();
    await _speichern(einstellungen, protokoll);
    final offen = anzeige;
    if (offen != null && offen.mounted) Navigator.of(offen).pop();
  }
  if (!context.mounted || abgebrochen) return false;

  // Anders als eine gescheiterte Abfrage auch beim Start sichtbar: Von selbst
  // käme niemand darauf, dass keine Updates mehr ankommen. Dass die Warnung
  // höchstens einmal am Tag kommt, regelt heuteSchonGeprueft oben.
  if (adressenWeg) {
    if (rueckkehrStabil) {
      await _melden(context, 'Bei GitHub wurde keine stabile Version gefunden. '
          'Sie können in den Einstellungen „Stabile Version erneut suchen“ wählen.');
    } else {
      await showDialog<void>(context: context, builder: (_) => const UpdateAdressenWegDialog());
    }
    return false;
  }

  if (neu == null) {
    if (occasion != null) {
      await _melden(context, fehler ?? occasion.noUpdateText, titel: occasion.noUpdateTitle);
    } else if (manuell || rueckkehrStabil) {
      await _melden(context, fehler ?? (rueckkehrStabil
          ? 'Die letzte stabile Version ist für dieses System derzeit nicht verfügbar. '
              'Sie können in den Einstellungen „Stabile Version erneut suchen“ wählen.'
          : 'moocp $eigene ist die neueste Version.'));
    }
    return false;
  }
  if (selfUpdate != null) {
    var imBrowser = false;
    final los = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AngebotDialog(
        neu: neu!,
        titel: 'Version ${neu.version} ist verfügbar',
        reason: occasion?.reason,
        einleitung: 'Sie verwenden moocp $eigene.',
        hinweis: '${_selbstHinweis(selfUpdate.package)} ${wasErhaltenBleibt(neu.version)}',
        update: update,
        protokoll: protokoll,
        sitzungLaeuft: sitzungLaeuft,
        installerLaeuft: selfUpdate.package == UpdatePaket.deb
            ? 'Installiert … Das System fragt nach dem Passwort.'
            : 'Installiert …',
        fehlerText: 'Das Update ließ sich nicht installieren',
        fehlerProtokoll: 'nicht installiert',
        installieren: (datei) async {
          einstellungen.updateErwartet = neu!.version;
          await einstellungen.speichern();
          var endet = false;
          try {
            imBrowser = await selfUpdate.install(datei) == SelfUpdateResult.browser;
            endet = !imBrowser;
          } finally {
            if (!endet) {
              einstellungen.updateErwartet = null;
              await _speichern(einstellungen, protokoll);
            }
          }
          protokoll.eintrag(
              Art.info,
              imBrowser
                  ? 'Update: Installation abgebrochen'
                  : 'Update: Version ${neu!.version} wird installiert, moocp startet neu');
        },
      ),
    );
    if (los != true) {
      protokoll.eintrag(Art.info, 'Update: Version ${neu.version} jetzt nicht installiert');
      return false;
    }
    if (!imBrowser) return true;
    if (imBrowserOeffnen != null) await imBrowserOeffnen(neu.datei);
    if (context.mounted) {
      await _melden(
          context,
          'Die Installation wurde abgebrochen, moocp läuft weiter. Der Browser lädt '
          '${neu.dateiname}. Beenden Sie moocp und installieren Sie die Datei mit '
          'sudo apt install ./${neu.dateiname}.',
          titel: 'Nicht installiert');
    }
    return false;
  }
  if (paket != null) {
    final laden = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _HinweisDialog(neu: neu!, eigene: eigene, paket: paket, reason: occasion?.reason),
    );
    if (laden == true && imBrowserOeffnen != null) {
      await imBrowserOeffnen(neu.datei);
      protokoll.eintrag(Art.info, 'Update: ${neu.dateiname} im Browser zum Herunterladen geöffnet');
    } else {
      protokoll.eintrag(Art.info, 'Update: Version ${neu.version} jetzt nicht heruntergeladen');
    }
    return false;
  }
  final los = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AngebotDialog(
      neu: neu!,
      titel: 'Version ${neu.version} ist verfügbar',
      reason: occasion?.reason,
      einleitung: 'Sie verwenden moocp $eigene.',
      hinweis: 'Der Installer wird von GitHub geladen und läuft sichtbar ab. moocp schließt '
          'sich dafür und startet danach wieder. ${wasErhaltenBleibt(neu.version)}',
      update: update,
      protokoll: protokoll,
      sitzungLaeuft: sitzungLaeuft,
      installieren: (datei) => updateInstallerStarten(datei, neu!.version, einstellungen, protokoll),
    ),
  );
  // „Jetzt nicht" schreibt die App nicht weiter auf -- ins Protokoll gehört
  // es trotzdem: Es war ein Angebot da, und es wurde abgelehnt. Eine neuere
  // Version bleibt bei der nächsten Prüfung verfügbar; eine ältere stabile
  // Version nur nach erneutem ausdrücklichem Suchen in den Einstellungen.
  if (los != true) {
    protokoll.eintrag(Art.info, 'Update: Version ${neu.version} jetzt nicht installiert');
  }
  return los == true;
}

/// Was beim Selbst-Update geschieht, für das Angebot (Linux).
String _selbstHinweis(UpdatePaket paket) => switch (paket) {
      UpdatePaket.appImage => 'Die neue Version wird von GitHub geladen und geprüft. moocp ersetzt '
          'damit seine AppImage-Datei und startet neu.',
      UpdatePaket.deb => 'Das Paket wird von GitHub geladen, geprüft und mit den Rechten eines '
          'Administrators installiert; das System fragt nach dem Passwort. Danach startet moocp neu.',
      UpdatePaket.run || UpdatePaket.dmg => 'Die neue Version wird von GitHub geladen und geprüft. '
          'moocp schließt sich, installiert sie und startet wieder.',
    };

/// Linux: Nach dem Neustart läuft noch die alte Version.
Future<void> updateNichtInstalliert(BuildContext context,
        {required String version, required String eigene, String? sicherung}) =>
    _melden(
        context,
        'Version $version ließ sich nicht installieren. moocp läuft weiter mit Version $eigene. '
        'Häufige Gründe: Es läuft noch eine zweite moocp, oder der Speicherplatz reicht nicht. '
        '„Jetzt nach Updates suchen“ in den Einstellungen versucht es noch einmal.'
        '${sicherung == null ? '' : ' Die alten Programmdateien ließen sich nicht vollständig zurücklegen. '
            'Eine Sicherung liegt bis zum Abmelden unter $sicherung'}',
        titel: 'Update nicht installiert');

/// Die erste Version, die gespeicherte Anmeldedaten im jetzigen Format liest
/// (anmeldedaten.dart, E40).
const String _ersteVersionMitInstanzadresse = '0.15.0';

/// Was ein Update auf die angebotene Version [neu] behält, als Satz für die
/// Dialoge. Ist sie älter als [_ersteVersionMitInstanzadresse] (Rückkehr zur
/// stabilen Version, E39), sagt er, dass gespeicherte Passwörter danach einmal
/// neu einzugeben sind: Sie liest das Format nicht, und die alten Schlüssel
/// hat diese Version beim Speichern entfernt. Verglichen werden nur die drei
/// Zahlen: Eine Nightly der Version 0.15.0 gehört zu 0.15.0, nicht davor.
String wasErhaltenBleibt(String neu) {
  final zahlen = RegExp(r'^\d+(\.\d+){0,2}').stringMatch(neu) ?? neu;
  return versionVergleich(zahlen, _ersteVersionMitInstanzadresse) < 0
      ? 'Einstellungen und die Einrichtung der KI-Werkzeuge bleiben erhalten. Gespeicherte Passwörter '
          'müssen Sie nach der Rückkehr einmal neu eingeben.'
      : 'Einstellungen, gespeicherte Anmeldedaten und die Einrichtung der KI-Werkzeuge bleiben erhalten.';
}

Future<void> _speichern(Einstellungen e, Protokoll protokoll) async {
  try {
    await e.speichern();
  } catch (x) {
    protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${x.runtimeType})');
  }
}

Future<void> _melden(BuildContext context, String text, {String titel = 'Nach Updates gesucht'}) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titel),
        content: SizedBox(width: 420, child: Text(text)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
      ),
    );

/// Die Warnung, wenn keine der hinterlegten Update-Adressen mehr taugt.
class UpdateAdressenWegDialog extends StatelessWidget {
  const UpdateAdressenWegDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Automatische Updates sind anscheinend nicht mehr möglich.'),
      content: const SizedBox(
        width: 520,
        child: Text('Die hinterlegten Update-Adressen bei GitHub gibt es nicht mehr. moocp '
            'funktioniert weiter, findet aber keine neuen Versionen. Bitte besorgen Sie sich '
            'die aktuelle Version manuell.'),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen'))],
    );
  }
}

/// Die Frage beim ersten Start. Sie steht vor jeder Anfrage: Ohne
/// ausdrückliches Ja nimmt die App keinen Kontakt zu GitHub auf.
class UpdateFrageDialog extends StatelessWidget {
  const UpdateFrageDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Automatisch nach Updates suchen?'),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('moocp kann einmal täglich bei GitHub nachsehen, ob es eine neue Version '
              'gibt, und sie Ihnen mit ihren Neuerungen anbieten.'),
          const SizedBox(height: 12),
          const Text('Dazu fragt die App bei GitHub nur nach dem neuesten Release von moocp und der '
              'Plugins, denen Sie zugestimmt haben. '
              'GitHub erfährt dabei Ihre IP-Adresse und den Zeitpunkt. Nichts aus Moodle wird übertragen, '
              'kein Benutzername, kein Passwort: Die Prüfung hat ihre eigene Verbindung, ohne '
              'Ihre Moodle-Sitzung.'),
          const SizedBox(height: 12),
          const Text('Unabhängig davon sieht moocp bei installierten Plugins einmal täglich nach, ob der '
              'Marketplace eines zurückgerufen oder eingestellt hat.'),
          const SizedBox(height: 12),
          Text(
              'Ohne Prüfung bleibt alles, wie es ist; neue Versionen finden Sie dann selbst '
              'unter „Releases" im Repository. Ändern können Sie das jederzeit in den '
              'Einstellungen.',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Nicht suchen')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Täglich suchen')),
      ],
    );
  }
}

class _PruefAnzeige extends StatelessWidget {
  const _PruefAnzeige(this.abbrechen);
  final void Function() abbrechen;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Prüfe auf Updates'),
      content: const SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('moocp fragt bei GitHub nach der neuesten Version.'),
          SizedBox(height: 16),
          LinearProgressIndicator(),
        ]),
      ),
      actions: [TextButton(onPressed: abbrechen, child: const Text('Abbrechen'))],
    );
  }
}

/// Das Angebot und, nach dem Ja, der Download. Beides in einem Dialog: Wer
/// „Herunterladen und installieren" wählt, soll nicht noch einmal gefragt
/// werden. Derselbe Dialog für moocp und für Plugins; was nach dem Download
/// geschieht, sagt [installieren] (bei moocp: Installer starten, die App
/// beendet sich; bei einem Plugin: Installer ausführen und warten).
class _AngebotDialog extends StatefulWidget {
  const _AngebotDialog({
    required this.neu,
    required this.titel,
    required this.einleitung,
    required this.hinweis,
    required this.update,
    required this.protokoll,
    required this.installieren,
    this.sitzungLaeuft = false,
    this.reason,
    this.installerLaeuft,
    this.fehlerText = 'Der Installer ließ sich nicht starten',
    this.fehlerProtokoll = 'Installer nicht gestartet',
  });

  final NeueVersion neu;
  final String titel;
  final String einleitung;

  /// Why the offer comes up now (UpdateOccasion.reason); shown above [einleitung].
  final String? reason;

  /// Was beim Installieren geschieht, für die Lehrkraft.
  final String hinweis;
  final Update update;
  final Protokoll protokoll;
  final bool sitzungLaeuft;
  final Future<void> Function(File datei) installieren;

  /// Der Text, solange [installieren] läuft; null: kein eigener Zustand (bei
  /// moocp schließt sich der Dialog gleich nach dem Start des Installers).
  final String? installerLaeuft;

  /// Meldung bei unerwartetem Fehler in [installieren] (für die Lehrkraft und
  /// für das Protokoll).
  final String fehlerText;
  final String fehlerProtokoll;

  @override
  State<_AngebotDialog> createState() => _AngebotDialogState();
}

class _AngebotDialogState extends State<_AngebotDialog> {
  bool _laedt = false;
  bool _installiert = false;
  int _geladen = 0;
  int? _gesamt;
  String? _fehler;

  double? get _anteil {
    final g = _gesamt;
    if (g == null || g <= 0) return null;
    return (_geladen / g).clamp(0.0, 1.0);
  }

  Future<void> _holenUndStarten() async {
    setState(() {
      _laedt = true;
      _fehler = null;
    });
    try {
      final datei = await widget.update.herunterladen(widget.neu, (geladen, gesamt) {
        if (!mounted) return;
        setState(() {
          _geladen = geladen;
          _gesamt = gesamt;
        });
      });
      if (mounted) setState(() => _installiert = true);
      await widget.installieren(datei);
      if (mounted) Navigator.pop(context, true);
    } on UpdateAbgebrochen {
      widget.protokoll.eintrag(Art.info, '${widget.update.protokollName}: Download abgebrochen');
      if (mounted) Navigator.pop(context, false);
    } on UpdateFehler catch (e) {
      if (mounted) {
        setState(() {
          _laedt = false;
          _installiert = false;
          _fehler = e.meldung;
        });
      }
    } catch (e) {
      widget.protokoll.eintrag(
          Art.fehler, '${widget.update.protokollName}: ${widget.fehlerProtokoll} (${e.runtimeType})');
      if (mounted) {
        setState(() {
          _laedt = false;
          _installiert = false;
          _fehler = '${widget.fehlerText} (${e.runtimeType}).';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final text = widget.neu.beschreibung;
    return AlertDialog(
      title: Text(widget.titel),
      content: SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.reason != null) ...[
            Text(widget.reason!),
            const SizedBox(height: 12),
          ],
          Text(widget.einleitung),
          if (text.isNotEmpty) ...[
            const SizedBox(height: 12),
            _Aenderungen(text),
          ],
          const SizedBox(height: 12),
          Text(widget.hinweis, style: klein),
          if (widget.sitzungLaeuft) ...[
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, size: 18),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      'Eine laufende Sitzung im KI-Werkzeug verliert dabei die Verbindung zur App und '
                      'muss neu gestartet werden.',
                      style: klein)),
            ]),
          ],
          if (_fehler != null) ...[
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline, size: 18, color: Theme.of(context).colorScheme.error),
              const SizedBox(width: 8),
              Expanded(child: Text(_fehler!)),
            ]),
          ],
          if (_installiert && widget.installerLaeuft != null) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            Text(widget.installerLaeuft!, style: klein),
          ] else if (_laedt) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _anteil),
            const SizedBox(height: 4),
            Text(
                _anteil == null
                    ? 'Lädt … ${(_geladen / (1024 * 1024)).toStringAsFixed(1)} MB'
                    : 'Lädt … ${(_anteil! * 100).round()} %',
                style: klein),
          ],
        ]),
      ),
      // Ein laufender Installer lässt sich von hier nicht abbrechen; der
      // Dialog wartet ohne Knopf, bis er fertig ist.
      actions: _installiert && widget.installerLaeuft != null
          ? const []
          : _laedt
          ? [TextButton(onPressed: widget.update.abbrechen, child: const Text('Abbrechen'))]
          : [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Jetzt nicht')),
              FilledButton(
                onPressed: _holenUndStarten,
                child: Text(_fehler == null ? 'Herunterladen und installieren' : 'Nochmal versuchen'),
              ),
            ],
    );
  }
}

/// „Was sich ändert": der Text des Releases in einem Kasten mit Balken. Der
/// Text kann lang sein, und ohne sichtbaren Balken sieht niemand, dass
/// darunter noch etwas steht.
class _Aenderungen extends StatefulWidget {
  const _Aenderungen(this.text);
  final String text;

  @override
  State<_Aenderungen> createState() => _AenderungenState();
}

class _AenderungenState extends State<_Aenderungen> {
  final _rollen = ScrollController();

  @override
  void dispose() {
    _rollen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Was sich ändert:', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: Scrollbar(
          controller: _rollen,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _rollen,
            // Platz für den Balken, sonst liegt er auf dem Text.
            padding: const EdgeInsets.only(right: 12),
            child: Text.rich(
              TextSpan(children: [
                for (final stueck in neuerungsStuecke(widget.text))
                  TextSpan(text: stueck.text, style: stueck.fett ? const TextStyle(fontWeight: FontWeight.bold) : null),
              ]),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Mac, und Linux ohne eigenen Weg: Es gibt eine neue Version, und so kommt
/// sie auf den Rechner. Die App lädt nichts selbst; „Update herunterladen"
/// gibt die Adresse der Datei an den Browser (E24).
class _HinweisDialog extends StatelessWidget {
  const _HinweisDialog({required this.neu, required this.eigene, required this.paket, this.reason});
  final String? reason;
  final NeueVersion neu;
  final String eigene;
  final UpdatePaket paket;

  String get _anleitung => switch (paket) {
        UpdatePaket.dmg => 'Der Browser lädt ${neu.dateiname}. Beenden Sie moocp, öffnen Sie die Datei '
            'und ziehen Sie moocp auf „Programme“; die alte Version ersetzen Sie dabei. Beim '
            'ersten Start der neuen Version fragt macOS noch einmal wie bei der Installation.',
        UpdatePaket.run => 'Der Browser lädt ${neu.dateiname}. Beenden Sie moocp und führen Sie die '
            'Datei aus wie bei der Installation (sh ${neu.dateiname}).',
        UpdatePaket.appImage => 'Der Browser lädt ${neu.dateiname}. Beenden Sie moocp, machen Sie die '
            'neue Datei ausführbar und starten Sie sie statt der alten.',
        UpdatePaket.deb => 'Der Browser lädt ${neu.dateiname}. Beenden Sie moocp und installieren Sie '
            'die Datei wie bei der Installation (sudo apt install ./${neu.dateiname}).',
      };

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: Text('Version ${neu.version} ist verfügbar'),
      content: SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (reason != null) ...[
            Text(reason!),
            const SizedBox(height: 12),
          ],
          Text('Sie verwenden moocp $eigene.'),
          if (neu.beschreibung.isNotEmpty) ...[
            const SizedBox(height: 12),
            _Aenderungen(neu.beschreibung),
          ],
          const SizedBox(height: 12),
          Text(
              '$_anleitung ${wasErhaltenBleibt(neu.version)}',
              style: klein),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Jetzt nicht')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Update herunterladen')),
      ],
    );
  }
}

/// Die Dialoge der Prüfung der Plugins beim Start (plugin/plugin_update.dart,
/// pluginsPruefen): Schnittstelle passt nicht, Angebot eines Updates samt
/// Installer, keine Update-Adresse mehr. Sie stehen hier neben denen von
/// moocp, weil sie dieselben sind, nur mit dem Plugin im Titel.
class PluginPruefDialogeUi implements PluginPruefDialoge {
  PluginPruefDialogeUi(
    this.context, {
    required this.einstellungen,
    required this.protokoll,
    required this.eigene,
    this.pluginsOrdner,
    this.deinstallieren,
  });

  /// Deinstalliert ein Plugin aus einem Hinweis beim Start, mit Rückfrage
  /// (plugin_verwaltung.dart, pluginDeinstallieren); ohne Angabe fehlt der
  /// Knopf.
  final Future<bool> Function(PluginEintrag e)? deinstallieren;

  final BuildContext context;
  final Einstellungen einstellungen;
  final Protokoll protokoll;

  /// Die Version von moocp, für die Suche nach einem Update von moocp.
  final String eigene;

  /// Zielordner für Plugin-Archive (`plugins/`); null verwendet
  /// [einstellungen_ort.pluginsOrdner].
  final Directory? pluginsOrdner;

  @override
  Future<bool> schnittstelle(PluginEintrag e, {bool moocpUpdate = false, PluginUpdatePruefung? pruefung}) async {
    if (!context.mounted) return false;
    final ja = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PluginSchnittstelleDialog(eintrag: e, moocpUpdate: moocpUpdate, pruefung: pruefung),
    );
    return ja == true;
  }

  @override
  Future<bool> rueckruf(PluginEintrag e, String grund) => _vermerk(
        e,
        titel: 'Plugin „${e.anzeigename}“ wurde zurückgerufen',
        text: 'Grund: $grund\n\nDiese Version startet nicht. In den Einstellungen unter „Plugins“ können Sie '
            'auf eine neue Version aktualisieren oder das Plugin deinstallieren.'
            '${_mitSkills(e) ? '\n\nSeine Skills bietet moocp nicht mehr an. In KI-Werkzeugen bereits eingerichtete '
                      'entfernen Sie unter „KI-Werkzeuge einrichten“.' : ''}',
        bleiben: 'Schließen',
      );

  @override
  Future<bool> eingestellt(PluginEintrag e, String grund) => _vermerk(
        e,
        titel: 'Plugin „${e.anzeigename}“ ist eingestellt',
        text: 'Grund: $grund\n\nEs wird nicht mehr angeboten, läuft aber weiter. Möchten Sie es deinstallieren?',
        bleiben: 'Behalten',
      );

  bool _mitSkills(PluginEintrag e) {
    final b = e.beschreibung;
    return b != null && (b.skills.isNotEmpty || b.wahlSkills.isNotEmpty);
  }

  Future<bool> _vermerk(PluginEintrag e, {required String titel, required String text, required String bleiben}) async {
    if (!context.mounted) return false;
    final weg = deinstallieren;
    final ja = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: Text(titel),
        content: SizedBox(width: 520, child: SingleChildScrollView(child: Text(text))),
        actions: [
          if (weg != null) TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Deinstallieren …')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: Text(bleiben)),
        ],
      ),
    );
    if (ja != true || weg == null || !context.mounted) return false;
    return weg(e);
  }

  @override
  Future<bool> moocpAktualisieren() async {
    if (!context.mounted) return false;
    // Wie „Jetzt nach Updates suchen“: Der Klick ist das Ja zu genau dieser
    // einen Suche.
    return updateSchritt(context, einstellungen: einstellungen, protokoll: protokoll, eigene: eigene, manuell: true);
  }

  @override
  Future<PluginGepruefteInstallation?> angebot(PluginUpdatePruefung p) async {
    final neu = p.neu;
    final b = p.eintrag.beschreibung;
    if (neu == null || b == null || !context.mounted) return null;
    PluginGepruefteInstallation? installiert;
    final los = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AngebotDialog(
        neu: neu,
        titel: 'Plugin „${b.name}“: Version ${neu.version} ist verfügbar',
        einleitung: 'Sie verwenden das Plugin „${b.name}“ in Version ${b.version}.',
        hinweis: 'Das Archiv des Plugins wird von GitHub geladen, geprüft und installiert. '
            'Ändern sich die Rechte des Plugins, fragt moocp danach neu um Zustimmung.',
        installerLaeuft: 'Das Plugin-Archiv wird geprüft und installiert …',
        fehlerText: 'Das Plugin-Update ließ sich nicht installieren',
        fehlerProtokoll: 'Installation fehlgeschlagen',
        update: p.update,
        protokoll: protokoll,
        installieren: (datei) async {
          String? vorher;
          try {
            vorher = (await pluginPruefsummeUndVerknuepfungen(Directory(p.eintrag.pfad))).summe;
          } catch (_) {
            // Ohne Prüfsumme des Stands davor fragt die Zustimmung neu.
          }
          final ergebnis = await pluginArchivUpdateAusfuehren(
            datei,
            p.eintrag,
            neu.version,
            protokoll,
            pluginsOrdner: pluginsOrdner ?? Directory(einstellungen_ort.pluginsOrdner),
          );
          installiert = PluginGepruefteInstallation(vorher: vorher, nachher: ergebnis.pruefsumme);
        },
      ),
    );
    if (los != true) {
      protokoll.eintrag(Art.info, '${pluginUpdateName(b)}: Version ${neu.version} jetzt nicht installiert');
      return null;
    }
    return installiert;
  }

  @override
  Future<void> adressenWeg(PluginUpdatePruefung p) async {
    final b = p.eintrag.beschreibung;
    if (b == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(pluginUpdateNichtMoeglich(b, 'keine Update-Adresse mehr')),
        content: SizedBox(
          width: 520,
          child: Text('${p.fehler ?? ''} Das Plugin funktioniert in seiner jetzigen Version weiter, '
              'moocp findet aber keine neuen Versionen. Bitte wenden Sie sich an den Autor des Plugins.'),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
      ),
    );
  }
}

/// Der Dialog, wenn die Schnittstellenversion eines Plugins nicht passt: welche
/// Seite zu alt ist, dass das Plugin ausbleibt, und, wenn es eines gibt, das
/// Angebot eines Updates dieser Seite. Rückgabe: true, wenn die Lehrkraft das
/// Update will.
class PluginSchnittstelleDialog extends StatelessWidget {
  const PluginSchnittstelleDialog({required this.eintrag, this.moocpUpdate = false, this.pruefung, super.key});

  final PluginEintrag eintrag;
  final bool moocpUpdate;
  final PluginUpdatePruefung? pruefung;

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final neu = pruefung?.neu;
    final (String folge, String? knopf) = switch (eintrag.unpassend) {
      SchnittstellenUrteil.moocpZuAlt when moocpUpdate => (
          'Ein Update von moocp kann das beheben.',
          'Nach einem Update von moocp suchen',
        ),
      SchnittstellenUrteil.moocpZuAlt => ('Ein Update von moocp kann das beheben; diese Version von moocp '
            'sucht aber nicht selbst danach. Eine neue Version finden Sie unter „Releases“ im Repository.', null),
      _ when neu != null => (
          'Für das Plugin gibt es Version ${neu.version}; ein Update kann das beheben.',
          'Update des Plugins ansehen …',
        ),
      _ when pruefung?.fehler != null => (
          'Ein Update des Plugins kann das beheben, moocp konnte aber nicht danach suchen '
              '(${pruefung!.fehler}). Wenden Sie sich an den Autor des Plugins.',
          null,
        ),
      _ => (
          'Ein Update des Plugins kann das beheben; moocp kennt keine neuere Version. '
              'Wenden Sie sich an den Autor des Plugins.',
          null,
        ),
    };
    return AlertDialog(
      title: Text('Plugin „${eintrag.anzeigename}“ bleibt aus'),
      content: SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(eintrag.fehler ?? ''),
          const SizedBox(height: 12),
          Text(folge),
          const SizedBox(height: 12),
          Text('Ohne Update startet moocp das Plugin nicht und läuft ohne es weiter.', style: klein),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Ohne das Plugin weiter')),
        if (knopf != null) FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(knopf)),
      ],
    );
  }
}

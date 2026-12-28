import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'codewarnung_dialog.dart';
import 'datenschutz_dialog.dart';
import 'freigabe.dart';
import 'freigabe_sammelinhalt.dart';
import 'moodle/zeilenvergleich.dart';
import 'nur_maus.dart';
import 'plattform/kindprozess.dart';
import 'plattform/zwischenablage.dart';

class FreigabeDialog extends StatefulWidget {
  const FreigabeDialog(
    this.anfrage,
    this.freigaben, {
    this.profilname,
    this.mcpName,
    this.browser = imBrowserOeffnen,
    this.dateimanager = imDateimanagerOeffnen,
    this.zwischenablage = alsHtmlKopieren,
    super.key,
  });
  final FreigabeAnfrage anfrage;

  /// Profilname und MCP-Name unter dem Titel, nur mit mehreren Profilen.
  final String? profilname;
  final String? mcpName;

  /// Für die Frist und den Zähler der wartenden Anfragen, der sich ändert,
  /// während der Dialog offen ist.
  final Freigaben freigaben;

  /// Öffnen [FreigabeAnfrage.oeffnen] und [FreigabeAnfrage.ordner] und
  /// kopieren; im Test ersetzt.
  final Future<void> Function(Uri) browser;
  final Future<void> Function(String) dateimanager;
  final Future<void> Function(String) zwischenablage;

  @override
  State<FreigabeDialog> createState() => _FreigabeDialogState();
}

/// Die Übergabe (Knöpfe zum Öffnen und Kopieren) sieht anders aus als eine
/// Freigabe: Sie kommt oft direkt nach „Änderung speichern?", an derselben
/// Stelle, und ein Blick genügte sonst, um den Abschlussknopf für „Speichern"
/// zu halten -- die App läse dann zurück, obwohl niemand gespeichert hat.
/// Deshalb ein farbiges Band, nummerierte Schritte mit Haken, ein Knopf in
/// eigener Farbe, und der erst, wenn jedes Feld kopiert und jede Einstellung
/// abgehakt ist -- ohne das kann niemand im Browser den neuen Stand
/// gespeichert haben.
///
/// Die Schritte gehen der Reihe nach, jeder gibt den nächsten frei: Wer erst
/// einfügt und dann eine neue Datei hineinzieht, hat sie doppelt im Text
/// (gemessen); hineingezogen vor dem Einfügen ersetzt das Einfügen sie.
/// Beim zweiten Blick (schritteVerlangt aus) ist alles frei.
class _FreigabeDialogState extends State<FreigabeDialog> {
  FreigabeAnfrage get anfrage => widget.anfrage;
  Freigaben get freigaben => widget.freigaben;
  String? get profilname => widget.profilname;
  String? get mcpName => widget.mcpName;

  bool _geoeffnet = false;
  bool _ordnerOffen = false;
  final _kopiert = <String>{};
  final _abgehakt = <int>{};

  /// Scrolls the facts above a list to be ticked off.
  final _factsScroll = ScrollController();

  /// Whether the end of the list of operations of a collective approval has
  /// been on screen (CollectiveContent): "Freigeben" waits for it, so no
  /// operation is approved unseen.
  bool _listEnd = false;

  @override
  void dispose() {
    _factsScroll.dispose();
    super.dispose();
  }

  /// Die Nummern der Schritte: Formular, Ordner, Abhaken, Kopieren,
  /// Speichern -- je nachdem, welche es gibt.
  ({int ordner, int abhaken, int kopieren, int speichern}) get _nr {
    final ordner = (anfrage.oeffnen != null ? 1 : 0) + 1;
    final abhaken = ordner + (anfrage.ordner != null ? 1 : 0);
    final kopieren = abhaken + anfrage.abhaken.length;
    return (
      ordner: ordner,
      abhaken: abhaken,
      kopieren: kopieren,
      speichern: kopieren + anfrage.kopieren.length,
    );
  }

  bool get _ordnerFrei =>
      !anfrage.schritteVerlangt || anfrage.oeffnen == null || _geoeffnet;
  double _schrift(BuildContext context) => MediaQuery.textScalerOf(context).scale(1);

  bool get _abhakenFrei =>
      _ordnerFrei &&
      (!anfrage.schritteVerlangt || anfrage.ordner == null || _ordnerOffen);
  bool get _kopierenFrei =>
      _abhakenFrei &&
      (!anfrage.schritteVerlangt || _abgehakt.length == anfrage.abhaken.length);
  bool get _allesGetan =>
      _kopierenFrei &&
      (!anfrage.schritteVerlangt ||
          anfrage.kopieren.every((k) => _kopiert.contains(k.$1)));

  @override
  Widget build(BuildContext context) {
    // Die Datenschutzwarnung sieht anders aus als jede Freigabe und hat
    // eigene Knöpfe (datenschutz_dialog.dart); sonst gilt hier dasselbe.
    if (anfrage.datenschutz != null) {
      return DatenschutzwarnungDialog(anfrage, freigaben, profilname: profilname, mcpName: mcpName);
    }
    // Ebenso die Codewarnung (E43): rot, mit den Befunden und der Begründung.
    if (anfrage.codewarnung != null) {
      return CodewarnungDialog(anfrage, freigaben, profilname: profilname, mcpName: mcpName);
    }
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12);
    Widget zeile(Zeile z) {
      final (zeichen, farbe) = switch (z.art) {
        ZeilenArt.weg => ('− ', const Color(0x33E53935)),
        ZeilenArt.neu => ('+ ', const Color(0x3343A047)),
        ZeilenArt.gleich => ('  ', Colors.transparent),
        ZeilenArt.ausgelassen => ('  ', Colors.transparent),
      };
      return Container(
        color: farbe,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(
          '$zeichen${z.text}',
          style: z.art == ZeilenArt.ausgelassen
              ? mono.copyWith(fontStyle: FontStyle.italic, color: Colors.grey)
              : mono,
        ),
      );
    }

    final collective = anfrage.operations.isNotEmpty;
    final listOk = !collective || _listEnd;
    final gross =
        anfrage.vergleich.isNotEmpty ||
        anfrage.bilder.isNotEmpty ||
        anfrage.links.isNotEmpty ||
        anfrage.operations.isNotEmpty;
    final knoepfe = anfrage.uebergabe;
    // Ohne Zeilenvergleich und Bilder gehört der Platz den Verweisen: Punkte
    // und Verweise scrollen zusammen, die Bestätigung darunter bleibt stehen.
    final linksFuellen =
        anfrage.links.isNotEmpty &&
        !knoepfe &&
        anfrage.vergleich.isEmpty &&
        anfrage.bilder.isEmpty;
    // Eine Bestätigung außerhalb der Übergabe (etwa vor dem Löschen eines
    // ganzen Kurses): Der Abschlussknopf geht erst, wenn jede abgehakt ist.
    final bestaetigen = !knoepfe && anfrage.abhaken.isNotEmpty;
    // Die Haken zu einer Liste (etwa der Löschliste) stehen hinter ihr im selben
    // Scrollbereich: Anklickbar sind sie erst, wenn ihr Ende sichtbar ist.
    final linksBestaetigen = bestaetigen && anfrage.links.isNotEmpty;
    // Mit Verweisen nimmt der Inhalt, was das Fenster hergibt, statt fester
    // Höhe: Löschliste und Zielbeitrag sollen ohne Scrollen zu sehen sein.
    final linksZeigen = !knoepfe && !collective && anfrage.links.isNotEmpty;
    const orange = Color(0xFFE65100);
    const rot = Color(0xFFB71C1C);
    Widget linkGruppe(FreigabeLinkGruppe g) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (g.warnung) ...[
                const Icon(Icons.warning_amber_rounded, color: rot, size: 20),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  g.titel,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: g.warnung ? rot : null,
                  ),
                ),
              ),
            ],
          ),
          for (final l in g.links)
            InkWell(
              onTap: () => widget.browser(l.adresse),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Icon(Icons.open_in_new, size: 14),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: l.text,
                              style: TextStyle(
                                decoration: TextDecoration.underline,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                            if (l.warnung != null)
                              TextSpan(
                                text: '  –  ${l.warnung}',
                                style: const TextStyle(color: rot),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    Widget schritt(int n, Widget inhalt, {bool? getan}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: getan == true
                ? const Icon(Icons.check_circle, color: Colors.green, size: 20)
                : Text(
                    '$n.',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
          Flexible(child: inhalt),
        ],
      ),
    );
    // Die Haken zum Bestätigen; jeder bleibt anklickbar, solange der Bereich scrollt.
    // Material statt DecoratedBox: Ein Hintergrund zwischen Material und ListTile
    // verdeckte dessen Tintenwirkung (Flutter weist darauf hin).
    Widget tickBox() => Material(
      color: const Color(0x14B71C1C),
      shape: const RoundedRectangleBorder(side: BorderSide(color: rot)),
      child: Column(
        children: [
          for (final (i, text) in anfrage.abhaken.indexed)
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _abgehakt.contains(i),
              title: Text(
                text,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onChanged: !_abhakenFrei
                  ? null
                  : (an) => setState(
                      () => an == true ? _abgehakt.add(i) : _abgehakt.remove(i),
                    ),
            ),
        ],
      ),
    );
    Widget punkteUndLinks() {
      final inhalt = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in anfrage.punkte) Text('•  $p'),
          for (final g in anfrage.links) linkGruppe(g),
          if (linksBestaetigen) ...[const SizedBox(height: 8), tickBox()],
        ],
      );
      // A collective approval scrolls as one (CollectiveContent).
      if (collective) return inhalt;
      if (!linksBestaetigen) return SingleChildScrollView(child: inhalt);
      // Lists to be ticked off: many lines in a small box, so the scrollbar
      // stays visible and shows that there is more.
      return Scrollbar(
        controller: _factsScroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _factsScroll,
          padding: const EdgeInsets.only(right: 12),
          child: inhalt,
        ),
      );
    }
    // Profile and calling plugin, under the title.
    final herkunft = <Widget>[
      if (profilname != null)
        Text(
          '$profilname ($mcpName)',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      // Ruft ein Plugin ein eingebautes Werkzeug auf, sieht die
      // Lehrkraft hier, dass nicht die KI direkt fragt (E35).
      if (anfrage.aufrufer case final aufrufer?)
        Row(
          children: [
            const Icon(Icons.extension, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Aufgerufen vom $aufrufer, nicht direkt von der KI',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ],
        ),
    ];
    // A collective approval in a small or narrow window or with large text:
    // title, margins and buttons would leave no room for the list. Then the
    // dialog moves closer to the edges, the title takes two lines at most, and
    // what stands under it and the whole title scroll with the list.
    final size = MediaQuery.sizeOf(context);
    final compact =
        collective &&
        (size.height < 450 * _schrift(context) || size.width < 600 * _schrift(context));
    // Purpose and text of the plugin.
    final intro = <Widget>[
      if (anfrage.grund != null) ...[
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'Wozu: ',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              TextSpan(text: anfrage.grund),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
      // Bittet ein Plugin um eine Freigabe, stammen Titel und Text von
      // ihm: als reiner Text gezeigt und als ungeprüft gekennzeichnet,
      // damit die Lehrkraft sie nicht für eine Übersicht von moocp hält.
      if (anfrage.vomPlugin case final text?) ...[
        Text(
          'Titel und Beschreibung stammen vom ${anfrage.aufrufer ?? 'Plugin'}; moocp hat sie nicht geprüft:',
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        // In a collective approval it scrolls with everything else, indented
        // on its own background like the lines of the plugin in the list, so
        // it never looks like a fact of moocp.
        if (collective)
          Container(
            margin: const EdgeInsets.only(left: 16),
            padding: const EdgeInsets.all(8),
            color: Colors.black12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (compact) ...[
                  Text(anfrage.titel, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                ],
                Text(text),
              ],
            ),
          )
        else
          Flexible(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.black26),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(8),
                child: Text(text),
              ),
            ),
          ),
        const SizedBox(height: 8),
      ],
    ];
    final footer = <Widget>[
      const SizedBox(height: 8),
      Text(
        'Ohne Entscheidung innerhalb von ${restfristText(anfrage.ablauf, freigaben.frist)} ${anfrage.ohneEntscheidung}.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      // Nach der Entscheidung kommt der nächste Dialog -- die Lehrkraft
      // soll das vorher wissen, nicht erst überrascht werden.
      ListenableBuilder(
        listenable: freigaben,
        builder: (context, _) => switch (freigaben.wartend) {
          0 => const SizedBox.shrink(),
          final n => Text(
            n == 1
                ? '1 weitere Anfrage wartet.'
                : '$n weitere Anfragen warten.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        },
      ),
    ];
    // Entschieden wird nur mit der Maus (nur_maus.dart).
    return NurMaus(
      child: AlertDialog(
        backgroundColor: knoepfe ? const Color(0xFFFFF3E0) : null,
        insetPadding: compact ? const EdgeInsets.all(8) : null,
        titlePadding: compact ? const EdgeInsets.fromLTRB(16, 12, 16, 0) : null,
        contentPadding: compact ? const EdgeInsets.fromLTRB(16, 8, 16, 8) : null,
        actionsPadding: compact ? const EdgeInsets.fromLTRB(16, 0, 16, 8) : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            knoepfe
                ? Row(
                    children: [
                      const Icon(Icons.front_hand, color: orange, size: 32),
                      const SizedBox(width: 12),
                      Expanded(child: Text(anfrage.titel)),
                    ],
                  )
                : Text(
                    anfrage.titel,
                    maxLines: compact ? 2 : null,
                    overflow: compact ? TextOverflow.ellipsis : null,
                  ),
            if (!compact) ...herkunft,
          ],
        ),
        // Der kleine Dialog braucht Platz für eine volle Liste, den Satz zur
        // Frist und den Zähler darunter, auch bei 125 % Schriftgröße
        // (freigabe_test.dart); die großen fangen den Zähler im Zeilenvergleich
        // oder in den Bildern auf.
        content: SizedBox(
          width: gross || knoepfe ? 900 : 620,
          // Die Übergabe kommt nur bei geändertem Text, also immer mit
          // Zeilenvergleich; der gibt den Schritten Platz ab.
          // Mit Haken (ohne Übergabe) bekommt der Inhalt die volle Höhe, die das
          // Fenster hergibt (SizedBox wird auf den freien Platz gekürzt): Punkte
          // und Haken scrollen in einem eigenen Bereich über den Knöpfen.
          height: linksZeigen
              ? null
              : anfrage.bilder.isNotEmpty
              ? 680
              : gross || knoepfe || bestaetigen
              ? 560
              : anfrage.vomPlugin != null
              ? 360
              // Eine Bestätigung zum Abhaken (mehrzeilig, fett) unter den Punkten braucht
              // ihren Platz zusätzlich, auch bei größerer Schrift, sonst läuft der Dialog
              // unten über.
              : bestaetigen
              ? (264 + 110 * anfrage.abhaken.length * _schrift(context) * _schrift(context))
                    .clamp(264, 720)
                    .toDouble()
              : 264,
          child: collective
              ? CollectiveContent(
                  summary: CollectiveSummary(anfrage.operations),
                  operations: anfrage.operations,
                  origin: compact ? [...herkunft, const SizedBox(height: 8)] : const [],
                  intro: intro,
                  listNote:
                      'Adresse und Felder: von moocp ermittelt. '
                      '${anfrage.operations.length == 1 ? 'Zeile' : 'Zeilen'}: '
                      '${anfrage.aufrufer ?? 'Plugin'}, ungeprüft.',
                  facts: punkteUndLinks(),
                  footer: footer,
                  onListEnd: () => setState(() => _listEnd = true),
                )
              : Column(
            mainAxisSize: linksZeigen ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...intro,
              // Bei einer Freigabe über viele Objekte (etwa mehrere Aktivitäten)
              // viele Punkte: Sie scrollen für sich,
              // damit der Zeilenvergleich darunter sichtbar bleibt.
              if (bestaetigen && anfrage.links.isEmpty)
                // Punkte, Moodles Text und alle Haken scrollen zusammen; die
                // Knöpfe darunter liegen nie darüber, und jeder Haken bleibt
                // erreichbar, wie viele es auch sind.
                Expanded(
                  flex: anfrage.vergleich.isEmpty && anfrage.bilder.isEmpty
                      ? 1
                      : 2,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final p in anfrage.punkte) Text('•  $p'),
                        const SizedBox(height: 8),
                        tickBox(),
                      ],
                    ),
                  ),
                )
              else if (linksFuellen)
                Flexible(child: punkteUndLinks())
              else if (linksZeigen)
                // Über dem Quelltext oder den Bildern: so hoch wie nötig, in
                // kleinen Fenstern gedeckelt, damit darunter Platz bleibt.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        math.max(0, MediaQuery.sizeOf(context).height - 300) *
                        0.6,
                  ),
                  child: punkteUndLinks(),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: knoepfe
                        ? 72
                        : gross
                        ? 200
                        : 180,
                  ),
                  child: punkteUndLinks(),
                ),
              if (knoepfe) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  color: orange,
                  child: Text(
                    'Jetzt sind Sie dran: Die App kann hier nicht selbst speichern.'
                    '${anfrage.schritteVerlangt ? ' Der Reihe nach: Jeder Schritt gibt den nächsten frei.' : ''}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Die Schritte scrollen für sich, wenn der Platz nicht reicht
                // (125 % Schrift, viele Felder); der Zeilenvergleich bleibt sichtbar.
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (anfrage.oeffnen != null)
                          schritt(
                            1,
                            getan: _geoeffnet,
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.open_in_new, size: 18),
                                label: const Text('Formular in Moodle öffnen'),
                                onPressed: () {
                                  unawaited(widget.browser(anfrage.oeffnen!));
                                  setState(() => _geoeffnet = true);
                                },
                              ),
                            ),
                          ),
                        // Neue Dateien zuerst: Hineingezogen legt Moodle sie unter
                        // ihrem Namen ab (gemessen), und der eingefügte Inhalt
                        // findet sie danach.
                        if (anfrage.ordner != null)
                          schritt(
                            _nr.ordner,
                            getan: _ordnerOffen,
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.folder_open, size: 18),
                                label: const Text(
                                  'Ordner mit den neuen Dateien öffnen',
                                ),
                                onPressed: !_ordnerFrei
                                    ? null
                                    : () {
                                        unawaited(widget.dateimanager(anfrage.ordner!));
                                        setState(() => _ordnerOffen = true);
                                      },
                              ),
                            ),
                          ),
                        for (final (i, text) in anfrage.abhaken.indexed)
                          schritt(
                            _nr.abhaken + i,
                            getan: _abgehakt.contains(i),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _abgehakt.contains(i),
                              title: Text(text),
                              onChanged: !_abhakenFrei
                                  ? null
                                  : (an) => setState(
                                      () => an == true
                                          ? _abgehakt.add(i)
                                          : _abgehakt.remove(i),
                                    ),
                            ),
                          ),
                        for (final (i, (beschriftung, text))
                            in anfrage.kopieren.indexed)
                          schritt(
                            _nr.kopieren + i,
                            getan: _kopiert.contains(beschriftung),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.content_copy, size: 18),
                                label: Text(
                                  '„$beschriftung" kopieren, im Editor dieses Feldes alles markieren '
                                  '($_strg+A) und einfügen ($_strg+V)'
                                  '${anfrage.ordner != null ? ' -- das ersetzt auch das Hineingezogene' : ''}',
                                ),
                                onPressed: !_kopierenFrei
                                    ? null
                                    : () async {
                                        try {
                                          await widget.zwischenablage(text);
                                        } finally {
                                          if (mounted) {
                                            setState(
                                              () => _kopiert.add(beschriftung),
                                            );
                                          }
                                        }
                                      },
                              ),
                            ),
                          ),
                        schritt(
                          _nr.speichern,
                          const Text(
                            'Im Browser speichern; fragt der Schutzdienst, bestätigen.',
                          ),
                        ),
                        schritt(
                          _nr.speichern + 1,
                          Text('Erst dann hier „${anfrage.knopf}".'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (anfrage.vergleich.isNotEmpty) ...[
                Text(
                  'Quelltext, vorher (−) und nachher (+):',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black12),
                    ),
                    child: SelectionArea(
                      child: ListView(
                        children: [for (final z in anfrage.vergleich) zeile(z)],
                      ),
                    ),
                  ),
                ),
              ] else if (anfrage.bilder.isNotEmpty) ...[
                Text(
                  'Genau diese Bilder gehen weiter:',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black12),
                    ),
                    child: ListView(
                      children: [
                        for (final b in anfrage.bilder)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Image.memory(b, fit: BoxFit.fitWidth),
                          ),
                      ],
                    ),
                  ),
                ),
              ] else if (!linksFuellen &&
                  !(bestaetigen && anfrage.links.isEmpty))
                const Spacer(),
              ...footer,
            ],
          ),
        ),
        actions: [
          // Die Knöpfe nehmen erst nach der Sperrzeit etwas an (siehe Sperrzeit).
          Sperrzeit(
            builder: (bereit) => OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              overflowSpacing: 8,
              children: [
                // Says why the button is locked, for the eyes and for screen
                // readers alike; beside the buttons, above them if it does
                // not fit there (squeezed into the rest of the row it grew so
                // tall that nothing was left for the list).
                if (!listOk)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        '„${anfrage.knopf}“ erst nach dem Ende der Liste.',
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                OutlinedButton(
                  onPressed: bereit
                      ? () => Navigator.of(context).pop(false)
                      : null,
                  child: Text(anfrage.ablehnen),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: listOk
                      ? ''
                      : 'Erst die Liste bis zum Ende scrollen.',
                  child: FilledButton(
                    style: knoepfe
                        ? FilledButton.styleFrom(backgroundColor: orange)
                        : null,
                    onPressed:
                        bereit &&
                            listOk &&
                            (!(knoepfe || bestaetigen) || _allesGetan)
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    child: Text(anfrage.knopf),
                  ),
                ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Die Taste, die auf dieser Plattform kopiert und einfügt, für die Schritte
/// der Übergabe.
String get _strg => Platform.isMacOS ? 'Cmd' : 'Strg';

/// Öffnet eine Seite in Moodle im Standardbrowser -- dort ist die Lehrkraft
/// selbst angemeldet; die Sitzung der App geht nicht mit. Nur https: Die
/// Adresse geht an die Shell des Systems, und die führte anderes auch aus.
/// Plattformverzweigung am Rand (E29).
Future<void> imBrowserOeffnen(Uri adresse) async {
  if (adresse.scheme != 'https') return;
  final (programm, argumente) = Platform.isWindows
      ? ('rundll32', ['url.dll,FileProtocolHandler', adresse.toString()])
      : Platform.isMacOS
      ? ('open', [adresse.toString()])
      : ('xdg-open', [adresse.toString()]);
  await prozessStarten(programm, argumente, modus: ProcessStartMode.detached);
}

/// Öffnet einen Ordner im Dateimanager (Explorer, Finder), damit die
/// Lehrkraft Dateien daraus in den Editor im Browser zieht. Nur ein
/// vorhandener Ordner.
Future<void> imDateimanagerOeffnen(String ordner) async {
  if (!Directory(ordner).existsSync()) return;
  final programm = Platform.isWindows
      ? 'explorer'
      : Platform.isMacOS
      ? 'open'
      : 'xdg-open';
  await prozessStarten(programm, [ordner], modus: ProcessStartMode.detached);
}

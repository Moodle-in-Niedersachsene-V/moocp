// Zustand eines Plugins (E42, Schnittstelle Version 2): Ein laufendes Plugin
// meldet jederzeit ohne Kontext `in_ordnung`, `hinweis` oder `problem`, mit
// kurzem Text (höchstens 500 Zeichen) und wahlweise einem Zeitpunkt `bis`
// (ISO-8601). Auch die App selbst kann für ein Plugin einen Zustand setzen
// (z. B. `problem` bei ungültigen Verknüpfungen im Plugin-Ordner).
//
// Der Text geht nur an die Lehrkraft (Dialog „Plugins“ und Problem-Bericht),
// nie an die KI und nie ins Protokoll; eine Datenschutzprüfung braucht er
// deshalb nicht. Mit dem Ende des Plugins verfällt seine gemeldete Angabe.

import 'package:flutter/foundation.dart';

import 'klartext.dart';
import 'plugins.dart';

/// Höchstlänge des Zustandstexts in Zeichen.
const zustandTextHoechstens = 500;

/// Die drei möglichen Zustandsarten eines Plugins.
enum PluginZustandsart {
  inOrdnung('in_ordnung', 'In Ordnung'),
  hinweis('hinweis', 'Hinweis'),
  problem('problem', 'Problem');

  const PluginZustandsart(this.wert, this.anzeige);

  /// Der Wert im JSON von `/v1/zustand`.
  final String wert;

  /// Die deutsche Beschriftung für die Oberfläche.
  final String anzeige;

  /// Liest eine Zustandsart aus dem JSON-Feld `zustand`; null, wenn ungültig.
  static PluginZustandsart? ausWert(Object? wert) {
    if (wert is! String) return null;
    for (final art in values) {
      if (art.wert == wert) return art;
    }
    return null;
  }
}

/// Eine einzelne Zustandsmeldung eines Plugins oder der App für ein Plugin.
class PluginZustandsmeldung {
  const PluginZustandsmeldung({
    required this.art,
    required this.text,
    this.bis,
    this.vonApp = false,
  });

  final PluginZustandsart art;

  /// Reiner Text, höchstens [zustandTextHoechstens] Zeichen, ohne Steuer- und
  /// Richtungszeichen. Nie für Protokoll oder KI.
  final String text;

  /// Wahlweiser Zeitpunkt, bis zu dem der Zustand gilt; danach zeigt moocp ihn
  /// als abgelaufen.
  final DateTime? bis;

  /// Ob die Meldung von moocp selbst stammt (z. B. ungültige Verknüpfung) und
  /// nicht vom laufenden Plugin über `/v1/zustand`.
  final bool vonApp;

  /// Ob [bis] gesetzt und bereits überschritten ist.
  bool abgelaufen(DateTime jetzt) => bis != null && jetzt.isAfter(bis!);

  /// Parst und bereinigt eine Anfrage an `/v1/zustand`. Liefert entweder
  /// `meldung` oder einen deutschen Fehlergrund `fehler` (ohne den Text des
  /// Plugins zu wiederholen).
  static ({PluginZustandsmeldung? meldung, String? fehler}) parsen(Map<String, Object?> daten) {
    final art = PluginZustandsart.ausWert(daten['zustand']);
    if (art == null) {
      return (
        meldung: null,
        fehler: 'zustand fehlt oder ist ungültig: erlaubt sind „in_ordnung“, „hinweis“ oder „problem“.',
      );
    }
    final rohText = daten['text'];
    final text = rohText is String ? mehrzeilig(rohText, zustandTextHoechstens) : '';
    if (text.isEmpty) {
      return (meldung: null, fehler: 'text fehlt: ein kurzer Text zum Zustand (höchstens $zustandTextHoechstens Zeichen).');
    }
    DateTime? bis;
    final rohBis = daten['bis'];
    if (rohBis != null) {
      if (rohBis is! String || rohBis.trim().isEmpty) {
        return (meldung: null, fehler: 'bis muss ein gültiger Zeitpunkt im Format ISO-8601 sein.');
      }
      bis = DateTime.tryParse(rohBis.trim());
      if (bis == null) {
        return (meldung: null, fehler: 'bis muss ein gültiger Zeitpunkt im Format ISO-8601 sein.');
      }
    }
    return (meldung: PluginZustandsmeldung(art: art, text: text, bis: bis), fehler: null);
  }
}

/// Hält die aktuellen Zustandsmeldungen aller Plugins im Arbeitsspeicher und
/// benachrichtigt die Oberfläche bei jeder Änderung.
///
/// Getrennt nach Herkunft:
/// - Meldungen laufender Plugins über `/v1/zustand` (nach Kurzname); sie
///   verfallen, sobald das Plugin endet oder abgemeldet wird.
/// - Meldungen der App selbst (nach Ordnername, z. B. #437 bei ungültigen
///   Verknüpfungen); sie bleiben auch ohne laufendes Plugin sichtbar, bis die
///   App sie wieder entfernt oder das Plugin erfolgreich startet.
class PluginZustaende extends ChangeNotifier {
  final _vonPlugin = <String, PluginZustandsmeldung>{};
  final _vonApp = <String, PluginZustandsmeldung>{};

  /// Speichert eine Zustandsmeldung eines laufenden Plugins.
  void melden(String kurzname, PluginZustandsmeldung meldung) {
    _vonPlugin[kurzname] = meldung;
    notifyListeners();
  }

  /// Entfernt die gemeldete Angabe eines Plugins (z. B. nach Ende/Absturz).
  void entfernen(String kurzname) {
    if (_vonPlugin.remove(kurzname) != null) notifyListeners();
  }

  /// Entfernt alle von Plugins gemeldeten Zustände (z. B. beim Beenden der App).
  void allePluginMeldungenEntfernen() {
    if (_vonPlugin.isEmpty) return;
    _vonPlugin.clear();
    notifyListeners();
  }

  /// Setzt einen Zustand von App-Seite für das Plugin im Ordner [ordner].
  void appSetzen(String ordner, PluginZustandsmeldung meldung) {
    _vonApp[ordner] = PluginZustandsmeldung(
      art: meldung.art,
      text: mehrzeilig(meldung.text, zustandTextHoechstens),
      bis: meldung.bis,
      vonApp: true,
    );
    notifyListeners();
  }

  /// Entfernt den App-seitigen Zustand für [ordner].
  void appEntfernen(String ordner) {
    if (_vonApp.remove(ordner) != null) notifyListeners();
  }

  /// Der aktuelle Zustand für [eintrag]: eine App-seitige Meldung hat Vorrang
  /// (z. B. Startfehler wegen Verknüpfungen), sonst die Meldung des laufenden
  /// Plugins.
  PluginZustandsmeldung? fuer(PluginEintrag eintrag) {
    if (_vonApp[eintrag.ordner] case final app?) return app;
    final kurzname = eintrag.beschreibung?.kurzname;
    return kurzname == null ? null : _vonPlugin[kurzname];
  }

  /// Benachrichtigt Zuhörer über Zustandsänderungen außerhalb der Meldungen
  /// (etwa Absturz oder Neustart eines Plugins).
  void benachrichtigen() => notifyListeners();
}

/// Link zum Issue-Tracker aus der ersten Update-Quelle (`Besitzer/Name`);
/// null, wenn das Plugin keine Update-Quellen nennt.
Uri? pluginTrackerLink(List<String> updateQuellen) {
  if (updateQuellen.isEmpty) return null;
  final quelle = updateQuellen.first.trim();
  if (quelle.isEmpty) return null;
  return Uri.https('github.com', '/$quelle/issues');
}

/// Formatiert einen Zeitpunkt für die Oberfläche in der lokalen Zeitzone:
/// am selben Tag nur `HH:mm`, sonst `TT.MM.JJJJ HH:mm`.
String zustandZeitpunktText(DateTime zeitpunkt, DateTime jetzt) {
  final z = zeitpunkt.toLocal();
  final j = jetzt.toLocal();
  String zwei(int n) => n.toString().padLeft(2, '0');
  final uhr = '${zwei(z.hour)}:${zwei(z.minute)}';
  if (z.year == j.year && z.month == j.month && z.day == j.day) return uhr;
  return '${zwei(z.day)}.${zwei(z.month)}.${z.year} $uhr';
}

/// Baut den Klartext-Bericht für „Kopieren“ im Problem-Dialog.
String pluginProblemBericht(
  PluginEintrag eintrag,
  PluginZustandsmeldung meldung, {
  DateTime? jetzt,
}) {
  final aktuell = jetzt ?? DateTime.now();
  final zeilen = <String>[
    'Plugin: ${eintrag.anzeigename}${eintrag.beschreibung != null ? ' (${eintrag.beschreibung!.version})' : ''}',
    'Zustand: ${meldung.art.anzeige}${meldung.abgelaufen(aktuell) ? ' (abgelaufen)' : ''}',
    if (meldung.bis != null) 'Gültig bis: ${zustandZeitpunktText(meldung.bis!, aktuell)}',
    '',
    meldung.text,
  ];
  return zeilen.join('\n');
}

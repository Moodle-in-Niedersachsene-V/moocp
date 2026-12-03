// Anmeldeart im Anmeldebereich (E41), aufgebaut wie eine Login-Seite: oben
// Benutzername und Passwort, darunter der Weg über einen Anbieter. Sein Knopf
// trägt den Text, den der Knopf auf der Anmeldeseite der Instanz hat
// (moodle/anmeldeseite.dart) -- die Lehrkraft erkennt ihn wieder, ohne etwas
// über „Anmeldearten“ wissen zu müssen.
//
// Zeigt nur, was die Seite anbietet. Die App öffnet die Adresse eines
// erkannten Knopfs nie und klickt ihn nie: Den Knopf wählt die Lehrkraft in
// dem Browser, den die App startet. Den Namen der Lehrkraft liest und zeigt
// dieser Bereich nicht.

import 'package:material_ui/material_ui.dart';

import 'moodle/anmeldeseite.dart';
import 'profil.dart';

class AnmeldeartBereich extends StatelessWidget {
  const AnmeldeartBereich({
    super.key,
    required this.art,
    required this.passwortTeil,
    required this.erkannt,
    required this.erkennungLaeuft,
    required this.angemeldet,
    required this.anmeldungAufrechterhalten,
    required this.aufWechsel,
    required this.aufAufrechterhalten,
    required this.aufBrowserAnmelden,
    this.aufAbbrechen,
    this.gesperrt = false,
  });

  final Anmeldeart art;

  /// Die Felder und der Knopf der Anmeldung mit Benutzername und Passwort.
  final Widget passwortTeil;

  /// Was die Erkennung auf der Anmeldeseite gefunden hat; null, solange nichts
  /// erkannt ist (noch nicht geprüft oder nicht erreichbar).
  final Anmeldeseite? erkannt;
  final bool erkennungLaeuft;
  final bool angemeldet;

  /// Eine Anmeldung läuft: Wechsel der Anmeldeart und Haken sind aus.
  final bool gesperrt;
  final bool anmeldungAufrechterhalten;
  final ValueChanged<Anmeldeart> aufWechsel;
  final ValueChanged<bool> aufAufrechterhalten;

  /// Öffnet den Browser zur Anmeldung. null: Der Knopf ist aus (die Einrichtung
  /// der KI-Werkzeuge steht noch aus).
  final VoidCallback? aufBrowserAnmelden;

  /// Bricht die Anmeldung im Browser ab und schließt ihn. Nicht null genau
  /// dann, wenn der Browser offen ist.
  final VoidCallback? aufAbbrechen;

  /// Die Beschriftung des Browser-Knopfs: bei genau einem Anbieter der Text
  /// seines Knopfs auf der Anmeldeseite.
  static String knopfText(Anmeldeseite? seite) {
    final namen = {...?seite?.optionen.map((o) => o.name)};
    if (namen.length == 1) return namen.single;
    return namen.isEmpty ? 'Im Browser anmelden' : 'Über Anbieter anmelden';
  }

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final e = erkannt;
    final weitergeleitet = e?.leitetAufSsoWeiter ?? false;
    // Leitet die Anmeldeseite sofort weiter, gibt es keinen Weg mit Passwort.
    final nurBrowser = art == Anmeldeart.sso || weitergeleitet;
    final anbieter = e?.bietetSso ?? false;
    final browserOffen = aufAbbrechen != null;
    final namen = {...?e?.optionen.map((o) => o.name)};

    Widget oben(Widget w, [double abstand = 8]) => Padding(padding: EdgeInsets.only(top: abstand), child: w);
    final knopfInhalt = Text(browserOffen ? 'Der Browser ist offen …' : knopfText(e), textAlign: TextAlign.center);
    const symbol = Icon(Icons.open_in_new, size: 18);
    final beiKlick = angemeldet || gesperrt ? null : aufBrowserAnmelden;
    final knopf = <Widget>[
      oben(SizedBox(
        width: double.infinity,
        child: nurBrowser
            ? FilledButton.icon(onPressed: beiKlick, icon: symbol, label: knopfInhalt)
            : OutlinedButton.icon(onPressed: beiKlick, icon: symbol, label: knopfInhalt),
      )),
      if (browserOffen) oben(TextButton(onPressed: aufAbbrechen, child: const Text('Anmeldung abbrechen'))),
    ];
    final erklaerung = <Widget>[
      oben(Text(
        namen.length > 1
            ? 'Öffnet einen eigenen Browser mit Ihrer Anmeldeseite. Dort wählen Sie selbst: ${namen.map((n) => '„$n“').join(', ')}.'
            : 'Öffnet einen eigenen Browser mit Ihrer Anmeldeseite. Dort melden Sie sich wie gewohnt an.',
        style: klein,
      )),
    ];

    final kinder = <Widget>[
      if (erkennungLaeuft) oben(Text('Die Anmeldeseite wird geprüft …', style: klein)),
    ];
    if (!nurBrowser) {
      kinder.add(passwortTeil);
      if (angemeldet) {
        // Angemeldet mit Passwort: Der andere Weg stört nur.
      } else if (anbieter || browserOffen) {
        kinder.addAll([
          oben(const Row(children: [
            Expanded(child: Divider()),
            Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('oder')),
            Expanded(child: Divider()),
          ])),
          ...knopf,
          ...erklaerung,
        ]);
      } else {
        // Nichts erkannt: Der Weg bleibt offen, ohne sich aufzudrängen.
        kinder.add(oben(Center(
          child: TextButton(onPressed: beiKlick, child: const Text('Anders anmelden (im Browser)')),
        )));
      }
    } else {
      kinder.addAll([
        ...knopf,
        oben(InkWell(
          onTap: gesperrt ? null : () => aufAufrechterhalten(!anmeldungAufrechterhalten),
          child: Row(
            children: [
              Checkbox(
                value: anmeldungAufrechterhalten,
                onChanged: gesperrt ? null : (v) => aufAufrechterhalten(v ?? false),
              ),
              const Expanded(child: Text('Anmeldung aufrechterhalten (solange die App läuft)')),
            ],
          ),
        )),
        if (angemeldet)
          oben(const Text('Im Browser angemeldet'))
        else ...[
          ...erklaerung,
          oben(Text('Gespeichert wird nichts: Nach einem Neustart melden Sie sich neu an.', style: klein), 4),
          if (!weitergeleitet)
            oben(Center(
              child: TextButton(
                onPressed: gesperrt ? null : () => aufWechsel(Anmeldeart.passwort),
                child: const Text('Stattdessen mit Moodle-Passwort'),
              ),
            )),
        ],
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: kinder,
    );
  }
}

// Anmeldeart im Anmeldebereich (E41): Wahl zwischen Benutzername/Passwort und
// der Anmeldung über die Moodle-Seite, der Vorschlag nach der Erkennung der
// Anmeldeseite (moodle/anmeldeseite.dart) und der Bereich der SSO-Anmeldung
// (Knopf, Haken, Status).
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

  /// Bricht eine laufende Anmeldung ab und schließt den Browser. Der Knopf
  /// erscheint nur, solange die Anmeldung läuft ([gesperrt]).
  final VoidCallback? aufAbbrechen;

  static String _namen(Anmeldeseite s) =>
      s.optionen.map((o) => '„${o.name}“').join(', ');

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final e = erkannt;
    final kinder = <Widget>[
      SegmentedButton<Anmeldeart>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: Anmeldeart.passwort,
            label: Text('Benutzername und Passwort'),
          ),
          ButtonSegment(
            value: Anmeldeart.sso,
            label: Text(
              'Über die Moodle-Seite (z. B. IServ, Bildungscloud, OpenID Connect)',
            ),
          ),
        ],
        selected: {art},
        onSelectionChanged: gesperrt ? null : (s) => aufWechsel(s.first),
      ),
      if (erkennungLaeuft)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Die Anmeldeseite wird geprüft …', style: klein),
        ),
    ];

    if (art == Anmeldeart.passwort && e != null && e.bietetSso) {
      kinder.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            e.leitetAufSsoWeiter
                ? 'Die Anmeldeseite dieser Moodle-Instanz leitet sofort weiter – meist zu einem Anbieter für die SSO-Anmeldung. '
                      'Dann melden Sie sich über die Moodle-Seite an, nicht mit Benutzername und Passwort in der App.'
                : 'Die Anmeldeseite dieser Moodle-Instanz bietet die Anmeldung über ${_namen(e)} an. '
                      'Wer sich dort anmeldet und kein eigenes Moodle-Passwort hat, wählt „Über die Moodle-Seite“.',
          ),
        ),
      );
      kinder.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: gesperrt ? null : () => aufWechsel(Anmeldeart.sso),
            child: const Text('Über die Moodle-Seite anmelden'),
          ),
        ),
      );
    }

    if (art == Anmeldeart.sso) {
      if (e != null && !e.bietetSso && e.hatFormular) {
        kinder.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Die Anmeldeseite dieser Moodle-Instanz bietet keine Anmeldung über einen Anbieter an. '
              'Mit Benutzername und Passwort geht es hier einfacher.',
            ),
          ),
        );
        kinder.add(
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: gesperrt ? null : () => aufWechsel(Anmeldeart.passwort),
              child: const Text('Mit Benutzername und Passwort anmelden'),
            ),
          ),
        );
      }
      if (e != null && e.bietetSso && !e.leitetAufSsoWeiter) {
        kinder.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Auf der Anmeldeseite stehen ${_namen(e)}. Den Knopf klicken Sie dort selbst; '
              'die App wählt keinen für Sie.',
              style: klein,
            ),
          ),
        );
      }
      kinder.add(const SizedBox(height: 12));
      kinder.add(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              onPressed: angemeldet || gesperrt ? null : aufBrowserAnmelden,
              child: Text(gesperrt ? 'Der Browser ist offen …' : 'Im Browser anmelden'),
            ),
            if (gesperrt && aufAbbrechen != null)
              OutlinedButton(
                onPressed: aufAbbrechen,
                child: const Text('Anmeldung abbrechen'),
              ),
            InkWell(
              onTap: gesperrt ? null : () => aufAufrechterhalten(!anmeldungAufrechterhalten),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    value: anmeldungAufrechterhalten,
                    onChanged: gesperrt ? null : (v) => aufAufrechterhalten(v ?? false),
                  ),
                  const Text(
                    'Anmeldung aufrechterhalten (solange die App läuft)',
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ],
        ),
      );
      if (angemeldet) {
        kinder.add(
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Über die Moodle-Seite angemeldet'),
          ),
        );
      }
      kinder.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Die App öffnet einen eigenen Browser mit der Anmeldeseite Ihrer Moodle-Instanz. Dort klicken Sie '
            'selbst den Knopf Ihres Anbieters und melden sich beim Anbieter an; die App sieht kein Passwort. '
            'Nichts davon wird gespeichert: Nach einem Neustart melden Sie sich neu an.',
            style: klein,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: kinder,
    );
  }
}

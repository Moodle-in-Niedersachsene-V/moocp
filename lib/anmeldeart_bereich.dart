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
              const Expanded(child: Text('Anmeldung aufrechterhalten (auch nach einem Neustart)')),
            ],
          ),
        )),
        if (angemeldet)
          oben(const Text('Im Browser angemeldet'))
        else ...[
          ...erklaerung,
          oben(Text(
            anmeldungAufrechterhalten
                ? 'Gespeichert wird nur die Sitzung bei Moodle, verschlüsselt auf diesem Rechner. War die App '
                    'länger aus, als eine Sitzung dauert, melden Sie sich neu an.'
                : 'Gespeichert wird nichts: Nach einem Neustart melden Sie sich neu an.',
            style: klein,
          ), 4),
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

/// What kind of message the login card shows, most serious first: when text
/// is added to a message, the more serious kind of the two wins
/// ([LoginMessage.append]).
enum LoginMessageKind { error, warning, info, success, progress }

/// A message of the login card: its text and its kind, which sets colour and
/// symbol of the [LoginMessageBanner].
class LoginMessage {
  const LoginMessage(this.text, this.kind);
  const LoginMessage.error(this.text) : kind = LoginMessageKind.error;
  const LoginMessage.warning(this.text) : kind = LoginMessageKind.warning;
  const LoginMessage.info(this.text) : kind = LoginMessageKind.info;
  const LoginMessage.success(this.text) : kind = LoginMessageKind.success;
  const LoginMessage.progress(this.text) : kind = LoginMessageKind.progress;

  final String text;
  final LoginMessageKind kind;

  /// [message] with [more] added; [message] may be null.
  static LoginMessage append(LoginMessage? message, String more, LoginMessageKind kind) {
    if (message == null) return LoginMessage(more, kind);
    return LoginMessage('${message.text} $more', kind.index < message.kind.index ? kind : message.kind);
  }
}

/// The message at the top of the login card (#483): the same place for every
/// source (a click, the start, a profile switch, the settings), visible
/// without scrolling when the window opens, whatever stands further down.
/// Symbol and text carry the kind, not the colour alone. Screen readers
/// announce it as a live region; the focus stays where the teacher is. It
/// never disappears by itself: only [onClose] ("×", for every kind except
/// progress) or the next event replaces it.
class LoginMessageBanner extends StatelessWidget {
  const LoginMessageBanner({super.key, required this.message, this.onClose});

  final LoginMessage message;
  final VoidCallback? onClose;

  /// Fixed amber and green with a contrast of at least 4.5:1 between text and
  /// background (WCAG AA); Material 3 has no warning colour, and the tertiary
  /// colour of the blue scheme does not read as one. The app has no dark
  /// theme.
  static const warningBackground = Color(0xFFFFF4D6);
  static const warningForeground = Color(0xFF5C3B00);
  static const successBackground = Color(0xFFE3F4E1);
  static const successForeground = Color(0xFF1B5E20);

  /// Background and foreground (text and symbol) of [kind].
  static (Color, Color) colors(LoginMessageKind kind, ColorScheme scheme) => switch (kind) {
        LoginMessageKind.error => (scheme.errorContainer, scheme.onErrorContainer),
        LoginMessageKind.warning => (warningBackground, warningForeground),
        LoginMessageKind.success => (successBackground, successForeground),
        LoginMessageKind.info || LoginMessageKind.progress => (scheme.surfaceContainerHighest, scheme.onSurface),
      };

  static IconData icon(LoginMessageKind kind) => switch (kind) {
        LoginMessageKind.error => Icons.error_outline,
        LoginMessageKind.warning => Icons.warning_amber,
        LoginMessageKind.success => Icons.check_circle_outline,
        LoginMessageKind.info => Icons.info_outline,
        // No spinning indicator: it would never settle while the browser is open.
        LoginMessageKind.progress => Icons.hourglass_empty,
      };

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = colors(message.kind, Theme.of(context).colorScheme);
    final close = onClose;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(8)),
        padding: EdgeInsets.fromLTRB(12, 8, close == null || message.kind == LoginMessageKind.progress ? 12 : 0, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon(message.kind), size: 20, color: foreground),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(message.text, style: TextStyle(color: foreground)),
              ),
            ),
            if (close != null && message.kind != LoginMessageKind.progress)
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                color: foreground,
                tooltip: 'Meldung schließen',
                visualDensity: VisualDensity.compact,
                onPressed: close,
              ),
          ],
        ),
      ),
    );
  }
}

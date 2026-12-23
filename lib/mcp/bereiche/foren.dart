import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/forum.dart';
import '../werkzeug_bereich.dart';

void registerForumTools(WerkzeugBereich area) {
  final WerkzeugBereich(
    :server,
    :aufrufe,
    :moodle,
    :freigaben,
    :arbeitsordner,
  ) = area;
  final subject = JsonSchema.string(
    description: 'Betreff des eigenen Beitrags',
  );
  final file = JsonSchema.string(
    description: 'HTML-Datei im Arbeitsordner; id und href mit Sprungmarken bleiben beim Senden erhalten',
  );
  aufrufe.registrieren(
    server,
    'forum_thema_anlegen',
    titel: 'Forumsthema anlegen',
    beschreibung:
        'Veröffentlicht ein neues Thema (etwa eine Ankündigung) in einem vorhandenen Forum ohne Gruppenmodus. '
        'Sichtbares Schreiben und mögliche Mails: Freigabe ab „mittel“. Kein Sofortversand. '
        'Lädt keine Themenliste und nennt keine neuen IDs. Liest danach nur den eigenen Beitrag zurück und '
        'meldet „stimmt“ (verified: true), „weicht ab“ (Art, ohne Inhalt) oder „nicht geprüft“; '
        'Darstellung im Browser und Mailversand bleiben ungeprüft. Nichts wird nachgebessert. Nicht wiederholen; '
        'bei unklarem Ausgang sperrt E37 weitere Beiträge in diesem Forum.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'betreff': subject,
      'datei': file,
    },
    pflicht: ['cmid', 'name', 'betreff', 'datei'],
    ausfuehren: (a) => createForumTopic(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      subject: text(a, 'betreff'),
      file: text(a, 'datei'),
      workingFolder: arbeitsordner,
    ),
  );
  aufrufe.registrieren(
    server,
    'forum_antworten',
    titel: 'Auf Forumsbeitrag antworten',
    beschreibung:
        'Veröffentlicht eine Antwort auf den Beitragslink, den die Lehrkraft nennt. '
        'Erfordert discuss.php?d=…#p…; die Diskussions-ID allein genügt nicht. '
        'Liest weder fremde Beiträge noch Kurs/Forum des Ziels. Freigabe zeigt den genauen Link und warnt vor Mails. '
        'Auch auf einen privaten Zielbeitrag wird öffentlich geantwortet; für private Rückmeldungen nicht verwenden. '
        'Kein Sofortversand. Liefert nur eigene Beitrags-ID, URL und Inhaltsvergleich der Schreibantwort; '
        'keine unabhängige Rückleseprobe, verified: false. Nicht deshalb wiederholen; unklarer Ausgang sperrt E37.',
    parameter: {
      'permalink': JsonSchema.string(
        description: 'Vollständiger Beitragslink dieser Instanz von der Lehrkraft: https://moodle.schule.example/mod/forum/discuss.php?d=7#p19',
      ),
      'betreff': subject,
      'datei': file,
    },
    pflicht: ['permalink', 'betreff', 'datei'],
    ausfuehren: (a) => replyToForumPost(
      moodle,
      freigaben,
      permalink: text(a, 'permalink'),
      subject: text(a, 'betreff'),
      file: text(a, 'datei'),
      workingFolder: arbeitsordner,
    ),
  );
}

// Forum: die Aktivität und ihre Einstellungen. Beiträge sind Sache von A3 und
// E37 (lib/moodle/forum.dart). forum_update_instance löscht nichts, mit einer
// Ausnahme: Beim Typ „eine einzelne Diskussion“ überschreibt es den ersten
// Beitrag des neuesten Themas mit Name und Beschreibung des Forums, auch den
// einer anderen Person. Ob es Themen gibt, zeigt das Formular nicht; darum
// stellt die App ein bestehendes Forum nie auf diesen Typ um. Abonniert wird
// beim Anlegen (forum_instance_created), beim Umstellen auf „automatisch“
// (forum_update_instance) und bei „verbindlich“ ohnehin (subscriptions.php).
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _zeit = Einstellung.personen('Ändert, bis wann Beiträge möglich oder fällig sind.');
const _anhaenge = Einstellung.personen('Ändert, was Lernende an Beiträge anhängen können.');
const _sperre = Einstellung.personen('Ändert, wie viele Beiträge Lernende in einem Zeitraum schreiben können.');
const _bewertung = Einstellung.personen('Ändert, wie Beiträge oder das Forum bewertet werden und wer was davon sieht; ohne Bewertung fehlt '
    'sie auch in der Bewertungsübersicht.');
const _rss = Einstellung.personen('Ändert, was Teilnehmende als RSS-Feed aus dem Forum abrufen können.');

/// forum_update_instance tut das bei jedem Speichern eines Forums dieses Typs.
const singleDiscussionNote = 'Wirkung: Forum mit einer einzelnen Diskussion: Moodle setzt beim Speichern den ersten '
    'Beitrag des zuletzt geänderten Themas auf Name und Beschreibung des Forums und trägt das angemeldete Konto als '
    'Verfasser ein.';

/// `forcesubscribe`: 1 verbindlich, 2 automatisch.
const subscribingModes = {'1', '2'};

const forum = Artbeschreibung(
  modul: 'forum',
  bezeichnung: 'Forum',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {'forum_thema_anlegen', 'forum_antworten'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'type': Einstellung.personen(
      'Ändert, wer Themen beginnen darf und wann Lernende die Beiträge anderer sehen.',
      nieAuf: 'single',
      grundNieAuf: 'Auf „eine einzelne Diskussion“ stellt die App ein bestehendes Forum nicht um: Moodle überschriebe '
          'dabei den ersten Beitrag des neuesten Themas mit Name und Beschreibung des Forums.',
    ),
    'duedate': _zeit,
    'cutoffdate': _zeit,
    'maxbytes': _anhaenge,
    'maxattachments': _anhaenge,
    'displaywordcount': Einstellung.frei(),
    'forcesubscribe': Einstellung.personen(
        'Ändert, wer Beiträge per Mail bekommt; bei „verbindlich“ oder „automatisch“ gilt: Moodle abonniert die '
        'Teilnehmenden.'),
    'trackingtype': Einstellung.personen('Ändert, ob Moodle ungelesene Beiträge für Teilnehmende markiert.'),
    'rsstype': _rss,
    'rssarticles': _rss,
    'lockdiscussionafter': Einstellung.personen('Ändert, ob und wann Themen ohne neue Beiträge für Antworten gesperrt werden.'),
    'blockperiod': _sperre,
    'blockafter': _sperre,
    'warnafter': _sperre,
    'assessed': _bewertung,
    'scale': _bewertung,
    'ratingtime': _bewertung,
    'assesstimestart': _bewertung,
    'assesstimefinish': _bewertung,
    'grade_forum': _bewertung,
    'grade_forum_notify': _bewertung,
    'gradecat_forum': Einstellung.personen('Verschiebt die Bewertung in eine andere Kategorie; Kursnoten ändern sich.'),
    'gradepass_forum': Einstellung.personen('Ändert, wer als bestanden gilt.'),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['type', 'forcesubscribe', 'duedate', 'cutoffdate', 'assessed', 'grade_forum'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Forumsbeiträge',
  // forum_update_instance rechnet ohne Bewertung den Zeitraum zurück. Mit der
  // Bewertungsspalte entsteht oder verschwindet ihre Bestehensgrenze (leer oder 0).
  mitgeaendert: {
    'assessed': {r'^ratingtime$', r'^assesstime(start|finish)', r'^gradepass$'},
    'grade_forum': {r'^gradepass_forum$'},
  },
  beleg: 'mod/forum: mod_form.php, lib.php (forum_update_instance, forum_instance_created), classes/subscriptions.php',
);

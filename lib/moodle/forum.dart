// Forum writes never follow the redirect to the discussion list or load a page
// with posts. Read are the empty new-topic form and, to check a new topic, the
// own posts; replies use a teacher's permalink.
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'forum_compare.dart';
import 'formular.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

const _unread = [
  'Gespeicherter Inhalt einschließlich Sprungmarken, Darstellung und Mailversand',
];

typedef OwnForumPost = ({int id, bool isReply, String subject, String message});

List<OwnForumPost> _projectOwnPosts(Object? raw) {
  final discussions = raw is Map ? raw['discussions'] : null;
  if (discussions is! List) {
    throw MoodleFehler('mod_forum_get_discussion_posts_by_userid: unerwartete Antwort.');
  }
  final own = <OwnForumPost>[];
  for (final discussion in discussions) {
    final posts = discussion is Map ? discussion['posts'] : null;
    final mine = posts is Map ? posts['userposts'] : null;
    if (mine is! List) {
      throw MoodleFehler('mod_forum_get_discussion_posts_by_userid: unerwartete Antwort.');
    }
    for (final post in mine) {
      if (post is! Map) continue;
      final id = post['id'];
      final subject = post['subject'];
      final message = post['message'];
      if (id is! int || subject is! String || message is! String) {
        throw const FormatException();
      }
      own.add((
        id: id,
        isReply: (post['parentid'] ?? 0) != 0,
        subject: subject,
        message: message,
      ));
    }
  }
  return own;
}

typedef _ForumReplyResponse = ({
  int? postId,
  ({
    int? id,
    int? parentId,
    int? discussionId,
    String? subject,
    String? message,
    int? messageFormat,
  })? post,
});

_ForumReplyResponse _projectForumReply(Object? raw) {
  final map = raw is Map ? raw : null;
  final postMap = map?['post'] is Map ? map!['post'] as Map : null;
  return (
    postId: map?['postid'] is int ? map!['postid'] as int : null,
    post: postMap == null
        ? null
        : (
            id: postMap['id'] is int ? postMap['id'] as int : null,
            parentId: postMap['parentid'] is int ? postMap['parentid'] as int : null,
            discussionId: postMap['discussionid'] is int ? postMap['discussionid'] as int : null,
            subject: postMap['subject'] is String ? postMap['subject'] as String : null,
            message: postMap['message'] is String ? postMap['message'] as String : null,
            messageFormat: postMap['messageformat'] is int ? postMap['messageformat'] as int : null,
          ),
  );
}

/// The own posts of the forum [cmid], or null if they cannot be read. A failed
/// read never fails the write: the verdict is then "nicht geprüft".
Future<List<OwnForumPost>?> readOwnForumPosts(MoodleZugang moodle, int cmid) async {
  try {
    return await moodle.dienstProjiziert(
      'mod_forum_get_discussion_posts_by_userid',
      {'userid': moodle.eigeneId, 'cmid': cmid},
      projizieren: _projectOwnPosts,
    );
  } catch (_) {
    return null;
  }
}

typedef _TopicState = ({
  Formular settings,
  Formular post,
  int forum,
  int course,
  String location,
});

Future<String> _content(String file, String folder) async {
  final content = await dateiAusArbeitsordner(file, folder);
  if (content.trim().isEmpty) throw MoodleFehler('Die HTML-Datei ist leer.');
  formelnPruefen({'message': content});
  if (codeImTextBefunde({'message': content}).isNotEmpty ||
      html_parser.parseFragment(content).querySelector('iframe') != null) {
    throw MoodleFehler(
      'Forumsbeiträge unterstützen keinen ausführbaren Code oder Rahmen. Nichts gesendet.',
    );
  }
  if (content.contains('@@PLUGINFILE@@') || content.contains('@@ELEMENT@@')) {
    throw MoodleFehler(
      'Forumsbeiträge unterstützen hier keine hochgeladenen Dateien oder Elemente. Nichts gesendet.',
    );
  }
  // Do not reserialize: author-defined id attributes and href fragments must
  // reach Moodle unchanged. Its own filtering remains authoritative.
  return content;
}

void _subject(String subject) {
  if (subject.trim().isEmpty || subject.contains(RegExp(r'[\r\n]'))) {
    throw MoodleFehler('Der Betreff muss eine nicht leere Zeile sein.');
  }
}

List<String> _warning(String subject, String check) => [
  'Betreff: $subject',
  'Der Beitrag erscheint sofort im Rahmen der Sichtbarkeit des Forums und kann Mails an Abonnenten auslösen.',
  '„Sofort per E-Mail“ bleibt aus; Moodle verwendet seine Bearbeitungsfrist.',
  '$check Nicht allein wegen verified: false erneut posten.',
];

Future<String> createForumTopic(
  MoodleZugang moodle,
  Freigaben approvals, {
  required int cmid,
  required String name,
  required String subject,
  required String file,
  required String workingFolder,
}) async {
  if (cmid <= 0) {
    throw MoodleFehler('cmid muss positiv sein.');
  }
  _subject(subject);
  final content = await _content(file, workingFolder);

  Future<_TopicState> read() async {
    final settings = await formularHolen(
      moodle,
      '/course/modedit.php?update=$cmid',
    );
    if (settings.modul != 'forum') {
      throw MoodleFehler('cmid $cmid ist kein Forum.');
    }
    nameBestaetigen(name, settings.name, 'Forum cmid $cmid');
    final forum = int.tryParse(wertIn(settings.felder, 'instance') ?? '');
    final course = settings.kurs;
    if (forum == null || forum <= 0 || course == null) {
      throw MoodleFehler(
        'Kurs oder Forumsnummer fehlt im Einstellungsformular. Nichts gesendet.',
      );
    }
    if (wertIn(settings.felder, 'groupmode') != '0') {
      throw MoodleFehler(
        'Forumsschreiben unterstützt hier nur Foren ohne Gruppenmodus. Nichts gesendet.',
      );
    }
    final post = await formularHolen(
      moodle,
      '/mod/forum/post.php?forum=$forum',
      mitFeld: 'subject',
    );
    if (post.aktion.split('?').first != '/mod/forum/post.php' ||
        wertIn(post.felder, 'forum') != '$forum' ||
        wertIn(post.felder, 'course') != '$course' ||
        wertIn(post.felder, 'parent') != '0' ||
        wertIn(post.felder, 'discussion') != '0' ||
        post.text('message') == null ||
        post.sesskey == null ||
        wertIn(post.felder, '_qf__mod_forum_post_form') != '1' ||
        post.form.querySelector('[name="submitbutton"]') == null) {
      throw MoodleFehler(
        'Kein eindeutiges Formular für ein neues Forumsthema. Nichts gesendet.',
      );
    }
    return (
      settings: settings,
      post: post,
      forum: forum,
      course: course,
      location: await kursBezeichnung(moodle, course),
    );
  }

  var accepted = false;
  Set<int>? before;
  var checked = false;
  var differs = false;
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_TopicState>(
      ziel: Formularziel.inhalt(cmid),
      name: const OhneNamenspruefung(
        'The forum name is checked while reading its settings.',
      ),
      lesen: read,
      stand: (s) => {
        'forum': '${s.forum}',
        'course': '${s.course}',
        'name': s.settings.name,
        'type': wertIn(s.settings.felder, 'type') ?? '',
        'groupmode': wertIn(s.settings.felder, 'groupmode') ?? '',
        'visible': wertIn(s.settings.felder, 'visible') ?? '',
      },
      zielstand: (_) => {'subject': subject, 'message': content},
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
        titel: 'Forumsthema veröffentlichen?',
        punkte: [
          'Forum „${s.settings.name}“ (cmid $cmid), ${s.location}',
          ..._warning(
            subject,
            'Danach liest die App nur Ihren eigenen Beitrag zurück und vergleicht Betreff und Text; '
                'Darstellung und Mailversand prüfen Sie selbst.',
          ),
        ],
        vergleich: zeilenVergleich('', content).zeilen,
        knopf: 'Veröffentlichen',
      ),
      aktionen: (s) => [
        Schreibaktion('Forumsthema veröffentlichen', () async {
          final fields = [...s.post.felder];
          setze(fields, 'subject', subject);
          setze(fields, 'message[text]', content);
          setze(fields, 'message[format]', '1');
          setze(fields, 'mailnow', '0');
          setze(fields, 'reply', '0');
          setze(fields, 'edit', '0');
          // Never replicate to groups, schedule a topic, or inherit a checked box.
          fields.removeWhere((e) => e.key == 'posttomygroups');
          setze(fields, 'timestart[enabled]', '0');
          setze(fields, 'timeend[enabled]', '0');
          setze(fields, 'submitbutton', '1');
          before = (await readOwnForumPosts(moodle, cmid))?.map((p) => p.id).toSet();
          return () async {
            final response = await moodle.senden('/mod/forum/post.php', fields);
            if (response.status == 403) {
              throw FormularAbgelehnt(
                'Moodle hat das Forumsthema abgelehnt (HTTP 403).',
              );
            }
            if (response.status == 200) {
              final form = html_parser
                  .parse(response.text)
                  .querySelector('form#mformforum');
              final marker = form?.querySelector(
                'input[name="_qf__mod_forum_post_form"]',
              );
              if (marker?.attributes['value'] == '1' &&
                  (form?.querySelectorAll(
                            '.invalid-feedback[id^="id_error_"]',
                          ) ??
                          [])
                      .any((element) => element.text.trim().isNotEmpty)) {
                throw FormularAbgelehnt(
                  'Moodle hat das neue Forumsthema wegen eines Prüffehlers im Formular abgelehnt.',
                );
              }
            }
            final target = moodle.umleitungsziel(response);
            accepted =
                const {302, 303}.contains(response.status) &&
                target?.path == '/mod/forum/view.php' &&
                target?.queryParameters['f'] == '${s.forum}';
            if (!accepted) {
              // Neither a 200 page nor another redirect proves storage or rejection.
              // Never expose arbitrary HTML/error messages from this response.
              throw MoodleFehler(
                'Moodle hat das Forumsthema nicht eindeutig bestätigt (HTTP ${response.status}).',
              );
            }
          };
        }),
      ],
      pruefen: (_) async {
        if (!accepted) {
          throw MoodleFehler(
            'Kein bestätigter Schreibausgang; nicht erneut posten.',
          );
        }
        final known = before;
        final posts = known == null ? null : await readOwnForumPosts(moodle, cmid);
        final created = [
          for (final post in posts ?? const <OwnForumPost>[])
            if (known != null && !known.contains(post.id) && !post.isReply && forumSubject(post.subject) == forumSubject(subject))
              post,
        ];
        if (created.length != 1) return const Rueckprobe.antwort(nichtGeprueft: _unread);
        final differences = forumDifferences(
          sentSubject: subject,
          sentHtml: content,
          subject: created.single.subject,
          html: created.single.message,
        );
        if (differences == null) return const Rueckprobe.antwort(nichtGeprueft: _unread);
        checked = true;
        differs = differences.isNotEmpty;
        return Rueckprobe(
          abweichungen: differences,
          nichtGeprueft: const ['Darstellung im Browser und Mailversand'],
        );
      },
      meldung: (_, _) =>
          'Moodle hat das Absenden des Forumsthemas mit der erwarteten Weiterleitung beantwortet. '
          'Eigener Beitrag zurückgelesen: ${!checked ? 'nicht geprüft' : differs ? 'weicht ab' : 'stimmt'}.',
      nachsatz: (_) => differs
          ? 'Nichts wurde nachgebessert. Die Lehrkraft prüft den Beitrag im Forum; nicht erneut posten.'
          : 'Nicht allein wegen einer fehlenden Rückleseprobe wiederholen.',
    ),
  );
  return result.text;
}

Future<String> replyToForumPost(
  MoodleZugang moodle,
  Freigaben approvals, {
  required String permalink,
  required String subject,
  required String file,
  required String workingFolder,
}) async {
  _subject(subject);
  final instance = moodle.instanz;
  final path = instance?.relativ(permalink);
  final uri = path == null ? null : Uri.tryParse(path);
  final fragment = Uri.tryParse(permalink)?.fragment ?? '';
  final parentMatch = RegExp(r'^p([1-9]\d*)$').firstMatch(fragment);
  final discussion = int.tryParse(uri?.queryParameters['d'] ?? '');
  final parent = int.tryParse(parentMatch?.group(1) ?? '');
  if (instance == null ||
      uri?.path != '/mod/forum/discuss.php' ||
      !RegExp(r'^d=[1-9]\d*$').hasMatch(uri?.query ?? '') ||
      discussion == null ||
      discussion <= 0 ||
      parent == null) {
    throw MoodleFehler(
      'Ein vollständiger Beitragslink dieser Instanz ist erforderlich: discuss.php?d=…#p…; '
      'den Link von der Lehrkraft erfragen, nicht selbst nachlesen.',
    );
  }
  final target = Uri.parse(
    instance.absolut('/mod/forum/discuss.php?d=$discussion'),
  ).replace(fragment: 'p$parent');
  final content = await _content(file, workingFolder);
  int? created;
  List<String>? differences;
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<String>(
      ziel: Formularziel.forumAntwort(parent),
      name: const OhneNamenspruefung(
        'The teacher supplies the exact parent permalink; no post is read.',
      ),
      lesen: () async => target.toString(),
      stand: (s) => {'target': s},
      zielstand: (_) => {'subject': subject, 'message': content},
      anfrage: (_) async => FreigabeAnfrage(
        titel: 'Forumsantwort veröffentlichen?',
        punkte: [
          'Antwort auf $target',
          'Kurs, Forum und fremder Beitrag wurden nicht gelesen; das Ziel ist der angegebene Beitragslink.',
          'Diese Antwort ist öffentlich im Rahmen der Sichtbarkeit des Forums, auch wenn der Zielbeitrag '
              'eine private Antwort ist. Für private Rückmeldungen nicht verwenden.',
          ..._warning(
            subject,
            'Antworten liest die App nicht zurück: Inhalt, Sprungmarken, Darstellung und Mailversand '
                'bitte selbst im Forum oder in der Mail prüfen.',
          ),
        ],
        links: [
          FreigabeLinkGruppe('Zielbeitrag', [
            FreigabeLink('Beitrag $parent im Thema $discussion', target),
          ]),
        ],
        vergleich: zeilenVergleich('', content).zeilen,
        knopf: 'Veröffentlichen',
      ),
      aktionen: (_) => [
        Schreibaktion('Forumsantwort veröffentlichen', () async {
          // Resolve the session key before beginning the durable E37 operation.
          await moodle.sesskey();
          return () async {
            final _ForumReplyResponse reply;
            try {
              reply = await moodle.dienstProjiziert(
                'mod_forum_add_discussion_post',
                {
                  'postid': parent,
                  'subject': subject,
                  'message': content,
                  'messageformat': 1,
                  'options': <Object?>[],
                },
                projizieren: _projectForumReply,
              );
            } on MoodleFehler catch (error) {
              final reason = switch (error.dienstFehlercode) {
                'nopostforum' => 'Im Zielthema darf nicht geantwortet werden.',
                'invalidparentpostid' => 'Der Zielbeitrag existiert nicht.',
                'invalidparameter' => 'Die übergebenen Werte sind ungültig.',
                _ => null,
              };
              if (reason == null) rethrow;
              throw FormularAbgelehnt(
                'Moodle hat die Forumsantwort vor dem Speichern abgelehnt: $reason',
              );
            }
            final post = reply.post;
            final id = reply.postId;
            if (id == null ||
                id <= 0 ||
                post == null ||
                post.id != id ||
                post.parentId != parent ||
                post.discussionId != discussion) {
              throw MoodleFehler(
                'Moodle hat die Forumsantwort nicht eindeutig dem Zielbeitrag zugeordnet. Nicht wiederholen.',
              );
            }
            created = id;
            final storedSubject = post.subject;
            final message = post.message;
            if (storedSubject == null || message == null) {
              differences = ['Inhalt fehlt in der Schreibantwort'];
              return;
            }
            final found = forumDifferences(
              sentSubject: subject,
              sentHtml: content,
              subject: storedSubject,
              html: message,
            );
            differences = post.messageFormat == 1 ? found : [...?found, 'Textformat'];
          };
        }),
      ],
      pruefen: (_) async {
        if (created == null) {
          throw MoodleFehler(
            'Kein bestätigter Schreibausgang; nicht erneut posten.',
          );
        }
        return const Rueckprobe.antwort(
          nichtGeprueft: ['unabhängige Rückleseprobe, Darstellung, Mailversand'],
        );
      },
      meldung: (_, _) =>
          'Moodle hat die Forumsantwort mit Beitrags-ID $created beantwortet. '
          'Eigener Inhalt in der Schreibantwort: '
          '${switch (differences) {
            null => 'nicht geprüft',
            [] => 'stimmt',
            final kinds => 'weicht ab (${kinds.join('; ')})',
          }}. '
          'URL: ${Uri.parse(instance.absolut('/mod/forum/discuss.php?d=$discussion')).replace(fragment: 'p$created')}',
      nachsatz: (_) => differences?.isNotEmpty ?? false
          ? 'Die Lehrkraft prüft den Beitrag im Forum; nichts nachbessern, nicht erneut posten.'
          : 'Keine unabhängige Rückleseprobe. Nicht allein wegen verified: false wiederholen.',
    ),
  );
  return result.text;
}

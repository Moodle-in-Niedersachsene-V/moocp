import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _html =
    '<h3 id="bericht">Bericht</h3><a href="https://moodle.schule.example/mod/forum/discuss.php?d=7#bericht">Bericht</a>';

class _Forum extends MoodleDoppel {
  _Forum({super.basispfad}) {
    seiten['/course/modedit.php'] = (_) =>
        '<form class="mform">'
        '<input name="modulename" value="forum"><input name="name" value="$name">'
        '<input name="instance" value="9"><input name="course" value="12">'
        '<input name="type" value="news"><input name="groupmode" value="0">'
        '<input name="visible" value="1"></form>';
    seiten['/mod/forum/post.php'] = (_) =>
        '<form class="mform" action="${basis.path}/mod/forum/post.php">'
        '<input name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input name="_qf__mod_forum_post_form" value="1">'
        '<input name="forum" value="9"><input name="course" value="12">'
        '<input name="reply" value="0"><input name="edit" value="0">'
        '<input name="parent" value="0"><input name="discussion" value="0">'
        '<input name="subject"><textarea name="message[text]"></textarea>'
        '<input name="message[format]" value="1"><input name="message[itemid]" value="100">'
        '<input type="checkbox" name="mailnow" checked value="1">'
        '<button name="submitbutton" value="1">Post</button></form>';
    formulare['/mod/forum/post.php'] = SeitenFormular((_, fields) {
      topic = {for (final e in fields.entries) e.key: e.value.last};
    }, ziel: (_) => '/mod/forum/view.php?f=9');
    lesedienste['mod_forum_get_discussion_posts_by_userid'] = (args) {
      postReads.add(args);
      Map<String, Object?> post(int id, int? parent, String subject, String message) => {
        'id': id,
        'parentid': parent,
        'discussionid': 7,
        'subject': subject,
        'message': message,
        'messageformat': 1,
        'author': {'fullname': 'DO NOT DISCLOSE'},
      };
      return {
        'discussions': [
          {
            'name': 'DO NOT DISCLOSE',
            'authorfullname': 'DO NOT DISCLOSE',
            'posts': {
              'userposts': [
                post(40, null, 'ZZ Bericht', '<p>older post with the same subject</p>'),
                if (topic case final t?)
                  post(41, null, served(t['subject'] ?? ''), stored(t['message[text]'] ?? '')),
                if (topic != null && twice) post(42, null, topic?['subject'] ?? '', ''),
              ],
              'parentposts': [post(19, null, 'DO NOT DISCLOSE', 'DO NOT DISCLOSE')],
            },
          },
        ],
        'warnings': <Object?>[],
      };
    };
    schreibdienste['mod_forum_add_discussion_post'] = (args) {
      reply = args;
      return {
        'postid': 51,
        'post': {
          'id': 51,
          'parentid': 19,
          'discussionid': 7,
          'subject': args['subject'],
          'message': altered ? '<p>Changed by Moodle</p>' : args['message'],
          'messageformat': 1,
          'author': {'fullname': 'DO NOT DISCLOSE'},
          'html': {'authorsubheading': 'DO NOT DISCLOSE'},
        },
      };
    };
  }
  String name = 'ZZ Ankündigungen';
  Map<String, String>? topic;
  Map<String, Object?>? reply;
  bool altered = false;
  bool twice = false;
  bool escapedSubjects = false;
  String served(String subject) => escapedSubjects ? const HtmlEscape().convert(subject) : subject;
  final postReads = <Map<String, Object?>>[];
  String Function(String sent) stored = (sent) => '<span class="filter_mathjaxloader_equation">$sent</span>';
}

void main() {
  late _Forum forum;
  late SchreibPruefstand stand;
  late String file;

  Future<void> start({
    String basePath = '',
    Bestaetigungen level = Bestaetigungen.mittel,
  }) async {
    forum = _Forum(basispfad: basePath);
    stand = await SchreibPruefstand.starten(forum, stufe: level);
    final status = await stand.ohneFreigabe('status', {});
    forum.lesezugriffe.clear(); // the search for what the instance offers (E47)
    final folder = RegExp(r'Arbeitsordner: ([^\n]+)').firstMatch(status)![1]!;
    file = '$folder/bericht.html';
    File(file)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(_html);
  }

  Map<String, Object?> topicArgs() => {
    'cmid': 101,
    'name': 'ZZ Ankündigungen',
    'betreff': 'ZZ Bericht',
    'datei': file,
  };
  Map<String, Object?> replyArgs() => {
    'permalink': '${forum.basis}/mod/forum/discuss.php?d=7#p19',
    'betreff': 'ZZ Antwort',
    'datei': file,
  };

  tearDown(() async => stand.stoppen());

  for (final base in ['', '/schule']) {
    test(
      'new topic under "$base": approval, anchors, delayed mail, own post read back',
      () async {
        await start(basePath: base);
        final result = await stand.mitFreigabe(
          'forum_thema_anlegen',
          topicArgs(),
          ja: true,
        );
        expect(
          result.anfrage.punkte.join(' '),
          allOf(
            contains('ZZ Testkurs'),
            contains('ZZ Ankündigungen'),
            contains('Mails'),
          ),
        );
        expect(forum.topic?['message[text]'], _html);
        expect(
          result.anfrage.vergleich.map((line) => line.text).join('\n'),
          contains(_html),
        );
        expect(forum.topic?['mailnow'], '0');
        expect(
          result.antwort,
          allOf(contains('verified: true'), contains('stimmt'), contains('Mailversand')),
        );
        expect(result.antwort, isNot(contains('DO NOT DISCLOSE')));
        expect(forum.gelesenNach(1), ['mod_forum_get_discussion_posts_by_userid']);
        expect(forum.postReads, everyElement({'userid': MoodleDoppel.eigeneId, 'cmid': 101}));
        expect(stand.protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains('DO NOT DISCLOSE')));
        expect(stand.sperren, isEmpty);
      },
    );

    test(
      'reply under "$base": only new post verdict and URL, no foreign reading',
      () async {
        await start(basePath: base);
        final result = await stand.mitFreigabe(
          'forum_antworten',
          replyArgs(),
          ja: true,
        );
        expect(
          result.anfrage.punkte.join(' '),
          contains('Kurs, Forum und fremder Beitrag wurden nicht gelesen'),
        );
        expect(
          result.anfrage.punkte.join(' '),
          contains('auch wenn der Zielbeitrag eine private Antwort ist'),
        );
        expect(forum.reply?['postid'], 19);
        expect(forum.reply?['message'], _html);
        expect(forum.reply?['options'], isEmpty);
        expect(
          result.antwort,
          allOf(
            contains('Beitrags-ID 51'),
            contains('Schreibantwort: stimmt'),
            contains('verified: false'),
            contains('${forum.basis}/mod/forum/discuss.php?d=7#p51'),
          ),
        );
        expect(result.antwort, contains('Nicht geprüft: unabhängige Rückleseprobe, Darstellung, Mailversand'));
        expect(result.antwort, isNot(contains('nichts nachbessern')));
        expect(result.antwort, isNot(contains('DO NOT DISCLOSE')));
        expect(forum.lesezugriffe, isEmpty);
        expect(stand.sperren, isEmpty);
      },
    );
  }

  test('an altered post is reported by kind, without content, and nothing is corrected', () async {
    await start(level: Bestaetigungen.keine);
    forum.stored = (sent) => '${sent.replaceAll(' id="bericht"', '')}<p>DO NOT DISCLOSE</p>';
    final response = await stand.ohneFreigabe('forum_thema_anlegen', topicArgs());
    expect(
      response,
      allOf(contains('verified: false'), contains('weicht ab'), contains('Sprungmarken'), contains('Text')),
    );
    expect(response, isNot(contains('DO NOT DISCLOSE')));
    expect(forum.schreibversuche, hasLength(1));
    expect(stand.sperren, isEmpty);
  });

  test('a smiley shown as an image leaves a new topic "nicht geprüft"', () async {
    await start(level: Bestaetigungen.keine);
    forum.stored = (sent) => '$sent<img class="icon emoticon" alt="smile" src="x">';
    final response = await stand.ohneFreigabe('forum_thema_anlegen', topicArgs());
    expect(response, allOf(contains('verified: false'), contains('nicht geprüft'), isNot(contains('weicht ab'))));
    expect(stand.sperren, isEmpty);
  });

  test('a new topic is found although the service escapes the subject', () async {
    await start(level: Bestaetigungen.keine);
    forum.escapedSubjects = true;
    final response = await stand.ohneFreigabe('forum_thema_anlegen', {...topicArgs(), 'betreff': 'ZZ A & "B"'});
    expect(response, allOf(contains('verified: true'), contains('stimmt')));
  });

  for (final failing in [true, false]) {
    test('an ${failing ? "unreadable" : "ambiguous"} own post stays "nicht geprüft"', () async {
      await start(level: Bestaetigungen.keine);
      if (failing) {
        forum.lesenScheitert.add('mod_forum_get_discussion_posts_by_userid');
      } else {
        forum.twice = true;
      }
      final response = await stand.ohneFreigabe('forum_thema_anlegen', topicArgs());
      expect(response, allOf(contains('verified: false'), contains('nicht geprüft'), isNot(contains('DO NOT DISCLOSE'))));
      expect(forum.schreibversuche, hasLength(1));
      expect(stand.sperren, isEmpty);
    });
  }

  test('own posts can be read only with the own user id and these arguments', () async {
    await start(level: Bestaetigungen.keine);
    final allowed = stand.zugang.dienste['mod_forum_get_discussion_posts_by_userid']!;
    const own = MoodleDoppel.eigeneId;
    await stand.ohneFreigabe('forum_thema_anlegen', topicArgs());
    expect(allowed({'userid': own, 'cmid': 101}), isTrue);
    for (final args in <Map<String, Object?>>[
      {'userid': own + 1, 'cmid': 101},
      {'userid': own},
      {'userid': own, 'cmid': 0},
      {'userid': own, 'cmid': '101'},
      {'userid': own, 'cmid': 101, 'sortby': 'created'},
    ]) {
      expect(allowed(args), isFalse, reason: '$args');
    }
    final read = await stand.zugang.dienst('mod_forum_get_discussion_posts_by_userid', {'userid': own, 'cmid': 101});
    expect('$read', isNot(contains('DO NOT DISCLOSE')));
    expect((read as List).first.keys, unorderedEquals(['id', 'parentid', 'discussionid', 'subject', 'message', 'messageformat']));
  });

  test('declining a visible forum write sends nothing', () async {
    await start();
    final result = await stand.mitFreigabe(
      'forum_thema_anlegen',
      topicArgs(),
      ja: false,
    );
    expect(result.antwort, contains(abgelehnt));
    expect(forum.schreibversuche, isEmpty);
  });

  test('changed forum during approval prevents posting', () async {
    await start();
    final result = await stand.mitFreigabe(
      'forum_thema_anlegen',
      topicArgs(),
      ja: true,
      waehrenddessen: () => forum.name = 'ZZ Anderes Forum',
    );
    expect(result.antwort, contains('nichts geändert'));
    expect(forum.schreibversuche, isEmpty);
  });

  for (final reply in [false, true]) {
    test(
      'lost ${reply ? "reply" : "topic"} response blocks another POST after storage',
      () async {
        await start(level: Bestaetigungen.keine);
        forum.ohneAntwortAb = 1;
        forum.ohneAntwortWendetAn = true;
        final tool = reply ? 'forum_antworten' : 'forum_thema_anlegen';
        final args = reply ? replyArgs() : topicArgs();
        final first = await stand.ohneFreigabe(tool, args);
        expect(first, contains('Ausgang unklar'));
        expect(stand.sperren, hasLength(1));
        final second = await stand.ohneFreigabe(tool, args);
        expect(second, contains('Nicht erneut schreiben'));
        expect(forum.schreibversuche, hasLength(1));
      },
    );
  }

  test(
    'reply response with changed HTML is never reported as verified',
    () async {
      await start(level: Bestaetigungen.keine);
      forum.altered = true;
      final response = await stand.ohneFreigabe('forum_antworten', replyArgs());
      expect(
        response,
        allOf(
          contains('Schreibantwort: weicht ab'),
          contains('verified: false'),
          contains('nichts nachbessern, nicht erneut posten'),
        ),
      );
      expect(stand.sperren, isEmpty);
    },
  );

  test('an HTTP 500 after posting keeps the topic locked', () async {
    await start(level: Bestaetigungen.keine);
    forum.antwortVerlorenNachSpeichern('/mod/forum/post.php', status: 500);
    final response = await stand.ohneFreigabe(
      'forum_thema_anlegen',
      topicArgs(),
    );
    expect(response, contains('Ausgang unklar'));
    expect(forum.topic?['message[text]'], _html);
    expect(stand.sperren, hasLength(1));
  });

  test('an explicit HTTP 403 refuses a topic without a lock', () async {
    await start(level: Bestaetigungen.keine);
    forum.ablehnenAb = 1;
    forum.ablehnenSeitenStatus = 403;
    final response = await stand.ohneFreigabe(
      'forum_thema_anlegen',
      topicArgs(),
    );
    expect(response, allOf(contains('abgelehnt'), contains('verified: false')));
    expect(forum.topic, isNull);
    expect(stand.sperren, isEmpty);
  });

  test('a validation error in the actual topic form does not lock the forum or expose text', () async {
    await start(level: Bestaetigungen.keine);
    forum.ablehnenAb = 1;
    forum.formulare['/mod/forum/post.php'] = SeitenFormular(
      (_, _) {},
      abgelehnt: (_) =>
          '<form id="mformforum"><input name="_qf__mod_forum_post_form" value="1">'
          '<div class="invalid-feedback" id="id_error_subject">DO NOT DISCLOSE</div></form>',
    );
    final response = await stand.ohneFreigabe(
      'forum_thema_anlegen',
      topicArgs(),
    );
    expect(response, contains('Prüffehlers im Formular abgelehnt'));
    expect(response, isNot(contains('DO NOT DISCLOSE')));
    expect(stand.sperren, isEmpty);
  });

  for (final code in [
    'nopostforum',
    'invalidparentpostid',
    'invalidparameter',
  ]) {
    test(
      'a definite pre-insert reply rejection ($code) does not lock the target',
      () async {
        await start(level: Bestaetigungen.keine);
        forum.ablehnenAb = 1;
        forum.ablehnenCode = code;
        final response = await stand.ohneFreigabe(
          'forum_antworten',
          replyArgs(),
        );
        expect(
          response,
          allOf(
            contains('vor dem Speichern abgelehnt'),
            contains('verified: false'),
          ),
        );
        expect(forum.reply, isNull);
        expect(stand.sperren, isEmpty);
      },
    );
  }

  test(
    'AJAX error text cannot leak names and does not permit a retry',
    () async {
      await start(level: Bestaetigungen.keine);
      forum.dienstFehlerNachSchreiben = 'DO NOT DISCLOSE';
      final response = await stand.ohneFreigabe('forum_antworten', replyArgs());
      expect(response, contains('Ausgang unklar'));
      expect(response, isNot(contains('DO NOT DISCLOSE')));
      expect(forum.reply, isNotNull);
      expect(stand.sperren, hasLength(1));
    },
  );

  test(
    'reply requires an explicit parent permalink on this instance',
    () async {
      await start(level: Bestaetigungen.keine);
      for (final link in [
        '${forum.basis}/mod/forum/discuss.php?d=7',
        'https://other.example/mod/forum/discuss.php?d=7#p19',
        '${forum.basis}/mod/forum/discuss.php?d=7&d=8#p19',
      ]) {
        final response = await stand.ohneFreigabe('forum_antworten', {
          ...replyArgs(),
          'permalink': link,
        });
        expect(response, contains('Beitragslink'));
      }
      expect(forum.schreibversuche, isEmpty);
      expect(forum.lesezugriffe, isEmpty);
    },
  );

  test('forum reading and other posting actions stay outside the allowlist', () async {
    await start();
    // No HTTP fixture is needed; test the same URL gate used for every request.
    final access = MoodleZugang(stand.protokoll);
    expect(
      access.erlaubtZumLesen(
        Uri.parse('https://moodle.schule.example/mod/forum/post.php?forum=9'),
      ),
      isFalse,
    );
    for (final path in [
      '/mod/forum/view.php?f=9',
      '/mod/forum/discuss.php?d=7',
      '/mod/forum/post.php?reply=19',
      '/mod/forum/post.php?edit=19',
      '/mod/forum/post.php?delete=19',
    ]) {
      expect(
        access.erlaubt('GET', Uri.parse('https://moodle.schule.example$path')),
        isFalse,
      );
    }
  });
}

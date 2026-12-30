// Moodle-AJAX-Dienstaufrufe (lib/ajax/service.php) und Hintergrund-Proben
// (Angebot der Instanz, E47) für MoodleZugang.

import 'dart:convert';

import '../moodle_antwort.dart';
import '../mootimeter_filter.dart';
import '../positivliste/dienste.dart' as moodle_dienste;
import '../positivliste/kursbadges.dart';
import 'sitzung.dart';
import 'transport.dart';

/// Führt AJAX-Dienstaufrufe und Hintergrund-Proben für [MoodleZugang] aus.
class MoodleDienst {
  MoodleDienst(
    this._stand,
    this._transport, {
    required this.sesskey,
    required this.neuAnmelden,
    required this.ssoAbgelaufenMelden,
    required this.werkzeuge,
  });

  final SitzungsStand _stand;
  final MoodleTransport _transport;
  final Future<String> Function() sesskey;
  final Future<void> Function({Future<void>? abbruch}) neuAnmelden;
  final void Function(String grund) ssoAbgelaufenMelden;
  final Aufrufer Function() werkzeuge;

  /// The only fields of a post that leave [aufrufen].
  static const _postFields = ['id', 'discussionid', 'parentid', 'subject', 'message', 'messageformat'];

  static Map<String, Object?> _postOnly(Map<Object?, Object?> post) =>
      {for (final key in _postFields) key: post[key]};

  // The requests that find out what the instance offers (E47) run beside the
  // teacher's work. None of them logs in again, ends the session or repeats:
  // whatever goes wrong only means "unknown".

  /// The own courses, for `meineKurse` during that search.
  Future<Object?> probeCourses(Map<String, Object?> args) =>
      _probeService('core_course_get_enrolled_courses_by_timeline_classification', args);

  /// The courses visited last, for `zuletztBesucht` during that search.
  Future<Object?> probeRecentCourses(Map<String, Object?> args) async {
    _stand.pruefeAngemeldet();
    if (_stand.eigeneId == null && !_stand.sso) {
      await _transport.roh('GET', _stand.adresse('/login/index.php'));
    }
    if (_stand.eigeneId == null) throw MoodleFehler('core_course_get_recent_courses: ohne eigene Nummer.');
    return _probeService('core_course_get_recent_courses', {'userid': _stand.eigeneId, ...args});
  }

  /// A service during that search. `sesskey` would log in again, or log out,
  /// if the login page shows no session, so the key is fetched here.
  Future<Object?> _probeService(String name, Map<String, Object?> args) async {
    _stand.pruefeAngemeldet();
    if (_stand.sesskey == null && !_stand.sso) {
      await _transport.roh('GET', _stand.adresse('/login/index.php'));
    }
    if (_stand.sesskey == null) throw MoodleFehler('$name: ohne sesskey.');
    return aufrufen(name, args, wiederanmelden: false);
  }

  /// The course search only site administrators may run (#328), without a new
  /// login like the requests above.
  Future<Object?> probeSystemSearch() =>
      _probeService(moodle_dienste.systemSearchService, moodle_dienste.systemSearchArgs);

  /// Reads [uri] for [caller] during that search; the login page is an error.
  Future<Antwort> probeRead(Uri uri, {Aufrufer? caller}) async {
    _stand.pruefeAngemeldet();
    final r = await _transport.mitUmleitungen(_stand.ausUri(uri), caller ?? werkzeuge(), null, null);
    if (_stand.istAnmeldeseite(r.pfad)) throw MoodleFehler('Sitzung abgelaufen.');
    return r;
  }

  /// The activity chooser of [course] (E47). Without a new login: a course
  /// that refuses the account must not end or renew the session.
  Future<Object?> contentItems(int course) =>
      _probeService('core_course_get_course_content_items', {'courseid': course});

  /// Ruft einen Moodle-AJAX-Dienst über `lib/ajax/service.php` auf, filtert
  /// datenschutzrelevante Antworten (eigene Forumsbeiträge, Badge-Warnungen)
  /// und wiederholt bei abgelaufener Passwort-Sitzung genau einmal.
  Future<Object?> aufrufen(
    String name,
    Map<String, Object?> args, {
    Future<void>? abbruch,
    bool wiederanmelden = true,
    Aufrufer? aufrufer,
  }) async {
    for (var versuch = 0; versuch < 2; versuch++) {
      final key = await sesskey();
      final rumpf = jsonEncode([
        {'index': 0, 'methodname': name, 'args': args},
      ]);
      // Moodle verlängert die Sitzung bei jeder Anfrage, auch bei der Frage nach
      // der Restzeit selbst; `nosessionupdate` (so senden es Moodles Seiten)
      // verhindert das. Ohne den Parameter käme nie die Vorwarnung, und die
      // Sitzung liefe ohne den Haken „aufrechterhalten“ weiter.
      final ohneVerlaengern = name == moodle_dienste.restzeitDienst ? '&nosessionupdate=true' : '';
      final r = await _transport.roh(
        'POST',
        _stand.adresse('/lib/ajax/service.php?sesskey=$key&info=$name$ohneVerlaengern'),
        rumpf: rumpf,
        abbruch: abbruch,
        aufrufer: aufrufer,
      );
      if (!wiederanmelden) {
        // Statt der JSON-Antwort schickt Moodle eine abgelaufene Sitzung auch
        // auf die Anmeldeseite.
        final ziel = _transport.umleitung(r);
        if (ziel != null && _stand.istAnmeldeseite(ziel)) throw SsoSitzungAbgelaufen();
      } else if (_stand.sso) {
        // Ein Dienst kann schreiben (ein Aufruf mit Wirkung): Unter SSO wartet
        // und wiederholt er nie, die Lehrkraft bekommt die Bitte (E41, E37).
        final ziel = _transport.umleitung(r);
        if (ziel != null && _stand.istAnmeldeseite(ziel)) {
          ssoAbgelaufenMelden(ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
      }
      if (r.status == 403) throw DienstVerboten(name);
      // Bei einem Serverfehler kann Moodle schon geschrieben haben (E37).
      // Der JSON-Inhalt darf weder Erfolg noch eine Wiederholung auslösen.
      if (r.status >= 500) throw MoodleFehler('$name: HTTP ${r.status}.');
      Object? j;
      try {
        j = jsonDecode(r.text);
      } catch (_) {
        throw MoodleFehler('$name: keine JSON-Antwort (HTTP ${r.status}).');
      }
      final eintrag = j is List && j.isNotEmpty && j.first is Map ? j.first as Map : null;
      final fehler = eintrag?['error'] == true && eintrag?['exception'] is Map
          ? eintrag!['exception'] as Map
          : j is Map && j['error'] != null
          ? j
          : null;
      if (fehler == null && eintrag != null && eintrag['error'] != true) {
        if (name == 'mod_forum_add_discussion_post') {
          // The write response exports only the newly created post, including
          // author metadata. Keep only the fields needed for its verdict.
          final data = eintrag['data'];
          final post = data is Map ? data['post'] : null;
          return <String, Object?>{
            'postid': data is Map ? data['postid'] : null,
            if (post is Map) 'post': _postOnly(post),
          };
        }
        if (name == moodle_dienste.ownPostsService) {
          // Keep the own posts only, before anything else sees the answer.
          final data = eintrag['data'];
          final discussions = data is Map ? data['discussions'] : null;
          if (discussions is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          final own = <Map<String, Object?>>[];
          for (final discussion in discussions) {
            final posts = discussion is Map ? discussion['posts'] : null;
            final mine = posts is Map ? posts['userposts'] : null;
            if (mine is! List) throw MoodleFehler('$name: unerwartete Antwort.');
            own.addAll([for (final post in mine) if (post is Map) _postOnly(post)]);
          }
          return own;
        }
        if (badgeServices.contains(name)) {
          // The answer names the number of awards (and messages with numbers):
          // only the codes of the warnings leave this method.
          final data = eintrag['data'];
          final warnings = data is Map ? data['warnings'] : null;
          if (warnings is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          return <String>[
            for (final w in warnings)
              if (w is Map) '${w['warningcode']}',
          ];
        }
        final filteredMootimeter =
            filterMootimeterServiceResponse(name, eintrag['data']);
        if (filteredMootimeter != null) return filteredMootimeter;
        return eintrag['data'];
      }
      final code = fehler?['errorcode'] is String ? fehler!['errorcode'] as String : null;
      if (versuch == 0 &&
          const {
            'servicerequireslogin',
            'requireloginerror',
            'invalidsesskey',
          }.contains(code)) {
        if (!wiederanmelden) throw SsoSitzungAbgelaufen();
        if (_stand.sso) {
          ssoAbgelaufenMelden(ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
        _stand.sesskey = null;
        await neuAnmelden(abbruch: abbruch);
        continue;
      }
      // Auch nach der einen Neuanmeldung kein Zugang: kein Sitzungsproblem,
      // sondern ein Recht, das diesem Konto fehlt (siehe kontoHinweis).
      final zugang = const {'requireloginerror', 'nopermissions', 'requirecapability'}.contains(code)
          ? ' Moodle verweigert dem in moocp angemeldeten Konto den Zugriff. $kontoHinweis'
          : '';
      if (name == 'mod_forum_add_discussion_post') {
        // An exception can contain names or server-side content. Also an error
        // after insertion is possible: leave the outcome unknown (E37).
        throw MoodleFehler('Moodle hat die Forumsantwort nicht bestätigt (HTTP ${r.status}).', dienstFehlercode: code);
      }
      if (badgeServices.contains(name)) {
        // The text of an exception can carry server-side content.
        throw MoodleFehler(
          'Moodle hat das Schalten des Badges nicht bestätigt (HTTP ${r.status}'
          '${code == null ? '' : ', Fehlercode $code'}).$zugang',
          dienstFehlercode: code,
        );
      }
      throw MoodleFehler('$name abgelehnt: ${fehler?['message'] ?? r.text}$zugang', dienstFehlercode: code);
    }
    throw MoodleFehler('$name: Sitzung nicht wiederherzustellen.');
  }
}

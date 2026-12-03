// Wiederverwendbares Moodle-Doppel für Tests der Schreibwerkzeuge über MCP
// (zusammen mit schreib_pruefstand.dart). Es antwortet auf 127.0.0.1 und kann,
// was jedes Schreibwerkzeug braucht: Anmeldung, sesskey, das
// Bearbeitungsformular einer Aktivität (Namensprüfung),
// core_courseformat_get_state, die eigene Kursliste und service.php je
// Methode. Dazu Seiten (GET) und Formulare unter *_ajax.php.
//
// Was ein Werkzeug darüber hinaus braucht, meldet ein eigenes Doppel an
// (Vorbild: board_doppel.dart). Es hält den Stand von Moodle in eigenen
// Feldern und trägt im Konstruktor ein, was Moodle darauf tut:
//
//   seiten['/mod/x/view.php'] = (query) => '<div …>';   // GET, nur lesen
//   lesedienste['mod_x_get'] = (args) => stand;         // service.php, liest
//   schreibdienste['mod_x_delete'] = (args) { …; };     // service.php, ändert
//   ajaxFormulare['/mod/x/edit_ajax.php'] = AjaxFormular(felder, speichern);
//   dynamischeFormulare[r'mod_x\form\edit'] = DynamischesFormular(…);
//   aktivitaet(101, 'x', 'ZZ Name');                    // modedit und Kurs
//
// Die App prüft jede Anfrage gegen ihre Positivliste: Ein Doppel sieht nur,
// was wirklich hinausginge.
//
// Fehlerschalter, für jedes Werkzeug gleich:
//   [lesenScheitert]     -- Moodle meldet beim Lesen einen Fehler (HTTP 500
//                           bei Seiten, Fehlerantwort bei Diensten);
//   [ablehnenAb]         -- Moodle lehnt ab dem n-ten Schreiben ab;
//   [ohneAntwortAb]      -- beim n-ten Schreiben reißt die Verbindung ab;
//   [ruecklesenAbreissen] -- nach dem ersten Schreiben reißt jedes Lesen ab.
// Den Stand während einer offenen Freigabe ändert der Test selbst
// (SchreibPruefstand.mitFreigabe, `waehrenddessen`).
import 'dart:convert';
import 'dart:io';

typedef Dienst = Object? Function(Map<String, Object?> args);

/// Ein Formular unter *_ajax.php: leer gesendet liefert es seine [felder],
/// gefüllt speichert [speichern] mit der Query der Adresse.
class AjaxFormular {
  AjaxFormular(this.felder, this.speichern);
  final Map<String, String> Function(Map<String, String> query) felder;
  final void Function(Map<String, String> query, Map<String, String> werte) speichern;
}

/// Eine Klasse für core_form_dynamic_form: Das Laden liefert [felder] zu den
/// Parametern, das Absenden ruft [speichern] mit den Formularwerten.
class DynamischesFormular {
  DynamischesFormular(this.felder, this.speichern);
  final Map<String, String> Function(Map<String, String> parameter) felder;
  final void Function(Map<String, String> werte) speichern;
}

class _Abreissen implements Exception {}

class MoodleDoppel {
  static const benutzer = 'e.mustermann';
  static const passwort = 'test-geheim-23';
  static const sesskey = 'sk23';
  static const eigeneId = 42;
  static const kurs = 12;
  static const kursName = 'ZZ Testkurs';

  /// Das Kennzeichen eines abgesendeten Formulars: Nur das Doppel setzt es, so
  /// unterscheidet es Laden und Speichern.
  static const _abgesendet = '_qf__zz_doppel';

  late HttpServer _server;
  final Set<String> _angemeldet = {};
  int _sitzungen = 0;

  final seiten = <String, String Function(Map<String, String> query)>{};
  final lesedienste = <String, Dienst>{};
  final schreibdienste = <String, Dienst>{};
  final ajaxFormulare = <String, AjaxFormular>{};
  final dynamischeFormulare = <String, DynamischesFormular>{};

  /// cmid -> (Modul, Name); Grundlage von modedit.php und der Kursstruktur.
  final aktivitaeten = <int, ({String modul, String name, bool sichtbar})>{};

  /// Jedes Schreiben, das Moodle erreicht hat, in der Reihenfolge, auch ein
  /// abgelehntes oder eines ohne Antwort: der Name des Dienstes, die
  /// Formularklasse oder Pfad und Query des Formulars.
  final schreibversuche = <String>[];

  /// Namen der Lesedienste, Seiten und Formular-Ladevorgänge, die scheitern.
  final lesenScheitert = <String>{};
  int? ablehnenAb;
  int? ohneAntwortAb;

  /// Ob Moodle das Schreiben ohne Antwort ([ohneAntwortAb]) doch ausführt.
  bool ohneAntwortWendetAn = false;
  bool ruecklesenAbreissen = false;

  /// Moodle meldet Erfolg, ändert aber nichts.
  bool schreibenOhneWirkung = false;

  Uri get basis => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> starten() async {
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode(_kursstand());
    lesedienste['core_course_get_enrolled_courses_by_timeline_classification'] = (_) => {
          'courses': [
            {'id': kurs, 'fullname': kursName, 'shortname': 'ZZ', 'hidden': false}
          ]
        };
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((r) async {
      try {
        await _antworte(r);
      } on _Abreissen {
        (await r.response.detachSocket(writeHeaders: false)).destroy();
      }
    });
  }

  Future<void> stoppen() => _server.close(force: true);

  void aktivitaet(int cmid, String modul, String name, {bool sichtbar = false}) =>
      aktivitaeten[cmid] = (modul: modul, name: name, sichtbar: sichtbar);

  void umbenennen(int cmid, String name) {
    final a = aktivitaeten[cmid]!;
    aktivitaeten[cmid] = (modul: a.modul, name: name, sichtbar: a.sichtbar);
  }

  Map<String, Object?> _kursstand() => {
        'course': {
          'sectionlist': ['1']
        },
        'section': [
          {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [...aktivitaeten.keys]}
        ],
        'cm': [
          for (final e in aktivitaeten.entries)
            {'id': e.key, 'module': e.value.modul, 'name': e.value.name, 'visible': e.value.sichtbar ? 1 : 0, 'sectionid': 1}
        ],
      };

  void _lesen(String was) {
    if (ruecklesenAbreissen && schreibversuche.isNotEmpty) throw _Abreissen();
    if (lesenScheitert.contains(was)) throw const _Fehler('ZZ Fehler beim Lesen');
  }

  /// Ein Schreiben: zählt mit, wendet die Fehlerschalter an und ändert den
  /// Stand ([tun]). false heißt abgelehnt.
  bool _schreiben(String was, void Function() tun) {
    schreibversuche.add(was);
    final n = schreibversuche.length;
    if (ohneAntwortAb != null && n == ohneAntwortAb) {
      if (ohneAntwortWendetAn) tun();
      throw _Abreissen();
    }
    if (ablehnenAb != null && n >= ablehnenAb!) return false;
    if (!schreibenOhneWirkung) tun();
    return true;
  }

  Future<void> _antworte(HttpRequest r) async {
    final sitzung = r.cookies.where((c) => c.name == 'MoodleSession').firstOrNull?.value;
    final eingeloggt = sitzung != null && _angemeldet.contains(sitzung);
    final pfad = r.uri.path;
    final query = r.uri.queryParameters;
    if (pfad == '/login/index.php') {
      if (r.method == 'GET') {
        if (query.containsKey('testsession')) return _umleiten(r, eingeloggt ? '/my/' : '/login/index.php');
        if (eingeloggt) return _html(r, 'Sie sind bereits angemeldet.');
        r.response.cookies.add(Cookie('MoodleSession', 's${_sitzungen++}'));
        return _html(r, '<form><input name="logintoken" value="tok"></form>');
      }
      final f = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      if (sitzung != null && f['username'] == benutzer && f['password'] == passwort && f['logintoken'] == 'tok') {
        _angemeldet.add(sitzung);
        return _umleiten(r, '/login/index.php?testsession=1');
      }
      return _umleiten(r, '/login/index.php');
    }
    if (!eingeloggt) return _umleiten(r, '/login/index.php');
    if (pfad == '/lib/ajax/service.php') return _dienst(r);
    try {
      final ajax = ajaxFormulare[pfad];
      if (ajax != null && r.method == 'POST') return await _ajax(r, ajax);
      if (r.method == 'GET') {
        _lesen(pfad);
        final cmid = int.tryParse(query['update'] ?? '');
        if (pfad == '/course/modedit.php' && aktivitaeten.containsKey(cmid)) return await _html(r, _modedit(cmid!));
        final seite = seiten[pfad];
        if (seite != null) return await _html(r, seite(query));
      }
    } on _Fehler catch (x) {
      return _html(r, x.meldung, status: HttpStatus.internalServerError);
    }
    return _html(r, 'nicht gefunden', status: HttpStatus.notFound);
  }

  String _modedit(int cmid) {
    final a = aktivitaeten[cmid]!;
    return '<form class="mform" method="post" action="/course/modedit.php">'
        '${_eingaben({
          'sesskey': sesskey,
          'modulename': a.modul,
          '_qf__mod_${a.modul}_mod_form': '1',
          'course': '$kurs',
          'update': '$cmid',
          'name': a.name,
        })}</form>';
  }

  Future<void> _dienst(HttpRequest r) async {
    final anfrage = (jsonDecode(await utf8.decoder.bind(r).join()) as List).single as Map;
    final name = anfrage['methodname'] as String;
    final args = (anfrage['args'] as Map).cast<String, Object?>();
    Object? antwort;
    try {
      if (name == 'core_form_dynamic_form') {
        antwort = _dynamisch(args);
      } else if (lesedienste[name] case final lesen?) {
        _lesen(name);
        antwort = lesen(args);
      } else if (schreibdienste[name] case final schreiben?) {
        Object? ergebnis;
        if (!_schreiben(name, () => ergebnis = schreiben(args))) throw const _Fehler('ZZ abgelehnt');
        antwort = ergebnis;
      } else {
        throw _Fehler('ZZ: Dienst $name kennt das Doppel nicht');
      }
    } on _Fehler catch (x) {
      return _json(r, [
        {
          'error': true,
          'exception': {'message': x.meldung, 'errorcode': 'nopermissions'}
        }
      ]);
    }
    return _json(r, [
      {'error': false, 'data': antwort}
    ]);
  }

  Object _dynamisch(Map<String, Object?> args) {
    final klasse = args['form'] as String;
    final formular = dynamischeFormulare[klasse];
    if (formular == null) throw _Fehler('ZZ: Formular $klasse kennt das Doppel nicht');
    final werte = Uri.splitQueryString(args['formdata'] as String);
    if (!werte.containsKey(_abgesendet)) {
      _lesen(klasse);
      return {'submitted': false, 'html': _formular(formular.felder(werte))};
    }
    return {'submitted': _schreiben(klasse, () => formular.speichern(werte))};
  }

  Future<void> _ajax(HttpRequest r, AjaxFormular formular) async {
    final werte = Uri.splitQueryString(await utf8.decoder.bind(r).join());
    final query = r.uri.queryParameters;
    Map<String, Object?> render() => {'status': 'render', 'html': _formular(formular.felder(query))};
    if (werte.isEmpty) {
      _lesen(r.uri.path);
      return _json(r, {'data': render()});
    }
    final gespeichert = _schreiben('${r.uri.path}?${r.uri.query}', () => formular.speichern(query, werte));
    return _json(r, {
      'data': gespeichert ? {'status': 'submitted', 'callbackdata': <String, Object?>{}} : render()
    });
  }

  String _formular(Map<String, String> felder) =>
      '<form class="mform">${_eingaben({'sesskey': sesskey, _abgesendet: '1', ...felder})}</form>';

  String _eingaben(Map<String, String> felder) {
    const maske = HtmlEscape(HtmlEscapeMode.attribute);
    return [
      for (final e in felder.entries) '<input type="text" name="${maske.convert(e.key)}" value="${maske.convert(e.value)}">'
    ].join();
  }

  Future<void> _umleiten(HttpRequest r, String ziel) async {
    r.response.redirect(Uri.parse(ziel), status: HttpStatus.seeOther);
    await r.response.close();
  }

  Future<void> _html(HttpRequest r, String body, {int status = HttpStatus.ok}) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write('<html><body><script>M.cfg = {"sesskey":"$sesskey","userId":$eigeneId,"courseId":$kurs,'
          '"contextid":"55"};</script>$body</body></html>');
    await r.response.close();
  }

  Future<void> _json(HttpRequest r, Object body) async {
    r.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await r.response.close();
  }
}

class _Fehler implements Exception {
  const _Fehler(this.meldung);
  final String meldung;
}

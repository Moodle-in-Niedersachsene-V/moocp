// Wiederverwendbares Moodle-Doppel für Tests der Schreibwerkzeuge über MCP
// (zusammen mit schreib_pruefstand.dart). Es antwortet auf 127.0.0.1 und kann,
// was jedes Schreibwerkzeug braucht: Anmeldung, sesskey, das
// Bearbeitungsformular einer Aktivität (Namensprüfung),
// core_courseformat_get_state, die eigene Kursliste und service.php je
// Methode. Dazu Seiten (GET), gewöhnliche Formulare (POST), GET-Aufrufe, die
// schreiben, und Formulare unter *_ajax.php.
//
// Was ein Werkzeug darüber hinaus braucht, meldet ein eigenes Doppel an
// (Vorbild: board_doppel.dart). Es hält den Stand von Moodle in eigenen
// Feldern und trägt im Konstruktor ein, was Moodle darauf tut:
//
//   seiten['/mod/x/view.php'] = (query) => '<div …>';   // GET, nur lesen
//   lesedienste['mod_x_get'] = (args) => stand;         // service.php, liest
//   schreibdienste['mod_x_delete'] = (args) { …; };     // service.php, ändert
//   formulare['/mod/x/edit.php'] = SeitenFormular(speichern); // POST, ändert
//   schreibseiten['/mod/x/delete.php'] = SchreibSeite(tun);   // GET, ändert
//   ajaxFormulare['/mod/x/edit_ajax.php'] = AjaxFormular(felder, speichern);
//   jsonFormulare['/mod/x/edit_rest.php'] = JsonFormular(speichern); // POST, ändert
//   dynamischeFormulare[r'mod_x\form\edit'] = DynamischesFormular(…);
//   aktivitaet(101, 'x', 'ZZ Name');                    // modedit und Kurs
//
// Alle Pfade sind Moodle-Pfade ohne Basispfad (E40). Mit
// `MoodleDoppel(basispfad: '/schule')` antwortet das Doppel nur darunter, seine
// Adressen ([basis], Umleitungen, Formularziele) tragen ihn.
//
// Jedes Schreiben muss über [schreibdienste], [formulare], [schreibseiten],
// [ajaxFormulare], [jsonFormulare] oder [dynamischeFormulare] laufen: Nur so zählt es in
// [schreibversuche] und gehorcht den Fehlerschaltern. Ein GET, der in Moodle
// etwas ändert (Link mit sesskey), gehört deshalb in [schreibseiten], nie in
// [seiten]; teilt er den Pfad mit einer lesenden Seite, grenzt ihn
// [SchreibSeite.wenn] ab. Ein Formular, das Moodle per GET zeigt und per POST
// speichert, steht mit demselben Pfad in [seiten] und [formulare]. [formulare]
// liest nur `application/x-www-form-urlencoded`, keinen Datei-Upload. Beide
// leiten nach dem Schreiben um wie Moodle ([SeitenFormular.ziel]); eine
// Ablehnung ist eine Seite mit Fehlermeldung ohne Umleitung.
//
// Die App prüft jede Anfrage gegen ihre Positivliste: Ein Doppel sieht nur,
// was wirklich hinausginge.
//
// Fehlerschalter, für jedes Werkzeug gleich:
//   [lesenScheitert]     -- Moodle meldet beim Lesen einen Fehler (HTTP 500
//                           bei Seiten, Fehlerantwort bei Diensten);
//   [ablehnenAb]         -- Moodle lehnt ab dem n-ten Schreiben ab;
//   [ohneAntwortAb]      -- beim n-ten Schreiben reißt die Verbindung ab;
//   [ohneWirkungAb]      -- ab dem n-ten Schreiben meldet Moodle Erfolg ohne
//                           Änderung ([schreibenOhneWirkung]: ab dem ersten);
//   [schutzBei]          -- beim n-ten Schreiben eines Formulars oder Aufrufs
//                           antwortet ein Schutzdienst, Moodle sieht nichts;
//   [sitzungAbgelaufenBei] -- beim n-ten Schreiben eines Formulars oder
//                           Aufrufs ist die Sitzung weg, Moodle leitet zur
//                           Anmeldung;
//   [ruecklesenAbreissenAb] -- ab dem n-ten Schreiben reißt jedes Lesen ab; n
//                           ist die Zahl der Schreibschritte des Auftrags,
//                           damit nur die abschließende Rückleseprobe fehlt
//                           und Zwischenlesungen (neue Nummer) gelingen.
// Was wann gelesen wurde, steht in [lesezugriffe] ([gelesenNach]).
// Den Stand während einer offenen Freigabe ändert der Test selbst
// (SchreibPruefstand.mitFreigabe, `waehrenddessen`).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'basispfad.dart';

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

/// Ein gewöhnliches Formular (POST): [speichern] bekommt die Query und alle
/// Felder (auch mehrfach genannte); danach leitet das Doppel auf [ziel] um,
/// einen Moodle-Pfad. Mit [zeigtSeite] leitet es nicht um, sondern zeigt die
/// Seite aus [MoodleDoppel.seiten] erneut. [abgelehnt] ist die Seite einer
/// Ablehnung, wenn Moodle dabei mehr zeigt als eine Meldung (etwa das Formular
/// mit dem Fehler am Feld).
class SeitenFormular {
  SeitenFormular(this.speichern, {this.ziel = _startseite, this.zeigtSeite = false, this.zeigtSeiteWenn, this.abgelehnt});
  final void Function(Map<String, String> query, Map<String, List<String>> felder) speichern;
  final String Function(Map<String, String> query) ziel;
  final bool zeigtSeite;

  /// Like [zeigtSeite], but only for these fields: one address whose forms
  /// either redirect or show themselves again.
  final bool Function(Map<String, List<String>> felder)? zeigtSeiteWenn;
  final String Function(Map<String, String> query)? abgelehnt;
}

/// Ein Formular (POST), das mit JSON antwortet wie edit_rest.php: [speichern]
/// bekommt die Felder und liefert die Antwort; eine Ablehnung ist `{"error": …}`.
class JsonFormular {
  JsonFormular(this.speichern);
  final Map<String, Object?> Function(Map<String, String> felder) speichern;
}

/// Ein GET, der schreibt: [tun] ändert den Stand, danach leitet das Doppel auf
/// [ziel] um oder zeigt mit [zeigtSeite] die Seite direkt. Nur Anfragen, für
/// die [wenn] gilt, zählen als Schreiben; die übrigen beantwortet
/// [MoodleDoppel.seiten].
class SchreibSeite {
  SchreibSeite(this.tun, {this.ziel = _startseite, this.wenn = _immer, this.zeigtSeite = false});
  final void Function(Map<String, String> query) tun;
  final String Function(Map<String, String> query) ziel;
  final bool Function(Map<String, String> query) wenn;
  final bool zeigtSeite;
}

String _startseite(Map<String, String> query) => '/my/';
bool _immer(Map<String, String> query) => true;

class _Abreissen implements Exception {}

/// Eine konkrete HTTP-Antwort, auch nach einer schon ausgeführten Änderung.
/// So kann ein Adaptertest Fehler nach dem Speichern darstellen.
class MoodleFehlerAntwort implements Exception {
  const MoodleFehlerAntwort(this.status, this.inhalt);
  final int status;
  final Object inhalt;
}

class MoodleDoppel {
  MoodleDoppel({this.basispfad = ''});

  /// Der Basispfad der Instanzadresse, leer für ein Moodle auf der Wurzel.
  final String basispfad;

  /// Der volle Name des Kurses [kurs] in der eigenen Kursliste.
  String kurstitel = kursName;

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

  /// The session ends and no later login is accepted.
  void loseSessionForGood() {
    _angemeldet.clear();
    anmeldungAblehnen = true;
  }

  bool anmeldungAblehnen = false;
  int _sitzungen = 0;

  final seiten = <String, String Function(Map<String, String> query)>{};

  /// Die Namen der Teilnehmenden des Kurses (`/user/index.php`), die moocp nur
  /// liest, um Gruppennamen zurückzuhalten (#569); null: Die Seite antwortet
  /// mit einem Fehler.
  List<String>? teilnehmende = ['Erika Mustermann'];

  String _teilnehmendenseite() {
    final liste = teilnehmende;
    if (liste == null) throw const _Fehler('ZZ keine Teilnehmenden');
    return '<p data-region="participant-count">${liste.length} Teilnehmer/innen gefunden</p>'
        '<table id="participants"><tbody>${[for (final (i, n) in liste.indexed) '<tr><th><a href="/user/view.php?id=${100 + i}&amp;course=$kurs">$n</a></th></tr>'].join()}</tbody></table>';
  }

  /// Additional HTML on the login page, logged in or not (for instance a
  /// `<link rel="stylesheet">` and the script of the print preparation).
  String loginPageExtra = '';

  /// Additional response headers per page of [seiten] (Cache-Control etc.).
  final pageHeaders = <String, Map<String, String>>{};
  final leseFormulare = <String, String Function(Map<String, String> query, Map<String, List<String>> felder)>{};
  final lesedienste = <String, Dienst>{};
  final schreibdienste = <String, Dienst>{};
  final formulare = <String, SeitenFormular>{};
  final schreibseiten = <String, SchreibSeite>{};
  final ajaxFormulare = <String, AjaxFormular>{};
  final jsonFormulare = <String, JsonFormular>{};
  final dynamischeFormulare = <String, DynamischesFormular>{};

  /// cmid -> Kontextnummer im Bearbeitungsformular (M.cfg.contextid); ohne
  /// Eintrag die der Kursseiten.
  final modeditKontext = <int, String>{};

  /// Weiterer Inhalt des Bearbeitungsformulars (modedit.php) je cmid, innerhalb des Formulars.
  final modeditZusatz = <int, String Function()>{};

  /// cmid -> (Modul, Name); Grundlage von modedit.php und der Kursstruktur.
  final aktivitaeten = <int, ({String modul, String name, bool sichtbar})>{};

  /// Jedes Schreiben, das Moodle erreicht hat, in der Reihenfolge, auch ein
  /// abgelehntes oder eines ohne Antwort: der Name des Dienstes, die
  /// Formularklasse oder Moodle-Pfad und Query des Formulars oder Aufrufs.
  final schreibversuche = <String>[];

  /// Jedes Lesen mit der Zahl der Schreibversuche davor, auch ein
  /// gescheitertes: der Name des Dienstes, die Formularklasse oder der Pfad.
  final lesezugriffe = <({String was, int nachSchreiben})>[];

  /// Was gelesen wurde, nachdem mindestens [n] Schreibversuche angekommen waren.
  List<String> gelesenNach(int n) => [for (final z in lesezugriffe) if (z.nachSchreiben >= n) z.was];

  /// Namen der Lesedienste, Seiten und Formular-Ladevorgänge, die scheitern.
  final lesenScheitert = <String>{};
  int? ablehnenAb;
  /// Eine Ablehnung als HTML-Fehlerseite (200) oder als HTTP-Fehler.
  int ablehnenSeitenStatus = HttpStatus.ok;
  int ablehnenJsonStatus = HttpStatus.ok;
  int? ohneAntwortAb;

  /// A filter before Moodle answers a refused write ([ablehnenAb]) with this
  /// HTTP status, whatever was asked for.
  int? filterStatus;

  /// Der errorcode, mit dem ein abgelehnter Dienst antwortet.
  String ablehnenCode = 'nopermissions';

  /// AJAX-Fehler, den Moodle erst nach der Änderung meldet.
  String? dienstFehlerNachSchreiben;

  /// HTTP-Status einer schreibenden AJAX-Antwort mit erfolgreichem JSON-Inhalt.
  int schreibdienstAntwortStatus = HttpStatus.ok;

  /// Ob Moodle das Schreiben ohne Antwort ([ohneAntwortAb]) doch ausführt.
  bool ohneAntwortWendetAn = false;
  int? ruecklesenAbreissenAb;

  final schutzBei = <int>{};
  final sitzungAbgelaufenBei = <int>{};

  /// Moodle meldet Erfolg, ändert aber nichts.
  bool schreibenOhneWirkung = false;

  /// Ebenso, aber erst ab dem n-ten Schreiben.
  int? ohneWirkungAb;

  /// The value of the `MoodleSession` cookie of a session that is already logged
  /// in, to restore it like a stored one.
  String loggedInSession() {
    final value = 's${_sitzungen++}';
    _angemeldet.add(value);
    return value;
  }

  /// Die Instanzadresse des Doppels.
  Uri get basis => Uri.parse('http://127.0.0.1:${_server.port}$basispfad');

  Future<void> starten() async {
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode(_kursstand());
    lesedienste['core_course_get_enrolled_courses_by_timeline_classification'] = (_) => {
          'courses': [
            {'id': kurs, 'fullname': kurstitel, 'shortname': 'ZZ', 'hidden': false}
          ]
        };
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((r) async {
      try {
        await _antworte(r);
      } on _Abreissen {
        (await r.response.detachSocket(writeHeaders: false)).destroy();
      } on MoodleFehlerAntwort catch (x) {
        r.response
          ..statusCode = x.status
          ..headers.contentType = x.inhalt is String ? ContentType.html : ContentType.json
          ..write(x.inhalt is String ? x.inhalt : jsonEncode(x.inhalt));
        await r.response.close();
      }
    });
  }

  Future<void> stoppen() => _server.close(force: true);

  /// Moodle führt das Speichern des Formulars unter [pfad] aus, die Antwort
  /// geht aber verloren: mit [status] als HTTP-Fehler, sonst reißt beim ersten
  /// Schreiben die Verbindung ab.
  void antwortVerlorenNachSpeichern(String pfad, {int? status}) {
    if (status == null) {
      ohneAntwortAb = 1;
      ohneAntwortWendetAn = true;
      return;
    }
    final f = formulare[pfad]!;
    formulare[pfad] = SeitenFormular((query, felder) {
      f.speichern(query, felder);
      throw MoodleFehlerAntwort(status, 'Interner Fehler');
    });
  }

  void aktivitaet(int cmid, String modul, String name, {bool sichtbar = false}) =>
      aktivitaeten[cmid] = (modul: modul, name: name, sichtbar: sichtbar);

  void umbenennen(int cmid, String name) {
    final a = aktivitaeten[cmid]!;
    aktivitaeten[cmid] = (modul: a.modul, name: name, sichtbar: a.sichtbar);
  }

  /// Group mode the course state reports per cmid (Moodle 4.3 and later);
  /// without an entry the state names none.
  final gruppenmodus = <int, int>{};

  /// Activities the course state lists in a second section.
  final inAbschnittZwei = <int>{};

  /// Whether the course state shows the first section as visible.
  bool abschnittSichtbar = true;

  Map<String, Object?> _kursstand() => {
        'course': {
          'sectionlist': ['1', if (inAbschnittZwei.isNotEmpty) '2']
        },
        'section': [
          {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': abschnittSichtbar ? 1 : 0,
            'cmlist': [...aktivitaeten.keys.where((c) => !inAbschnittZwei.contains(c))]},
          if (inAbschnittZwei.isNotEmpty)
            {'id': 2, 'number': 2, 'title': 'ZZ Anderer', 'visible': 1, 'cmlist': [...inAbschnittZwei]},
        ],
        'cm': [
          for (final e in aktivitaeten.entries)
            {'id': e.key, 'module': e.value.modul, 'name': e.value.name, 'visible': e.value.sichtbar ? 1 : 0,
              'sectionid': inAbschnittZwei.contains(e.key) ? 2 : 1,
              'groupmode': ?gruppenmodus[e.key]}
        ],
      };

  void _lesen(String was) {
    lesezugriffe.add((was: was, nachSchreiben: schreibversuche.length));
    if (ruecklesenAbreissenAb case final n? when schreibversuche.length >= n) throw _Abreissen();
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
    if (ablehnenAb != null && n >= ablehnenAb!) {
      if (filterStatus case final status?) throw MoodleFehlerAntwort(status, 'ZZ abgelehnt');
      return false;
    }
    final ohneWirkung = schreibenOhneWirkung || (ohneWirkungAb != null && n >= ohneWirkungAb!);
    if (!ohneWirkung) tun();
    return true;
  }

  /// Zusatz-Endpunkte eines einzelnen Doppels (etwa Entwurfsdateien).
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async => false;

  Future<void> _antworte(HttpRequest r) async {
    final sitzung = r.cookies.where((c) => c.name == 'MoodleSession').firstOrNull?.value;
    final eingeloggt = sitzung != null && _angemeldet.contains(sitzung);
    final adresse = moodleAdresseVon(r, basispfad);
    if (adresse == null) return _html(r, 'nicht gefunden', status: HttpStatus.notFound);
    final pfad = adresse.split('?').first;
    final query = r.uri.queryParameters;
    if (pfad == '/login/index.php') {
      if (r.method == 'GET') {
        if (query.containsKey('testsession')) return _umleiten(r, eingeloggt ? '/my/' : '/login/index.php');
        if (eingeloggt) return _html(r, 'Sie sind bereits angemeldet.$loginPageExtra');
        r.response.cookies.add(Cookie('MoodleSession', 's${_sitzungen++}'));
        return _html(r, '<form><input name="logintoken" value="tok"></form>$loginPageExtra');
      }
      final f = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      if (!anmeldungAblehnen && sitzung != null && f['username'] == benutzer && f['password'] == passwort && f['logintoken'] == 'tok') {
        _angemeldet.add(sitzung);
        return _umleiten(r, '/login/index.php?testsession=1');
      }
      return _umleiten(r, '/login/index.php');
    }
    if (!eingeloggt) return _umleiten(r, '/login/index.php');
    if (pfad == '/lib/ajax/service.php') return _dienst(r);
    if (await sonderAnfrage(r, pfad, query)) return;
    try {
      final ajax = ajaxFormulare[pfad];
      if (ajax != null && r.method == 'POST') return await _ajax(r, pfad, ajax);
      final json = jsonFormulare[pfad];
      if (json != null && r.method == 'POST') {
        final werte = Uri.splitQueryString(await utf8.decoder.bind(r).join());
        var antwort = <String, Object?>{};
        final angenommen = _schreiben(adresse, () => antwort = json.speichern(werte));
        return await _json(r, angenommen ? antwort : {'error': 'ZZ abgelehnt'},
            status: angenommen ? HttpStatus.ok : ablehnenJsonStatus);
      }
      final leseFormular = leseFormulare[pfad];
      if (leseFormular != null && r.method == 'POST') {
        _lesen(pfad);
        final felder = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
        return await _umleiten(r, leseFormular(query, felder));
      }
      final formular = formulare[pfad];
      if (formular != null && r.method == 'POST') {
        final felder = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
        return await _seiteSchreiben(r, adresse, () => formular.speichern(query, felder), formular.ziel(query),
            seite: formular.zeigtSeite || (formular.zeigtSeiteWenn?.call(felder) ?? false)
                ? () => seiten[pfad]!(query)
                : null,
            abgelehnt: formular.abgelehnt == null ? null : () => formular.abgelehnt!(query));
      }
      if (r.method == 'GET') {
        final aufruf = schreibseiten[pfad];
        if (aufruf != null && aufruf.wenn(query)) {
          return await _seiteSchreiben(r, adresse, () => aufruf.tun(query), aufruf.ziel(query),
              seite: aufruf.zeigtSeite ? () => seiten[pfad]!(query) : null);
        }
        _lesen(pfad);
        final cmid = int.tryParse(query['update'] ?? '');
        if (pfad == '/course/modedit.php' && aktivitaeten.containsKey(cmid)) return await _html(r, _modedit(cmid!), kontext: modeditKontext[cmid]);
        final seite = seiten[pfad] ?? (pfad == '/user/index.php' ? (_) => _teilnehmendenseite() : null);
        if (seite != null) {
          pageHeaders[pfad]?.forEach(r.response.headers.set);
          return await _html(r, seite(query));
        }
      }
    } on SeitenFehler catch (x) {
      return _html(r, x.meldung, status: x.status);
    } on _Fehler catch (x) {
      return _html(r, x.meldung, status: HttpStatus.internalServerError);
    }
    return _html(r, 'nicht gefunden', status: HttpStatus.notFound);
  }

  Future<void> _seiteSchreiben(HttpRequest r, String adresse, void Function() tun, String ziel,
      {String Function()? seite, String Function()? abgelehnt}) {
    final n = schreibversuche.length + 1;
    if (schutzBei.contains(n)) {
      schreibversuche.add(adresse);
      r.response.headers.set('cf-mitigated', 'challenge');
      return _html(r, 'ZZ Prüfung', status: HttpStatus.forbidden);
    }
    if (sitzungAbgelaufenBei.contains(n)) {
      schreibversuche.add(adresse);
      _angemeldet.clear();
      return _umleiten(r, '/login/index.php');
    }
    return _schreiben(adresse, tun)
        ? (seite == null ? _umleiten(r, ziel) : _html(r, seite()))
        : _html(
            r,
            ablehnenSeitenStatus != HttpStatus.ok
                ? 'ZZ abgelehnt'
                : abgelehnt?.call() ?? '<div class="alert alert-danger">ZZ abgelehnt</div>',
            status: ablehnenSeitenStatus,
          );
  }

  String _modedit(int cmid) {
    final a = aktivitaeten[cmid]!;
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '${_eingaben({
          'sesskey': sesskey,
          'modulename': a.modul,
          '_qf__mod_${a.modul}_mod_form': '1',
          'course': '$kurs',
          'update': '$cmid',
          'name': a.name,
        })}${modeditZusatz[cmid]?.call() ?? ''}</form>';
  }

  Future<void> _dienst(HttpRequest r) async {
    final anfrage = (jsonDecode(await utf8.decoder.bind(r).join()) as List).single as Map;
    final name = anfrage['methodname'] as String;
    final args = (anfrage['args'] as Map).cast<String, Object?>();
    Object? antwort;
    var status = HttpStatus.ok;
    try {
      if (name == 'core_form_dynamic_form') {
        antwort = _dynamisch(args);
      } else if (lesedienste[name] case final lesen?) {
        _lesen(name);
        final gelesen = lesen(args);
        antwort = gelesen is Future ? await gelesen : gelesen;
      } else if (schreibdienste[name] case final schreiben?) {
        Object? ergebnis;
        if (!_schreiben(name, () => ergebnis = schreiben(args))) throw _Fehler('ZZ abgelehnt', ablehnenCode);
        if (dienstFehlerNachSchreiben case final code?) throw _Fehler('ZZ Fehler nach dem Schreiben', code);
        status = schreibdienstAntwortStatus;
        antwort = ergebnis;
      } else {
        throw _Fehler('ZZ: Dienst $name kennt das Doppel nicht');
      }
    } on _Fehler catch (x) {
      return _json(r, [
        {
          'error': true,
          'exception': {'message': x.meldung, 'errorcode': x.code}
        }
      ]);
    }
    return _json(r, [
      {'error': false, 'data': antwort}
    ], status: status);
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

  Future<void> _ajax(HttpRequest r, String pfad, AjaxFormular formular) async {
    final werte = Uri.splitQueryString(await utf8.decoder.bind(r).join());
    final query = r.uri.queryParameters;
    Map<String, Object?> render() => {'status': 'render', 'html': _formular(formular.felder(query))};
    if (werte.isEmpty) {
      _lesen(pfad);
      return _json(r, {'data': render()});
    }
    final gespeichert = _schreiben('$pfad?${r.uri.query}', () => formular.speichern(query, werte));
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
    unawaited(r.response.redirect(Uri.parse('$basis$ziel'), status: HttpStatus.seeOther));
    await r.response.close();
  }

  Future<void> _html(HttpRequest r, String body, {int status = HttpStatus.ok, String? kontext}) async {
    final xml = body.startsWith('<?xml');
    r.response
      ..statusCode = status
      ..headers.contentType = xml ? ContentType('application', 'xml', charset: 'utf-8') : ContentType.html
      ..write(xml
          ? body
          : '<html><body><script>M.cfg = {"sesskey":"$sesskey","userId":$eigeneId,"courseId":$kurs,'
              '"contextid":"${kontext ?? '55'}"};</script>$body</body></html>');
    await r.response.close();
  }

  Future<void> _json(HttpRequest r, Object body, {int status = HttpStatus.ok}) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await r.response.close();
  }
}

class _Fehler implements Exception {
  const _Fehler(this.meldung, [this.code = 'nopermissions']);
  final String meldung;
  final String code;
}

/// Eine HTTP-Fehlerseite aus dem Handler, auch nach einer Zustandsänderung.
class SeitenFehler implements Exception {
  const SeitenFehler(this.status, this.meldung);
  final int status;
  final String meldung;
}

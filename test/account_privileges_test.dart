// Account rights after sign-in (#328): which checks go out and what they
// establish (how the app shows it: account_privilege_ui_test.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/account_privileges.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/echte_ein_ausgabe.dart';
import 'hilfen/moodle_doppel.dart';

const _service = 'core_course_search_courses';
const _page = '/course/editcategory.php';

Object? _refused(String code) => throw MoodleFehlerAntwort(200, [
      {
        'error': true,
        'exception': {'message': 'ZZ', 'errorcode': code},
      }
    ]);

String _form(Map<String, String> _) =>
    '<form><input type="hidden" name="_qf__core_course_editcategory_form" value="1"></form>';

String _noPermission(Map<String, String> _) => throw const MoodleFehlerAntwort(
    404, '<div class="errorbox">ZZ<a href="https://docs.moodle.org/501/en/error/moodle/nopermissions">?</a></div>');

void main() {
  late MoodleDoppel moodle;
  late Protokoll log;
  MoodleZugang? access;

  String logText() => log.eintraege.map((e) => e.text).join('\n');

  setUp(() async {
    moodle = MoodleDoppel(basispfad: werkzeugBasispfade.first);
    log = Protokoll();
    await moodle.starten();
  });
  tearDown(() async {
    access?.abmelden(stillschweigend: true);
    await moodle.stoppen();
  });

  /// The answers of Moodle to the two checks.
  void rights({required Object? Function() search, required String Function(Map<String, String>) page}) {
    moodle.lesedienste[_service] = (args) {
      expect(args, {'criterianame': 'modulelist', 'criteriavalue': 'moocpkeinmodul'});
      return search();
    };
    moodle.seiten[_page] = page;
  }

  Object? admin() => {'total': 0, 'courses': <Object?>[]};

  /// Restores a session, the way a sign-in reaches the checker in the app.
  Future<AccountPrivilegeChecker> signIn() async {
    final zugang = access = MoodleZugang.fuerTestOhneAnmeldung(log, moodle.basis);
    final checker = AccountPrivilegeChecker(zugang);
    expect(await zugang.ssoWiederherstellen('${moodle.basis}', {'MoodleSession': moodle.loggedInSession()}), isTrue);
    await bisWahr(
        () => checker.state.value != AccountPrivilege.unknown ||
            logText().contains('Kontorechte') ||
            moodle.lesezugriffe.any((z) => z.was == _page),
        was: 'Ergebnis der Rechteprüfung');
    return checker;
  }

  test('site administration: warned once, the second check is not asked, sign-out resets', () async {
    rights(search: admin, page: _form);
    final checker = await signIn();
    expect(checker.state.value, AccountPrivilege.siteAdmin);
    expect(checker.takeWarning(), isTrue);
    expect(checker.takeWarning(), isFalse);
    expect(moodle.lesezugriffe.map((z) => z.was), isNot(contains(_page)));
    access!.abmelden(stillschweigend: true);
    expect(checker.state.value, AccountPrivilege.unknown);
  });

  for (final (name, search, page, expected) in [
    ('system manager', () => _refused('nopermissions'), _form, AccountPrivilege.systemManager),
    ('neither', () => _refused('nopermissions'), _noPermission, AccountPrivilege.none),
    ('another error of the search', () => _refused('invalidrecord'), _noPermission, AccountPrivilege.unknown),
    ('a page without form and error code', () => _refused('nopermissions'), (_) => '<p>ZZ</p>', AccountPrivilege.unknown),
  ]) {
    test('$name: ${expected.name}, no warning', () async {
      rights(search: search, page: page);
      final checker = await signIn();
      await bisWahr(
        () =>
            (expected == AccountPrivilege.unknown
                ? logText().contains('Kontorechte nicht feststellbar')
                : logText().contains('editcategory.php')) &&
            checker.state.value == expected,
        was: 'Ergebnis ${expected.name}',
      );
      expect(checker.takeWarning(), isFalse);
    });
  }

  test('a silent new login checks again without warning again', () async {
    rights(search: admin, page: _form);
    final zugang = access = await MoodleZugang.fuerTest(log, moodle.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
    final checker = AccountPrivilegeChecker(zugang);
    Future<void> renew() async {
      zugang.sitzungVerwerfen();
      await zugang.dienst('core_courseformat_get_state', {'courseid': MoodleDoppel.kurs});
    }

    await renew();
    await bisWahr(() => checker.state.value == AccountPrivilege.siteAdmin, was: 'Prüfung nach der Neuanmeldung');
    expect(checker.takeWarning(), isTrue);
    rights(search: () => _refused('nopermissions'), page: _noPermission);
    await renew();
    await bisWahr(() => checker.state.value == AccountPrivilege.none, was: 'zweite Prüfung');
    rights(search: admin, page: _form);
    await renew();
    await bisWahr(() => checker.state.value == AccountPrivilege.siteAdmin, was: 'dritte Prüfung');
    expect(checker.takeWarning(), isFalse);
  });

  test('allowlist: only the fixed arguments, only parent 0, nothing for plugins', () {
    final zugang = MoodleZugang(log);
    final page = Uri.parse('$_page?parent=0');
    expect(zugang.erlaubt('GET', page), isTrue);
    expect(zugang.erlaubtZumLesen(page), isFalse);
    expect(zugang.erlaubt('POST', page, const [MapEntry('name', 'ZZ')]), isFalse);
    for (final other in ['$_page?parent=1', '$_page?id=1', '$_page?parent=0&id=1']) {
      expect(zugang.erlaubt('GET', Uri.parse(other)), isFalse, reason: other);
    }
    final allowed = zugang.dienste[_service]!;
    expect(allowed({'criterianame': 'modulelist', 'criteriavalue': 'moocpkeinmodul'}), isTrue);
    for (final args in [
      {'criterianame': 'modulelist', 'criteriavalue': 'assign'},
      {'criterianame': 'search', 'criteriavalue': 'moocpkeinmodul'},
      {'criterianame': 'modulelist', 'criteriavalue': 'moocpkeinmodul', 'perpage': 100},
    ]) {
      expect(allowed(args), isFalse, reason: '$args');
    }
  });
}

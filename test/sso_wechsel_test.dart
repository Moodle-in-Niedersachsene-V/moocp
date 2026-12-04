import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart' show aufSsoWechseln;
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const adresse = 'https://moodle.schule.example';
  final profil = Profil(kennung: 'p', name: 'p', adresse: adresse, port: 47811, mcpName: 'p');

  setUp(() {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('beim Umstellen auf SSO ist das Gespeicherte schon gelöscht', () async {
    await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: adresse, kennung: 'p');
    String? passwortBeimUmstellen = 'nie umgestellt';
    var sitzungBeendet = false;
    final hinweis = await aufSsoWechseln(
      profil,
      Protokoll(),
      umstellen: () async => passwortBeimUmstellen = await const FlutterSecureStorage().read(key: 'moodle.passwort.p'),
      sitzungBeenden: () async => sitzungBeendet = true,
    );
    expect(passwortBeimUmstellen, isNull);
    expect(hinweis, isNull);
    expect(sitzungBeendet, isFalse);
  });

  test('scheitert das Löschen, wird nicht umgestellt, die Sitzung beendet und der Fehler genannt', () async {
    final protokoll = Protokoll();
    final schritte = <String>[];
    final hinweis = await aufSsoWechseln(
      profil,
      protokoll,
      loeschen: () async => throw StateError('geheimer Text'),
      umstellen: () async => schritte.add('umgestellt'),
      sitzungBeenden: () async => schritte.add('Sitzung beendet'),
    );
    expect(schritte, ['Sitzung beendet']);
    expect(hinweis, contains('nicht löschen'));
    expect(hinweis, contains('wieder abgemeldet'));
    final text = protokoll.eintraege.map((e) => e.text).join('\n');
    expect(text, contains('StateError'));
    expect('$text $hinweis', isNot(contains('geheimer Text')));
  });

  test('ohne Browser-Sitzung spricht der Hinweis nicht vom Abmelden; ein Schlüsselbundfehler nennt seinen Grund', () async {
    const fehler = SchluesselbundFehler(Schluesselbund.gesperrt);
    final hinweis = await aufSsoWechseln(
      profil,
      Protokoll(),
      loeschen: () async => throw fehler,
      umstellen: () async => fail('darf nicht umstellen'),
    );
    expect(hinweis, contains(fehler.meldung));
    expect(hinweis, isNot(contains('abgemeldet')));
  });
}

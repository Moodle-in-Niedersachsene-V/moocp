import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// Nicht eigens in pubspec.yaml: die Schnittstelle des Pakets, nur für den
// Speicher, dessen Löschen scheitert.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/anmeldung.dart' show aufSsoWechseln;
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Wie oben: die Schnittstelle, für Einstellungen, die sich nicht schreiben lassen.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  const adresse = 'https://moodle.schule.example';
  final profil = Profil(kennung: 'p', name: 'p', adresse: adresse, port: 47811, mcpName: 'p');

  setUp(() {
    // Das Paket bietet den Speicher im Arbeitsspeicher genau für Tests an.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    // Ebenso der sichere Speicher: Der Test erreicht nie den Schlüsselbund.
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('beim Umstellen auf SSO ist das Gespeicherte schon gelöscht', () async {
    await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: adresse, kennung: 'p', instanzadresse: adresse);
    String? passwortBeimUmstellen = 'nie umgestellt';
    var sitzungBeendet = false;
    final hinweis = await aufSsoWechseln(
      profil,
      Protokoll(),
      umstellen: () async => passwortBeimUmstellen = await const FlutterSecureStorage().read(key: 'anmeldung.passwort.p'),
      sitzungBeenden: () async => sitzungBeendet = true,
    );
    expect(passwortBeimUmstellen, isNull);
    expect(hinweis, isNull);
    expect(sitzungBeendet, isFalse);
  });

  test('scheitert das Löschen, wird nicht umgestellt, die Sitzung beendet und der Fehler genannt', () async {
    FlutterSecureStoragePlatform.instance = _LoeschenScheitert(StateError('geheimer Text'));
    final protokoll = Protokoll();
    final schritte = <String>[];
    final hinweis = await aufSsoWechseln(
      profil,
      protokoll,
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

  test('meldet der Einstellungsspeicher nur „nicht geschrieben“, wird auch nicht umgestellt', () async {
    SharedPreferencesStorePlatform.instance = _EntfernenScheitert();
    final hinweis = await aufSsoWechseln(
      profil,
      Protokoll(),
      umstellen: () async => fail('darf nicht umstellen'),
    );
    expect(hinweis, contains('nicht löschen'));
  });

  test('ohne Browser-Sitzung spricht der Hinweis nicht vom Abmelden; ein Schlüsselbundfehler nennt seinen Grund', () async {
    const fehler = SchluesselbundFehler(Schluesselbund.gesperrt);
    FlutterSecureStoragePlatform.instance = _LoeschenScheitert(fehler);
    final hinweis = await aufSsoWechseln(
      profil,
      Protokoll(),
      umstellen: () async => fail('darf nicht umstellen'),
    );
    expect(hinweis, contains(fehler.meldung));
    expect(hinweis, isNot(contains('abgemeldet')));
  });
}

class _LoeschenScheitert extends TestFlutterSecureStoragePlatform {
  _LoeschenScheitert(this.fehler) : super({});

  final Object fehler;

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async => throw fehler;
}

class _EntfernenScheitert extends InMemorySharedPreferencesStore {
  _EntfernenScheitert() : super.empty();

  @override
  Future<bool> remove(String key) async => false;
}

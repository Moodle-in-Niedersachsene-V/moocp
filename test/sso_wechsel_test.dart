import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// Nicht eigens in pubspec.yaml: die Schnittstelle des Pakets, nur für den
// Speicher, dessen Löschen scheitert.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldedaten.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/profil_sitzungen.dart';
import 'package:moocp/protokoll.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Wie oben: die Schnittstelle, für Einstellungen, die sich nicht schreiben lassen.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _EinstellungenImSpeicher extends Einstellungen {
  _EinstellungenImSpeicher({super.profile});
  int gespeichert = 0;

  @override
  Future<void> speichern() async => gespeichert++;
}

class _ZugangMitAbmelden extends MoodleZugang {
  _ZugangMitAbmelden(super.protokoll);
  int abgemeldet = 0;

  @override
  Future<void> abmeldenInMoodle() async => abgemeldet++;
}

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

  (ProfilSitzungen, _ZugangMitAbmelden, Protokoll) sitzung() {
    final einstellungen = _EinstellungenImSpeicher(profile: [profil]);
    final protokoll = Protokoll();
    final moodle = _ZugangMitAbmelden(protokoll);
    final freigaben = Freigaben(protokoll);
    final instanz = Instanz(
      moodle,
      freigaben,
      McpDienst(einstellungen, moodle, protokoll, freigaben, 'test-arbeitsordner', profil: profil),
    );
    final s = ProfilSitzungen(einstellungen: einstellungen, protokoll: protokoll, instanzen: [instanz]);
    addTearDown(s.dispose);
    return (s, moodle, protokoll);
  }

  test('beim Umstellen auf SSO ist das Gespeicherte schon gelöscht', () async {
    await Anmeldedaten.speichern('e.mustermann', 'geheim', adresse: adresse, kennung: 'p', instanzadresse: adresse);
    final (s, moodle, _) = sitzung();
    await s.anmeldeartWechseln(Anmeldeart.sso, nachAnmeldung: s.aktiv);
    expect(await const FlutterSecureStorage().read(key: 'anmeldung.passwort.p'), isNull);
    expect(s.profil.anmeldeart, Anmeldeart.sso);
    expect(s.meldung, isNull);
    expect(moodle.abgemeldet, 0);
  });

  test('scheitert das Löschen, wird nicht umgestellt, die Sitzung beendet und der Fehler genannt', () async {
    FlutterSecureStoragePlatform.instance = _LoeschenScheitert(StateError('geheimer Text'));
    final (s, moodle, protokoll) = sitzung();
    await s.anmeldeartWechseln(Anmeldeart.sso, nachAnmeldung: s.aktiv);
    expect(s.profil.anmeldeart, Anmeldeart.passwort);
    expect(moodle.abgemeldet, 1);
    expect(s.meldung?.text, contains('nicht löschen'));
    expect(s.meldung?.text, contains('wieder abgemeldet'));
    final text = protokoll.eintraege.map((e) => e.text).join('\n');
    expect(text, contains('StateError'));
    expect('$text ${s.meldung?.text}', isNot(contains('geheimer Text')));
  });

  test('meldet der Einstellungsspeicher nur „nicht geschrieben“, wird auch nicht umgestellt', () async {
    SharedPreferencesStorePlatform.instance = _EntfernenScheitert();
    final (s, _, _) = sitzung();
    await s.anmeldeartWechseln(Anmeldeart.sso);
    expect(s.profil.anmeldeart, Anmeldeart.passwort);
    expect(s.meldung?.text, contains('nicht löschen'));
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

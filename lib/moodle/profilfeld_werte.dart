// Compared values of personal profile fields in access restrictions are
// personal data (A1): the AI never sees them, in no answer, no file of the
// working folder and no message (#566, #579).
//
// Where the AI reads the tree as JSON, each such value is replaced by a mark.
// The mark is a keyed checksum of field and value: a changed value shows up in
// the state check and the read-back, but the value cannot be guessed from it.
// The key lives only as long as the app, like the working folder (E5).
// `aendern` puts the value back from the form as Moodle shows it, and only
// into a condition on the same field.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'moodle_antwort.dart' show MoodleFehler;

/// Standard profile fields whose compared value is personal data (A1).
const _persoenlicheProfilfelder = {
  'email', 'firstname', 'lastname', 'middlename', 'alternatename', 'firstnamephonetic', 'lastnamephonetic',
  'username', 'idnumber', 'phone1', 'phone2', 'address', 'city', 'skype', 'yahoo', 'aim', 'msn', 'icq',
};

const verborgenerWert = 'Wert gesetzt, nicht gezeigt';

final _schluessel = List<int>.generate(32, (_) => Random.secure().nextInt(256));
final _marke = RegExp('$verborgenerWert [0-9a-f]{12}');

/// Whether the compared value of the condition [b] must not reach the AI.
bool istPersoenlicherProfilwert(Map b) => b['v'] != null && _persoenlicheProfilfelder.contains('${b['sf']}');

String _markeFuer(Map b) =>
    '$verborgenerWert ${Hmac(sha256, _schluessel).convert(utf8.encode(jsonEncode([b['sf'], b['v']]))).toString().substring(0, 12)}';

/// The marks without their checksum: for checksums that must survive a restart
/// of the app (`aendern_status`, E37).
String ohneMarken(String text) => text.replaceAll(_marke, verborgenerWert);

/// Calls [tu] for every condition in the tree [knoten].
void _bedingungen(Object? knoten, void Function(Map b) tu) {
  if (knoten is List) {
    for (final k in knoten) {
      _bedingungen(k, tu);
    }
  } else if (knoten is Map) {
    if (knoten['type'] == 'profile') tu(knoten);
    _bedingungen(knoten['c'], tu);
  }
}

Object? _baum(String json) {
  try {
    return jsonDecode(json);
  } on FormatException {
    return null;
  }
}

/// The field `availabilityconditionsjson` as the AI may read it. Unchanged if
/// it holds no personal value.
String profilwerteVerbergen(String json) {
  final baum = _baum(json);
  var verborgen = false;
  _bedingungen(baum, (b) {
    if (!istPersoenlicherProfilwert(b)) return;
    b['v'] = _markeFuer(b);
    verborgen = true;
  });
  return verborgen ? jsonEncode(baum) : json;
}

/// Replaces the marks in [neu] (the JSON the AI sends back) with the values of
/// [aktuell] (the field in the fresh form). A mark without its condition stops
/// before anything is written.
String profilwerteEinsetzen(String neu, String aktuell) {
  if (!neu.contains(verborgenerWert)) return neu;
  final werte = <String, Object?>{};
  _bedingungen(_baum(aktuell), (b) {
    if (istPersoenlicherProfilwert(b)) werte[_markeFuer(b)] = b['v'];
  });
  final baum = _baum(neu);
  if (baum is! Map) {
    throw MoodleFehler('Voraussetzungen: Die Angabe ist kein gültiges JSON. Nichts gespeichert.');
  }
  _bedingungen(baum, (b) {
    final v = b['v'];
    if (v is! String || !v.startsWith(verborgenerWert)) return;
    if (!werte.containsKey(v) || _markeFuer({'sf': b['sf'], 'v': werte[v]}) != v) {
      throw MoodleFehler(
        'Voraussetzungen: „$v" steht für keinen Wert, den dieses Profilfeld jetzt in Moodle hat. Ein verborgener '
        'Wert bleibt nur im selben Profilfeld erhalten; sonst den neuen Wert angeben. Nichts gespeichert.',
      );
    }
    b['v'] = werte[v];
  });
  return jsonEncode(baum);
}

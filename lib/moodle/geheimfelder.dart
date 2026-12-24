// Kennwort- und Schlüsselfelder in Moodle-Formularen (E49, E50). Ein geheimes
// Feld gibt die App nie weiter, nur ob es gesetzt ist, und setzt es nicht.

import 'package:html/dom.dart' as dom;

import 'artbeschreibung/arten.dart' show artbeschreibungen;

/// Die Wegwerfkennwörter (E49): je Aktivitätsart die Felder, die die KI lesen
/// und setzen darf. Der Feldname allein entscheidet nicht: `password` ist bei
/// der Lektion ein Wegwerfkennwort, beim externen Tool ein Schlüssel.
/// Sie stehen in der Artbeschreibung; test/artbeschreibung_test.dart hält fest,
/// dass es genau die aus E49 sind.
final Map<String, Set<String>> wegwerfkennwoerter = Map.unmodifiable({
  for (final b in artbeschreibungen)
    if (b.wegwerfkennwoerter.isNotEmpty) b.modul: b.wegwerfkennwoerter,
  // mod_lesson hat noch keine Artbeschreibung (#389).
  'lesson': const {'password'},
});

/// Namen, die ein Kennwort oder einen Schlüssel benennen. Werte darunter
/// stehen nie im Protokoll oder in einer Meldung (A4), auch Wegwerfkennwörter.
final kennwortSchluessel =
    RegExp('password|passwort|kennwort|passcode|resourcekey|secret|api_?key', caseSensitive: false);

/// Ob [e] in [form] ein geheimes Feld ist: ein Kennwortfeld (Typ password,
/// auch passwordunmask) oder ein Textfeld, dessen Name einen Schlüssel
/// benennt, außer es ist ein Wegwerfkennwort dieser Aktivitätsart.
bool istGeheim(dom.Element form, dom.Element e) {
  final name = e.attributes['name'];
  if (name == null) return false;
  final typ = e.localName == 'textarea' ? 'textarea' : (e.attributes['type'] ?? 'text').toLowerCase();
  if (e.localName == 'select' ||
      typ != 'password' && !(const {'text', 'hidden', 'textarea'}.contains(typ) && kennwortSchluessel.hasMatch(name))) {
    return false;
  }
  final modul = form.querySelector('input[name="modulename"]')?.attributes['value'];
  return !(wegwerfkennwoerter[modul]?.contains(name) ?? false);
}

/// Alles, was die KI über den Wert eines geheimen Felds erfährt.
String geheimWert(dom.Element e) =>
    (e.localName == 'textarea' ? e.text : e.attributes['value'] ?? '').isEmpty ? 'nicht gesetzt' : 'gesetzt';

/// Nimmt die Werte geheimer Felder aus [form], vor dem Ablegen einer Kopie.
void geheimnisseEntfernen(dom.Element form) {
  for (final e in form.querySelectorAll('input, textarea')) {
    if (!istGeheim(form, e)) continue;
    e.attributes.remove('data-initial-value');
    if (e.localName == 'textarea') {
      if (e.text.isNotEmpty) e.text = '…';
    } else if ((e.attributes['value'] ?? '').isNotEmpty) {
      e.attributes['value'] = '…';
    }
  }
}

// Allowlist rules for Lightbox Gallery image management (E3, #862).
// They apply only to the dedicated gallery caller (`LightboxGalleryClient`)
// after freshly verifying that `comments` is switched off (A1), never to
// general tools or plugins.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

const _allowedEditTabs = {'caption', 'delete'};

/// Rules for `mod_lightboxgallery` pages; only checked via [lightboxGalleryErlaubt].
final List<Erlaubt> lightboxGalleryRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/lightboxgallery/view\.php$',
    'Bildergalerie: Bilderliste lesen (nur bei comments=0)',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'page'}) &&
        istNummer(q['id']) &&
        (q['page'] == null || istZahl(q['page'])),
    nurBildergalerie: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/lightboxgallery/imageadd\.php$',
    'Bildergalerie: Formular zum Hochladen lesen',
    parameter: (q) => q.length == 1 && istNummer(q['id']),
    nurBildergalerie: true,
  ),
  Erlaubt(
    'POST',
    r'^/mod/lightboxgallery/imageadd\.php$',
    'Bildergalerie: Bild hinzufügen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        istNummer(wertIn(f, 'id')) &&
        wertIn(f, '_qf__mod_lightboxgallery_imageadd_form') != null &&
        istNummer(wertIn(f, 'image')) &&
        istGesetzt(wertIn(f, 'sesskey')),
    nurBildergalerie: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/lightboxgallery/imageedit\.php$',
    'Bildergalerie: Bildbeschriftung oder Löschformular lesen',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'image', 'tab', 'page'}) &&
        istNummer(q['id']) &&
        istGesetzt(q['image']) &&
        _allowedEditTabs.contains(q['tab']) &&
        (q['page'] == null || istZahl(q['page'])),
    nurBildergalerie: true,
  ),
  Erlaubt(
    'POST',
    r'^/mod/lightboxgallery/imageedit\.php$',
    'Bildergalerie: Bildbeschriftung setzen oder Bild zum Ersetzen entfernen',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        istNummer(wertIn(f, 'id')) &&
        istGesetzt(wertIn(f, 'image')) &&
        _allowedEditTabs.contains(wertIn(f, 'tab')) &&
        wertIn(f, 'process') == '1' &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        (wertIn(f, 'tab') != 'caption' || wertIn(f, 'caption') != null),
    nurBildergalerie: true,
  ),
]);

/// Checks whether [methode] and [uri] (with optional [formular]) are allowed
/// for the verified gallery [cmid].
bool lightboxGalleryErlaubt(
  String methode,
  Uri uri, {
  required int cmid,
  Felder? formular,
}) {
  if (cmid <= 0) return false;
  if (uri.hasQuery && uri.query.split('&').length != uri.queryParameters.length) return false;
  final target = uri.hasQuery ? uri.queryParameters['id'] : (formular == null ? null : wertIn(formular, 'id'));
  if (target != '$cmid') return false;
  return lightboxGalleryRegeln.any((e) =>
      e.nurBildergalerie &&
      e.methode == methode &&
      RegExp(e.pfad).hasMatch(uri.path) &&
      (e.parameter == null || e.parameter!(uri.queryParameters)) &&
      (e.formular == null ? formular == null : formular != null && e.formular!(formular)));
}

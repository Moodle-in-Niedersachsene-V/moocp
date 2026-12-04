// Nachgebaute Anmeldeseiten für die Erkennung der Anmeldeart (A11: nur
// erfundene Adressen). Die Kerne stammen aus dem Template `core/loginform`
// der Moodle-Zweige 3.9, 4.1, 4.5, 5.0 und 5.1, mit ausgefüllten
// Platzhaltern; Seitenkopf und `M.cfg` sind das Mindeste, was die Erkennung
// nicht braucht, aber nicht stören darf. Plugin-Knöpfe (auth_oidc, saml2) und
// das Aussehen von Themes (boost_union-artig) sind rekonstruiert, nicht von
// einer echten Instanz gelesen.

const wurzel = 'https://moodle.schule.example';

/// Anbieter, wie Moodle sie dem Template übergibt: Name und Adresse.
class Anbieter {
  const Anbieter(this.name, this.url, {this.icon = false});
  final String name;
  final String url;
  final bool icon;
}

const oauth2Anbieter = Anbieter(
  'Muster-Bildungscloud',
  '$wurzel/auth/oauth2/login.php?id=1&wantsurl=%2F&sesskey=GastKey123',
);
const oidcAnbieter = Anbieter('IServ (Muster)', '$wurzel/auth/oidc/', icon: true);

String _rahmen(String kern) => '''<!DOCTYPE html>
<html lang="de"><head><title>Anmelden</title>
<script>//<![CDATA[
var M = {}; M.yui = {};
M.cfg = {"wwwroot":"$wurzel","sesskey":"GastKey123","userId":0,"sessiontimeout":7200};
//]]></script></head>
<body id="page-login-index" class="path-login"><div id="page"><div id="region-main">
$kern
</div></div></body></html>''';

const _gastFormular = '''
<h2 class="login-heading">Manche Kurse erlauben Gastzugang</h2>
<form action="$wurzel/login/index.php" method="post" id="guestlogin">
  <input type="hidden" name="logintoken" value="tok">
  <input type="hidden" name="username" value="guest" />
  <input type="hidden" name="password" value="guest" />
  <button class="btn btn-secondary" type="submit" id="loginguestbtn">Als Gast anmelden</button>
</form>''';

const _formularNeu = '''
<form class="login-form" action="$wurzel/login/index.php" method="post" id="login">
  <input id="anchor" type="hidden" name="anchor" value="">
  <input type="hidden" name="logintoken" value="tok">
  <input type="text" name="username" id="username" class="form-control form-control-lg" value="" autocomplete="username">
  <input type="password" name="password" id="password" value="" class="form-control form-control-lg" autocomplete="current-password">
  <button class="btn btn-primary btn-lg" type="submit" id="loginbtn">Anmelden</button>
  <a href="$wurzel/login/forgot_password.php">Zugangsdaten vergessen?</a>
</form>''';

String _bild(Anbieter a) => a.icon ? '<img src="$wurzel/theme/image.php/boost/core/1/i/icon" alt="" width="24" height="24"/>' : '';

/// Moodle 3.9: `potentialidplist`, Formular immer da.
String seite39(List<Anbieter> anbieter) => _rahmen('''
<div class="loginform"><h2>Anmelden</h2>
$_formularNeu
$_gastFormular
${anbieter.isEmpty ? '' : '''<h2 class="h6 mt-2">Anmelden mit</h2>
<div class="potentialidplist mt-3">
${[for (final a in anbieter) '''<div class="potentialidp">
<a href="${a.url}" title="${a.name}" class="btn btn-secondary btn-block">${_bild(a)}
${a.name}
</a></div>'''].join('\n')}
</div>'''}
</div>''');

String _neuerBlock(List<Anbieter> anbieter, String knopfKlassen, {bool trenner = false}) => anbieter.isEmpty
    ? ''
    : '''${trenner ? '<div class="login-divider"></div>' : ''}
<div class="login-identityproviders">
<h2 class="login-heading">Anmelden mit</h2>
${[for (final a in anbieter) '''<a class="$knopfKlassen" href="${a.url}">
${_bild(a)}
${a.name}
</a>'''].join('\n')}
</div>''';

/// Moodle 4.1: `login-identityproviders`, Formular immer da.
String seite41(List<Anbieter> anbieter) => _rahmen('''
<div class="loginform"><h1 class="login-heading mb-4">Anmelden bei Muster-Schule</h1>
$_formularNeu
${_neuerBlock(anbieter, 'btn login-identityprovider-btn btn-block')}
$_gastFormular
</div>''');

/// Moodle 4.5: Trenner vor dem Block; ohne [formular] (Einstellung „Anmeldeformular
/// verbergen“ bei reinem OAuth2) fehlt das Formular ganz, der Gast bleibt.
String seite45(List<Anbieter> anbieter, {bool formular = true}) => _rahmen('''
<div class="loginform"><h1 class="login-heading mb-4">Anmelden bei Muster-Schule</h1>
${formular ? _formularNeu : ''}
${_neuerBlock(anbieter, 'btn login-identityprovider-btn btn-block', trenner: formular)}
$_gastFormular
</div>''');

/// Moodle 5.0: Knöpfe mit `w-100` statt `btn-block`.
String seite50(List<Anbieter> anbieter) => _rahmen('''
<div class="loginform"><h1 class="login-heading mb-4">Anmelden bei Muster-Schule</h1>
$_formularNeu
${_neuerBlock(anbieter, 'btn login-identityprovider-btn w-100', trenner: true)}
$_gastFormular
</div>''');

/// Moodle 5.1: wie 5.0, Knöpfe mit zusätzlichem `mt-3`.
String seite51(List<Anbieter> anbieter) => _rahmen('''
<div class="loginform"><h1 class="login-heading mb-4">Anmelden bei Muster-Schule</h1>
$_formularNeu
${_neuerBlock(anbieter, 'btn login-identityprovider-btn w-100 mt-3', trenner: true)}
$_gastFormular
</div>''');

/// Rekonstruiert: Ein Theme im Stil von boost_union überschreibt das Template,
/// die Knöpfe haben nicht die Klasse des Kerns und stehen in einem eigenen
/// Behälter.
String seiteBoostUnion(List<Anbieter> anbieter) => _rahmen('''
<div class="loginform loginform-union">
$_formularNeu
<div class="union-login-sso">
${[for (final a in anbieter) '<a class="btn btn-secondary btn-lg" href="${a.url}"><span class="union-label">${a.name}</span></a>'].join('\n')}
</div></div>''');

/// Rekonstruiert: Ein eigenes Theme setzt nur einen nackten Link, ohne Klassen
/// und Behälter, auf die Shibboleth-Anmeldung.
String seiteNackterLink() => _rahmen('''
<div class="eigen-login">
$_formularNeu
<p>Oder <a href="/auth/shibboleth/index.php">Anmeldung über die Landesföderation</a>.</p>
<p><a href="$wurzel/login/signup.php">Neues Konto anlegen</a></p>
</div>''');

/// Rekonstruiert: Core-CAS verlinkt auf die Anmeldeseite mit `authCAS=CAS`.
String seiteCas() => _rahmen('''
<div class="loginform">
$_formularNeu
${_neuerBlock([const Anbieter('Schul-CAS', '$wurzel/login/index.php?authCAS=CAS')], 'btn login-identityprovider-btn btn-block')}
</div>''');

/// Keine Anmeldung über Anbieter, nur das Formular.
String seiteOhneSso() => seite45(const [], formular: true);

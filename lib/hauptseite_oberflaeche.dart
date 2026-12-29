part of 'hauptseite.dart';

/// Minimum width for the side-by-side two-column layout (460 px login column +
/// divider + readable log column). Below this, login and log stack vertically.
const double _twoColumnBreakpoint = 860;

/// Minimum width for full-text status chips in the AppBar without crowding out
/// the app or profile title. Below this, status indicators switch to compact
/// icon-only badges with tooltips.
const double _compactAppBarBreakpoint = 960;

// Die Seite des Hauptfensters: Anmeldeformular, Profilauswahl und Hinweise.
extension _HauptseiteOberflaeche on _HauptseiteState {
  Widget _seite(BuildContext context) {
    final angemeldet = _moodle.angemeldet;
    final klein = Theme.of(context).textTheme.bodySmall;
    final titleText = _mehrere
        ? '$appName — ${_profil.name} (${_profil.mcpName})'
        : appName;
    final mcpIcon = Icon(
      _dienst.laeuft
          ? Icons.lan
          : _sitzungen.mcpVersucht
          ? Icons.error_outline
          : Icons.hourglass_empty,
      size: 18,
    );
    final mcpLabel = _dienst.laeuft
        ? 'MCP${_mehrere ? ' ${_profil.mcpName}' : ''} läuft (nur dieses Konto)'
        : _sitzungen.mcpVersucht
        ? 'MCP-Server läuft nicht'
        : 'MCP startet nach der Anmeldung';
    final loginIcon = Icon(
      angemeldet ? Icons.check_circle : Icons.cancel,
      size: 18,
      color: angemeldet ? Colors.green : Colors.red,
    );
    final loginLabel = angemeldet ? 'bei Moodle angemeldet' : 'nicht angemeldet';

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrowBody = constraints.maxWidth < _twoColumnBreakpoint;
        final compactBar = constraints.maxWidth < _compactAppBarBreakpoint;
        final loginPanel = ListView(
          key: const Key('hauptseite-anmeldung'),
          padding: const EdgeInsets.all(16),
          children: [
                // Notices about inserted scripts (E51): until the teacher closes
                // them, even while the log scrolls on.
                for (final notice in widget.protokoll.hinweise) _noticeCard(notice),
                // Die Auswahl gibt es nur mit mehreren Profilen; eine weitere
                // Instanz verbindet man über die Einstellungen
                // (einstellungen_dialog.dart). Bearbeiten und Löschen gibt es
                // auch mit einem Profil.
                _karte('Moodle-Profil', [
                  AccountPrivilegeMarker(_aktiv.privileges.state.value),
                  if (_mehrere)
                    DropdownButtonFormField<int>(
                      initialValue: _profilIndex,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Instanz'),
                      items: [
                        for (var i = 0; i < _instanzen.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: _profilEintrag(_instanzen[i]),
                          ),
                      ],
                      onChanged: _sitzungen.beschaeftigt
                          ? null
                          : (i) {
                              if (i != null) unawaited(_sitzungen.profilWaehlen(i));
                            },
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (_mehrere)
                        OutlinedButton.icon(
                          onPressed:
                              _sitzungen.beschaeftigt || widget.instanzErstellen == null
                              ? null
                              : () => _profilBearbeiten(neu: true),
                          icon: const Icon(Icons.add),
                          label: const Text('Profil hinzufügen'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _sitzungen.beschaeftigt
                            ? null
                            : () => _profilBearbeiten(),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Profil bearbeiten'),
                      ),
                    ],
                  ),
                ]),
                _karte('Moodle-Anmeldung', [
                  if (_sitzungen.meldung case final message?)
                    Padding(
                      key: _messageKey,
                      padding: const EdgeInsets.only(bottom: 12),
                      child: LoginMessageBanner(
                        message: message,
                        onClose: _sitzungen.meldungSchliessen,
                      ),
                    ),
                  TextField(
                    controller: _adresse,
                    focusNode: _adressFokus,
                    onSubmitted: (_) => _markAddress(),
                    onChanged: (v) {
                      _sitzungen.adresseGeaendert(v);
                      if (_addressChecked) _markAddress();
                    },
                    enabled: !_sitzungen.beschaeftigt && !_sitzungen.wartet && !_moodle.angemeldet,
                    decoration: InputDecoration(
                      labelText: 'Moodle-Adresse',
                      hintText: 'https://moodle.schule.example',
                      helperText: _adresse.text.trim().isEmpty ? 'Die Adresse, wie sie im Browser steht' : null,
                      errorText: _addressError,
                      errorMaxLines: 3,
                    ),
                  ),
                  if (_sitzungen.adressHinweis case final hinweis? when _addressError == null && !angemeldet)
                    Padding(
                      key: const Key('adresse-hinweis'),
                      padding: const EdgeInsets.only(top: 8),
                      child: LoginMessageBanner(message: LoginMessage.warning(hinweis)),
                    ),
                  const SizedBox(height: 8),
                  AnmeldeartBereich(
                    art: _profil.anmeldeart,
                    erkannt: _sitzungen.erkannt,
                    erkennungLaeuft: _sitzungen.erkennt,
                    gesperrt: _sitzungen.beschaeftigt || _sitzungen.wartet,
                    angemeldet: angemeldet,
                    anmeldungAufrechterhalten: _profil.anmeldungAufrechterhalten,
                    aufWechsel: _sitzungen.anmeldeartWechseln,
                    aufAufrechterhalten: _sitzungen.aufrechterhaltenAendern,
                    aufBrowserAnmelden: _sitzungen.eingerichtet && _addressUsable ? _ssoAnmeldenKlick : null,
                    aufAbbrechen: _sitzungen.ssoLaeuft ? _sitzungen.ssoAbbrechen : null,
                    // Neu geladen bei anderem Profil, anderer Adresse und nach
                    // einer Anmeldung (dann ist der Rechner bestätigt).
                    ausfuellhilfe: AusfuellhilfeBereich(
                      key: ValueKey(
                          (_profil.kennung, _profil.adresse, angemeldet, _sitzungen.beschaeftigt, _sitzungen.selbstLaeuft)),
                      laden: _sitzungen.ausfuellhilfeStand,
                      speichern: _sitzungen.ausfuellhilfeSpeichern,
                      entfernen: _sitzungen.ausfuellhilfeEntfernen,
                      automatik: _sitzungen.ausfuellhilfeAutomatik,
                      gesperrt: _sitzungen.beschaeftigt || _sitzungen.wartet || !_addressUsable,
                    ),
                    passwortTeil: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                  TextField(
                    controller: _benutzer,
                    focusNode: _userFocus,
                    enabled: !_sitzungen.wartet,
                    onChanged: (v) {
                      _userError = null;
                      _sitzungen.benutzerGeaendert(v);
                    },
                    decoration: InputDecoration(
                      labelText: 'Benutzername',
                      errorText: _userError,
                    ),
                  ),
                  TextField(
                    controller: _passwort,
                    focusNode: _passwordFocus,
                    enabled: !_sitzungen.wartet,
                    obscureText: true,
                    // Was die Lehrkraft selbst tippt, gehört ihr, nicht dem Speicher.
                    onChanged: (v) {
                      _passwordError = null;
                      _sitzungen.passwortGeaendert(v);
                    },
                    decoration: InputDecoration(
                      labelText: 'Passwort',
                      errorText: _passwordError,
                      helperText: _sitzungen.passwordHint,
                      helperMaxLines: 3,
                    ),
                    onSubmitted: (_) {
                      if (_passwordLoginPossible) {
                        unawaited(_anmeldenKlick());
                      } else {
                        _markAddress();
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        onTap: _sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting
                            ? null
                            : () => _sitzungen.merkenAendern(!_sitzungen.merken),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: _sitzungen.merken,
                              // Locked like the row: a running login has already
                              // taken the value (#422).
                              onChanged: _sitzungen.beschaeftigt || _sitzungen.wartet || _sitzungen.rememberWriting
                                  ? null
                                  : (v) => _sitzungen.merkenAendern(v ?? false),
                            ),
                            const Flexible(child: Text('Anmeldedaten speichern')),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                      FilledButton(
                        // Erst nach „KI-Werkzeuge einrichten" (_starten).
                        onPressed: _passwordLoginPossible ? _anmeldenKlick : null,
                        child: Text(_sitzungen.beschaeftigt || _sitzungen.wartet ? 'Melde an …' : 'Anmelden'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ohne Haken bleiben Benutzername und Passwort nur im Arbeitsspeicher, solange '
                    'die App läuft -- für die automatische Neuanmeldung, wenn die Sitzung abläuft. '
                    'Mit Haken speichert die App sie nach einer erfolgreichen Anmeldung -- den '
                    'Benutzernamen in ihren Einstellungen, das Passwort '
                    '${Anmeldedaten.schutz} (${Anmeldedaten.lesbarFuer}) -- und meldet sich beim Start '
                    'selbst an. Haken weg: beides wird sofort gelöscht. Das Passwort geht nie an '
                    'die KI und in kein Protokoll.',
                    style: klein,
                  ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        // Auch bei abgelaufener SSO-Sitzung: Abmelden beendet die wartenden Aufrufe.
                        onPressed: angemeldet || _moodle.ssoAbgelaufen ? _sitzungen.abmelden : null,
                        child: const Text('Abmelden'),
                      ),
                      // Nur im Testbetrieb: Auf dem Mac ist der Debug-Bau der normale Bau.
                      if (testbetriebAktiv)
                        TextButton(
                          onPressed: angemeldet
                              ? _moodle.sitzungVerwerfen
                              : null,
                          child: const Text('Sitzung verwerfen (Test)'),
                        ),
                    ],
                  ),
                ]),
              ],
            );
        final logPanel = ProtokollAnsicht(widget.protokoll);

        return Scaffold(
          appBar: AppBar(
            title: Tooltip(
              message: titleText,
              child: Text(titleText, overflow: TextOverflow.ellipsis),
            ),
            actions: [
              // Unabhängig vom gewählten Profil; neu gezeichnet wird mit dem
              // Protokoll, in das jeder Ausfall eine Zeile schreibt.
              if (widget.laufendePlugins?.entwicklung case final e?)
                if (compactBar)
                  EntwicklungsPluginAnzeige(
                    name: e.name,
                    verbunden: e.verbunden,
                    compact: true,
                  )
                else
                  Flexible(
                    child: EntwicklungsPluginAnzeige(
                      name: e.name,
                      verbunden: e.verbunden,
                    ),
                  ),
              if (widget.laufendePlugins?.ausgefalleneNamen case final namen?
                  when namen.isNotEmpty)
                if (compactBar)
                  PluginAusfallAnzeige(namen: namen, compact: true)
                else
                  Flexible(child: PluginAusfallAnzeige(namen: namen)),
              BestaetigungenFeld(
                stufe: _freigaben.stufe,
                aendern: _sitzungen.stufeAendern,
                compact: compactBar,
              ),
              IconButton(
                icon: const Icon(Icons.help_outline),
                tooltip: 'Was die Stufen bedeuten',
                onPressed: () => bestaetigungenHilfe(
                  context,
                  profilname: _profilnameAnzeige,
                  mcpName: _mehrere ? _profil.mcpName : null,
                ),
              ),
              if (compactBar) ...[
                _StatusIndicator(icon: mcpIcon, label: mcpLabel, compact: true),
                _StatusIndicator(
                  icon: loginIcon,
                  label: loginLabel,
                  compact: true,
                ),
              ] else ...[
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: _StatusIndicator(
                      icon: mcpIcon,
                      label: mcpLabel,
                      compact: false,
                    ),
                  ),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: _StatusIndicator(
                      icon: loginIcon,
                      label: loginLabel,
                      compact: false,
                    ),
                  ),
                ),
              ],
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Einstellungen',
                onPressed: _einstellungenZeigen,
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconButton(
                  icon: const Icon(Icons.info_outline),
                  tooltip: 'Über $appName',
                  onPressed: () =>
                      _einstellungenZeigen(kategorie: SettingsCategory.about),
                ),
              ),
            ],
          ),
          body: narrowBody
              ? Column(
                  children: [
                    Expanded(flex: 3, child: loginPanel),
                    const Divider(height: 1),
                    Expanded(flex: 2, child: logPanel),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 460, child: loginPanel),
                    const VerticalDivider(width: 1),
                    Expanded(child: logPanel),
                  ],
                ),
        );
      },
    );
  }

  /// Ein Profil in der Auswahl. Steht es auf „keine", also ohne Rückfrage vor
  /// Änderungen, ist die Zeile rot und sagt es: Das Feld in der Titelzeile
  /// zeigt nur die Stufe des gewählten Profils, und ein anderes, das im
  /// Hintergrund ohne Rückfrage schreiben darf, soll man nicht erst beim
  /// Wechseln entdecken (E20).
  Widget _profilEintrag(Instanz i) {
    final profil = _profilFuer(i);
    final keine = i.freigaben.stufe == Bestaetigungen.keine;
    final rot = Theme.of(context).colorScheme.error;
    return Row(
      children: [
        if (i.privileges.state.value == AccountPrivilege.siteAdmin) ...[
          const Icon(siteAdminIcon, size: 18, color: siteAdminColor, semanticLabel: siteAdminLabel),
          const SizedBox(width: 6),
        ],
        if (keine) ...[
          Icon(Icons.warning_amber_rounded, size: 18, color: rot),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            '${profil.name} (${profil.mcpName})'
            '${keine ? ' – Bestätigungen: keine' : ''}'
            '${i.privileges.state.value == AccountPrivilege.siteAdmin ? ' – $siteAdminLabel' : ''}',
            overflow: TextOverflow.ellipsis,
            style: keine
                ? TextStyle(color: rot, fontWeight: FontWeight.bold)
                : null,
          ),
        ),
      ],
    );
  }

  Widget _noticeCard(String text) {
    final farben = Theme.of(context).colorScheme;
    return Card(
      color: farben.errorContainer,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        leading: Icon(Icons.info_outline, color: farben.onErrorContainer),
        title: Text(text, style: TextStyle(color: farben.onErrorContainer)),
        trailing: IconButton(
          icon: Icon(Icons.close, color: farben.onErrorContainer),
          tooltip: 'Hinweis schließen',
          onPressed: () => widget.protokoll.hinweisSchliessen(text),
        ),
      ),
    );
  }

  Widget _karte(String titel, List<Widget> inhalt) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titel, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...inhalt,
        ],
      ),
    ),
  );
}

/// AppBar status indicator for MCP server and Moodle login state. Shows a full
/// [Chip] in wide windows and a compact icon-only badge with tooltip in narrow
/// windows so the AppBar title stays visible.
class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({
    required this.icon,
    required this.label,
    required this.compact,
  });

  final Icon icon;
  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Tooltip(
        message: label,
        child: Semantics(
          label: label,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: icon,
          ),
        ),
      );
    }
    return Tooltip(
      message: label,
      child: Chip(
        avatar: icon,
        label: Text(label, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

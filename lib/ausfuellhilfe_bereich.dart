// Ausfüllhilfe der Anmeldung im Browser (E41): Die Lehrkraft hinterlegt
// freiwillig Benutzername und Passwort ihres Anbieters und kann moocp damit die
// ganze Anmeldung überlassen. Vorgabe ist beides aus; das Passwort wird nie
// angezeigt.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'anmeldedaten.dart' show AnbieterStand;

class AusfuellhilfeBereich extends StatefulWidget {
  const AusfuellhilfeBereich({
    super.key,
    required this.laden,
    required this.speichern,
    required this.entfernen,
    required this.automatik,
    this.gesperrt = false,
  });

  final Future<AnbieterStand?> Function() laden;

  /// Liefern einen Fehlertext oder null.
  final Future<String?> Function(String benutzer, String passwort) speichern;
  final Future<String?> Function() entfernen;

  /// Der Haken „moocp meldet sich selbst an“; liefert einen Fehlertext oder null.
  final Future<String?> Function(bool an) automatik;
  final bool gesperrt;

  @override
  State<AusfuellhilfeBereich> createState() => _AusfuellhilfeBereichState();
}

class _AusfuellhilfeBereichState extends State<AusfuellhilfeBereich> {
  final _benutzer = TextEditingController();
  final _passwort = TextEditingController();
  AnbieterStand? _stand;
  bool _offen = false;

  /// Speichern oder Entfernen läuft: Bis dahin nimmt der Bereich nichts an.
  bool _laeuft = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    unawaited(_neuLaden());
  }

  @override
  void dispose() {
    _benutzer.dispose();
    _passwort.dispose();
    super.dispose();
  }

  Future<void> _neuLaden() async {
    final stand = await widget.laden();
    if (mounted) setState(() => _stand = stand);
  }

  Future<void> _speichern() async {
    if (_laeuft) return;
    final benutzer = _benutzer.text.trim();
    if (benutzer.isEmpty || _passwort.text.isEmpty) {
      setState(() => _fehler = 'Bitte Benutzername und Passwort Ihres Anbieters eingeben.');
      return;
    }
    setState(() => _laeuft = true);
    final fehler = await widget.speichern(benutzer, _passwort.text);
    if (!mounted) return;
    setState(() {
      _laeuft = false;
      _fehler = fehler;
      if (fehler == null) {
        _offen = false;
        _benutzer.clear();
        _passwort.clear();
      }
    });
    await _neuLaden();
  }

  Future<void> _entfernen() async {
    setState(() => _laeuft = true);
    final fehler = await widget.entfernen();
    if (!mounted) return;
    setState(() {
      _laeuft = false;
      _fehler = fehler;
      if (fehler == null) _offen = false;
    });
    await _neuLaden();
  }

  Future<void> _automatik(bool an) async {
    setState(() => _laeuft = true);
    final fehler = await widget.automatik(an);
    if (!mounted) return;
    setState(() {
      _laeuft = false;
      _fehler = fehler;
    });
    await _neuLaden();
  }

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final stand = _stand;
    final an = stand != null || _offen;
    final gesperrt = widget.gesperrt || _laeuft;
    final herkunft = stand?.herkunft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Beim Anbieter Benutzername und Passwort ausfüllen'),
          value: an,
          onChanged: gesperrt
              ? null
              : (v) {
                  if (v ?? false) {
                    setState(() => _offen = true);
                  } else if (stand == null) {
                    setState(() {
                      _offen = false;
                      _fehler = null;
                    });
                  } else {
                    unawaited(_entfernen());
                  }
                },
        ),
        if (stand != null) ...[
          Text('Gespeichert für „${stand.benutzer}“.', style: klein),
          Text(
            herkunft == null
                ? 'Beim nächsten Anmelden fragt moocp, ob die Seite Ihres Anbieters die richtige ist.'
                : 'Ausgefüllt wird nur auf $herkunft.',
            style: klein,
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('moocp meldet sich selbst an'),
            subtitle: const Text(
              'Beim Start und nach Ablauf der Sitzung klickt moocp unsichtbar den Knopf Ihres Anbieters, '
              'füllt aus und sendet selbst ab. Klappt das nicht, bittet moocp Sie um die Anmeldung im Browser.',
            ),
            value: stand.automatik,
            onChanged: gesperrt ? null : (v) => unawaited(_automatik(v ?? false)),
          ),
          if (stand.automatik && stand.ruht)
            Text(
              'Ruht: Die letzte selbstständige Anmeldung kam nicht durch. Sie gilt wieder, sobald Sie sich selbst '
              'im Browser angemeldet haben.',
              style: klein,
            )
          else if (stand.automatik && !stand.bereit)
            Text('Gilt ab Ihrer nächsten gelungenen Anmeldung im Browser.', style: klein),
        ] else if (_offen) ...[
          Text(
            'Das Passwort Ihres Anbieters öffnet oft mehr als Moodle. Gespeichert wird es verschlüsselt auf '
            'diesem Rechner. moocp füllt es nur aus; absenden müssen Sie selbst, außer Sie wählen danach '
            '„moocp meldet sich selbst an“.',
            style: klein,
          ),
          TextField(
            controller: _benutzer,
            enabled: !gesperrt,
            decoration: const InputDecoration(labelText: 'Benutzername beim Anbieter'),
          ),
          TextField(
            controller: _passwort,
            enabled: !gesperrt,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Passwort beim Anbieter'),
            onSubmitted: (_) => unawaited(_speichern()),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: gesperrt ? null : () => unawaited(_speichern()),
              child: const Text('Speichern'),
            ),
          ),
        ],
        if (_fehler case final fehler?)
          Text(fehler, style: klein?.copyWith(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }
}

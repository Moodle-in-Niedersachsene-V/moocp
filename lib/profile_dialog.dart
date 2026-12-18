import 'package:material_ui/material_ui.dart';

import 'freigabe.dart';
import 'moodle/instanzadresse.dart';
import 'profil.dart';

class ProfileDialog extends StatefulWidget {
  const ProfileDialog({this.profil, this.port = 0, super.key});

  final Profil? profil;
  final int port;

  /// Das Ergebnis, wenn die Lehrkraft im Dialog „Profil löschen“ wählt (nur beim
  /// Bearbeiten). Gelöscht wird erst nach der Bestätigung des Aufrufers.
  static const loeschen = #profilLoeschen;

  @override
  State<ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<ProfileDialog> {
  late final _name = TextEditingController(text: widget.profil?.name);
  late final _adresse = TextEditingController(text: widget.profil?.adresse);
  final _form = GlobalKey<FormState>();
  final _addressFocus = FocusNode();

  /// Once set, the address field is checked while the teacher types
  /// ([_markAddress]); until then typing shows no error. A saved address that
  /// no login accepts (an old http:// one, say) is marked from the start, so
  /// the teacher sees why the button is disabled.
  late bool _addressChecked =
      _adresse.text.trim().isNotEmpty && Instanzadresse.inputProblem(_adresse.text) != null;

  @override
  void initState() {
    super.initState();
    _addressFocus.addListener(() {
      if (!_addressFocus.hasFocus && mounted) _markAddress();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _adresse.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  /// From the first time the teacher leaves a filled-in address field or
  /// presses Enter, the field says in red what is wrong, in the words of the
  /// login ([Instanzadresse.inputProblem]). An empty field only shows its hint.
  void _markAddress() {
    if (_adresse.text.trim().isEmpty) return;
    setState(() => _addressChecked = true);
  }

  /// What the address field shows in red; null while it is unchecked or empty.
  String? get _addressError =>
      !_addressChecked || _adresse.text.trim().isEmpty ? null : Instanzadresse.inputProblem(_adresse.text);

  /// A profile is saved only with a name and an address a login can go to
  /// (E40): the same check as the login, so no profile is saved that cannot
  /// log in.
  bool get _savePossible => _name.text.trim().isNotEmpty && Instanzadresse.inputProblem(_adresse.text) == null;

  void _submit() {
    if (_savePossible) {
      _speichern();
    } else {
      _markAddress();
    }
  }

  void _speichern() {
    // Backs up [_savePossible], which already keeps the button disabled.
    if (!_form.currentState!.validate()) return;
    final alt = widget.profil;
    final kennung = alt?.kennung ?? Profil.neueKennung();
    Navigator.pop(
      context,
      alt == null
          ? Profil(
              kennung: kennung,
              name: _name.text.trim(),
              adresse: _adresse.text.trim(),
              port: widget.port,
              mcpName: Profil.mcpNameFuer(_name.text.trim(), kennung),
              bestaetigungen: Bestaetigungen.vorgabe,
            )
          : alt.copyWith(
              name: _name.text.trim(),
              adresse: _adresse.text.trim(),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.profil == null
          ? 'Moodle-Profil hinzufügen'
          : 'Moodle-Profil bearbeiten',
    ),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const Key('profile-name'),
              controller: _name,
              decoration: const InputDecoration(labelText: 'Profilname'),
              // Also enables or disables the button.
              onChanged: (_) => setState(() {}),
              onFieldSubmitted: (_) => _submit(),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Profilname eingeben' : null,
            ),
            TextFormField(
              key: const Key('profile-address'),
              controller: _adresse,
              focusNode: _addressFocus,
              decoration: InputDecoration(
                labelText: 'Moodle-Adresse',
                hintText: 'https://moodle.schule.example',
                helperText: _adresse.text.trim().isEmpty ? 'Die Adresse, wie sie im Browser steht' : null,
                errorText: _addressError,
                errorMaxLines: 3,
              ),
              // Also enables or disables the button.
              onChanged: (_) => setState(() {}),
              onFieldSubmitted: (_) => _submit(),
              validator: (v) => Instanzadresse.inputProblem(v ?? ''),
            ),
            if (widget.profil != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('MCP-Servername: ${widget.profil!.mcpName}'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.profil != null)
        TextButton(
          key: const Key('profile-delete'),
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, ProfileDialog.loeschen),
          child: const Text('Profil löschen'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        onPressed: _savePossible ? _speichern : null,
        child: Text(widget.profil == null ? 'Hinzufügen' : 'Übernehmen'),
      ),
    ],
  );
}

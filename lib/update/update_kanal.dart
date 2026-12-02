/// Der Update-Kanal der ganzen App (E39); Plugins bleiben auf Stabil.
enum UpdateKanal {
  stabil('Stabil'),
  nightly('Testversionen (Nightly)');

  const UpdateKanal(this.text);
  final String text;

  /// Fehlende oder unbekannte Werte wählen die sichere Vorgabe.
  static UpdateKanal aus(Object? wert) => wert == 'nightly' ? nightly : stabil;
}

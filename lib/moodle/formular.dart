// Moodle-Bearbeitungsformulare lesen und ausfüllen.
//
// Moodle baut jedes Formular aus Zeilen: links die Beschriftung, rechts ein
// oder mehrere Steuerelemente. Ein Datum etwa sind fünf Auswahllisten (Tag,
// Monat, Jahr, Stunde, Minute) und ein Haken „Aktivieren". Hier wird daraus
// je Zeile ein Schlüssel, die Beschriftung und ein lesbarer Wert
// („2026-09-30 23:59", „aus", „Texteingabe online: nein · Dateiabgabe: ja")
// -- und umgekehrt setzt einstellungenSetzen solche Werte ins Formular.
//
// Editorfelder und Dateibereiche stehen nicht hier; die liest
// aktivitaet_lesen vollständig in eigene Dateien.
//
// Abgeschickt wird wie von einem Browser (formularFelder): Felder in
// Dokumentreihenfolge, Kontrollkästchen nur angehakt, das letzte
// gleichnamige Feld gewinnt (so wertet PHP aus).

export 'formular/seite.dart'
    show
        Gesetzt,
        GruppierungFehlt,
        Seitenangaben,
        beschriftung,
        dateibereiche,
        formularFelder,
        gruppierungPruefen,
        hasActiveCompletion,
        hasFrozenCompletion,
        hasFrozenGradePass,
        hauptformular,
        isCompletionRuleSetting,
        istEntwurfsId,
        optionPasst,
        setze,
        targetCourseKey,
        wieBrowser;
export 'formular/gruppenwahl.dart'
    show
        gleicheWahlgruppen,
        gleicheWerte,
        gruppenauswahlSchluessel,
        gruppenlimitHinweis,
        gruppenlimitsSchluessel,
        wahlgruppenWerte;
export 'formular/lesen.dart'
    show
        Einstellung,
        einstellungenLesen,
        feldname,
        gruppierungsSchluessel,
        immerZeigen,
        inhaltsZeilen,
        mehrdeutigeAuswahlfelder,
        nurOffene,
        steuerWert,
        verschlossenesLeeren,
        zeilenJeFeld;
export 'formular/setzen.dart'
    show
        einstellungenSetzen,
        geaenderteFelder,
        settingOfControl,
        steuerSetzen,
        targetCourseBlocker,
        targetCourseText;

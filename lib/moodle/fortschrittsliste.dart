// Fortschrittsliste (mod_checklist): Werkzeuge fortschrittsliste_lesen und
// fortschrittsliste_aendern. Nur die EINTRÄGE -- wer abgehakt hat, steht auf
// der Berichtsseite (report.php, gesperrt), und eine Adresse mit studentid ist
// ebenfalls gesperrt.
//
// Gemessen in den Browser-Skills (17.09.2026) und geprüft an der Quelle von
// mod_checklist (locallib.php, renderer.php): Die Eintragsliste steht auf
// /mod/checklist/edit.php. Deren Formulare sind KEINE mforms; neue Einträge
// (action=additem) und geänderte (updateitem, ohne action) gehen per POST.
// Fälligkeitsdaten zeigt edit.php im <span class="checklist-itemdue"> bzw.
// <span class="checklist-itemoverdue"> im Datumsformat strftimedate der Instanz.
// Beim POST ändert mod_checklist duetime nur, wenn editdates=1 gesetzt ist
// (duetime[day/month/year] setzt ein Datum, duetimedisable=1 entfernt es);
// fehlt editdates bei updateitem, bleibt ein vorhandenes Datum unverändert.
// Die übrigen Aktionen sind Links mit sesskey (action=deleteitem,
// moveitemup …) -- Löschen fragt dort NICHT nach, es löscht sofort; die
// Freigabe steht deshalb in der App davor. Moodle nimmt jede Einrücktiefe,
// auch einen Sprung über mehrere Stufen; mehr als eine Stufe unter dem
// Vorgänger ergibt eine unlesbare Liste, deshalb wird darauf begrenzt.
// edit.php beantwortet jede Aktion mit derselben Seite, ob sie gewirkt hat oder
// nicht (mod_checklist, process_edit_actions): Ob Moodle etwas getan hat, sagt
// nur die Liste danach.
//
// Aus Kursaktivitäten übernommene Einträge (autopopulate, #143): Quelltext von
// mod_checklist (renderer.php, locallib.php), auf der Instanz nicht gemessen.
// Sie haben keinen edititem-Link; ihre Nummer steht in jeder Zeile im Link
// action=startadditem, das <label> trägt die Klasse itemauto. Ausblenden und
// Einblenden ist ein Umschalter (deleteitem, für mehrere showhideitems); eine
// ausgeblendete Überschrift schaltet alle Einträge bis zur nächsten
// Überschrift mit. Pflicht und optional wechselt bei ihnen ebenfalls je Aufruf.
// Einträge, deren Aktivität in Moodle verborgen ist, haben keinen Umschalter.

export 'fortschrittsliste/modell.dart'
    show
        Eintrag,
        EintragsFormular,
        datumAusAnzeige,
        linkNormalisieren,
        listenAktionen,
        sichtAusgeblendet,
        sichtDurchMoodle,
        sichtSichtbar,
        sichtUnbekannt;
export 'fortschrittsliste/lesen.dart'
    show
        eintraegeAuswerten,
        eintraegeLesen,
        eintragsFormularAuswerten,
        fortschrittslisteLesen,
        hatAutomatischeEintraege,
        listenaktionPruefen;
export 'fortschrittsliste/aendern.dart' show fortschrittslisteAendern;

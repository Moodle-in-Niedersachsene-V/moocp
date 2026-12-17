/* ==========================================================================
   Print preparation ("Druckaufbereitung") - worksheet print for Moodle pages.
   Source template of moocp; the HTML snippet is generated from this file.
   Keine externen Dateien, keine CDN-Zugriffe - alles laeuft lokal im Browser.
   ========================================================================== */
(function () {
  "use strict";

  /* Version of this template. moocp compares it with the version it ships. */
  var AB_VERSION = 1;

  /* Fusszeile links. Umlaute/ss als \uXXXX schreiben, damit der Text auch dann
     stimmt, wenn Moodle das HTML-Feld anders kodiert:
     ae=\u00E4  oe=\u00F6  ue=\u00FC  Ae=\u00C4  Oe=\u00D6  Ue=\u00DC  ss=\u00DF */
  var SCHULE = "__SCHULE__";
  /* true = Abschnitt anhaengen, wenn er etwas Neues beitraegt (Kurs \u2013 Abschnitt)
     false = immer nur den Kursnamen zeigen                              */
  var THEMA_MIT_ABSCHNITT = __THEMA_MIT_ABSCHNITT__;
  /* true = Druckersymbol und Strg+P fragen vor dem Aufbau nach der
     Ausrichtung; vorgeschlagen ist die der Seite (Marker .ab-quer)
     false = ohne Frage, die Angabe der Seite entscheidet allein         */
  var AUSRICHTUNG_FRAGEN = __AUSRICHTUNG_FRAGEN__;
  var CM     = 96 / 2.54;          /* 1 cm in CSS-Pixeln                     */
  var PUFFER = 0.2 * CM;           /* Sicherheitsabstand vor der Fusszeile   */

  function heute() {
    var d = new Date();
    return ("0" + d.getDate()).slice(-2) + "." +
           ("0" + (d.getMonth() + 1)).slice(-2) + "." +
           d.getFullYear();
  }

  /* "Thema" = Kurs und - falls er etwas Neues beitraegt - der Abschnitt.
     Erkannt wird beides am Link-Ziel im Breadcrumb, nicht an der Position:
     /course/view.php = Kurs, /course/section.php = Abschnitt.          */
  function verdichten(s) { return s.toLowerCase().replace(/[^0-9a-z]/g, ""); }

  function thema(kurs, abschnitt) {
    if (!abschnitt) return kurs;
    if (!kurs)      return abschnitt;
    if (!THEMA_MIT_ABSCHNITT) return kurs;
    var k = verdichten(kurs), a = verdichten(abschnitt);
    /* Steckt das eine im anderen ("Kurs Netzwerktechnik" /
       "Netzwerktechnik"), waere die Kombination nur Dopplung. */
    if (k.indexOf(a) > -1 || a.indexOf(k) > -1) {
      return kurs.length >= abschnitt.length ? kurs : abschnitt;
    }
    return kurs + " \u2013 " + abschnitt;   /* Gedankenstrich */
  }

  function kopfdaten() {
    var crumbs = document.querySelectorAll("#page-header .breadcrumb-item");
    var kurs = "", abschnitt = "";
    Array.prototype.forEach.call(crumbs, function (li) {
      var a = li.querySelector("a");
      var h = a ? (a.getAttribute("href") || "") : "";
      if (h.indexOf("/course/view.php")    > -1) kurs      = li.textContent.trim();
      if (h.indexOf("/course/section.php") > -1) abschnitt = li.textContent.trim();
    });
    /* Rueckfall, falls das Breadcrumb anders aufgebaut ist */
    if (!kurs && crumbs.length > 1) kurs = crumbs[1].textContent.trim();
    var h1 = document.querySelector("#page-header h1");
    return {
      thema: thema(kurs, abschnitt),
      titel: h1 ? h1.textContent.trim() : document.title
    };
  }

  /* Alle Inhaltsbereiche der Seite, in Dokumentreihenfolge. Nicht nur der
     erste: Zeigt eine Aktivitaet ihre Beschreibung im Aktivitaetskopf an
     (Lektion immer, Textseite mit "Beschreibung anzeigen"), steht dort
     schon ein .no-overflow - und der eigentliche Seiteninhalt erst danach.
     Mit nur dem ersten wurde von einer Lektion allein die Beschreibung
     gedruckt, der Seiteninhalt fehlte vollstaendig. Verschachtelte
     .no-overflow gehoeren zum aeusseren und werden mit ihm gedruckt.   */
  function inhaltsKerne() {
    var alle = document.querySelectorAll("#region-main .no-overflow");
    var kerne = [];
    for (var i = 0; i < alle.length; i++) {
      var el = alle[i];
      if (el.parentNode && el.parentNode.closest &&
          el.parentNode.closest(".no-overflow")) continue;
      if (el.closest && el.closest(".d-print-none, .ab-nicht-drucken")) continue;
      kerne.push(el);
    }
    return kerne;
  }

  function inhaltsKern() {
    return inhaltsKerne()[0] || null;
  }

  /* Manche Aktivitaeten stellen die Ueberschrift der konkreten Unterseite
     neben den Inhalt statt hinein - beim Buch als <h2> direkt daneben,
     beim Wiki eine Ebene hoeher in .wiki_headingtitle. Deshalb wird vom
     Inhalt aus nach oben gesucht, statt jeden Aktivitaetstyp einzeln zu
     behandeln. Navigationsbloecke werden dabei uebersprungen.          */
  function ueberschriftZu(kern) {
    var knoten = kern, tiefe = 0;
    while (knoten && tiefe < 3) {
      var vor = knoten.previousElementSibling;
      while (vor) {
        if (/^H[1-4]$/.test(vor.tagName)) return vor;
        if (!vor.querySelector("nav, .tertiary-navigation, .urlselect, form, select")) {
          var h = vor.querySelector("h1, h2, h3, h4");
          if (h) return h;
        }
        vor = vor.previousElementSibling;
      }
      knoten = knoten.parentNode;
      tiefe++;
    }
    return null;
  }

  /* Die zu druckenden Bloecke: optionale Ueberschrift, dann der Inhalt. */
  function inhaltsBloecke() {
    var kerne = inhaltsKerne();
    if (!kerne.length) {
      var m = document.querySelector("#region-main");
      return m ? Array.prototype.slice.call(m.children) : [];
    }
    var bloecke = [];
    for (var i = 0; i < kerne.length; i++) {
      var titel = ueberschriftZu(kerne[i]);
      /* Die Suche nach oben kann bei einem spaeteren Bereich in einem
         frueheren landen (eine Ueberschrift in der Beschreibung) - die
         wird dort schon gedruckt, ein zweites Mal waere Dopplung.     */
      for (var j = 0; titel && j < i; j++) {
        if (kerne[j].contains(titel)) titel = null;
      }
      if (titel && bloecke.indexOf(titel) === -1) bloecke.push(titel);
      bloecke = bloecke.concat(Array.prototype.slice.call(kerne[i].children));
    }
    return bloecke;
  }

  /* Video, Audio und eingebettete Fremdinhalte lassen sich nicht drucken.
     Statt eines schwarzen Kastens bleibt ein kurzer Hinweis stehen - sonst
     zeigt ein Satz wie "Sehen Sie sich das Video an" ins Leere.          */
  var MEDIEN = ".mediaplugin, video, audio, iframe, object, embed";

  function medienHinweis(el) {
    var p = document.createElement("p");
    p.className = "ab-medien-hinweis";
    var avOderEmbed = /^(VIDEO|AUDIO)$/.test(el.tagName) ||
                      (el.classList && el.classList.contains("mediaplugin"));
    p.textContent = avOderEmbed
      ? "[Video/Audio \u2013 nur online verf\u00FCgbar]"
      : "[Eingebetteter Inhalt \u2013 nur online verf\u00FCgbar]";
    return p;
  }

  /* Bedienelemente aus dem Klon entfernen - die gehoeren nicht aufs Blatt.
     Traegt der Block selbst die Klasse, bleibt ein leeres div, das istLeer()
     verwirft. Das gilt vor dem Medien-Hinweis: Ein iframe mit
     ab-nicht-drucken hat eine Papierfassung (ab-nur-drucken) neben sich,
     ein Hinweis "nur online" waere dort falsch.                         */
  function saeubern(el) {
    if (el.matches && el.matches(".d-print-none, .ab-nicht-drucken")) {
      return document.createElement("div");
    }
    if (el.matches && el.matches(MEDIEN)) return medienHinweis(el);
    var weg = el.querySelectorAll(
      ".d-print-none, .ab-nicht-drucken, script, style," +
      ".activity-information, .completion-info, .tertiary-navigation," +
      "#mod_book-chaptersnavigation, .activity-navigation, .modified," +
      ".action-menu, .editing_update, .commentscontainer");
    for (var i = weg.length - 1; i >= 0; i--) {
      if (weg[i].parentNode) weg[i].parentNode.removeChild(weg[i]);
    }
    var medien = el.querySelectorAll(MEDIEN);
    for (var j = medien.length - 1; j >= 0; j--) {
      if (medien[j].parentNode) {
        medien[j].parentNode.replaceChild(medienHinweis(medien[j]), medien[j]);
      }
    }
    return el;
  }

  /* Leer ist ein Block erst, wenn er weder Text traegt noch etwas Sichtbares
     ohne Text: ein Bild, eine Antworttabelle aus leeren Zellen, eine Linie,
     ein Eingabefeld, ein Loesungsplatz (Schreiblinie, Karofeld - die sind
     absichtlich leer). Der Block kann so ein Element selbst SEIN - eine
     Tabelle auf oberster Ebene hat keinen Nachkommen "table", darum reicht
     querySelectorAll allein nicht.                                       */
  var SICHTBAR_OHNE_TEXT = "img, table, hr, input, textarea, svg, .ab-loesungsplatz, .ab-loesungsplatz-2";

  function istLeer(el) {
    if (el.textContent.trim() !== "") return false;
    if (el.matches && el.matches(SICHTBAR_OHNE_TEXT)) return false;
    return el.querySelectorAll(SICHTBAR_OHNE_TEXT).length === 0;
  }

  /* ---------- 1. Seitenweiser Druck mit "Seite x/y" --------------------- */
  function seiteAnlegen(kopf) {
    var p = document.createElement("div");
    p.className = "ab-page";

    var h = document.createElement("div");
    h.className = "ab-page-head";
    h.innerHTML = '<div class="ab-h-thema"></div>' +
                  '<div class="ab-h-titel"></div>' +
                  '<div class="ab-h-logo"></div>';
    h.querySelector(".ab-h-thema").textContent = kopf.thema;
    h.querySelector(".ab-h-titel").textContent = kopf.titel;

    var b = document.createElement("div");
    b.className = "ab-page-body";

    var f = document.createElement("div");
    f.className = "ab-page-foot";
    f.innerHTML = '<span class="ab-f-left"></span>' +
                  '<span class="ab-f-center"></span>' +
                  '<span class="ab-f-right"></span>';
    f.querySelector(".ab-f-left").textContent  = SCHULE;
    f.querySelector(".ab-f-right").textContent = heute();

    p.appendChild(h); p.appendChild(b); p.appendChild(f);
    return p;
  }

  /* Ohne Argument wird der Inhalt der aktuellen Seite gedruckt. Das Buch-
     Druckwerkzeug (Abschnitt 3) bringt seine Bloecke stattdessen selbst mit. */
  function aufbauen(vorgabe, wahl) {
    abraeumen();
    var bloecke = vorgabe || inhaltsBloecke();
    if (!bloecke.length) return false;

    /* Querformat: ein leeres <div class="ab-quer"></div> im Inhalt. Es gilt
       fuer die ganze Seite - gemischte Ausrichtung in einem Druckauftrag
       koennen die Browser nicht verlaesslich. Auf oberster Ebene faellt der
       Marker hier heraus; liegt er tiefer, blendet ihn das CSS aus.
       "wahl" ist die Antwort aus dem Ausrichtungsdialog; sie schlaegt den
       Marker. Beim Druck aus dem Browsermenue bleibt sie offen (undefined),
       dann gilt die Angabe der Seite.                                    */
    var quer = false;
    var echte = [];
    for (var qi = 0; qi < bloecke.length; qi++) {
      var kandidat = bloecke[qi];
      var istMarker = kandidat.classList && kandidat.classList.contains("ab-quer");
      if (istMarker || (kandidat.querySelector && kandidat.querySelector(".ab-quer"))) quer = true;
      if (!istMarker) echte.push(kandidat);
    }
    if (wahl === true || wahl === false) quer = wahl;
    bloecke = echte;
    if (!bloecke.length) return false;

    var kopf = kopfdaten();
    var root = document.createElement("div");
    root.id = "ab-print-root";
    /* Zum Messen muss der Container tatsaechlich gerendert werden.
       Deshalb sichtbar, aber ausserhalb des Sichtfelds. Die Breite ist die
       einzige Geometrie im Skript; die Hoehe misst freieHoehe() selbst.  */
    root.style.cssText =
      "display:block; position:absolute; left:-10000px; top:0; width:" +
      (quer ? "25.6cm" : "17cm") + ";";
    if (quer) {
      root.classList.add("ab-quer");
      querSeiteSetzen();
    }
    document.body.appendChild(root);

    var seite, koerper, frei;
    var pfad = [];        /* ueber Seiten hinweg offene Huellen, z.B. ein OL */
    var listenNr = 0;
    /* true, solange auf der aktuellen Seite noch nichts Echtes gelandet ist.
       Nachgebaute Huellen (etwa ein wiederholter Tabellenkopf) zaehlen nicht
       als Inhalt - sonst wuerde eine Seite, die gleich wieder zu voll ist,
       endlos neue Seiten nach sich ziehen.                              */
    var frisch = true;
    var MAX_SEITEN = 200;   /* Notbremse gegen Endlosfaelle */
    var zuViele = false;

    /* Verfuegbare Hoehe selbst ausmessen statt zu schaetzen:
       Seitenhoehe minus Startposition des Koerpers minus Fusszeile.  */
    function freieHoehe(s) {
      var k = s.querySelector(".ab-page-body");
      var f = s.querySelector(".ab-page-foot");
      return s.offsetHeight - k.offsetTop - f.offsetHeight - PUFFER;
    }

    /* Neue Seite anfangen und die gerade offenen Huellen dort nachbilden,
       damit eine angebrochene Liste auf dem naechsten Blatt weiterlaeuft. */
    function neueSeite() {
      if (root.querySelectorAll(".ab-page").length >= MAX_SEITEN) {
        zuViele = true;
        return;
      }
      seite = seiteAnlegen(kopf);
      root.appendChild(seite);
      koerper = seite.querySelector(".ab-page-body");
      frei = freieHoehe(seite);
      frisch = true;
      var eltern = koerper, neu = [];
      for (var i = 0; i < pfad.length; i++) {
        var alt = pfad[i];
        var h = alt.cloneNode(false);
        /* Tabellenkopf auf der Folgeseite wiederholen */
        if (alt.abThead) {
          h.abThead = alt.abThead;
          h.appendChild(alt.abThead.cloneNode(true));
        }
        /* Zweiter Fall von keep-with-next: Vor der Huelle standen
           Ueberschriften, und in der Huelle ist noch nichts gelandet -
           dann bliebe sie hier leer zurueck und die Ueberschriften
           staenden allein am Seitenfuss. Also ziehen sie mit hinueber,
           vor die nachgebaute Huelle. appendChild verschiebt sie.      */
        if (alt.abVoran && !alt.abInhalt) {
          for (var v = 0; v < alt.abVoran.length; v++) {
            eltern.appendChild(alt.abVoran[v]);
          }
        }
        alt.abVoran = null;
        eltern.appendChild(h);
        eltern = h;
        neu.push(h);
      }
      pfad = neu;
    }

    /* Merkt auf allen offenen Huellen, dass echter Inhalt gelandet ist.
       Ueberschriften zaehlen nicht - sie sind das, was mitwandern soll.  */
    function inhaltGelandet(el) {
      frisch = false;
      if (istUeberschrift(el)) return;
      for (var i = 0; i < pfad.length; i++) pfad[i].abInhalt = true;
    }

    /* Was NICHT aufgeteilt werden darf: Tabellenzeilen und -zellen (sonst
       landen einzelne Zellen auf eigenen Blaettern) und alles, dessen
       Kinder blosse Textauszeichnung sind - ein Absatz darf nicht an
       einem <strong> auseinandergerissen werden. Eine eingebettete SVG
       ist ebenfalls unteilbar: Sie hat Kinder (rect, g, text), aber die
       sind einzeln sinnlos - zerlegt landet auf jedem Blatt eine leere
       Zeichenflaeche. Sie wird verkleinert wie ein Bild. Bei SVG steht
       der Tagname klein ("svg"), deshalb toUpperCase.               */
    function zerlegbar(el) {
      if (!el.children.length) return false;
      return !/^(TR|TD|TH|P|H[1-6]|PRE|BLOCKQUOTE|FIGURE|DL|DT|DD|SVG)$/
               .test((el.tagName || "").toUpperCase());
    }

    function ziel()   { return pfad.length ? pfad[pfad.length - 1] : koerper; }
    function zuHoch() { return koerper.offsetHeight > frei; }

    /* Ein unteilbarer Block, der auch auf einem leeren Blatt nicht ganz
       sichtbar waere, wuerde beim Drucken einfach abgeschnitten - beim
       Bild sieht man dann nur noch dessen oberen Rand. Enthaelt der Block
       Bilder, werden sie so weit verkleinert, dass alles aufs Blatt passt.
       Begrenzt wird nur die Hoehe, die Breite folgt daraus - das
       Seitenverhaeltnis bleibt also erhalten.                           */
    function bilderEinpassen(el) {
      var BILD = "img, svg";
      var bilder = (el.matches && el.matches(BILD)) ? [el]
                 : Array.prototype.slice.call(el.querySelectorAll(BILD));
      if (!bilder.length) return;
      /* Mehrere Anlaeufe: ein verkleinertes Bild aendert unter Umstaenden
         den Zeilenumbruch des Textes daneben, dann stimmt der erste
         Faktor nicht mehr.                                            */
      for (var runde = 0; runde < 5 && zuHoch(); runde++) {
        var zuviel = koerper.offsetHeight - frei;
        var summe = 0, i;
        for (i = 0; i < bilder.length; i++) summe += bilder[i].offsetHeight;
        /* Sind die Bilder zusammen kleiner als der Ueberhang, liegt es
           nicht an ihnen - dann ist hier nichts zu retten.            */
        if (summe <= zuviel) return;
        var faktor = (summe - zuviel) / summe;
        for (i = 0; i < bilder.length; i++) {
          bilder[i].style.maxHeight =
            Math.floor(bilder[i].offsetHeight * faktor) + "px";
          bilder[i].style.width = "auto";
        }
      }
    }

    /* Eine Ueberschrift gehoert zu dem Text, der ihr folgt. Muss dieser
       Text auf das naechste Blatt, wandert sie mit, statt allein am
       Seitenfuss zurueckzubleiben - genau wie keep-with-next in der
       Textverarbeitungs-Vorlage. Abgeloest wird im aktuellen Ziel, nicht im Seitenkoerper:
       Moodle-Inhalte stecken oft in einer Wrapper-Huelle (span, div).   */
    /* Eine Ueberschrift ist ein H1-H6 - oder eine Huelle, die im Kern nur
       eine Ueberschrift ist. Der Editor setzt "Aufgabe 3" und die Zeitangabe
       mit dem Uhrsymbol (C4L-Komponente) nebeneinander in ein <div>; fuer
       den Umbruch ist das trotzdem eine Ueberschriftenzeile und muss wie
       eine behandelt werden. Erkannt an zwei Merkmalen: Sie enthaelt eine
       Ueberschrift, aber keinen Absatz-Inhalt, und sie ist kaum hoeher als
       die Ueberschrift selbst - eine ganze "Karte" mit Titel und Text
       darunter ist keine Ueberschrift. Die Grenze ist grosszuegig, denn eine
       faelschlich mitgenommene kurze Huelle kostet ein paar Millimeter, eine
       faelschlich zurueckgelassene Ueberschrift steht allein am Seitenfuss.
       Misst im eingehaengten Zustand.                                  */
    function istUeberschrift(el) {
      if (/^H[1-6]$/.test(el.tagName)) return true;
      var h = el.querySelector("h1,h2,h3,h4,h5,h6");
      if (!h) return false;
      if (el.querySelector("p,ul,ol,table,img,pre,blockquote,figure,dl,hr,input")) return false;
      return el.offsetHeight <= Math.max(3 * h.offsetHeight, 2.5 * CM);
    }

    /* Die Ueberschriften, die am Ende eines Containers stehen - in der
       Reihenfolge des Dokuments, ohne sie zu entfernen.                */
    function ueberschriftenVor(container) {
      var mit = [], letztes = container.lastElementChild;
      while (letztes && istUeberschrift(letztes)) {
        mit.unshift(letztes);
        letztes = letztes.previousElementSibling;
      }
      return mit;
    }

    function ueberschriftenAbloesen() {
      var container = ziel();
      var mit = ueberschriftenVor(container);
      for (var i = 0; i < mit.length; i++) container.removeChild(mit[i]);
      return mit;
    }


    /* ---------- Zeilenweises Trennen ---------------------------------- */
    /* Eine Textverarbeitung bricht einen Absatz zwischen zwei Zeilen um.
       Das Skript muss das selbst tun, weil es den Inhalt auf feste Kaesten
       verteilt - ein CSS-Umbruch darin wuerde ein Blatt zerschneiden.
       Wo die Zeilen liegen, sagt der Browser: Ein Range vom Textanfang bis
       zum n-ten Zeichen endet unten an der Zeile, in der er aufhoert.
       Gesucht wird also die groesste Zeichenzahl, deren Unterkante noch
       oberhalb der Blattkante liegt - der Schnitt sitzt damit von selbst
       auf einer Zeilengrenze. Geschnitten wird mit extractContents(): Es
       baut die Auszeichnung auf beiden Seiten nach, ein <strong> ueber den
       Umbruch wird zu zwei <strong>, nichts zerreisst. Alles synchron, nur
       Messung und DOM - genau die Eigenschaft, an der paged.js scheiterte. */

    /* Alle Textknoten in Dokumentreihenfolge; leere bringen nichts. */
    function textKnoten(el) {
      var liste = [];
      var lauf = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null, false);
      var n;
      while ((n = lauf.nextNode())) { if (n.length) liste.push(n); }
      return liste;
    }

    /* Unterkante des Textes von seinem Anfang bis zum g-ten Zeichen, dazu
       die Stelle (Knoten und Offset), an der dieses Zeichen liegt. */
    function kanteBis(knoten, g) {
      var r = document.createRange();
      r.setStart(knoten[0], 0);
      var rest = g, i = 0;
      while (i < knoten.length - 1 && rest > knoten[i].length) {
        rest -= knoten[i].length;
        i++;
      }
      if (rest > knoten[i].length) rest = knoten[i].length;
      r.setEnd(knoten[i], rest);
      return { unten: r.getBoundingClientRect().bottom,
               knoten: knoten[i], offset: rest };
    }

    /* Die Unterkanten der Zeilen, von oben nach unten. Mit Auszeichnungen
       liefert der Browser mehrere Rechtecke je Zeile; die werden
       zusammengefasst, wenn sie sich senkrecht ueberlappen. */
    function zeilenKanten(el) {
      var r = document.createRange();
      r.selectNodeContents(el);
      var liste = r.getClientRects(), kanten = [], i;
      for (i = 0; i < liste.length; i++) {
        var z = liste[i];
        if (!z.height) continue;
        var letzte = kanten.length ? kanten[kanten.length - 1] : null;
        if (letzte && z.top < letzte.unten - 1) {
          if (z.bottom > letzte.unten) letzte.unten = z.bottom;
        } else {
          kanten.push({ unten: z.bottom });
        }
      }
      return kanten;
    }

    /* Wie viele Zeilen von el noch oberhalb der Grenze enden - und wie
       viele es insgesamt sind. Aendert nichts, taugt also zum Planen. */
    function zeilenZahl(el, grenze) {
      var kanten = zeilenKanten(el), m = 0;
      while (m < kanten.length && kanten[m].unten <= grenze) m++;
      return { passend: m, gesamt: kanten.length };
    }

    function leerText(el) {
      return (el.textContent || "").replace(/\s+/g, "") === "";
    }

    /* Unter der letzten Zeile gehoert noch etwas zur Box: Innenabstand,
       Rahmen, Abstand nach unten. Der Schnitt muss also hoeher sitzen als
       die Blattkante, sonst steht der Kasten darueber hinaus. Gerechnet
       wird aus den Stilwerten, nicht aus dem Rechteck: Eine Tabellenzelle
       wird auf die Hoehe ihrer Zeile gestreckt, ihr Rechteck endet also
       weit unter ihrem Text - daran gemessen waere die Grenze voellig
       falsch. Planen und Schneiden rechnen mit derselben Grenze, sonst
       plant das eine einen Schnitt, den das andere nicht findet.      */
    function grenzeFuer(el, grenze) {
      var stil = window.getComputedStyle ? window.getComputedStyle(el) : null;
      if (!stil) return grenze;
      return grenze - ((parseFloat(stil.paddingBottom) || 0) +
                       (parseFloat(stil.borderBottomWidth) || 0) +
                       (parseFloat(stil.marginBottom) || 0));
    }

    function fortsetzungMerken(el, rest) {
      rest.removeAttribute("id");          /* keine doppelten ids im Baum */
      rest.className =
        ((rest.getAttribute("class") || "") + " ab-fortsetzung").trim();
      el.setAttribute("data-ab-angebrochen", "1");
    }

    /* Schneidet den Inhalt von el an der letzten Zeilengrenze oberhalb von
       "grenze" (Fensterkoordinate) und gibt eine gleichartige Huelle mit
       dem Rest zurueck - oder null, wenn der Schnitt nichts bringt:
       weniger als "mindestens" Zeilen auf einer der beiden Seiten (gegen
       Schusterjungen und Hurenkinder) oder gar kein Text. el muss dabei
       im Dokument haengen, sonst gibt es nichts zu messen.            */
    function zeilenSchnitt(el, grenze, mindestens) {
      var knoten = textKnoten(el);
      if (!knoten.length) return null;
      var gesamt = 0, i;
      for (i = 0; i < knoten.length; i++) gesamt += knoten[i].length;
      if (gesamt < 2) return null;

      grenze = grenzeFuer(el, grenze);
      var z = zeilenZahl(el, grenze);
      if (z.passend < mindestens || z.gesamt - z.passend < mindestens) return null;

      /* Halbierungssuche: kanteBis() waechst mit g, es gibt also genau
         eine Grenze zwischen "passt" und "passt nicht". */
      var tief = 0, hoch = gesamt;
      while (tief < hoch) {
        var mitte = Math.ceil((tief + hoch) / 2);
        if (kanteBis(knoten, mitte).unten <= grenze) tief = mitte;
        else hoch = mitte - 1;
      }
      if (tief < 1 || tief >= gesamt) return null;

      var stelle = kanteBis(knoten, tief);
      var r = document.createRange();
      r.setStart(stelle.knoten, stelle.offset);
      r.setEnd(el, el.childNodes.length);
      var rest = el.cloneNode(false);
      rest.appendChild(r.extractContents());
      if (leerText(rest)) return null;
      fortsetzungMerken(el, rest);
      return rest;
    }

    /* Eine Hoehe, die nicht aus dem Inhalt kommt, sondern aus einem
       style-Attribut (height, min-height), laesst sich nicht umbrechen:
       Es gibt keine Zeile, an der man schneiden koennte. Fuer den Druck
       wird sie deshalb im letzten Moment aufgegeben - ein Kasten, der
       flacher ist als gedacht, ist besser als ein abgeschnittener.
       Betrifft nur den Klon im Druckbaum, nie die Seite selbst.      */
    function hoeheAufgeben(el) {
      var liste = [el].concat(
        Array.prototype.slice.call(el.querySelectorAll("[style]")));
      var etwas = false, i;
      for (i = 0; i < liste.length; i++) {
        var s = liste[i].style;
        if (!s || !(s.height || s.minHeight)) continue;
        s.removeProperty("height");
        s.removeProperty("min-height");
        etwas = true;
      }
      return etwas;
    }

    /* Welche Bloecke zeilenweise brechen duerfen: Text, dessen Kinder nur
       Auszeichnung sind. Eine Ueberschrift nie - die wandert als Ganzes.
       Tabellenzeilen gehen ihren eigenen Weg (zeileTrennen).          */
    var TEXT_BLOCK = /^(P|LI|PRE|DT|DD|BLOCKQUOTE|FIGCAPTION|CAPTION|TD|TH)$/;
    var KEIN_TEXT  = "p, ul, ol, table, img, svg, pre, blockquote, figure," +
                     " hr, input, textarea, div, h1, h2, h3, h4, h5, h6";

    function textBlock(el) {
      if (!TEXT_BLOCK.test((el.tagName || "").toUpperCase())) return false;
      if (istUeberschrift(el)) return false;
      return !el.querySelector(KEIN_TEXT);
    }

    /* Eine Tabellenzeile, die hoeher ist als das Blatt, wird geteilt wie in
       der Textverarbeitung: Jede Zelle gibt ab, was unter der Blattkante
       liegt, und eine zweite Zeile nimmt es auf - alle Zellen an derselben
       Hoehe, damit das Raster bleibt. Erst wird geplant, dann verschoben:
       Oben muss etwas stehen bleiben, sonst waere die abgewanderte Zeile
       auf dem naechsten Blatt genauso zu hoch - eine Endlosschleife.
       Zellen ueber mehrere Zeilen (rowspan) machen das Teilen unmoeglich,
       dort bleibt es beim Verschieben der ganzen Zeile.               */
    /* Tabellen rechnen ihre Spaltenbreiten aus dem Inhalt. Nimmt man einer
       Zelle Text weg, werden die Spalten anders breit, der Text der
       Nachbarzelle laeuft neu um - und ein Schnitt, der gerade noch
       gepasst hat, passt nicht mehr (gemessen: 1,3 cm Ueberstand). Also
       werden die Breiten vor dem Teilen festgeschrieben. Nebeneffekt, der
       ohnehin richtig ist: Beide Haelften einer getrennten Tabelle haben
       dieselben Spaltenbreiten.                                       */
    function spaltenFestschreiben(tr) {
      var tabelle = tr.parentNode;
      while (tabelle && tabelle.tagName !== "TABLE") tabelle = tabelle.parentNode;
      if (!tabelle || tabelle.getAttribute("data-ab-spalten")) return;
      var erste = tabelle.querySelector("tr");
      if (!erste) return;
      var breiten = [], zellen = erste.children, i;
      for (i = 0; i < zellen.length; i++) {
        breiten.push(zellen[i].getBoundingClientRect().width);
      }
      tabelle.style.width = tabelle.getBoundingClientRect().width + "px";
      tabelle.style.tableLayout = "fixed";   /* nimmt die erste Zeile */
      for (i = 0; i < zellen.length; i++) {
        zellen[i].style.boxSizing = "border-box";
        zellen[i].style.width = breiten[i] + "px";
      }
      tabelle.setAttribute("data-ab-spalten", "1");
    }

    function zeileTrennen(tr, grenze) {
      if (tr.parentNode && tr.parentNode.tagName === "THEAD") return null;
      spaltenFestschreiben(tr);
      var zellen = Array.prototype.slice.call(tr.children), i;
      for (i = 0; i < zellen.length; i++) {
        if (parseInt(zellen[i].getAttribute("rowspan") || "1", 10) > 1) return null;
      }

      var plan = [], bleibt = false, wandert = false;
      for (i = 0; i < zellen.length; i++) {
        var zelle = zellen[i];
        var p = { zelle: zelle, art: "nichts", ab: -1, schnitt: false };
        if (!zelle.querySelector(KEIN_TEXT)) {
          var z = zeilenZahl(zelle, grenzeFuer(zelle, grenze));
          if (z.gesamt && z.passend >= 1 && z.gesamt - z.passend >= 1) {
            p.art = "text";                 /* Zelle wird geschnitten */
            bleibt = true;
            wandert = true;
          } else if (z.gesamt && z.passend === 0) {
            p.art = "alles";                /* nichts passt: Zelle raeumt ab */
            wandert = true;
          }
        } else {
          var kinder = Array.prototype.slice.call(zelle.children), j;
          for (j = 0; j < kinder.length; j++) {
            if (kinder[j].getBoundingClientRect().bottom > grenze) { p.ab = j; break; }
          }
          if (p.ab >= 0) {
            p.art = "block";
            wandert = true;
            if (p.ab > 0) bleibt = true;
            var erstes = kinder[p.ab];
            if (erstes.getBoundingClientRect().top < grenze && textBlock(erstes)) {
              var zk = zeilenZahl(erstes, grenzeFuer(erstes, grenze));
              if (zk.gesamt && zk.passend >= 1 && zk.gesamt - zk.passend >= 1) {
                p.schnitt = true;
                bleibt = true;
              }
            }
          }
        }
        plan.push(p);
      }
      if (!bleibt || !wandert) return null;

      var zweite = tr.cloneNode(false);
      for (i = 0; i < plan.length; i++) {
        var pl = plan[i], neu = null;
        if (pl.art === "text") {
          neu = zeilenSchnitt(pl.zelle, grenze, 1);
        } else if (pl.art === "alles" || pl.art === "block") {
          neu = pl.zelle.cloneNode(false);
          neu.removeAttribute("id");
          var ks = Array.prototype.slice.call(
                     pl.art === "alles" ? pl.zelle.childNodes : pl.zelle.children);
          var start = 0;
          if (pl.art === "block") {
            start = pl.ab;
            if (pl.schnitt) {
              var teil = zeilenSchnitt(ks[pl.ab], grenze, 1);
              if (teil) { neu.appendChild(teil); start = pl.ab + 1; }
            }
          }
          for (var m = start; m < ks.length; m++) neu.appendChild(ks[m]);
        }
        if (!neu) {
          neu = pl.zelle.cloneNode(false);   /* leere Zelle: das Raster
                                                bleibt vollstaendig */
          neu.removeAttribute("id");
        }
        zweite.appendChild(neu);
      }
      fortsetzungMerken(tr, zweite);
      return zweite;
    }

    /* Stellt den Inhalt von "vorne" vor den von "hinten" - zellenweise bei
       einer Tabellenzeile. Gebraucht fuer den Nachschnitt: Dort entsteht
       ein zweites Stueck, das in der Lesefolge vor das erste gehoert.  */
    function vorschieben(von, nach) {
      var k = Array.prototype.slice.call(von.childNodes), j;
      for (j = k.length - 1; j >= 0; j--) nach.insertBefore(k[j], nach.firstChild);
    }

    function zusammenlegen(vorne, hinten) {
      if ((vorne.tagName || "").toUpperCase() === "TR") {
        var n = Math.min(vorne.children.length, hinten.children.length), i;
        for (i = 0; i < n; i++) vorschieben(vorne.children[i], hinten.children[i]);
      } else {
        vorschieben(vorne, hinten);
      }
    }

    /* Der Umbruch an der Blattkante: eine Tabellenzeile zellenweise, Text
       zeilenweise. Gibt den Rest zurueck, der weiterlaeuft, oder null.
       Wird an drei Stellen versucht: auf dem angefangenen Blatt (fuellt
       es), nach einem Seitenwechsel (auf dem frischen Blatt passen mehr
       Zeilen) und als letzter Ausweg, wenn eine feste Hoehe aufgegeben
       wurde. Ohne den zweiten Versuch blieb genau der Fall uebrig, in dem
       Inhalt verschwand: Was auf dem alten Blatt zu wenige Zeilen uebrig
       liess, wurde verschoben - und auf dem neuen Blatt nicht mehr
       getrennt, sondern abgeschnitten.                               */
    function umbrechen(el) {
      var kante = koerper.getBoundingClientRect().top + frei;
      if ((el.tagName || "").toUpperCase() === "TR") return zeileTrennen(el, kante);
      if (textBlock(el)) return zeilenSchnitt(el, kante, 2);
      return null;
    }

    /* Haengt ein Element ein und bricht bei Bedarf um. Passt es auch auf
       ein leeres Blatt nicht, wird es in seine Kinder zerlegt - so landen
       einzelne <li> einer langen Aufgabenliste auf mehreren Seiten.   */
    function einfuegen(el) {
      if (zuViele) return;
      ziel().appendChild(el);
      if (!zuHoch()) { inhaltGelandet(el); return; }

      /* Zuerst der Umbruch zwischen zwei Zeilen - bei Text und bei einer
         Tabellenzeile. Was aufs Blatt passt, bleibt stehen, der Rest laeuft
         weiter und wird notfalls wieder getrennt. Das haelt die Blaetter
         voll und sorgt dafuer, dass auch ein Absatz oder eine Tabellenzeile
         hoeher als ein ganzes Blatt vollstaendig gedruckt wird, statt unten
         abgeschnitten zu werden.                                        */
      var rest = umbrechen(el);
      if (rest) {
        inhaltGelandet(el);
        /* Nachschnitt: Bleibt trotz Schnitt etwas ueber, wird noch einmal
           geschnitten. Das Stueck gehoert in der Lesefolge vor den schon
           abgetrennten Rest. Hier endet jeder Fall, in dem Inhalt sonst
           unter die Blattkante geriete.                               */
        for (var v = 0; v < 3 && zuHoch(); v++) {
          var mehr = umbrechen(el);
          if (!mehr) break;
          zusammenlegen(mehr, rest);
        }
        einfuegen(rest);
        return;
      }

      /* Hoehe und Art des Elements, noch im eingehaengten Zustand -
         abgehaengt misst es 0. Eine Ueberschriftenzeile wird nie zerlegt,
         sonst koennten Titel und Zeitangabe auf verschiedenen Blaettern
         landen.                                                        */
      var eigen = el.offsetHeight;
      var teilbar = zerlegbar(el) && !istUeberschrift(el);
      ziel().removeChild(el);

      /* Ist auf dem Blatt noch viel Platz, wird das Element lieber
         aufgeteilt als verschoben - sonst bliebe die Seite halb leer
         zurueck, etwa wenn nach einer Ueberschrift eine lange Liste
         folgt, die gerade eben nicht mehr passt.                     */
      var restplatz = frei - koerper.offsetHeight;
      var lohntZerlegen = teilbar && restplatz > frei * 0.25;

      /* Ein Seitenwechsel lohnt nur, wenn das Element auf einem frischen
         Blatt ueberhaupt Platz findet - sonst waere die neue Seite genauso
         zu klein. Ausnahme ist Unteilbares, das nirgends ganz hinpasst:
         ein grosses Bild bekommt trotzdem ein eigenes Blatt, statt unten
         auf einer halbvollen Seite anzufangen und dort nach einem Viertel
         abgeschnitten zu werden. Auf einer noch unbenutzten Seite wird nie
         gewechselt, sonst entstuende eine Endlosschleife.              */
      if (!frisch && !lohntZerlegen && (eigen <= frei || !teilbar)) {
        var mitnehmen = ueberschriftenAbloesen();
        neueSeite();
        if (zuViele) return;
        for (var m = 0; m < mitnehmen.length; m++) {
          ziel().appendChild(mitnehmen[m]);
        }
        ziel().appendChild(el);
        if (!zuHoch()) { inhaltGelandet(el); return; }
        /* Auf dem frischen Blatt ist mehr Platz: Jetzt lohnt der Umbruch,
           der vorher zu wenige Zeilen uebrig gelassen haette. */
        rest = umbrechen(el);
        if (rest) { inhaltGelandet(el); einfuegen(rest); return; }
        ziel().removeChild(el);
      }
      frisch = false;

      if (teilbar) {                 /* Huelle oeffnen, Kinder einzeln */
        var huelle = el.cloneNode(false);
        /* Eine feste Hoehe am Container macht jede Messung falsch und
           koennte eine Seite nach der anderen fuellen - die Huelle traegt
           sie nicht mit. */
        hoeheAufgeben(huelle);
        /* Ueberschriften unmittelbar vor der Huelle merken: Faellt schon
           ihr erstes Kind auf ein neues Blatt, nimmt neueSeite() sie mit. */
        huelle.abVoran = ueberschriftenVor(ziel());
        if (huelle.tagName === "OL") {
          huelle.setAttribute("data-ab-liste", ++listenNr);
        }
        /* Tabellenkopf gehoert auf jedes Blatt, auf dem die Tabelle
           fortgesetzt wird - sonst stehen die Zeilen ohne Beschriftung. */
        if (huelle.tagName === "TABLE" && el.tHead) {
          huelle.abThead = el.tHead.cloneNode(true);
          huelle.appendChild(huelle.abThead.cloneNode(true));
        }
        ziel().appendChild(huelle);
        pfad.push(huelle);
        var kinder = Array.prototype.slice.call(el.children);
        for (var i = 0; i < kinder.length; i++) {
          if (huelle.abThead && kinder[i].tagName === "THEAD") continue;
          einfuegen(kinder[i]);
        }
        pfad.pop();
      } else {                       /* unteilbar (z.B. ein Riesenbild) */
        ziel().appendChild(el);
        inhaltGelandet(el);
        /* Es steht jetzt so weit oben auf dem Blatt wie moeglich. Ragt es
           immer noch darueber hinaus, hilft nur noch Verkleinern.     */
        if (zuHoch()) bilderEinpassen(el);
        /* Noch zu hoch? Dann steckt die Hoehe in einem style-Attribut und
           nicht im Inhalt. Sie wird aufgegeben, und wenn danach Zeilen
           uebrig bleiben, wird doch noch umbrochen - sonst waere dies die
           eine Stelle, an der Inhalt stillschweigend verschwindet.   */
        if (zuHoch() && hoeheAufgeben(el)) {
          var danach = umbrechen(el);
          if (danach) einfuegen(danach);
        }
      }
    }

    neueSeite();
    if (frei <= 0) { root.parentNode.removeChild(root); return false; }

    /* Obergrenze fuer Bilder: die Hoehe des Satzspiegels. Sie steht erst
       jetzt fest, weil die Kopfzeile je nach Laenge von Thema und Titel
       unterschiedlich hoch ausfaellt. Das Stylesheet liest den Wert als
       --ab-bildhoehe. Damit ist schon die erste Messung ehrlich: ein Bild,
       das hoeher als eine Seite waere, taucht gar nicht erst in dieser
       Groesse im Layout auf.                                            */
    document.documentElement.style.setProperty(
      "--ab-bildhoehe", Math.floor(frei) + "px");

    for (var n = 0; n < bloecke.length; n++) {
      var block = saeubern(bloecke[n].cloneNode(true));
      /* Leergeraeumte Huellen ueberspringen */
      if (istLeer(block)) continue;
      /* Erzwungener Umbruch, etwa vor einem weiteren Buchkapitel */
      if (block.hasAttribute("data-ab-neue-seite") && !frisch) {
        neueSeite();
        if (zuViele) break;
      }
      einfuegen(block);
    }

    /* Huellen, in denen nichts gelandet ist, wieder entfernen - etwa ein
       Tabellenkopf, dessen erste Zeile schon aufs naechste Blatt musste. */
    var leereTabellen = root.querySelectorAll(".ab-page-body table");
    for (var t = leereTabellen.length - 1; t >= 0; t--) {
      if (!leereTabellen[t].querySelector("td") &&
          leereTabellen[t].parentNode) {
        leereTabellen[t].parentNode.removeChild(leereTabellen[t]);
      }
    }
    /* Danach koennen ganze Seiten leer sein */
    var alleSeiten = root.querySelectorAll(".ab-page");
    for (var p = alleSeiten.length - 1; p > 0; p--) {
      var kp = alleSeiten[p].querySelector(".ab-page-body");
      if (kp && istLeer(kp)) {
        alleSeiten[p].parentNode.removeChild(alleSeiten[p]);
      }
    }

    /* Fortgesetzte Nummerierung: jede Folge-Huelle einer Liste beginnt dort,
       wo die vorherige aufgehoert hat - sonst faengt sie wieder bei 1 an.
       Ein zeilenweise umbrochener Punkt zaehlt dabei nur einmal: Seine
       Fortsetzung traegt dieselbe Nummer (und zeigt sie nicht), und ein
       Punkt, der unten angebrochen ist, ist auf diesem Blatt noch nicht
       zu Ende. Ohne das sprang die Nummerierung um eins.             */
    function istFortsetzung(el) {
      return !!(el.classList && el.classList.contains("ab-fortsetzung"));
    }
    var zaehler = {};
    Array.prototype.forEach.call(
      root.querySelectorAll("ol[data-ab-liste]"), function (ol) {
        var id = ol.getAttribute("data-ab-liste");
        var start;
        if (zaehler[id] === undefined) {
          start = parseInt(ol.getAttribute("start") || "1", 10);
        } else {
          start = zaehler[id];
          ol.setAttribute("start", start);
        }
        var kinder = ol.children, zaehlbar = 0, i;
        for (i = 0; i < kinder.length; i++) {
          if (!istFortsetzung(kinder[i])) zaehlbar++;
        }
        var letzteNummer =
          start + zaehlbar - (kinder.length && istFortsetzung(kinder[0]) ? 0 : 1);
        var letztes = ol.lastElementChild;
        zaehler[id] = letzteNummer +
          (letztes && letztes.hasAttribute("data-ab-angebrochen") ? 0 : 1);
      });

    /* "Seite x/y" nachtragen - jetzt ist die Gesamtzahl bekannt */
    var seiten = root.querySelectorAll(".ab-page");
    Array.prototype.forEach.call(seiten, function (p, i) {
      p.querySelector(".ab-f-center").textContent =
        "Seite " + (i + 1) + "/" + seiten.length;
    });

    /* Messhilfe entfernen, ab jetzt gilt wieder das Stylesheet */
    root.style.cssText = "";
    return true;
  }

  /* @page laesst sich nicht ueber eine Klasse umschalten; die Ausrichtung
     kommt deshalb als eigenes Stylesheet dazu und faellt mit abraeumen()
     wieder weg. Ueber das Druckersymbol und ueber abgefangenes Strg+P
     steht sie vor dem Druckdialog, weil der Aufbau dort vor window.print()
     laeuft; beim Druck aus dem Browsermenue entscheidet der Browser, ob er
     sie aus beforeprint noch annimmt.                                   */
  function querSeiteSetzen() {
    if (document.getElementById("ab-quer-page")) return;
    var s = document.createElement("style");
    s.id = "ab-quer-page";
    s.textContent =
      "@media print{@page{size:A4 landscape;margin:1.4cm 2cm 2.6cm 2cm;}}";
    document.head.appendChild(s);
  }

  /* ---------- 1b. Ausrichtung erfragen --------------------------------- */
  /* Die Ausrichtung steckt im CSS der Blaetter, nicht im Papier, und der
     Aufbau verteilt den Inhalt auf gemessene Seiten. Sie muss deshalb VOR
     dem Aufbau feststehen: Wer erst im Druckdialog des Browsers das Papier
     dreht, bekommt ein gedrehtes Blatt mit unveraendert verteiltem Inhalt -
     und was nicht mehr hineinpasst, schneidet "overflow: hidden" still ab.
     Also fragt das Skript selbst, auf den beiden Wegen, die ihm gehoeren:
     Druckersymbol und abgefangenes Strg+P. Beim Druck aus dem Browsermenue
     gibt es kein Vorher; dort gilt weiter der Marker der Seite.         */
  function querVorgabe() {
    var b = inhaltsBloecke();
    for (var i = 0; i < b.length; i++) {
      if (b[i].classList && b[i].classList.contains("ab-quer")) return true;
      if (b[i].querySelector && b[i].querySelector(".ab-quer")) return true;
    }
    return false;
  }

  function knopf(text, klasse) {
    var b = document.createElement("button");
    b.type = "button";
    b.className = klasse;
    b.textContent = text;
    return b;
  }

  /* Ruft weiter(true) fuer quer bzw. weiter(false) fuer hochkant auf - und
     bei Abbruch gar nichts, dann wird auch nicht gedruckt. */
  function ausrichtungFragen(weiter) {
    if (document.getElementById("ab-dialog")) return;   /* steht schon offen */
    var vorgabe = querVorgabe();
    var zurueck = document.activeElement;

    var hinter = document.createElement("div");
    hinter.id = "ab-dialog";
    hinter.className = "ab-dialog d-print-none";

    var kasten = document.createElement("div");
    kasten.className = "ab-dialog-kasten";
    kasten.setAttribute("role", "dialog");
    kasten.setAttribute("aria-modal", "true");
    kasten.setAttribute("aria-labelledby", "ab-dialog-titel");

    var titel = document.createElement("p");
    titel.className = "ab-dialog-titel";
    titel.id = "ab-dialog-titel";
    titel.textContent = "Wie soll dieses Blatt gedruckt werden?";

    var hinweis = document.createElement("p");
    hinweis.className = "ab-dialog-hinweis";
    hinweis.textContent = vorgabe
      ? "Diese Seite ist als Querformat angelegt. Die Eingabetaste bleibt dabei."
      : "Vorgeschlagen ist Hochkant. Die Eingabetaste bleibt dabei.";

    var wahl = document.createElement("div");
    wahl.className = "ab-dialog-wahl";
    var hoch = knopf("Hochkant",
      "ab-dialog-knopf" + (vorgabe ? "" : " ab-dialog-knopf-vorgabe"));
    var quer = knopf("Quer",
      "ab-dialog-knopf" + (vorgabe ? " ab-dialog-knopf-vorgabe" : ""));
    wahl.appendChild(hoch);
    wahl.appendChild(quer);

    var abbruch = knopf("Abbrechen", "ab-dialog-abbruch");

    kasten.appendChild(titel);
    kasten.appendChild(hinweis);
    kasten.appendChild(wahl);
    kasten.appendChild(abbruch);
    hinter.appendChild(kasten);
    document.body.appendChild(hinter);

    function schliessen() {
      if (hinter.parentNode) hinter.parentNode.removeChild(hinter);
      document.removeEventListener("keydown", taste, true);
      if (zurueck && zurueck.focus) zurueck.focus();
    }
    function nehmen(q) { schliessen(); weiter(q); }

    /* Tastatur: Esc bricht ab, Tab bleibt im Dialog - sonst wandert der
       Fokus auf die Seite dahinter, wo man ihn nicht sieht. Die
       Eingabetaste braucht nichts: Sie loest den Knopf aus, der den Fokus
       hat, und das ist der vorgeschlagene.                              */
    var reihe = [hoch, quer, abbruch];
    function taste(e) {
      if (e.key === "Escape") {
        e.preventDefault(); e.stopPropagation(); schliessen(); return;
      }
      if (e.key !== "Tab") return;
      e.preventDefault(); e.stopPropagation();
      var i = reihe.indexOf(document.activeElement);
      var n = i < 0 ? 0 : (e.shiftKey ? i - 1 : i + 1);
      reihe[(n + reihe.length) % reihe.length].focus();
    }
    document.addEventListener("keydown", taste, true);

    hoch.addEventListener("click", function () { nehmen(false); });
    quer.addEventListener("click", function () { nehmen(true); });
    abbruch.addEventListener("click", schliessen);
    hinter.addEventListener("click", function (e) {
      if (e.target === hinter) schliessen();
    });

    (vorgabe ? quer : hoch).focus();
  }

  function abraeumen() {
    var alt = document.getElementById("ab-print-root");
    if (alt) alt.parentNode.removeChild(alt);
    var quers = document.getElementById("ab-quer-page");
    if (quers) quers.parentNode.removeChild(quers);
    document.documentElement.style.removeProperty("--ab-bildhoehe");
    document.body.classList.remove("ab-printing");
  }

  function drucken(wahl) {
    if (!aufbauen(null, wahl)) { window.print(); return; }
    document.body.classList.add("ab-printing");
    window.print();
  }

  /* Die beiden Wege, die dem Skript gehoeren, fragen zuerst. */
  function druckenMitFrage() {
    if (!AUSRICHTUNG_FRAGEN) { drucken(); return; }
    ausrichtungFragen(function (quer) { drucken(quer); });
  }

  /* Strg+P (Cmd+P) abfangen, damit die Frage noch vor den Druckdialog passt.
     Ein Tastenereignis laesst sich aufhalten, der Druck aus dem Browsermenue
     nicht - der meldet nur beforeprint, und da steht die Vorschau schon.
     Geht das Abfangen irgendwo nicht (Fokus in einem fremden iframe, Browser
     ohne abbrechbares Ereignis), bleibt es beim bisherigen Weg: beforeprint
     baut mit der Angabe der Seite auf.                                   */
  function tastenDruckAbfangen() {
    document.addEventListener("keydown", function (e) {
      if (!AUSRICHTUNG_FRAGEN || e.defaultPrevented) return;
      if (!(e.ctrlKey || e.metaKey) || e.altKey || e.shiftKey) return;
      if ((e.key || "").toLowerCase() !== "p") return;
      e.preventDefault();
      /* Laeuft schon ein Druck, bleibt es dabei - ein zweiter Aufbau ueber
         dem ersten wuerde nur den fertigen Container wegwerfen. */
      if (document.getElementById("ab-print-root")) return;
      druckenMitFrage();
    }, true);
  }

  /* Auch der Druck aus dem Browsermenue und "Als PDF speichern" bekommen
     das Seitenlayout - und Strg+P dann, wenn das Abfangen der Taste nicht
     greift. Der Aufbau ist rein synchron (nur DOM und Layout-Messung, kein
     Nachladen) - deshalb ist er hier fertig, bevor der Browser die
     Druckvorschau rendert. Gefragt wird hier nicht: Die Vorschau steht
     schon, ein Dialog kaeme zu spaet. Es gilt die Angabe der Seite. Ist
     ueber Icon oder Taste schon aufgebaut worden, steht #ab-print-root
     bereits und es passiert nichts weiter.                           */
  window.addEventListener("beforeprint", function () {
    if (document.getElementById("ab-print-root")) return;
    if (aufbauen()) document.body.classList.add("ab-printing");
  });

  window.addEventListener("afterprint", abraeumen);

  /* ---------- 2. Druck-Icon in die Navigationsleiste ------------------- */
  function iconAnlegen() {
    var nav = document.querySelector("#usernavigation");
    /* Kein #usernavigation = reduziertes Layout (Test, Klausur, Popup).
       Dort erscheint das Icon bewusst nicht.                          */
    if (!nav || document.getElementById("ab-print-btn")) return;

    var wrap = document.createElement("div");
    wrap.className = "ab-print-nav-action d-print-none";

    var a = document.createElement("a");
    a.id = "ab-print-btn";
    a.className = "nav-link icon-no-margin";
    a.href = "#";
    a.setAttribute("role", "button");
    a.title = "Als Aufgabenblatt drucken";
    a.setAttribute("aria-label", "Als Aufgabenblatt drucken");

    var i = document.createElement("i");
    i.className = "icon fa fa-print fa-fw navicon";
    i.setAttribute("aria-hidden", "true");

    a.appendChild(i);
    a.addEventListener("click", function (e) {
      e.preventDefault();
      druckenMitFrage();
    });
    wrap.appendChild(a);
    nav.insertBefore(wrap, nav.firstChild);
  }

  /* ---------- 3. "Buch drucken" / "Kapitel drucken" der Aktivitaet Buch --- */
  /* Das Buch-Modul bringt ein eigenes Druckwerkzeug mit: Es gibt die Kapitel
     auf einer Seite mit dem Layout "embedded" aus. Fuer dieses Layout gibt
     Moodle das "Zusaetzliche HTML" grundsaetzlich nicht aus - dort laeuft
     dieses Skript also nie, und das Theme-CSS allein kann keine Seiten
     zaehlen. Deshalb wird der Klick auf den Menuepunkt hier abgefangen: Die
     Druckseite wird im Hintergrund vom selben Moodle-Server geholt, ihre
     Kapitel gehen durch denselben Seitenaufbau wie jede andere Seite, und
     gedruckt wird im aktuellen Tab. Schlaegt das fehl, oeffnet sich Moodles
     Druckseite wie gewohnt.                                              */
  var BUCHDRUCK_URL = "/mod/book/tool/print/index.php";

  /* Die geholten Bilder sind noch nicht geladen; ohne Masse hielte der
     Seitenaufbau sie fuer 0 Pixel hoch. Also erst abwarten - mit Zeitlimit,
     damit ein haengendes Bild den Druck nicht blockiert.                 */
  function bilderAbwarten(container, maxMs) {
    var offen = Array.prototype.filter.call(container.querySelectorAll("img"),
                  function (im) { return !im.complete; });
    return new Promise(function (fertig) {
      if (!offen.length) { fertig(); return; }
      var rest = offen.length;
      var uhr = setTimeout(fertig, maxMs);
      function eins() { if (--rest === 0) { clearTimeout(uhr); fertig(); } }
      offen.forEach(function (im) {
        im.addEventListener("load", eins);
        im.addEventListener("error", eins);
      });
    });
  }

  function buchDrucken(href, wahl) {
    var lager = null;
    fetch(href, { credentials: "same-origin" })
      .then(function (antwort) {
        if (!antwort.ok) throw new Error("HTTP " + antwort.status);
        return antwort.text();
      })
      .then(function (html) {
        var doc = new DOMParser().parseFromString(html, "text/html");
        var kapitel = doc.querySelectorAll(".book_chapter");
        if (!kapitel.length) throw new Error("keine Kapitel gefunden");
        /* Zum Laden der Bilder muessen die Knoten im Dokument haengen -
           unsichtbar reicht. Gesaeubert wird noch im geparsten Dokument:
           Das laedt nichts nach. Erst der Import ins echte Dokument
           stoesst Anfragen an - und da soll kein Video mehr drinstehen,
           das gleich darauf durch den Hinweis ersetzt wuerde.          */
        lager = document.createElement("div");
        lager.style.display = "none";
        Array.prototype.forEach.call(kapitel, function (k) {
          lager.appendChild(document.importNode(saeubern(k), true));
        });
        document.body.appendChild(lager);
        return bilderAbwarten(lager, 8000);
      })
      .then(function () {
        var bloecke = [];
        Array.prototype.forEach.call(lager.children, function (k, i) {
          var erstes = k.firstElementChild;
          if (!erstes) return;
          /* Der Kapiteltitel traegt Bootstrap-Klassen (zentriert, grosser
             Abstand); ohne sie ist er eine Ueberschrift wie jede andere. */
          if (/^H[1-6]$/.test(erstes.tagName)) erstes.removeAttribute("class");
          /* Jedes weitere Kapitel beginnt auf einem neuen Blatt. */
          if (i > 0) erstes.setAttribute("data-ab-neue-seite", "1");
          Array.prototype.push.apply(bloecke, Array.prototype.slice.call(k.children));
        });
        var ok = aufbauen(bloecke, wahl);
        document.body.removeChild(lager);
        lager = null;
        if (!ok) throw new Error("Seitenaufbau fehlgeschlagen");
        document.body.classList.add("ab-printing");
        window.print();
      })
      .catch(function () {
        if (lager && lager.parentNode) lager.parentNode.removeChild(lager);
        /* Rueckfall: Moodles eigene Druckseite. Kein window.open - das
           wuerde nach der Wartezeit vom Popup-Blocker geschluckt.       */
        location.assign(href);
      });
  }

  function buchDruckAbfangen() {
    document.addEventListener("click", function (e) {
      var a = e.target && e.target.closest ? e.target.closest("a[href]") : null;
      if (!a || (a.getAttribute("href") || "").indexOf(BUCHDRUCK_URL) === -1) return;
      /* Moodle haengt an diesen Link einen eigenen Popup-Oeffner; der darf
         nicht mehr zum Zug kommen. Das Menue schliesst sich dadurch nicht
         von selbst - ein Klick auf den Seitenhintergrund erledigt das.  */
      e.preventDefault();
      e.stopPropagation();
      document.body.click();
      /* Die Vorgabe kommt vom gerade angezeigten Kapitel; die geholten
         Kapitel kennt das Skript hier noch nicht. */
      var adresse = a.href;
      if (AUSRICHTUNG_FRAGEN) {
        ausrichtungFragen(function (quer) { buchDrucken(adresse, quer); });
      } else {
        buchDrucken(adresse);
      }
    }, true);
  }

  function start() {
    if (/\/admin\//.test(location.pathname)) return;  /* Admin aussen vor */
    buchDruckAbfangen();
    if (!inhaltsKern()) return;                       /* keine Inhaltsseite */
    iconAnlegen();
    tastenDruckAbfangen();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();

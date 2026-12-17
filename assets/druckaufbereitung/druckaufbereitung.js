(function () {
"use strict";
var AB_VERSION = 1;
var SCHULE = "__SCHULE__";
var THEMA_MIT_ABSCHNITT = __THEMA_MIT_ABSCHNITT__;
var AUSRICHTUNG_FRAGEN = __AUSRICHTUNG_FRAGEN__;
var CM = 96 / 2.54;
var PUFFER = 0.2 * CM;
function heute() {
var d = new Date();
return ("0" + d.getDate()).slice(-2) + "." +
("0" + (d.getMonth() + 1)).slice(-2) + "." +
d.getFullYear();
}
function verdichten(s) { return s.toLowerCase().replace(/[^0-9a-z]/g, ""); }
function thema(kurs, abschnitt) {
if (!abschnitt) return kurs;
if (!kurs) return abschnitt;
if (!THEMA_MIT_ABSCHNITT) return kurs;
var k = verdichten(kurs), a = verdichten(abschnitt);
if (k.indexOf(a) > -1 || a.indexOf(k) > -1) {
return kurs.length >= abschnitt.length ? kurs : abschnitt;
}
return kurs + " \u2013 " + abschnitt;
}
function kopfdaten() {
var crumbs = document.querySelectorAll("#page-header .breadcrumb-item");
var kurs = "", abschnitt = "";
Array.prototype.forEach.call(crumbs, function (li) {
var a = li.querySelector("a");
var h = a ? (a.getAttribute("href") || "") : "";
if (h.indexOf("/course/view.php") > -1) kurs = li.textContent.trim();
if (h.indexOf("/course/section.php") > -1) abschnitt = li.textContent.trim();
});
if (!kurs && crumbs.length > 1) kurs = crumbs[1].textContent.trim();
var h1 = document.querySelector("#page-header h1");
return {
thema: thema(kurs, abschnitt),
titel: h1 ? h1.textContent.trim() : document.title
};
}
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
function inhaltsBloecke() {
var kerne = inhaltsKerne();
if (!kerne.length) {
var m = document.querySelector("#region-main");
return m ? Array.prototype.slice.call(m.children) : [];
}
var bloecke = [];
for (var i = 0; i < kerne.length; i++) {
var titel = ueberschriftZu(kerne[i]);
for (var j = 0; titel && j < i; j++) {
if (kerne[j].contains(titel)) titel = null;
}
if (titel && bloecke.indexOf(titel) === -1) bloecke.push(titel);
bloecke = bloecke.concat(Array.prototype.slice.call(kerne[i].children));
}
return bloecke;
}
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
var SICHTBAR_OHNE_TEXT = "img, table, hr, input, textarea, svg, .ab-loesungsplatz, .ab-loesungsplatz-2";
function istLeer(el) {
if (el.textContent.trim() !== "") return false;
if (el.matches && el.matches(SICHTBAR_OHNE_TEXT)) return false;
return el.querySelectorAll(SICHTBAR_OHNE_TEXT).length === 0;
}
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
f.querySelector(".ab-f-left").textContent = SCHULE;
f.querySelector(".ab-f-right").textContent = heute();
p.appendChild(h); p.appendChild(b); p.appendChild(f);
return p;
}
function aufbauen(vorgabe, wahl) {
abraeumen();
var bloecke = vorgabe || inhaltsBloecke();
if (!bloecke.length) return false;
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
root.style.cssText =
"display:block; position:absolute; left:-10000px; top:0; width:" +
(quer ? "25.6cm" : "17cm") + ";";
if (quer) {
root.classList.add("ab-quer");
querSeiteSetzen();
}
document.body.appendChild(root);
var seite, koerper, frei;
var pfad = [];
var listenNr = 0;
var frisch = true;
var MAX_SEITEN = 200;
var zuViele = false;
function freieHoehe(s) {
var k = s.querySelector(".ab-page-body");
var f = s.querySelector(".ab-page-foot");
return s.offsetHeight - k.offsetTop - f.offsetHeight - PUFFER;
}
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
if (alt.abThead) {
h.abThead = alt.abThead;
h.appendChild(alt.abThead.cloneNode(true));
}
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
function inhaltGelandet(el) {
frisch = false;
if (istUeberschrift(el)) return;
for (var i = 0; i < pfad.length; i++) pfad[i].abInhalt = true;
}
function zerlegbar(el) {
if (!el.children.length) return false;
return !/^(TR|TD|TH|P|H[1-6]|PRE|BLOCKQUOTE|FIGURE|DL|DT|DD|SVG)$/
.test((el.tagName || "").toUpperCase());
}
function ziel() { return pfad.length ? pfad[pfad.length - 1] : koerper; }
function zuHoch() { return koerper.offsetHeight > frei; }
function bilderEinpassen(el) {
var BILD = "img, svg";
var bilder = (el.matches && el.matches(BILD)) ? [el]
: Array.prototype.slice.call(el.querySelectorAll(BILD));
if (!bilder.length) return;
for (var runde = 0; runde < 5 && zuHoch(); runde++) {
var zuviel = koerper.offsetHeight - frei;
var summe = 0, i;
for (i = 0; i < bilder.length; i++) summe += bilder[i].offsetHeight;
if (summe <= zuviel) return;
var faktor = (summe - zuviel) / summe;
for (i = 0; i < bilder.length; i++) {
bilder[i].style.maxHeight =
Math.floor(bilder[i].offsetHeight * faktor) + "px";
bilder[i].style.width = "auto";
}
}
}
function istUeberschrift(el) {
if (/^H[1-6]$/.test(el.tagName)) return true;
var h = el.querySelector("h1,h2,h3,h4,h5,h6");
if (!h) return false;
if (el.querySelector("p,ul,ol,table,img,pre,blockquote,figure,dl,hr,input")) return false;
return el.offsetHeight <= Math.max(3 * h.offsetHeight, 2.5 * CM);
}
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
function textKnoten(el) {
var liste = [];
var lauf = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null, false);
var n;
while ((n = lauf.nextNode())) { if (n.length) liste.push(n); }
return liste;
}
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
function zeilenZahl(el, grenze) {
var kanten = zeilenKanten(el), m = 0;
while (m < kanten.length && kanten[m].unten <= grenze) m++;
return { passend: m, gesamt: kanten.length };
}
function leerText(el) {
return (el.textContent || "").replace(/\s+/g, "") === "";
}
function grenzeFuer(el, grenze) {
var stil = window.getComputedStyle ? window.getComputedStyle(el) : null;
if (!stil) return grenze;
return grenze - ((parseFloat(stil.paddingBottom) || 0) +
(parseFloat(stil.borderBottomWidth) || 0) +
(parseFloat(stil.marginBottom) || 0));
}
function fortsetzungMerken(el, rest) {
rest.removeAttribute("id");
rest.className =
((rest.getAttribute("class") || "") + " ab-fortsetzung").trim();
el.setAttribute("data-ab-angebrochen", "1");
}
function zeilenSchnitt(el, grenze, mindestens) {
var knoten = textKnoten(el);
if (!knoten.length) return null;
var gesamt = 0, i;
for (i = 0; i < knoten.length; i++) gesamt += knoten[i].length;
if (gesamt < 2) return null;
grenze = grenzeFuer(el, grenze);
var z = zeilenZahl(el, grenze);
if (z.passend < mindestens || z.gesamt - z.passend < mindestens) return null;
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
var TEXT_BLOCK = /^(P|LI|PRE|DT|DD|BLOCKQUOTE|FIGCAPTION|CAPTION|TD|TH)$/;
var KEIN_TEXT = "p, ul, ol, table, img, svg, pre, blockquote, figure," +
" hr, input, textarea, div, h1, h2, h3, h4, h5, h6";
function textBlock(el) {
if (!TEXT_BLOCK.test((el.tagName || "").toUpperCase())) return false;
if (istUeberschrift(el)) return false;
return !el.querySelector(KEIN_TEXT);
}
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
tabelle.style.tableLayout = "fixed";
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
p.art = "text";
bleibt = true;
wandert = true;
} else if (z.gesamt && z.passend === 0) {
p.art = "alles";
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
neu = pl.zelle.cloneNode(false);
neu.removeAttribute("id");
}
zweite.appendChild(neu);
}
fortsetzungMerken(tr, zweite);
return zweite;
}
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
function umbrechen(el) {
var kante = koerper.getBoundingClientRect().top + frei;
if ((el.tagName || "").toUpperCase() === "TR") return zeileTrennen(el, kante);
if (textBlock(el)) return zeilenSchnitt(el, kante, 2);
return null;
}
function einfuegen(el) {
if (zuViele) return;
ziel().appendChild(el);
if (!zuHoch()) { inhaltGelandet(el); return; }
var rest = umbrechen(el);
if (rest) {
inhaltGelandet(el);
for (var v = 0; v < 3 && zuHoch(); v++) {
var mehr = umbrechen(el);
if (!mehr) break;
zusammenlegen(mehr, rest);
}
einfuegen(rest);
return;
}
var eigen = el.offsetHeight;
var teilbar = zerlegbar(el) && !istUeberschrift(el);
ziel().removeChild(el);
var restplatz = frei - koerper.offsetHeight;
var lohntZerlegen = teilbar && restplatz > frei * 0.25;
if (!frisch && !lohntZerlegen && (eigen <= frei || !teilbar)) {
var mitnehmen = ueberschriftenAbloesen();
neueSeite();
if (zuViele) return;
for (var m = 0; m < mitnehmen.length; m++) {
ziel().appendChild(mitnehmen[m]);
}
ziel().appendChild(el);
if (!zuHoch()) { inhaltGelandet(el); return; }
rest = umbrechen(el);
if (rest) { inhaltGelandet(el); einfuegen(rest); return; }
ziel().removeChild(el);
}
frisch = false;
if (teilbar) {
var huelle = el.cloneNode(false);
hoeheAufgeben(huelle);
huelle.abVoran = ueberschriftenVor(ziel());
if (huelle.tagName === "OL") {
huelle.setAttribute("data-ab-liste", ++listenNr);
}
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
} else {
ziel().appendChild(el);
inhaltGelandet(el);
if (zuHoch()) bilderEinpassen(el);
if (zuHoch() && hoeheAufgeben(el)) {
var danach = umbrechen(el);
if (danach) einfuegen(danach);
}
}
}
neueSeite();
if (frei <= 0) { root.parentNode.removeChild(root); return false; }
document.documentElement.style.setProperty(
"--ab-bildhoehe", Math.floor(frei) + "px");
for (var n = 0; n < bloecke.length; n++) {
var block = saeubern(bloecke[n].cloneNode(true));
if (istLeer(block)) continue;
if (block.hasAttribute("data-ab-neue-seite") && !frisch) {
neueSeite();
if (zuViele) break;
}
einfuegen(block);
}
var leereTabellen = root.querySelectorAll(".ab-page-body table");
for (var t = leereTabellen.length - 1; t >= 0; t--) {
if (!leereTabellen[t].querySelector("td") &&
leereTabellen[t].parentNode) {
leereTabellen[t].parentNode.removeChild(leereTabellen[t]);
}
}
var alleSeiten = root.querySelectorAll(".ab-page");
for (var p = alleSeiten.length - 1; p > 0; p--) {
var kp = alleSeiten[p].querySelector(".ab-page-body");
if (kp && istLeer(kp)) {
alleSeiten[p].parentNode.removeChild(alleSeiten[p]);
}
}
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
var seiten = root.querySelectorAll(".ab-page");
Array.prototype.forEach.call(seiten, function (p, i) {
p.querySelector(".ab-f-center").textContent =
"Seite " + (i + 1) + "/" + seiten.length;
});
root.style.cssText = "";
return true;
}
function querSeiteSetzen() {
if (document.getElementById("ab-quer-page")) return;
var s = document.createElement("style");
s.id = "ab-quer-page";
s.textContent =
"@media print{@page{size:A4 landscape;margin:1.4cm 2cm 2.6cm 2cm;}}";
document.head.appendChild(s);
}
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
function ausrichtungFragen(weiter) {
if (document.getElementById("ab-dialog")) return;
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
function druckenMitFrage() {
if (!AUSRICHTUNG_FRAGEN) { drucken(); return; }
ausrichtungFragen(function (quer) { drucken(quer); });
}
function tastenDruckAbfangen() {
document.addEventListener("keydown", function (e) {
if (!AUSRICHTUNG_FRAGEN || e.defaultPrevented) return;
if (!(e.ctrlKey || e.metaKey) || e.altKey || e.shiftKey) return;
if ((e.key || "").toLowerCase() !== "p") return;
e.preventDefault();
if (document.getElementById("ab-print-root")) return;
druckenMitFrage();
}, true);
}
window.addEventListener("beforeprint", function () {
if (document.getElementById("ab-print-root")) return;
if (aufbauen()) document.body.classList.add("ab-printing");
});
window.addEventListener("afterprint", abraeumen);
function iconAnlegen() {
var nav = document.querySelector("#usernavigation");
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
var BUCHDRUCK_URL = "/mod/book/tool/print/index.php";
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
if (/^H[1-6]$/.test(erstes.tagName)) erstes.removeAttribute("class");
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
location.assign(href);
});
}
function buchDruckAbfangen() {
document.addEventListener("click", function (e) {
var a = e.target && e.target.closest ? e.target.closest("a[href]") : null;
if (!a || (a.getAttribute("href") || "").indexOf(BUCHDRUCK_URL) === -1) return;
e.preventDefault();
e.stopPropagation();
document.body.click();
var adresse = a.href;
if (AUSRICHTUNG_FRAGEN) {
ausrichtungFragen(function (quer) { buchDrucken(adresse, quer); });
} else {
buchDrucken(adresse);
}
}, true);
}
function start() {
if (/\/admin\//.test(location.pathname)) return;
buchDruckAbfangen();
if (!inhaltsKern()) return;
iconAnlegen();
tastenDruckAbfangen();
}
if (document.readyState === "loading") {
document.addEventListener("DOMContentLoaded", start);
} else {
start();
}
})();

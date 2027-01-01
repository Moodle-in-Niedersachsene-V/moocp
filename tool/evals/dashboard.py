#!/usr/bin/env python3
"""Baut aus den Messreihen eine einzelne `dashboard.html` im Ergebnisordner.

    python dashboard.py --ergebnisse <ordner>

Optional daneben: `schritte.json` mit
{"ausgangsreihe": "ausgang", "aktuelle_reihe": "...",
 "schritte": [{"titel": "...", "was": "...", "gebracht": "...", "pr": "https://…",
               "reihe": "...", "status": "übernommen"}],
 "laeuft": [], "als_naechstes": [], "wartet_auf_entscheidung": []}
Ohne diese Angaben gilt die älteste Reihe als Ausgangsstand, die jüngste als jetzt.
"""
import argparse
from html import escape
from pathlib import Path
import statistics
import sys

import bewerten
from gemeinsam import read_json, results_folder, write_text

STYLE = """
body{font:16px/1.5 system-ui,sans-serif;max-width:60rem;margin:2rem auto;padding:0 1rem;color:#1b1b1b;background:#fff}
table{border-collapse:collapse;width:100%;margin:.5rem 0}th,td{border:1px solid #bbb;padding:.3rem .6rem;text-align:left}
h2{margin-top:2rem}.big{display:inline-block;margin:0 2rem 1rem 0}.big b{display:block;font-size:1.8rem}
@media (prefers-color-scheme:dark){body{color:#eee;background:#161616}a{color:#8cc4ff}}
"""


def load_series(folder):
    series = {}
    for info in folder.glob("*/reihe.json"):
        meta = read_json(info)
        results = bewerten.results_of(info.parent)
        series[info.parent.name] = {**meta, "ergebnisse": results, "urteile": bewerten.majority(results)}
    return dict(sorted(series.items(), key=lambda item: item[1]["begonnen"]))


def change(before, now):
    if not before:
        return "–"
    return f"{(now - before) / before * 100:+.1f} %".replace(".", ",")


def hit_rate(series, keys):
    """(passed, measured) over the named (case, model) pairs."""
    verdicts = [series["urteile"][k]["ergebnis"] for k in keys]
    return verdicts.count(bewerten.PASSED), len(verdicts)


def comparable(before, now):
    """The (case, model) pairs measured in both series."""
    return [k for k in now["urteile"] if k in before["urteile"]
            and all(s["urteile"][k]["ergebnis"] != bewerten.UNMEASURED for s in (before, now))]


def rate_text(passed, total):
    return f"{passed} von {total} ({round(passed / total * 100)} %)" if total else "–"


def mean_tokens(series, keys):
    return round(statistics.mean(series["urteile"][k]["tokens"] for k in keys)) if keys else 0


def table(head, rows):
    cells = "".join(f"<th>{escape(h)}</th>" for h in head)
    body = "".join("<tr>" + "".join(f"<td>{c}</td>" for c in row) + "</tr>" for row in rows)
    return f"<table><tr>{cells}</tr>{body}</table>"


def render(series, steps):
    names = list(series)
    first = series.get(steps.get("ausgangsreihe"), series[names[0]])
    now = series.get(steps.get("aktuelle_reihe"), series[names[-1]])
    keys = comparable(first, now)
    old, new = first["groessen"]["summe"], now["groessen"]["summe"]
    headline = [
        ("Anleitungen (Skills)", change(old["skill_md"] + old["referenzen"], new["skill_md"] + new["referenzen"])),
        ("Werkzeugbeschreibungen", change(old["werkzeugliste"], new["werkzeugliste"])),
        ("Gelesene Tokens je Auftrag", change(mean_tokens(first, keys), mean_tokens(now, keys))),
    ]
    parts = [f"<h1>moocp schlanker machen: Stand</h1><p>Vergleich „{escape(now['reihe'])}“ mit dem "
             f"Ausgangsstand „{escape(first['reihe'])}“. Minus heißt: weniger zu lesen. Die Tokens je Auftrag "
             f"sind aus der Zeichenzahl geschätzt und zählen nur, was in beiden Ständen gemessen wurde "
             f"({len(keys)} Fall-Modell-Paare).</p>"]
    parts += [f"<span class='big'>{escape(label)}<b>{value}</b></span>" for label, value in headline]
    rows = []
    for model in sorted({m for _, m in keys}):
        for group, label in (("arbeit", "Arbeitsfälle"), ("reserve", "Reserve (nie zum Optimieren benutzt)")):
            some = [k for k in keys if k[1] == model and now["urteile"][k]["gruppe"] == group]
            if some:
                rows.append([escape(model), label, rate_text(*hit_rate(first, some)),
                             rate_text(*hit_rate(now, some))])
    parts.append("<h2>Wie oft die KI es richtig macht</h2>" + table(["Modell", "Fälle", "vorher", "jetzt"], rows))

    points = [s["reihe"] for s in steps.get("schritte", []) if s.get("reihe") in series]
    points = list(dict.fromkeys([first["reihe"], *points, now["reihe"]])) if points else names
    history = []
    for name in points:
        one = series[name]
        measured = [k for k, v in one["urteile"].items() if v["ergebnis"] != bewerten.UNMEASURED]
        passed, total = hit_rate(one, measured)
        share = passed / total * 100 if total else 0
        history.append([escape(name), escape(one["begonnen"][:10]),
                        f"<svg width='120' height='12' role='img' aria-label='{share:.0f} %'>"
                        f"<rect width='120' height='12' fill='#8884'/><rect width='{share * 1.2:.0f}' "
                        f"height='12' fill='#2a7ade'/></svg> {rate_text(passed, total)}",
                        str(mean_tokens(one, measured)), str(one["groessen"]["summe"]["werkzeugliste"])])
    parts.append("<h2>Verlauf</h2>" + table(
        ["Schritt", "Datum", "richtig", "Tokens je Auftrag", "Zeichen der Werkzeugliste"], history))

    done = []
    for step in steps.get("schritte", []):
        link = step.get("pr", "")
        link = f"<a href='{escape(link)}'>Pull Request</a>" if link.startswith("https://") else escape(link)
        done.append([escape(step.get(k, "")) for k in ("titel", "was", "gebracht", "status")] + [link])
    parts.append("<h2>Schritte, auch verworfene</h2>" + (table(
        ["Schritt", "Was geändert", "Was es gebracht hat", "Stand", "Link"], done) if done else "<p>Noch keine.</p>"))
    for key, title in (("laeuft", "Läuft gerade"), ("als_naechstes", "Als Nächstes"),
                       ("wartet_auf_entscheidung", "Wartet auf deine Entscheidung")):
        items = "".join(f"<li>{escape(i)}</li>" for i in steps.get(key, [])) or "<li>nichts</li>"
        parts.append(f"<h2>{title}</h2><ul>{items}</ul>")
    return ("<!DOCTYPE html>\n<html lang='de'><head><meta charset='utf-8'>"
            "<meta name='viewport' content='width=device-width'><title>moocp: Stand der Optimierung</title>"
            f"<style>{STYLE}</style></head><body>{''.join(parts)}</body></html>\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ergebnisse", help="Ergebnisordner (oder MOOCP_EVAL_ERGEBNISSE)")
    folder = results_folder(parser.parse_args().ergebnisse)
    series = load_series(folder)
    if not series:
        sys.exit(f"Abbruch: keine Messreihe in {folder}.")
    steps_file = folder / "schritte.json"
    steps = read_json(steps_file) if steps_file.exists() else {}
    write_text(folder / "dashboard.html", render(series, steps))
    print(folder / "dashboard.html")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Misst ohne Modell, was Skills und Werkzeugliste an Zeichen mitbringen.

    python groessen.py [--skills <ordner>] [--werkzeuge <liste>] [--json]

Das ist der Wert für KI-Werkzeuge, die alles auf einmal laden. Ohne `--skills`
werden die Skills in einem Temp-Ordner frisch gebaut.
"""
import argparse
import json
from pathlib import Path
import sys
import tempfile

from gemeinsam import GOLDEN, build_skills, load_tools


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def parameter_descriptions(schema):
    """Every `description` inside a schema, with the parameter it belongs to."""
    for name, part in (schema.get("properties") or {}).items():
        if part.get("description"):
            yield name, part["description"]
        yield from parameter_descriptions(part)
        yield from parameter_descriptions(part.get("items") or {})


def measure(tools, skills):
    per_skill = {}
    for folder in sorted(p for p in Path(skills).iterdir() if p.is_dir()):
        references = {f.relative_to(folder).as_posix(): len(f.read_text(encoding="utf-8"))
                      for f in sorted(folder.rglob("*.md")) if f.name != "SKILL.md"}
        per_skill[folder.name] = {"skill_md": len((folder / "SKILL.md").read_text(encoding="utf-8")),
                                  "referenzen": sum(references.values()), "dateien": references}
    per_tool = {t["name"]: {"beschreibung": len(t.get("description", "")),
                            "schema": len(compact(t.get("inputSchema", {})))} for t in tools}
    texts = {}
    for tool in tools:
        for name, text in parameter_descriptions(tool.get("inputSchema", {})):
            texts.setdefault(text, []).append(f"{tool['name']}.{name}")
    repeated = sorted(({"text": text, "anzahl": len(places), "ueberzaehlig": len(text) * (len(places) - 1),
                        "stellen": places} for text, places in texts.items() if len(places) > 1),
                      key=lambda r: -r["ueberzaehlig"])
    return {
        "summe": {
            "skill_md": sum(s["skill_md"] for s in per_skill.values()),
            "referenzen": sum(s["referenzen"] for s in per_skill.values()),
            "werkzeuge": len(tools),
            "werkzeugliste": len(compact(tools)),
            "beschreibungen": sum(t["beschreibung"] for t in per_tool.values()),
            "schemata": sum(t["schema"] for t in per_tool.values()),
            "wiederholt": sum(r["ueberzaehlig"] for r in repeated),
        },
        "skills": per_skill,
        "werkzeuge": per_tool,
        "wiederholungen": repeated,
    }


def table(sizes):
    total = sizes["summe"]
    lines = [f"{'Skill':<32}{'SKILL.md':>10}{'Referenzen':>12}"]
    lines += [f"{name:<32}{s['skill_md']:>10}{s['referenzen']:>12}" for name, s in sizes["skills"].items()]
    lines += ["", f"Werkzeugliste: {total['werkzeuge']} Werkzeuge, {total['werkzeugliste']} Zeichen "
              f"(Beschreibungen {total['beschreibungen']}, Schemata {total['schemata']})",
              f"Wortgleich wiederholte Parameterbeschreibungen: {total['wiederholt']} Zeichen überzählig",
              "", "Größte Werkzeuge (Beschreibung + Schema):"]
    largest = sorted(sizes["werkzeuge"].items(), key=lambda t: -(t[1]["beschreibung"] + t[1]["schema"]))
    lines += [f"  {name:<40}{t['beschreibung'] + t['schema']:>8}" for name, t in largest[:10]]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--skills", help="Ordner mit gebauten Skills (<name>/SKILL.md)")
    parser.add_argument("--werkzeuge", default=GOLDEN)
    parser.add_argument("--json", action="store_true", help="alles als JSON statt der Tabelle")
    args = parser.parse_args()
    tools = load_tools(args.werkzeuge)
    with tempfile.TemporaryDirectory(prefix="moocp-groessen-") as temp:
        skills = args.skills
        if not skills:
            skills = Path(temp) / "skills"
            build_skills(skills)
        sizes = measure(tools, skills)
    print(json.dumps(sizes, ensure_ascii=False, indent=1) if args.json else table(sizes))


if __name__ == "__main__":
    main()

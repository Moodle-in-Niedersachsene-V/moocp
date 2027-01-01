"""Was mehrere Skripte der Messläufe teilen: Pfade, Dateien, Werkzeugliste."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
GOLDEN = REPO / "test" / "daten" / "werkzeugliste.json"
RESULTS_VARIABLE = "MOOCP_EVAL_ERGEBNISSE"

# German messages on every console, also the Windows one with its code page.
for stream in (sys.stdout, sys.stderr):
    if hasattr(stream, "reconfigure"):
        stream.reconfigure(encoding="utf-8")


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_text(path, text):
    Path(path).write_text(text, encoding="utf-8", newline="\n")


def write_json(path, value):
    write_text(path, json.dumps(value, ensure_ascii=False, indent=1) + "\n")


def read_lines(path):
    """The JSON objects of a file with one object per line."""
    text = Path(path).read_text(encoding="utf-8")
    return [json.loads(line) for line in text.splitlines() if line.strip()]


def load_tools(path):
    """Tool definitions from a plain list, `{"tools": [...]}` or the golden file."""
    data = read_json(path)
    while isinstance(data, dict):
        data = data["tools"]
    return data


def outside_checkout(path, what):
    """The resolved folder; stops if it lies in a git checkout (the repo is public)."""
    resolved = Path(path).expanduser().resolve()
    for folder in (resolved, *resolved.parents):
        if (folder / ".git").exists():
            sys.exit(f"Abbruch: {what} ({resolved}) liegt in einem Git-Checkout ({folder}). "
                     "Einen Ordner außerhalb wählen.")
    return resolved


def results_folder(argument):
    path = argument or os.environ.get(RESULTS_VARIABLE)
    if not path:
        sys.exit(f"Abbruch: Ergebnisordner fehlt (--ergebnisse oder {RESULTS_VARIABLE}).")
    return outside_checkout(path, "Der Ergebnisordner")


def build_skills(target):
    """Builds the skills in a temporary copy and unpacks them to `target/<name>/`.

    `build.py` writes into its sources, so it never runs in the checkout.
    """
    with tempfile.TemporaryDirectory(prefix="moocp-skills-") as temp:
        copy = Path(temp) / "skills"
        shutil.copytree(REPO / "skills", copy,
                        ignore=shutil.ignore_patterns("dist", "__pycache__"))
        built = subprocess.run([sys.executable, str(copy / "build.py")], capture_output=True,
                               text=True, encoding="utf-8", errors="replace",
                               env={**os.environ, "PYTHONIOENCODING": "utf-8"})
        if built.returncode != 0:
            sys.exit(f"Abbruch: Skills bauen ist fehlgeschlagen.\n{built.stdout}\n{built.stderr}")
        partial = Path(f"{target}.partial")
        shutil.rmtree(partial, ignore_errors=True)
        for package in sorted((copy / "dist").glob("*.skill")):
            shutil.unpack_archive(str(package), str(partial), "zip")
        shutil.rmtree(target, ignore_errors=True)
        partial.rename(target)

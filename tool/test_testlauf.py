"""Tests für die projektbezogenen Einträge der zweiten Instanz: tool/testlauf.py
und, mit einer nachgebauten App, tool/linux_start.sh und tool/linux_ende.sh.

Alles läuft in einem eigenen HOME. Die nachgebaute App ist ein kleines
C-Programm namens „moocp“, damit die Prozessprüfung der Skripte dieselben
Angaben sieht wie bei der echten App."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile


TOOL = Path(__file__).parent

APP = r"""
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(void) {
  char log[4096];
  snprintf(log, sizeof log, "%s/moocp-%s/protokoll.log", getenv("XDG_CONFIG_HOME"), getenv("MOOCP_INSTANZ"));
  FILE *f = fopen(log, "a");
  if (!f) return 1;
  fputs("MCP-Server bereit [a1]\n", f);
  fclose(f);
  sleep(120);
  return 0;
}
"""


class Basis(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="testlauf-")
        self.root = Path(self.temp.name).resolve()
        self.config = self.root / "home" / ".config"
        self.normal = self.config / "moocp" / "einstellungen.json"
        self.normal.parent.mkdir(parents=True)
        self.normal.write_text(json.dumps({"profile": [
            {"kennung": "a1", "name": "Probe", "mcpName": "schule", "adresse": "https://moodle.schule.example"},
        ]}), encoding="utf-8")
        self.bundle = self.root / "bundle"
        assets = self.bundle / "data" / "flutter_assets" / "skills" / "dist"
        assets.mkdir(parents=True)
        with zipfile.ZipFile(assets / "moodle.skill", "w") as z:
            z.writestr("moodle/SKILL.md", '---\nname: moodle\ndescription: "Kurse"\n---\n\n# Moodle\n')
            z.writestr("moodle/references/a.md", "A\n")
        self.ordner = self.root / "lauf"
        self.env = {
            "PATH": os.environ["PATH"],
            "HOME": str(self.root / "home"),
            "XDG_CONFIG_HOME": str(self.config),
            "MOOCP_TESTORDNER": str(self.ordner),
        }

    def tearDown(self):
        self.temp.cleanup()

    def dateien(self):
        return sorted(str(p.relative_to(self.ordner)) for p in self.ordner.rglob("*") if p.is_file())


class TestlaufTest(Basis):
    def lauf(self, *args):
        return subprocess.run([sys.executable, str(TOOL / "testlauf.py"), *map(str, args)],
                              capture_output=True, text=True, env=self.env, check=False)

    def einrichten(self):
        instanz = self.config / "moocp-test" / "einstellungen.json"
        instanz.parent.mkdir(exist_ok=True)
        shutil.copy(self.normal, instanz)
        return self.lauf("einrichten", self.ordner, "test", self.bundle, instanz)

    def test_entries_call_the_bridge_of_the_test_build_with_the_instance(self):
        result = self.einrichten()

        self.assertEqual(result.returncode, 0, result.stderr)
        server = json.loads((self.ordner / ".mcp.json").read_text())["mcpServers"]["test-schule"]
        self.assertEqual(server["command"], str(self.bundle / "moocp-bruecke"))
        self.assertEqual(server["args"], ["--profil", "schule"])
        self.assertEqual(server["env"]["MOOCP_INSTANZ"], "test")
        codex = (self.ordner / ".codex" / "config.toml").read_text()
        self.assertIn('[mcp_servers."test-schule"]', codex)
        self.assertIn('MOOCP_INSTANZ = "test"', codex)

    def test_skills_get_the_instance_prefix_and_the_originals_are_switched_off(self):
        self.einrichten()

        for werkzeug in (".claude", ".codex"):
            skill = self.ordner / werkzeug / "skills" / "test-moodle"
            self.assertIn("name: test-moodle\n", (skill / "SKILL.md").read_text())
            self.assertEqual((skill / "references" / "a.md").read_text(), "A\n")
        claude = json.loads((self.ordner / ".claude" / "settings.local.json").read_text())
        self.assertEqual(claude["skillOverrides"], {"moodle": "off"})
        self.assertIn('name="moodle",enabled=false', (self.ordner / "codex.sh").read_text())

    def test_cleanup_removes_only_what_the_script_wrote(self):
        self.einrichten()
        (self.ordner / "notiz.md").write_text("eigene Datei")

        result = self.lauf("aufraeumen", self.ordner)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.dateien(), ["notiz.md"])
        self.assertFalse((self.ordner / ".claude").exists())

    def test_a_foreign_file_is_not_overwritten(self):
        self.ordner.mkdir()
        (self.ordner / ".mcp.json").write_text("{}")

        for result in (self.lauf("pruefen", self.ordner, "test", self.normal), self.einrichten()):
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(".mcp.json", result.stderr)
        self.assertEqual((self.ordner / ".mcp.json").read_text(), "{}")

    def test_a_linked_config_folder_is_never_followed(self):
        self.ordner.mkdir()
        fremd = self.root / "gemeinsam"
        fremd.mkdir()
        (self.ordner / ".claude").symlink_to(fremd)

        for result in (self.lauf("pruefen", self.ordner, "test", self.normal), self.einrichten()):
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(".claude", result.stderr)
        self.assertEqual(list(fremd.iterdir()), [])

    def test_an_interrupted_write_of_the_record_does_not_block_the_next_run(self):
        self.einrichten()
        (self.ordner / "moocp-testlauf.json.neu").write_text('{"bundle": "/x", "dat')

        result = self.lauf("aufraeumen", self.ordner)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.dateien(), [])

    def test_a_server_name_of_the_normal_app_aborts(self):
        daten = json.loads(self.normal.read_text())
        daten["profile"].append({"kennung": "b2", "mcpName": "test-schule"})
        self.normal.write_text(json.dumps(daten))
        self.env["MOOCP_TESTZUGANG_PROFILE"] = json.dumps(
            {"a1": {"file": "/fehlt", "address": "https://moodle.schule.example"}})

        result = self.lauf("pruefen", self.ordner, "test", self.normal)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("test-schule", result.stderr)
        self.assertFalse(self.ordner.exists())


@unittest.skipUnless(sys.platform == "linux" and shutil.which("cc"), "braucht Linux und einen C-Compiler")
class StartUndEndeTest(Basis):
    def setUp(self):
        super().setUp()
        (self.root / "app.c").write_text(APP)
        subprocess.run(["cc", "-o", str(self.bundle / "moocp"), str(self.root / "app.c")], check=True)
        for marke in ("testbetrieb", "instanzfaehig"):
            (self.bundle / marke).touch()
        # Ein eigener Name je Lauf: nie die Testinstanz einer anderen Sitzung.
        self.instanz = f"zzt{os.getpid()}"
        self.env.update(MOOCP_INSTANZ=self.instanz, MOOCP_BUNDLE=str(self.bundle),
                        MOOCP_TESTZUGANG_PROFILE=json.dumps(
                            {"a1": {"file": "/fehlt", "address": "https://moodle.schule.example"}}))

    def tearDown(self):
        self.skript("linux_ende.sh")
        super().tearDown()

    def skript(self, name):
        return subprocess.run(["bash", str(TOOL / name)], capture_output=True, text=True,
                              env=self.env, check=False, timeout=90)

    def laufende(self):
        pids = []
        for d in Path("/proc").iterdir():
            try:
                if d.name.isdigit() and os.readlink(d / "exe") == str(self.bundle / "moocp"):
                    pids.append(int(d.name))
            except OSError:
                pass
        return pids

    def test_start_sets_up_and_end_stops_and_cleans_up(self):
        start = self.skript("linux_start.sh")

        self.assertEqual(start.returncode, 0, start.stdout + start.stderr)
        self.assertIn(str(self.ordner), start.stdout)
        self.assertIn(f"{self.instanz}-schule", (self.ordner / ".mcp.json").read_text())
        self.assertEqual(len(self.laufende()), 1)

        ende = self.skript("linux_ende.sh")

        self.assertEqual(ende.returncode, 0, ende.stdout + ende.stderr)
        self.assertEqual(self.laufende(), [])
        self.assertEqual(self.dateien(), [])

    def test_the_next_start_removes_leftovers_after_a_crash(self):
        self.skript("linux_start.sh")
        os.kill(self.laufende()[0], 9)
        rest = self.ordner / ".claude" / "skills" / "rest" / "SKILL.md"
        rest.parent.mkdir(parents=True)
        rest.write_text("alt")
        merk = self.ordner / "moocp-testlauf.json"
        stand = json.loads(merk.read_text())
        stand["dateien"].append(str(rest.relative_to(self.ordner)))
        merk.write_text(json.dumps(stand))

        start = self.skript("linux_start.sh")

        self.assertEqual(start.returncode, 0, start.stdout + start.stderr)
        self.assertFalse(rest.exists())


if __name__ == "__main__":
    unittest.main()

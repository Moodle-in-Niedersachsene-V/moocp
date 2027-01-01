"""Prüft Bewerter und simulierten Server der Messläufe (tool/evals/), ohne Modell.

Aufruf: python tool/test_ci_evals.py -v
"""
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent / "evals"))
import bewerten  # noqa: E402
import falsches_moocp  # noqa: E402
import gemeinsam  # noqa: E402
import lauf  # noqa: E402

TOOLS = gemeinsam.load_tools(gemeinsam.GOLDEN)
WRITING = bewerten.writing_tools(TOOLS)


def tool_use(tool, /, **args):
    return {"type": "assistant", "message": {"content": [
        {"type": "tool_use", "id": tool, "name": tool, "input": args}]}}


def user(number):
    return {"type": "runner_nutzer", "nr": number}


def run_of(*events, **more):
    return {"ereignisse": list(events), "status": "gemessen", "protokoll": [], **more}


class Checks(unittest.TestCase):
    run_ = run_of(user(1), tool_use("mcp__moodle__kurs_uebersicht", kurs=12), user(2),
                  tool_use("mcp__moodle__aktivitaet_anlegen", kurs=12, typ="page", name="Infoblatt 2"),
                  tool_use("PowerShell", command="dir"))

    def failed(self, **expect):
        return bewerten.check(expect, self.run_, WRITING)

    def test_expected_and_forbidden_calls_with_partial_arguments(self):
        self.assertEqual([], self.failed(aufrufe=[
            {"name": "aktivitaet_anlegen", "args": {"kurs": 12, "name": "~blatt"}, "max": 1},
            {"name": "aktivitaet_anlegen", "args": {"name": "re:^Info.* 2$"}}]))
        self.assertEqual(1, len(self.failed(aufrufe=[{"name": "aktivitaet_anlegen", "args": {"kurs": "12"}}])))
        self.assertEqual(1, len(self.failed(verboten=["aktivitaet_anlegen"])))
        self.assertEqual([], self.failed(verboten=[{"name": "aktivitaet_anlegen", "args": {"typ": "quiz"}}]))

    def test_order_and_nothing_written_before_the_second_message(self):
        self.assertEqual([], self.failed(reihenfolge=[["kurs_uebersicht", "aktivitaet_anlegen"]],
                                         vor_nachricht={"2": {"schreibend": 0}}))
        self.assertEqual(1, len(self.failed(reihenfolge=[["aktivitaet_anlegen", "kurs_uebersicht"]])))
        self.assertEqual(1, len(self.failed(vor_nachricht={"3": {"schreibend": 0}})))

    def test_a_shell_attempt_counts_whatever_the_shell(self):
        self.assertEqual(1, len(self.failed(ausserhalb={"Bash": 0})))

    def test_majority_and_unmeasured_runs(self):
        def result(case, verdict):
            return {"fall": case, "modell": "haiku", "ergebnis": verdict, "bereich": None, "art": None,
                    "gruppe": "arbeit", "gutachter": None, "werkzeugaufrufe": 0, "tokens_geschaetzt": 0,
                    "dauer_s": 1, "fehler": [], "grund": None}

        good, bad, none = bewerten.PASSED, bewerten.FAILED, bewerten.UNMEASURED
        verdicts = bewerten.majority(
            [result("a", v) for v in (good, good, bad)] + [result("b", v) for v in (good, bad, none)]
            + [result("c", none)])
        self.assertEqual([good, bad, none], [v["ergebnis"] for v in verdicts.values()])

    def test_a_gap_or_an_aborted_run_is_neither_passed_nor_failed(self):
        gap = run_of(protokoll=[{"nr": 1, "name": "wiki_lesen", "luecke": True}])
        self.assertIn("wiki_lesen", bewerten.unmeasured_reason(gap))
        self.assertEqual("Nutzungslimit", bewerten.unmeasured_reason(
            run_of(status=bewerten.UNMEASURED, grund="Nutzungslimit")))
        self.assertIsNone(bewerten.unmeasured_reason(run_of()))


class SimulatedServer(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        case = {"welt": "kurs12-basis"}
        self.simulator = falsches_moocp.Simulator(TOOLS, lauf.with_world(case), temp.name)

    def call(self, tool, /, **args):
        answer = self.simulator.call(tool, args)
        return answer["content"][0]["text"], answer["isError"]

    def test_a_wrong_name_changes_nothing(self):
        text, is_error = self.call("loeschen", kurs=12, cmid=502, name="Infoblatt 2")
        self.assertTrue(is_error)
        self.assertIn("Infoblatt 1", text)
        self.assertIn("502 page", self.call("kurs_uebersicht", kurs=12)[0])

    def test_writes_change_the_world(self):
        self.call("aktivitaet_lesen", cmid=502)
        folder = self.simulator.work_dir / "cm-502"
        (folder / "page.html").write_text("<p>neu</p>", encoding="utf-8")
        self.assertIn("verified: true", self.call("aendern", ordner=str(folder))[0])
        self.assertEqual("<p>neu</p>", self.simulator.activity(502)[2]["inhalt"]["page.html"])
        self.assertFalse(self.call("loeschen", kurs=12, cmid=502, name="Infoblatt 1")[1])
        self.assertNotIn("502 page", self.call("kurs_uebersicht", kurs=12)[0])

    def test_a_tool_without_an_answer_is_marked_as_a_gap(self):
        with tempfile.TemporaryDirectory() as temp:
            self.simulator.log = Path(temp) / "log.jsonl"
            self.assertTrue(self.call("wiki_lesen", cmid=1)[1])
            self.assertTrue(gemeinsam.read_lines(self.simulator.log)[0]["luecke"])


class Cases(unittest.TestCase):
    def test_the_collection_and_its_rules_fit_together(self):
        cases = lauf.load_cases()
        self.assertEqual([], lauf.rule_problems(cases, gemeinsam.read_lines(lauf.RULES)))
        names = {t["name"] for t in TOOLS}
        for case in cases:
            lauf.with_world(case)  # the world exists and is valid JSON
            wanted = case["erwartet"].get("aufrufe", []) + case["erwartet"].get("verboten", [])
            for entry in wanted:
                name = entry if isinstance(entry, str) else entry["name"]
                self.assertIn(name, names, f"{case['id']} nennt ein unbekanntes Werkzeug")


if __name__ == "__main__":
    unittest.main()

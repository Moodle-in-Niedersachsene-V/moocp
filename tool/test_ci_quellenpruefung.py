import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ci_quellenpruefung as q  # noqa: E402


class SourcesTest(unittest.TestCase):
    def sources(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder) / 'skills' / 'muster-niedersachsen' / 'references' / 'quellen.md'
            path.parent.mkdir(parents=True)
            path.write_text(text, encoding='utf-8')
            return q.read_sources(pathlib.Path(folder))

    def test_every_source_becomes_a_checkbox(self):
        text = q.issue_text(self.sources(
            '# Quellen\n\n- [Erlass (Muster)](https://moodle.schule.example/a_(1).pdf) · Stand: 01.08.2026 · geprüft: 02.01.2027\n'))
        self.assertIn('- [ ] [Erlass (Muster)](https://moodle.schule.example/a_(1).pdf) – Stand 01.08.2026, geprüft 02.01.2027', text)

    def test_malformed_line_is_an_error(self):
        with self.assertRaises(ValueError):
            self.sources('- [Erlass](https://moodle.schule.example/a.pdf), Stand 2026\n')

    def test_repository_sources_are_readable(self):
        q.issue_text(q.read_sources(q.ROOT))


class CreateTest(unittest.TestCase):
    def run_create(self, existing):
        calls = []

        def run(*args):
            calls.append(args[1])
            return json.dumps(existing) if args[1] == 'list' else 'https://github.com/x/y/issues/1\n'

        q.create('x/y', 2027, 'Text', run)
        return calls

    def test_second_run_in_a_year_creates_nothing(self):
        self.assertEqual(self.run_create([{'title': q.title(2027), 'url': 'u'}]), ['list'])

    def test_last_years_issue_does_not_count(self):
        self.assertEqual(self.run_create([{'title': q.title(2026), 'url': 'u'}]), ['list', 'create'])


if __name__ == '__main__':
    unittest.main()

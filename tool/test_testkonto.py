"""The guards of tool/testkonto.py: python3 -m unittest tool/test_testkonto.py"""

import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import testkonto as t

BASE = "https://moodle.schule.example/schule"


class Guards(unittest.TestCase):
    def test_only_the_bound_instance_outside_the_admin_area(self):
        self.assertTrue(t.address_allowed(BASE + "/course/view.php?id=12", BASE))
        for url in (
            "https://other.schule.example/schule/course/view.php",
            "https://moodle.schule.example/schule2/course/view.php",
            "http://moodle.schule.example/schule/course/view.php",
            BASE + "/admin/search.php",
            BASE + "/course/../admin/search.php",
            BASE + "/%61dmin/search.php",
        ):
            self.assertFalse(t.address_allowed(url, BASE), url)

    def test_goto_refuses_a_sesskey(self):
        with self.assertRaises(t.Refused):
            t.target(BASE, "/course/mod.php?delete=5&sesskey=abc")

    def test_page_must_belong_to_the_course(self):
        self.assertTrue(t.in_course("path-mod course-12 context-9", 12))
        self.assertFalse(t.in_course("course-123", 12))

    def test_requests_naming_another_course(self):
        self.assertFalse(t.foreign_course(BASE + "/course/view.php?id=12", None, 12))
        self.assertTrue(t.foreign_course(BASE + "/course/view.php?id=13", None, 12))
        self.assertTrue(t.foreign_course(BASE + "/badges/index.php?courseid=13", None, 12))
        self.assertTrue(t.foreign_course(BASE + "/course/modedit.php", "course=13&name=x", 12))
        ajax = BASE + "/lib/ajax/service.php"
        self.assertTrue(t.foreign_course(ajax, '[{"methodname":"x","args":{"courseid":13}}]', 12))
        self.assertFalse(t.foreign_course(ajax, '[{"methodname":"x","args":{"courseid":12}}]', 12))

    def test_only_bound_courses(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "binding.json")
            with open(path, "w") as f:
                json.dump({"test": {"address": BASE, "file": "a.env", "courses": [12]}}, f)
            self.assertEqual(t.binding(path, "test", 12)["file"], "a.env")
            for profile, course in (("test", 13), ("other", 12)):
                with self.assertRaises(t.Refused):
                    t.binding(path, profile, course)

    def test_accounts_by_role(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "accounts.env")
            with open(path, "w") as f:
                f.write("STUDENT_USERNAME=e.mustermann\nSTUDENT_PASSWORD=a=b\n")
            self.assertEqual(t.account([path], "STUDENT"), ("e.mustermann", "a=b"))
            with self.assertRaises(t.Refused):
                t.account([path], "TEACHER")

    def test_deleting_needs_a_zz_object_on_the_page(self):
        self.assertEqual(t.check_step({"click": "a", "deletes": "ZZ Badge"}, "ZZ Badge"), "click")
        for step in ({"click": "a", "deletes": "Badge"}, {"click": "a", "deletes": "ZZ fort"}, {}):
            with self.assertRaises(t.Refused):
                t.check_step(step, "Badge ZZ Badge")


if __name__ == "__main__":
    unittest.main()

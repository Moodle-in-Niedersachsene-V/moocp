"""Tests für tool/testinstanz_einstellungen.py."""

import unittest

from testinstanz_einstellungen import bindungen_aus, ergaenzen


class ErgaenzenTest(unittest.TestCase):
    bindungen = {
        "standard": {"address": "https://moodle.schule.example", "file": "/x"},
        "k2": {"address": "https://zweite.schule.example", "file": "/y"},
    }

    def test_takes_bound_profiles_without_approval_level(self):
        normal = {"profile": [
            {"kennung": "standard", "name": "Moodle", "adresse": "https://moodle.schule.example",
             "mcpName": "moodle", "bestaetigungen": "keine"},
            {"kennung": "fremd", "name": "Echt", "adresse": "https://echt.schule.example"},
        ]}

        profile = ergaenzen(normal, {}, self.bindungen)["profile"]

        self.assertEqual([p["kennung"] for p in profile], ["standard", "k2"])
        self.assertNotIn("bestaetigungen", profile[0])
        self.assertEqual(profile[1]["adresse"], "https://zweite.schule.example")
        self.assertEqual(profile[1]["mcpName"], "test-k2")

    def test_single_binding_is_the_default_profile(self):
        umgebung = {"MOOCP_TESTZUGANG": "/x", "MOOCP_TESTZUGANG_ADRESSE": "https://moodle.schule.example"}

        self.assertEqual(list(bindungen_aus(umgebung)), ["standard"])

    def test_keeps_existing_profiles(self):
        instanz = {"profile": [{"kennung": "standard", "name": "Eigen"}], "plugins": {"a": 1}}

        neu = ergaenzen({}, instanz, self.bindungen)

        self.assertEqual(neu["profile"][0], {"kennung": "standard", "name": "Eigen"})
        self.assertEqual(neu["plugins"], {"a": 1})


if __name__ == "__main__":
    unittest.main()

"""Checks the catalogue of what Siri listens for against the app's shortcuts."""

import json
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[2] / "App"


class AppShortcutsTest(unittest.TestCase):
    def setUp(self):
        strings = json.loads((APP / "AppShortcuts.xcstrings").read_text())["strings"]
        self.sets = {key: entry["localizations"]["en"]["stringSet"] for key, entry in strings.items()}

    def test_every_phrase_reaches_the_app(self):
        # Xcode leaves entries marked "new" out of the built app without a warning.
        for key, phrases in self.sets.items():
            self.assertEqual(phrases["state"], "translated", key)

    def test_the_catalogue_has_the_phrases_in_the_code(self):
        code = (APP / "SerafinShortcuts.swift").read_text()
        code = code.replace(r"\(.applicationName)", "${applicationName}")
        code = re.sub(r"\\\(\\\.\$(\w+)\)", r"${\1}", code)
        in_code = [re.findall(r'"([^"]+)"', block) for block in re.findall(r"phrases: \[(.*?)\]", code, re.S)]
        self.assertLessEqual(len(in_code), 10, "iOS allows an app ten App Shortcuts")
        self.assertEqual({phrases[0]: phrases for phrases in in_code},
                         {key: phrases["values"] for key, phrases in self.sets.items()})


if __name__ == "__main__":
    unittest.main()

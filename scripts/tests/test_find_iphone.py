"""Run with: python3 -m unittest discover scripts/tests"""

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from find_iphone import choose, iphones  # noqa: E402


def device(name, kind="iPhone", pairing="paired", tunnel="disconnected", reality="physical"):
    return {
        "identifier": f"id-{name}",
        "hardwareProperties": {"deviceType": kind, "reality": reality},
        "deviceProperties": {"name": name},
        "connectionProperties": {"pairingState": pairing, "tunnelState": tunnel},
    }


def pick(*devices, wanted=None):
    return choose(list(iphones({"result": {"devices": list(devices)}})), wanted)[1]


class FindIPhone(unittest.TestCase):
    def test_skips_other_devices_and_unpaired_iphones(self):
        self.assertEqual(pick(device("Watch", "appleWatch"), device("Old", pairing="unpaired"), device("Mine")), "Mine")

    def test_skips_simulators(self):
        self.assertEqual(pick(device("iPhone 18 Pro", reality="simulated"), device("Mine")), "Mine")

    def test_prefers_the_one_it_can_reach(self):
        self.assertEqual(pick(device("Away", tunnel="unavailable"), device("Mine", tunnel="connected")), "Mine")

    def test_asks_when_there_are_two(self):
        with self.assertRaisesRegex(ValueError, "One, Two"):
            pick(device("One"), device("Two"))
        self.assertEqual(pick(device("One"), device("Two"), wanted="Two"), "Two")

    def test_says_what_to_do_when_there_is_none(self):
        with self.assertRaisesRegex(ValueError, "Plug it in"):
            pick()
        with self.assertRaisesRegex(ValueError, "can't reach Mine"):
            pick(device("Mine", tunnel="unavailable"))


if __name__ == "__main__":
    unittest.main()

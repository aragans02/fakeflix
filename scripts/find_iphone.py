"""Picks the iPhone to install on from `xcrun devicectl list devices --json-output`, for iphone.sh.

Prints its identifier and name. Set FAKEFLIX_IPHONE to a name if the Mac knows more than one.
"""

import json
import os
import sys


def iphones(listing):
    """Each paired iPhone as (identifier, name, tunnel state)."""
    for device in listing.get("result", {}).get("devices", []):
        hardware = device.get("hardwareProperties", {})
        connection = device.get("connectionProperties", {})
        if hardware.get("deviceType") != "iPhone" or connection.get("pairingState") != "paired":
            continue
        # Xcode 27 lists simulators too.
        if hardware.get("reality", "physical") != "physical":
            continue
        name = device.get("deviceProperties", {}).get("name", "iPhone")
        yield device["identifier"], name, connection.get("tunnelState")


def choose(found, wanted=None):
    """The one iPhone to use, or a ValueError that says what to do."""
    if wanted:
        found = [phone for phone in found if phone[1] == wanted]
    if not found:
        raise ValueError("no paired iPhone found. Plug it in, unlock it and tap Trust, then try again.")
    # "connected" is in touch with the Mac now, "disconnected" may answer, and "unavailable" is away or off.
    ready = [phone for phone in found if phone[2] == "connected"] or [
        phone for phone in found if phone[2] != "unavailable"
    ]
    if not ready:
        raise ValueError(f"can't reach {found[0][1]}. Unlock it, and plug it in or join the Mac's Wi-Fi.")
    if len(ready) > 1:
        names = ", ".join(phone[1] for phone in ready)
        raise ValueError(f"more than one iPhone: {names}. Put FAKEFLIX_IPHONE='its name' before the command.")
    return ready[0]


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as file:
        listing = json.load(file)
    try:
        identifier, name, _ = choose(list(iphones(listing)), os.environ.get("FAKEFLIX_IPHONE"))
    except ValueError as error:
        sys.exit(f"\nStopped: {error}")
    print(identifier, name)

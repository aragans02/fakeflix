"""Picks the iPhone to install on from `xcrun devicectl list devices --json-output`, for iphone.sh.

Prints its identifier and name. If the Mac knows more than one, it asks which, and remembers the answer in the file
given second. Set FAKEFLIX_IPHONE to a name to choose, or change, the remembered one.
"""

import json
import os
import pathlib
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


def plain(name):
    """A name as someone might type it: iOS writes a curly apostrophe, and keyboards a straight one."""
    return name.replace("\u2019", "'").replace("\u00a0", " ").strip().casefold()


def choose(found, wanted=None, remembered=None, ask=None):
    """The one iPhone to use, or a ValueError that says what to do.

    `wanted` is a name, `remembered` an identifier, and `ask` picks from several when nothing else settles it.
    """
    if wanted:
        named = [phone for phone in found if plain(phone[1]) == plain(wanted)]
        if not named and found:
            raise ValueError(f"no iPhone called {wanted}. This Mac knows: {', '.join(phone[1] for phone in found)}.")
        found = named
    else:
        found = [phone for phone in found if phone[0] == remembered] or found
    if not found:
        raise ValueError("no paired iPhone found. Plug it in, unlock it and tap Trust, then try again.")
    # "connected" is in touch with the Mac now, "disconnected" may answer, and "unavailable" is away or off.
    ready = [phone for phone in found if phone[2] == "connected"] or [
        phone for phone in found if phone[2] != "unavailable"
    ]
    if not ready:
        raise ValueError(f"can't reach {found[0][1]}. Unlock it, and plug it in or join the Mac's Wi-Fi.")
    if len(ready) > 1:
        if ask:
            return ask(ready)
        names = ", ".join(phone[1] for phone in ready)
        raise ValueError(f"more than one iPhone: {names}. Put FAKEFLIX_IPHONE='its name' before the command.")
    return ready[0]


def ask_in_terminal(phones):
    """Asks on stderr, because iphone.sh reads stdout."""
    print("\nWhich iPhone should Fakeflix go on? This is only asked once.", file=sys.stderr)
    for number, phone in enumerate(phones, 1):
        print(f"  {number}. {phone[1]}", file=sys.stderr)
    while True:
        print(f"Type a number from 1 to {len(phones)}, then Return: ", end="", file=sys.stderr, flush=True)
        answer = sys.stdin.readline()
        if not answer:
            raise ValueError("no iPhone chosen.")
        if answer.strip() in [str(number) for number in range(1, len(phones) + 1)]:
            return phones[int(answer) - 1]


def main(listing_file, memory_file):
    with open(listing_file, encoding="utf-8") as file:
        found = list(iphones(json.load(file)))
    memory = pathlib.Path(memory_file)
    remembered = memory.read_text(encoding="utf-8").strip() if memory.exists() else None
    wanted = os.environ.get("FAKEFLIX_IPHONE")
    asked = []

    def ask(phones):
        asked.append(True)
        return ask_in_terminal(phones)

    phone = choose(found, wanted, remembered, ask if sys.stdin.isatty() else None)
    # Only a choice someone made is worth keeping; one the connection settled may be settled differently next time.
    if wanted or asked:
        memory.write_text(phone[0] + "\n", encoding="utf-8")
    print(phone[0], phone[1])


if __name__ == "__main__":
    try:
        main(sys.argv[1], sys.argv[2])
    except ValueError as error:
        sys.exit(f"\nStopped: {error}")

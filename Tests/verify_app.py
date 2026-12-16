"""Use the pinned ZenKit 0.2.0 policy with the renamed repository until the next pin."""

import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(".build/checkouts/zen-kit").resolve()))
from Tools import verify_app

# The immutable 0.2.0 checker hardcodes the former owner and only checks the lock version.
verify_app.URL = "https://github.com/thezensuite/zen-kit.git"
pins = json.loads(Path("Package.resolved").read_text())["pins"]
if not any(pin["identity"] == "zen-kit" and pin["location"] == verify_app.URL and
           pin["state"] == {"version": "0.2.0", "revision": "7fe1902aa567b2e126f471b6fad7935f7373e26c"}
           for pin in pins):
    raise SystemExit("Check the ZenKit URL and pinned revision. Review this adapter when upgrading.")
verify_app.main()

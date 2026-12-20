#!/usr/bin/env python3
"""Compile the shipped documentation stylesheet against local Basecoat defaults."""

from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def palette():
    """Derive Docside's semantic colors from the website's CSS variables."""
    css = (ROOT / "assets/pfly.css").read_text()
    colors = dict(re.findall(r"--([a-z-]+): (#[a-fA-F0-9]{6});", css))
    roles = {
        "graphite": "background primary-foreground sidebar sidebar-primary-foreground",
        "mist": "foreground card-foreground popover-foreground sidebar-foreground",
        "charcoal": "card popover secondary muted accent sidebar-accent",
        "paper": "accent-foreground sidebar-accent-foreground",
        "silver": "muted-foreground input",
        "dark-rule": "border sidebar-border",
        "lime": "primary sidebar-primary",
        "cyan": "ring secondary-foreground sidebar-ring",
        "pink": "destructive",
    }
    return {role: colors[key] for key, names in roles.items() for role in names.split()}


if __name__ == "__main__":
    (ROOT / "assets/themes/pfly.json").write_text(json.dumps(palette(), indent=2) + "\n")
    subprocess.run(
        ["sass", "--no-source-map", str(ROOT / "_sass/docside.scss"),
         str(ROOT / "assets/docside.css")],
        check=True,
    )

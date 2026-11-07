#!/usr/bin/env python3
"""Root entry point for the dictionary builder in ios/scripts/."""
from pathlib import Path
import runpy

if __name__ == "__main__":
    runpy.run_path(str(Path(__file__).resolve().parents[1] / "ios" / "scripts" / "build_jmdict_db.py"), run_name="__main__")

#!/usr/bin/env python3
"""Drive either simulator from the repository root using the shared control protocol."""
import runpy
from pathlib import Path


if __name__ == "__main__":
    runpy.run_path(str(Path(__file__).resolve().parents[1] / "apksim/scripts/drive.py"), run_name="__main__")

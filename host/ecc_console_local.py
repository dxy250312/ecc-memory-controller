"""Run the existing serial client with the bundled local pyserial dependency."""
from pathlib import Path
import runpy
import sys

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root / "vendor"))
runpy.run_path(str(root / "ecc_console.py"), run_name="__main__")

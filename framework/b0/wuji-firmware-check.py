"""Reject firmware trees that predate the Wuji profile that knows its RAM at start. Sources only: wuji-memory-check.py --image reads what an image carries."""
import os
from pathlib import Path

platform = Path(os.environ["UNIXNU_UEFI"]) / "Platforms/Lenovo/wujiPkg"
dsc = (platform / "wuji.dsc").read_text()
memory = (platform / "Library/MemoryMapLib/MemoryMapLib.c").read_text()
if (not (platform / "Library/PlatformSecLib/PlatformSec.c").exists() or "WUJI_HIGH_RAM_SIZE" in memory
        or any(d not in dsc for d in ("-DWUJI_RAM16=1", "-DWUJI_MORE_RAM=$(WUJI_MORE_RAM)", "-DWUJI_RAM_TRY=$(WUJI_RAM_TRY)", "PcdPlatformBootTimeOut|1"))):
    raise SystemExit("Wuji requires matching uefi-wuji that reads the RAM off the device tree, with WUJI_RAM16, WUJI_MORE_RAM, WUJI_RAM_TRY and 1s BDS")

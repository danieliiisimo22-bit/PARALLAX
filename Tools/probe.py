"""Run only PLX_PROBE builds on a paired, unlocked phone and trusted Mac."""
import base64
import os
import secrets
import subprocess
import sys
import time
from pathlib import Path
import ipaddress

phone, address = sys.argv[1:]
ip = ipaddress.IPv4Address(address)
if not ip.is_private or ip.is_loopback:
    raise SystemExit("Expected LAN address")
root = Path(__file__).resolve().parents[1]
derived = Path(os.environ.get("PLX_DERIVED_DATA", root / "Builds/DerivedData"))
studio = derived / "Build/Products/Debug/ParallaxStudio.app/Contents/MacOS/ParallaxStudio"
token = base64.b64encode(secrets.token_bytes(18)).decode()
mac = subprocess.Popen([studio],env={**os.environ,'PLX_TOKEN':token,'NSUnbufferedIO':'YES'})
try:
    time.sleep(3)
    if mac.poll() is not None:
        raise SystemExit("Studio stopped")
    child = dict(os.environ,DEVICECTL_CHILD_PLX_TOKEN=token,DEVICECTL_CHILD_PLX_HOST=address,
                 DEVICECTL_CHILD_NSUnbufferedIO="YES")
    run = subprocess.Popen(['xcrun','devicectl','device','process','launch','--device',phone,
                            '--terminate-existing','--console','local.parallax.Capture'],env=child)
    try:
        run.wait(timeout=54)
    except subprocess.TimeoutExpired:
        run.terminate()
        run.wait(timeout=8)
finally:
    mac.terminate()
    mac.wait(timeout=8)

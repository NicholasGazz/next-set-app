"""Start a simulator, given its ID, and wait until it is ready. One that freezes while starting is started again."""
import subprocess
import sys

TRIES = 3
LONGEST = 300 # Seconds. It normally takes a minute and a half.

def simctl(*args, longest):
    return subprocess.run(["xcrun", "simctl", *args], timeout=longest).returncode

def start(device, longest=LONGEST):
    for attempt in range(1, TRIES + 1):
        try:
            if simctl("bootstatus", device, "-b", longest=longest) == 0:
                return
            print(f"The simulator didn't start, try {attempt} of {TRIES}.", flush=True)
        except subprocess.TimeoutExpired:
            print(f"The simulator froze while starting, try {attempt} of {TRIES}.", flush=True)
        try:
            simctl("shutdown", device, longest=60)
        except subprocess.TimeoutExpired:
            pass
    raise SystemExit("The simulator wouldn't start.")

if __name__ == "__main__":
    start(sys.argv[1])

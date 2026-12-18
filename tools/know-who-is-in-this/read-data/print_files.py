"""The people-prints folder of this computer: `voice-print.json` and `face-print.json`, each a map of person id to the
print record's value, in a folder made 0700 with files 0600. These are the files who-in-recording.py and
backfill-who-is-in-this.py read. Nothing here leaves the device.

A new enrolment replaces that person's record with the record enrol-a-print.py returned (it already holds the earlier
samples: enrol-a-print.py reads them from the request). Writes take a lock on `.lock` in the folder so two enrolments
cannot overwrite each other.
"""

import fcntl
import json
import os
import tempfile

FILES = {"voice": "voice-print.json", "face": "face-print.json"}
DEFAULT_FOLDER = os.path.join("~", ".local", "share", "people-prints")


def folder(prints_dir=None):
    path = os.path.expanduser(prints_dir or DEFAULT_FOLDER)
    os.makedirs(path, mode=0o700, exist_ok=True)
    os.chmod(path, 0o700)
    return path


def load(kind, prints_dir=None):
    """The stored print records of one kind (a list of their values), or [] when none are kept yet."""
    path = os.path.join(folder(prints_dir), FILES[kind])
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return list(json.load(f).values())


def keep(kind, record_value, prints_dir=None):
    """Stores one person's print record of `kind`, replacing that person's earlier record."""
    if not record_value.get("person"):
        raise ValueError("A print record needs its person id.")
    base = folder(prints_dir)
    with open(os.path.join(base, ".lock"), "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        path = os.path.join(base, FILES[kind])
        current = {}
        if os.path.exists(path):
            with open(path) as f:
                current = json.load(f)
        current[record_value["person"]] = record_value
        descriptor, temporary = tempfile.mkstemp(dir=base, prefix=".print-")
        with os.fdopen(descriptor, "w") as f:
            json.dump(current, f)
        os.chmod(temporary, 0o600)
        os.replace(temporary, path)

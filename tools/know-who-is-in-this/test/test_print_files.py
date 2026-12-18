"""The people-prints folder: one record per person and kind, the folder 0700, the files 0600, a new enrolment replacing
that person's record only. Uses a temporary folder; no real prints are touched."""

import os
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "read-data"))

import print_files  # noqa: E402


def mode(path):
    return stat.S_IMODE(os.stat(path).st_mode)


class Folder(unittest.TestCase):
    def setUp(self):
        self.dir = os.path.join(tempfile.mkdtemp(), "people-prints")

    def test_nothing_is_kept_until_a_print_is_stored(self):
        self.assertEqual(print_files.load("voice", self.dir), [])

    def test_a_print_is_stored_in_a_0600_file_in_a_0700_folder(self):
        print_files.keep("voice", {"person": "ann", "name": "Ann", "samples": [[0.1, 0.2]]}, self.dir)
        self.assertEqual(mode(self.dir), 0o700)
        self.assertEqual(mode(os.path.join(self.dir, "voice-print.json")), 0o600)
        self.assertEqual(print_files.load("voice", self.dir), [{"person": "ann", "name": "Ann", "samples": [[0.1, 0.2]]}])

    def test_a_new_enrolment_replaces_only_that_persons_record(self):
        print_files.keep("voice", {"person": "ann", "samples": [[0.1]]}, self.dir)
        print_files.keep("voice", {"person": "bo", "samples": [[0.5]]}, self.dir)
        print_files.keep("voice", {"person": "ann", "samples": [[0.1], [0.3]]}, self.dir)
        records = {r["person"]: r for r in print_files.load("voice", self.dir)}
        self.assertEqual(set(records), {"ann", "bo"})
        self.assertEqual(len(records["ann"]["samples"]), 2)

    def test_voice_and_face_are_separate_files(self):
        print_files.keep("face", {"person": "ann", "samples": [[0.9]]}, self.dir)
        self.assertEqual(print_files.load("voice", self.dir), [])
        self.assertEqual(len(print_files.load("face", self.dir)), 1)

    def test_a_record_without_a_person_is_refused(self):
        with self.assertRaises(ValueError):
            print_files.keep("voice", {"samples": [[0.1]]}, self.dir)


if __name__ == "__main__":
    unittest.main()

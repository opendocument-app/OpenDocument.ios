import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import store_video
from store_video import moving, without


class Retries(unittest.TestCase):
    def record(self, walks):
        with tempfile.TemporaryDirectory() as out, \
                mock.patch.multiple(store_video, udid=mock.DEFAULT, boot=mock.DEFAULT,
                                    wait_until_available=mock.DEFAULT), \
                mock.patch.object(store_video, "walk", side_effect=walks) as walk, \
                mock.patch.object(store_video.subprocess, "run"), \
                mock.patch.object(store_video.time, "sleep"):
            return store_video.record(["iPad"], Path(out)), walk.call_count

    def test_a_lost_simulator_is_walked_again(self):
        walks = [65, SystemExit("never started"), subprocess.TimeoutExpired("simctl", 30), 0]
        self.assertEqual(self.record(walks), (0, 4))

    def test_a_hanging_recorder_is_stopped(self):
        recorder = mock.Mock(stderr=[])
        recorder.wait.side_effect = [subprocess.TimeoutExpired("simctl", 30), 0]
        recorder.poll.return_value = None
        with tempfile.TemporaryDirectory() as out, \
                mock.patch.object(store_video.subprocess, "Popen", return_value=recorder), \
                self.assertRaises(subprocess.TimeoutExpired):
            store_video.walk("id", Path(out))
        recorder.kill.assert_called_once()

    def test_it_gives_up_in_the_end(self):
        self.assertEqual(self.record([65] * 4), (65, 4))


class PreviewCuts(unittest.TestCase):
    def test_continuous_motion_stays_whole(self):
        changes = [frame / 30 for frame in range(90)]
        self.assertEqual(moving(changes, span=3, hold=0.3), [(0, 3)])

    def test_a_still_starts_at_the_last_change(self):
        changes = [0, 0.2, 0.4, 2, 2.2]
        self.assertEqual(moving(changes, span=2.4, hold=0.3), [(0, 0.7), (1.9, 2.4)])

    def test_a_quick_open_leaves_no_gap_between_the_margins(self):
        kept = [(0, 3)]
        self.assertEqual(without(kept, (1.6, 1.4)), kept)

    def test_an_open_that_spans_a_still_is_cut_once(self):
        self.assertEqual(without([(0, 1), (2, 3)], (0.5, 2.5)), [(0, 0.5), (2.5, 3)])


class Unfilmed(unittest.TestCase):
    def lost(self, filmed_until):
        """What unfilmed names when the screen's last filmed change is at filmed_until."""
        names = dict.fromkeys(step for beat in store_video.BEATS.values() for step in beat)
        steps = [{"name": name, "time": 1000 + 10 * number} for number, name in enumerate(names, start=1)]

        def changing(_, begin, span):
            return [second - begin for second in range(int(begin) + 1, int(begin + span) + 1)
                    if second <= filmed_until]

        with tempfile.TemporaryDirectory() as folder, \
                mock.patch.object(store_video, "changing", side_effect=changing):
            out = Path(folder)
            (out / "started.txt").write_text("1000\n")
            (out / "steps.json").write_text(json.dumps({"steps": steps}))
            return store_video.unfilmed(out)

    def test_a_whole_recording_misses_nothing(self):
        self.assertEqual(self.lost(filmed_until=1000), [])

    def test_a_recording_that_stopped_early_misses_the_later_beats(self):
        self.assertEqual(self.lost(filmed_until=0), list(store_video.BEATS))
        self.assertEqual(self.lost(filmed_until=20), list(store_video.BEATS)[1:])

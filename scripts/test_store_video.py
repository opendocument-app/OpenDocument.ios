import unittest

from store_video import moving, without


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

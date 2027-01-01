"""Tests for presses.py. Starts nothing."""
import unittest
from presses import judge

A, B, C, OTHER, DIALOG = 1, 2, 3, 9, 50
KNOWN = {A, B, C, OTHER}
press = lambda *before, after=None: {"before": list(before), "after": list(before if after is None else after)}


class Presses(unittest.TestCase):
    def judged(self, presses, gone, **more):
        n, wrong, idle = judge(presses, set(gone), KNOWN, {OTHER}, **more)
        return {k: v for k, v in n.items() if v and k not in ("tries", "presses")}, wrong, idle

    def test_each_press_closes_the_one_in_front(self):
        self.assertEqual(self.judged([press(A, B, C), press(B, C)], [A, B]), ({"closed the one in front": 2}, set(), []))

    def test_a_press_during_the_close_before_is_no_fault(self):
        self.assertEqual(self.judged([press(A, B), press(A, B)], [A]), ({"closed the one in front": 1, "during the close before": 1}, set(), []))

    def test_a_press_that_closed_nothing(self):
        self.assertEqual(self.judged([press(A, B), press(B)], [A]), ({"closed the one in front": 1, "second press closed nothing": 1}, set(), [(2, B)]))
        self.assertEqual(self.judged([press(A, B), press(A, B)], []), ({"first press closed nothing": 1, "second press closed nothing": 1}, set(), [(1, A), (2, A)]))

    def test_two_more_presses_after_something_else_came_to_the_front(self):
        self.assertEqual(self.judged([press(A, B, C), press(A, B, C), press(C, B), press(B)], [A, C]),
                         ({"closed the one in front": 2, "during the close before": 1, "fourth press closed nothing": 1}, set(), [(4, B)]))

    def test_a_window_kept_on_top_was_never_meant(self):
        self.assertEqual(self.judged([press(A, B)], [A, OTHER])[1], {OTHER})

    def test_another_window_than_the_one_in_front(self):
        n, wrong, idle = self.judged([press(A, B, C), press(A, B, C)], [B])
        self.assertEqual((n["WRONG window closed"], wrong, idle), (1, {B}, [(1, A), (2, A)]))
        # The next one is in front only because the first has closed: that press did not mean it
        self.assertEqual(self.judged([press(A, B, C, after=[B, C])], [A, B])[1], {B})

    def test_a_window_that_comes_to_the_front_in_these_moments_may_be_meant(self):
        self.assertEqual(self.judged([press(A, B, after=[B, A])], [B]), ({"closed the one in front": 1, "front changed at the press": 1}, set(), []))

    def test_the_window_on_the_other_display(self):
        self.assertEqual(self.judged([press(OTHER)], []), ({"only a window of the other display in view": 1}, set(), []))
        self.assertEqual(self.judged([press(OTHER)], [OTHER])[1], {OTHER})
        self.assertEqual(self.judged([press(A, OTHER)], [A, OTHER])[1], {OTHER})
        self.assertEqual(self.judged([press(OTHER, A)], [OTHER], brought=True), ({"closed the one in front": 1}, set(), []))

    def test_a_dialog_in_front_guards_the_window_below(self):
        self.assertEqual(self.judged([press(DIALOG, A), press(DIALOG, A)], [], dialog=True), ({"a dialog was in front": 2}, set(), []))
        self.assertEqual(self.judged([press(DIALOG, A)], [A], dialog=True)[1], {A})
        self.assertEqual(self.judged([press(DIALOG, A)], [A]), ({"closed the one in front": 1}, set(), []))  # Something small of the app itself


if __name__ == "__main__":
    unittest.main()

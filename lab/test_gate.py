"""python3 -B lab/test_gate.py. Starts nothing."""
import pathlib, sys, unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gate
import test_analyse as t


def switches(n, late=0.0, slide=False, bare=False, sort="arrive"):
    out = []
    for i in range(n):
        jitter = (i % 9) / 1000 + late
        steps = [t.win(1.02 + jitter, w3=t.RIGHT, w1=t.FULL if not bare else t.CORNER)]
        steps += [t.win(1.021 + jitter + j * 0.02, w2=(999 - 200 * j, 700 - 100 * j, 485, 700)) for j in range(1, 4)] if slide else []
        steps += [t.win(1.09 + jitter, w2=t.LEFT), t.win(1.1 + jitter, w1=t.CORNER), t.front(1.02 + jitter, 12)]
        blue, red, green, black = [30, 60, 200], [208, 33, 30], [20, 160, 60], [0, 0, 0]
        look = lambda at, *c: {"t": at, "e": "seen", "c": list(c)}
        steps += [look(0.5, blue, blue, blue), look(1.02 + jitter, black if bare else blue, black, green), look(1.05 + jitter, red, black, green)]
        out.append(t.judge(*steps, keys=[(1.03 + jitter, 2)]) | {"sort": sort})
    return {"switches": out}


class GateTests(unittest.TestCase):
    def verdicts(self, candidate, reference, bad=None):
        runs = {("chat", "new"): candidate, ("chat", "old"): reference} | ({("chat", "bad"): bad} if bad else {})
        lines = gate.table(runs, ["old", "new", "bad"] if bad else ["old", "new"], {"candidate": "new", "reference": "old", "bad": "bad"})
        return {l.split(" | ")[0][2:]: l.split(" | ")[1].split(" ")[0] for l in lines if l.startswith("| ")}

    def test_reference_against_itself_passes(self):
        same = self.verdicts(switches(110), switches(110))
        self.assertNotIn("**NO**", same.values())
        self.assertEqual(same["Slides"], "(ok)")  # Nothing bad ran beside it, so it proves nothing

    def test_known_bad_build_proves_the_check(self):
        v = self.verdicts(switches(110), switches(110), switches(110, slide=True, bare=True))
        self.assertEqual((v["Slides"], v["Desktop seen where windows belong (pictures)"]), ("**ok**", "**ok**"))

    def test_faults_fail(self):
        v = self.verdicts(switches(110, slide=True, bare=True, late=0.12), switches(110))
        for name in ("Slides", "Desktop seen where windows belong (pictures)", "First new window seen, median and 95 % (65, 100 ms)",
                     "Keys at the new window, median and 95 % (60, 100 ms)"):
            self.assertEqual(v[name], "**NO**", name)

    def test_too_few(self):
        self.assertEqual(self.verdicts(switches(5), switches(5))["Slides"], "too")

    def test_slow_apps_are_only_compared(self):
        s = {"seen_first_median": 200, "seen_first_95": 300}
        rule = gate.within("seen_first_median", 65, "seen_first_95", 100)
        self.assertFalse(rule("d0", s, s)[1])
        self.assertTrue(rule("d60", s, s)[1])
        self.assertFalse(rule("d60", s | {"seen_first_median": 240}, s)[1])
        self.assertTrue(rule("d60", s | {"seen_first_median": 225}, s)[1])


if __name__ == "__main__":
    unittest.main()

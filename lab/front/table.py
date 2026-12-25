"""One line per window, request and trigger, from the rows of Probe.swift."""
import collections, statistics, sys

rows, notes = collections.defaultdict(list), []
for line in open(sys.argv[1], encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    if line.startswith("#"):
        notes.append(line.strip())
    elif c[0] != "window":
        rows[tuple(c[:4])].append(c[4:])
print("\n".join(notes) + "\n")
print("| trigger | window | request | target | in front | after ms | key window | after ms | key at 150 ms | key at 900 ms | window | errors |\n|" + "---|" * 12)
for (window, ask, trigger, target), tries in sorted(rows.items(), key=lambda x: (x[0][2], x[0][0], x[0][1], x[0][3])):
    good = [t for t in tries if len(t) > 8]
    def times(i):
        values = [int(t[i]) for t in good if t[i] != "-"]
        return f"{len(values)} of {len(good)} | {f'{statistics.median(values):.0f}, most {max(values)}' if values else '-'}"
    who = lambda i: ", ".join(f"{n} {k}" for k, n in collections.Counter(t[i] for t in good).most_common())
    kinds = ", ".join(sorted({f"{t[5]} {t[6]}" for t in good}))
    other = {t[7] for t in good} | {t[8] for t in good if t[8] != "lost 0"} | {t[0] for t in tries if len(t) <= 8}
    print(f"| {trigger} | {window} | {ask} | {target} | {times(0)} | {times(2)} | {who(3)} | {who(4)} | {kinds} | {', '.join(sorted(other))} |")

"""Where the time of an action goes: the median and the slowest of each lap, by the last one before it. laps.py app.log"""
import collections, re, statistics, sys

laps, last = collections.defaultdict(list), None
for line in open(sys.argv[1], errors="replace"):
    if not (m := re.match(r"lap ([\d.]+) (.*)", line)): continue
    at, what = float(m[1]), re.sub(r"(action \w+).*|(before: \w+|other).*", lambda k: k[1] or k[2], m[2])
    if last and at - last[0] < 2: laps[last[1], what].append((at - last[0]) * 1000)
    last = at, what
for (a, b), ms in sorted(laps.items(), key=lambda kv: -sum(kv[1])):
    if len(ms) > 2: print(f"{sum(ms):8.0f} ms in all {len(ms):5} times, median {statistics.median(ms):6.1f}, slowest {max(ms):6.1f}   {a} -> {b}")

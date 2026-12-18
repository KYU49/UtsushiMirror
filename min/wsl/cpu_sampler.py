#!/usr/bin/env python3
"""cgroup の中の全スレッドの CPU 時間を、スレッドの名前ごとに集計する。
  python3 cpu_sampler.py <cgroup のフォルダ> <止める合図のファイル>
合図のファイルができたら、最後に見た値の差を名前ごとに出す (秒)。"""
import os, sys, time, collections
cg, stop = sys.argv[1], sys.argv[2]
tick = os.sysconf("SC_CLK_TCK")
first, last, names = {}, {}, {}
def scan():
    try:
        pids = open(os.path.join(cg, "cgroup.procs")).read().split()
    except OSError:
        return
    for pid in pids:
        try:
            tids = os.listdir(f"/proc/{pid}/task")
        except OSError:
            continue
        for tid in tids:
            try:
                s = open(f"/proc/{pid}/task/{tid}/stat").read()
            except OSError:
                continue
            r = s.rfind(")")
            comm = s[s.find("(") + 1:r]
            f = s[r + 2:].split()
            t = (int(f[11]) + int(f[12])) / tick
            key = (pid, tid)
            first.setdefault(key, t)
            last[key] = t
            names[key] = comm
while not os.path.exists(stop):
    scan()
    time.sleep(0.2)
agg = collections.Counter()
for k in last:
    agg[names[k]] += last[k] - first[k]
print("CPU_BY_THREAD " + " ".join(f"{n}={v:.1f}" for n, v in agg.most_common(12)))

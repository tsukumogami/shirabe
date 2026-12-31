"""Make some session logs of a suite's scratch koto store very large.

usage: grow_logs.py <sessions dir> <model session> <bytes>:<session> [...]

Repeats the last event of the model session's log, which koto wrote, at the end
of each named session's log until that log holds <bytes>. The events are
numbered on from the log's own last one, as koto numbers them. Recording that
many through koto would take minutes.
"""
import json
import os
import sys


def log_of(base, name):
    return os.path.join(base, name, f"koto-{name}.state.jsonl")


def last_event(path):
    with open(path) as f:
        return json.loads(f.read().splitlines()[-1])


def main(base, model, wanted):
    event = last_event(log_of(base, model))
    for item in wanted:
        size, name = item.split(":", 1)
        path = log_of(base, name)
        seq = last_event(path)["seq"]
        left = int(size) - os.path.getsize(path)
        with open(path, "a") as f:
            while left > 0:
                seq += 1
                left -= f.write(json.dumps({**event, "seq": seq}, separators=(",", ":")) + "\n")


main(sys.argv[1], sys.argv[2], sys.argv[3:])

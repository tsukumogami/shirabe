"""Grow a suite's scratch koto store by copying sessions koto itself wrote.

usage: fill_store.py <sessions dir> <count> <parent>:<seed> [...]

Makes <count> copies of each <seed>, named <seed>-c<n>, each with a session id
of its own. A copy is dispatched by <parent>, or by nothing when <parent> is
"-". `koto init` takes tens of milliseconds a session, so a store of thousands
is only affordable by copying.
"""
import os
import re
import sys
import uuid

ID = re.compile(r'"session_id":"([^"]+)"')


def files_of(folder):
    for at, _, names in os.walk(folder):
        for name in names:
            if not name.endswith(".lock"):
                path = os.path.join(at, name)
                with open(path) as f:
                    yield os.path.relpath(path, folder), f.read()


def main(base, count, pairs):
    for pair in pairs:
        parent, seed = pair.split(":")
        files = list(files_of(os.path.join(base, seed)))
        log = dict(files)[f"koto-{seed}.state.jsonl"]
        old = ID.search(log.split("\n", 1)[0]).group(1)
        for i in range(count):
            name, new = f"{seed}-c{i}", str(uuid.uuid4())
            for rel, text in files:
                to = os.path.join(base, name, rel.replace(f"koto-{seed}.", f"koto-{name}."))
                os.makedirs(os.path.dirname(to), exist_ok=True)
                text = text.replace(old, new)
                text = text.replace(f'"workflow":"{seed}"', f'"workflow":"{name}"')
                with open(to, "w") as f:
                    f.write(text)
            if parent != "-":
                link = os.path.join(base, parent, "ctx/koto/dispatched", name)
                with open(link, "w") as f:
                    f.write('{"v":1,"holder_session_id":"%s"}\n' % new)


main(sys.argv[1], int(sys.argv[2]), sys.argv[3:])

"""Turn a captured graph trace into the ordering facts P0-14 decides.

A graph's edges are the whole of the ordering between its nodes, so this
reads two things from the trace: what each node touches, and what each node
waits for. Neither is guessed. A node whose footprint the capture could not
state is marked unknown and reported as a refusal, and a graph whose edge
records do not add up to the runtime's own count is refused outright.
"""
from __future__ import annotations

import json
import pathlib


class OrderRefusal(Exception):
    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


# A memset's record carries the same pointer for `src` and `dst`, because
# the capture writes the destination into both. It reads nothing, so its
# read span is empty; taking the record at face value would make every
# memset look like a reader of the buffer it fills.
_WRITE_ONLY = ("hipGraphAddMemsetNode",)

# Nodes that touch no buffer at all. Their footprint is known and empty.
_NO_MEMORY = ("empty", "event")

# Nodes that may touch memory with a footprint the capture cannot state.
# Each is a refusal, never silence.
_UNKNOWN_FOOTPRINT = ("host", "child", "memfree")


def _span(side: dict | None) -> tuple[int, int]:
    """`(base, len)` in one flat byte space, or `(0, 0)` for nothing."""
    if not isinstance(side, dict):
        return (0, 0)
    if "refused" in side or "base" not in side:
        return (0, 0)
    return (int(side["base"]) + int(side.get("off", 0)),
            int(side.get("size", 0)))


def _copy_spans(rec: dict) -> tuple[tuple[int, int], tuple[int, int]]:
    """The read span and the write span of one copy or memset node."""
    nbytes = int(rec.get("bytes", 0))
    dbase, _dsize = _span(rec.get("dst"))
    sbase, _ssize = _span(rec.get("src"))
    write = (dbase, nbytes) if dbase else (0, 0)
    if rec.get("entry") in _WRITE_ONLY:
        read = (0, 0)
    else:
        read = (sbase, nbytes) if sbase else (0, 0)
    return read, write


def segments(records: list[dict]) -> list[dict]:
    """Split a trace into one description per instantiated graph.

    An `edgecensus` record closes a graph: the capture emits it at
    instantiate, right after the node census. Splitting there also handles
    a runtime that recycles a graph handle, which this project's own
    capture showed it does.
    """
    out: list[dict] = []
    cur: list[dict] = []
    for r in records:
        cur.append(r)
        if r.get("record") == "edgecensus":
            out.append(_one(cur))
            cur = []
    return out


def _one(block: list[dict]) -> dict:
    """One graph: its nodes, their dependencies, and the two counts."""
    nodes: dict[object, dict] = {}
    order: list[object] = []
    stable = True
    census = None
    recorded = 0

    for r in block:
        kind = r.get("record")
        if kind == "edgecensus":
            census = r.get("edges") if "edges" in r else None
        elif kind == "copy" and "node" in r:
            h = r["node"]
            read, write = _copy_spans(r)
            if h not in nodes:
                order.append(h)
            nodes[h] = {"reads": read, "writes": write, "deps": [],
                        "known": True, "entry": r.get("entry")}
        elif kind == "launch" and "node" in r:
            h = r["node"]
            if h not in nodes:
                order.append(h)
            # A kernel node's footprint needs the kernel's own accesses,
            # which this trace does not carry. Refused, not assumed empty.
            nodes[h] = {"reads": (0, 0), "writes": (0, 0), "deps": [],
                        "known": False, "entry": r.get("entry")}
        elif kind == "opaque":
            if r.get("kind") == "edgeRemoved":
                stable = False
            elif "node" in r:
                h = r["node"]
                if h not in nodes:
                    order.append(h)
                known = r.get("kind") in _NO_MEMORY
                nodes[h] = {"reads": (0, 0), "writes": (0, 0), "deps": [],
                            "known": known, "entry": r.get("entry")}
        elif kind == "alloc" and "node" in r:
            h = r["node"]
            if h not in nodes:
                order.append(h)
            # An allocation node produces a pointer rather than touching
            # one. It orders against users of that pointer, which this
            # model does not track, so it is refused.
            nodes[h] = {"reads": (0, 0), "writes": (0, 0), "deps": [],
                        "known": False, "entry": r.get("entry")}
        elif kind == "edge" and "node" in r:
            h = r["node"]
            deps = r.get("deps")
            if deps is None:
                stable = False
                continue
            if h not in nodes:
                order.append(h)
                nodes[h] = {"reads": (0, 0), "writes": (0, 0), "deps": [],
                            "known": False, "entry": r.get("entry")}
            nodes[h]["deps"].extend(deps)
            recorded += len(deps)

    index = {h: i for i, h in enumerate(order)}
    built = []
    for h in order:
        n = nodes[h]
        # A dependency on a handle this segment never saw cannot be placed
        # in the graph, so the graph is not complete and is refused.
        deps = []
        for d in n["deps"]:
            if d not in index:
                return {"nodes": [], "recorded": recorded,
                        "census": census, "stable": stable,
                        "refused": "a dependency names a node this trace "
                                   "does not hold"}
            deps.append(index[d])
        built.append({"reads": n["reads"], "writes": n["writes"],
                      "deps": deps, "known": n["known"],
                      "entry": n["entry"], "handle": h})
    return {"nodes": built, "recorded": recorded, "census": census,
            "stable": stable, "refused": None}


def load(path: str | pathlib.Path) -> list[dict]:
    records = []
    with open(path) as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as e:
                raise OrderRefusal(f"trace line {n} is not JSON: {e}") from e
    return records

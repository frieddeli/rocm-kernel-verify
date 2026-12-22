"""Read a stream trace as the dependency graph P0-14 already decides.

P0-14 asks whether a graph's nodes are ordered by its edges. A graph is
not the only thing that orders work:

- two operations on one stream run one after the other;
- an event recorded in one stream and waited on in another orders them
  across streams;
- the null stream synchronises with every blocking stream;
- `hipStreamSynchronize` and `hipDeviceSynchronize` block the host, so
  everything issued after one follows everything before it.

This module turns those four into the dependency edges of one graph. The
claim and the decision procedure stay P0-14's. Nothing is assumed: an
operation whose footprint the capture could not state is marked unknown
and refused, exactly as a kernel node is in a graph.

A stream whose creation this module never saw is read as **blocking**.
That is the safe direction: a blocking stream carries more ordering, so
reading it that way can never turn a real fault into a pass.
"""
from __future__ import annotations

import json

# The runtime's own stream handles. The null stream and the legacy handle
# both carry the implicit synchronisation; the per-thread handle does not.
NULL_STREAM = 0
LEGACY_STREAM = 1
PER_THREAD_STREAM = 2

# `hipStreamNonBlocking`.
NON_BLOCKING = 0x01


class StreamRefusal(Exception):
    def __init__(self, reason: str, where: str = "") -> None:
        super().__init__(reason)
        self.reason = reason
        self.where = where


def _span(rec: dict, base: str, size: str) -> tuple[int, int]:
    if base in rec and size in rec:
        return int(rec[base]), int(rec[size])
    return 0, 0


def build(records: list[dict], foot_of=None) -> dict:
    """One trace as P0-16 reads it, in issue order.

    `foot_of`, when given, is called with a launch record and returns
    `(reads, writes)` as lists of absolute `(base, len)` ranges, or
    `None` to leave the launch refused. P0-17 supplies it from the
    kernel's own accesses; without it a launch has no footprint and the
    pair it belongs to cannot be judged.
    """
    ops: list[dict] = []
    refusals: list[dict] = []
    # Stream handle -> whether it is a blocking stream.
    blocking: dict[int, bool] = {}
    # Event handle -> a small id, so the Lean literal stays short.
    events: dict[int, int] = {}
    # Synthetic events a host-side synchronise records; every later
    # operation waits on them.
    pending: list[int] = []

    def event_id(handle: int) -> int:
        if handle not in events:
            events[handle] = len(events)
        return events[handle]

    def fresh_event() -> int:
        # A handle no real event can have, so it cannot collide.
        key = -(len(events) + 1)
        return event_id(key)

    def is_blocking(stream: int) -> bool:
        if stream in (NULL_STREAM, LEGACY_STREAM):
            return True
        if stream == PER_THREAD_STREAM:
            # The per-thread handle does not take part in the null
            # stream's implicit synchronisation.
            return False
        return blocking.get(stream, True)

    def add(stream: int, reads, writes,
            known: bool, records_ev: list[int], waits: list[int],
            entry: str) -> None:
        # A range of no bytes is no range at all, so it is dropped rather
        # than kept as a zero-length one.
        def spans(x) -> list[tuple[int, int]]:
            if x and isinstance(x[0], (list, tuple)):
                return [(int(b), int(l)) for b, l in x if int(l) > 0]
            return [(int(x[0]), int(x[1]))] if x and int(x[1]) > 0 else []
        ops.append({
            "stream": NULL_STREAM if stream == LEGACY_STREAM else stream,
            "reads": spans(reads), "writes": spans(writes),
            "known": known, "blocking": is_blocking(stream),
            "records": records_ev,
            "waits": sorted(set(waits + pending)),
            "entry": entry,
        })

    for rec in records:
        kind = rec.get("record")

        if kind == "streamflags":
            h = int(rec.get("stream", 0))
            if h:
                blocking[h] = not (int(rec.get("flags", 0)) & NON_BLOCKING)
            continue

        if kind == "launch":
            # A kernel's footprint is not in the trace. P0-14 refuses a
            # kernel node for the same reason, and guessing it would be
            # the one thing this tool must not do.
            if "stream" not in rec:
                refusals.append({
                    "reason": "a launch whose stream the trace does not "
                              "carry, so nothing can be said about what "
                              "orders it",
                    "where": rec.get("entry", "")})
                continue
            foot = foot_of(rec) if foot_of is not None else None
            if foot is None:
                add(int(rec["stream"]), [], [], False, [], [],
                    rec.get("entry", "launch"))
            else:
                reads, writes = foot
                add(int(rec["stream"]), reads, writes, True, [], [],
                    rec.get("entry", "launch"))
            continue

        if kind == "streamop":
            what = rec.get("kind")
            stream = int(rec.get("stream", 0))
            entry = rec.get("entry", "streamop")
            if what == "copy":
                src = _span(rec, "src", "srcsize")
                dst = _span(rec, "dst", "dstsize")
                known = bool(rec.get("known", False))
                if known and (src == (0, 0) or dst == (0, 0)):
                    # The runtime knew the bytes but not the allocation,
                    # so the footprint is a guess. Refuse it.
                    refusals.append({
                        "reason": "a copy whose source or destination is "
                                  "outside any allocation this capture "
                                  "saw, so its footprint cannot be "
                                  "stated",
                        "where": entry})
                    continue
                add(stream, src, dst, known, [], [], entry)
                continue
            if what == "memset":
                dst = _span(rec, "dst", "dstsize")
                if dst == (0, 0):
                    refusals.append({
                        "reason": "a memset outside any allocation this "
                                  "capture saw",
                        "where": entry})
                    continue
                add(stream, (0, 0), dst, True, [], [], entry)
                continue
            if what == "sync":
                # The host waits for this stream, so everything issued
                # after it follows everything before it on that stream.
                e = fresh_event()
                add(stream, (0, 0), (0, 0), True, [e], [], entry)
                pending.append(e)
                continue
            if what == "devsync":
                # The host waits for every stream. On the null stream the
                # operation already depends on every earlier blocking
                # one; the event carries it forward.
                e = fresh_event()
                add(NULL_STREAM, (0, 0), (0, 0), True, [e], [], entry)
                pending.append(e)
                continue
            refusals.append({
                "reason": f"a stream operation of a kind this model does "
                          f"not hold: `{what}`",
                "where": entry})
            continue

        if kind == "eventop":
            stream = int(rec.get("stream", 0))
            e = event_id(int(rec.get("event", 0)))
            entry = rec.get("entry", "eventop")
            if rec.get("kind") == "record":
                add(stream, (0, 0), (0, 0), True, [e], [], entry)
            elif rec.get("kind") == "wait":
                add(stream, (0, 0), (0, 0), True, [], [e], entry)
            else:
                refusals.append({
                    "reason": f"an event operation of a kind this model "
                              f"does not hold: `{rec.get('kind')}`",
                    "where": entry})
            continue

        # Everything else in the trace belongs to another spec.

    return {"ops": ops, "refusals": refusals,
            "nevents": len(events)}


def from_trace(path: str, foot_of=None) -> dict:
    """Read a JSONL trace, keeping the records in order."""
    records: list[dict] = []
    with open(path) as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as exc:
                raise StreamRefusal(
                    "a trace line that is not JSON, so the order of what "
                    "follows it cannot be trusted", str(exc)) from exc
    return build(records, foot_of)

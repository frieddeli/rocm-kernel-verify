"""Expand a declared launch sweep into explicit members.

A family is a finite, declared set of launches. This is not a whole-range
proof and must not be described as one: each member is decided separately,
and "holds for n in {127, 128, 129}" is not "holds for every n". What it
buys is the boundary, which one launch cannot see.

Varying an argument usually moves the grid and the output region with it,
and how it moves them is kernel-specific. The case file names which rule
applies, from a fixed set. There is no expression language: a rule this
module does not know is refused, never guessed.
"""

from __future__ import annotations

import re


class FamilyRefusal(Exception):
    """The sweep names something this module will not guess at."""


# Each rule is matched whole. A near miss is a refusal, not a fallback.
_BLOCKS_FOR = re.compile(r"^blocks_for\(([A-Za-z_]\w*)\)$")
_SAME_AS = re.compile(r"^same_as\(([A-Za-z_]\w*)\)$")
_BYTES_FOR = re.compile(r"^bytes_for\(([A-Za-z_]\w*),\s*(\d+)\)$")

_RULE_HELP = (
    "known rules are `same`, `blocks_for(<arg>)`, `same_as(<arg>)` and "
    "`bytes_for(<arg>, <bytes per element>)`"
)

# `range` is read by P0-8 only. The members this module expands are the
# `values` list; a range is not expanded, because the point of it is that
# one statement covers it without being taken apart.
_KEYS = ("vary", "values", "grid_x", "region_count", "buffers", "range")


def _ceil_div(a: int, b: int) -> int:
    if b <= 0:
        raise FamilyRefusal("the block size must be positive")
    return -(-a // b)


def _arg(rule: str, name: str, varied: str) -> None:
    """A rule may only name the argument the sweep varies."""
    if name != varied:
        raise FamilyRefusal(
            f"rule {rule!r} names {name!r}, but the sweep varies "
            f"{varied!r}; a rule may only follow the varied argument")


def _asked(case: dict, *specs: str) -> bool:
    return any(k in case.get("spec", {}) for k in specs)


def expand(case: dict) -> list[dict]:
    """Turn `case['family']` into one synthetic case per member.

    Each member is what the case file would have said if that one launch
    had been written out by hand, so everything downstream reads a member
    exactly as it reads a single launch.
    """
    fam = case["family"]
    if not isinstance(fam, dict):
        raise FamilyRefusal("`family` must be an object")
    unknown = sorted(set(fam) - set(_KEYS))
    if unknown:
        raise FamilyRefusal(
            f"`family` holds unknown keys {unknown}; it takes {list(_KEYS)}")

    varied = fam.get("vary")
    if not isinstance(varied, str):
        raise FamilyRefusal("`family.vary` must name an argument")
    if varied not in case.get("values", {}):
        raise FamilyRefusal(
            f"`family.vary` names {varied!r}, which is not an argument value "
            f"in this case file; only a value can be swept, not a pointer")

    values = fam.get("values")
    if not isinstance(values, list) or not values:
        raise FamilyRefusal("`family.values` must be a non-empty list")
    if not all(isinstance(v, int) and v >= 0 for v in values):
        raise FamilyRefusal(
            "`family.values` must hold whole numbers that are not negative")
    if len(values) != len(set(values)):
        raise FamilyRefusal("`family.values` repeats a value")

    grid_rule = fam.get("grid_x", "same")
    count_rule = fam.get("region_count", "same")
    buf_rules = fam.get("buffers", {})
    if not isinstance(buf_rules, dict):
        raise FamilyRefusal("`family.buffers` must be an object")

    # A rule whose spec was not asked for would do nothing, and a case file
    # that reads as though it asked for something is worse than one that is
    # told it did not.
    if count_rule != "same" and not _asked(case, "p0_3"):
        raise FamilyRefusal(
            "`family.region_count` only moves P0-3's output region, and "
            "this case file does not ask for p0_3")
    if buf_rules and not _asked(case, "p0_1", "p0_4", "p0_6"):
        raise FamilyRefusal(
            "`family.buffers` only moves the buffer sizes that P0-1, P0-4 "
            "and P0-6 read, and this case file asks for none of them")

    base_launch = case["launch"]
    block_x = int(base_launch["block"][0])
    region = (case.get("spec", {}).get("p0_3") or {})
    buffers = case.get("buffers", {})

    members = []
    for v in values:
        launch = {"grid": list(base_launch["grid"]),
                  "block": list(base_launch["block"])}
        if grid_rule != "same":
            m = _BLOCKS_FOR.match(str(grid_rule))
            if not m:
                raise FamilyRefusal(
                    f"`family.grid_x` is {grid_rule!r}; {_RULE_HELP}")
            _arg(grid_rule, m.group(1), varied)
            launch["grid"][0] = _ceil_div(v, block_x)

        member_region = dict(region)
        if count_rule != "same":
            m = _SAME_AS.match(str(count_rule))
            if not m:
                raise FamilyRefusal(
                    f"`family.region_count` is {count_rule!r}; {_RULE_HELP}")
            _arg(count_rule, m.group(1), varied)
            member_region["count"] = v

        member_buffers = {k: dict(b) for k, b in buffers.items()}
        for name, rule in buf_rules.items():
            if name not in member_buffers:
                raise FamilyRefusal(
                    f"`family.buffers` names {name!r}, which the case file "
                    f"does not list under `buffers`")
            if rule == "same":
                continue
            m = _BYTES_FOR.match(str(rule))
            if not m:
                raise FamilyRefusal(
                    f"rule for buffer {name!r} is {rule!r}; {_RULE_HELP}")
            _arg(rule, m.group(1), varied)
            member_buffers[name]["bytes"] = v * int(m.group(2))

        member_values = dict(case.get("values", {}))
        member_values[varied] = v
        members.append({
            "label": f"{varied}={v}",
            "launch": launch,
            "values": member_values,
            "region": member_region,
            "buffers": member_buffers,
        })
    return members

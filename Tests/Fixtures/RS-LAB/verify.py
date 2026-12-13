"""Offline cross-check for the frozen RS-LAB graph, not an IRRd or RPSL implementation."""

from collections import Counter
from ipaddress import ip_network
import json
from pathlib import Path


ROOT = Path(__file__).resolve().parent
EXPECTED = ROOT / "expected"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_sets():
    # The snapshot has one line per attribute, no continuations or repeated keys.
    sets = {}
    for block in (ROOT / "LABA.rpsl").read_text(encoding="ascii").strip().split("\n\n"):
        attrs = {}
        for line in block.splitlines():
            key, separator, value = line.partition(":")
            require(separator and value.strip() and key not in attrs, f"invalid fixture line: {line}")
            attrs[key] = value.strip()
        require(attrs["source"] == "LABA" and attrs["mnt-by"] == "RSLAB-MNT", "unexpected lab context")
        if "route-set" not in attrs:
            require("person" in attrs or "mntner" in attrs, "unexpected lab object")
            continue
        name = attrs["route-set"]
        require(name not in sets, f"duplicate route-set: {name}")
        members = attrs["members"].split(", ")
        require(all(":" not in item for item in members), f"IPv6 outside mp-members: {name}")
        sets[name] = members + attrs["mp-members"].split(", ")
    return sets


def concrete_members():
    # Lock the topology. A flattened dump with the same final union must not pass.
    sets = read_sets()
    edges = {"RS-LAB": ["RS-LAB-CHILD"], "RS-LAB-CHILD": ["RS-LAB-LEAF"], "RS-LAB-LEAF": []}
    require(sets.keys() == edges.keys(), "unexpected route-set names")
    for name, members in sets.items():
        require([m for m in members if m.startswith("RS-")] == edges[name], f"wrong references: {name}")
    duplicates = {"198.51.100.0/25", "2001:db8:10::/48"}
    for name in ("RS-LAB", "RS-LAB-LEAF"):
        require(duplicates.issubset(sets[name]), f"missing duplicate path: {name}")
    tokens = Counter(m for members in sets.values() for m in members if m not in sets)
    require(all(count == 1 + (token in duplicates) for token, count in tokens.items()), "unexpected duplicates")
    return set(tokens)


def network(text, family):
    value = ip_network(text, strict=True)
    require(value.version == family and str(value) == text, f"expected canonical IPv{family}: {text}")
    return value


def spelling(base, low, high):
    require(type(low) is int and type(high) is int and
            base.prefixlen <= low <= high <= base.max_prefixlen, f"invalid bounds for {base}")
    if low == high == base.prefixlen:
        return str(base)
    if high == base.max_prefixlen and low == base.prefixlen:
        return f"{base}^+"
    if high == base.max_prefixlen and low == base.prefixlen + 1:
        return f"{base}^-"
    if low == high:
        return f"{base}^{low}"
    return f"{base}^{low}-{high}"


def verify_family(family):
    table = json.loads((EXPECTED / f"ipv{family}.json").read_bytes())
    selectors = [(network(row["base"], family), row["minLength"], row["maxLength"])
                 for row in table["selectors"]]
    require(selectors and selectors == sorted(set(selectors)), f"IPv{family}: selector order or duplicates")
    raw = [spelling(*selector) for selector in selectors]
    expected = "".join(f"{item}\n" for item in raw).encode("ascii")
    require((EXPECTED / f"ipv{family}.txt").read_bytes() == expected, f"IPv{family}: selector text mismatch")

    seen = set()
    for field, expected_match, count in (("matches", True, 12), ("nonMatches", False, 14)):
        require(len(table[field]) == count, f"IPv{family}: expected {count} {field} cases")
        for text in table[field]:
            route = network(text, family)
            require(route not in seen, f"repeated announcement: {text}")
            seen.add(route)
            # CHANGE: An announcement needs BOTH containment and an allowed length.
            actual = any(route.subnet_of(base) and low <= route.prefixlen <= high
                         for base, low, high in selectors)
            require(actual == expected_match, f"{text}: expected {field}")
    return set(raw), len(seen)


if __name__ == "__main__":
    ipv4, count4 = verify_family(4)
    ipv6, count6 = verify_family(6)
    require(concrete_members() == ipv4 | ipv6, "LABA.rpsl and expected selectors disagree")
    print(f"RS-LAB oracle OK: {len(ipv4)} IPv4 and {len(ipv6)} IPv6 selectors; "
          f"{count4 + count6} announcement decisions")

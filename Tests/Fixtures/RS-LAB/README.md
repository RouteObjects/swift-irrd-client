# RS-LAB: which route announcements match?

[LABA.rpsl](LABA.rpsl) is a synthetic, single-source snapshot, not an update
request. Its contact data and maintainer are lab-only; `DummyValue` is a
redacted placeholder. The expected results are hand-written, not captured
IRRd responses, live routes, or origin authorizations.

| Family | Canonical selectors | Inclusive bounds and announcement decisions |
|---|---|---|
| IPv4 | [ipv4.txt](expected/ipv4.txt) | [ipv4.json](expected/ipv4.json) |
| IPv6 | [ipv6.txt](expected/ipv6.txt) | [ipv6.json](expected/ipv6.json) |

## Reading the fixture

`RS-LAB` references `RS-LAB-CHILD`, which references `RS-LAB-LEAF`.
Each set has IPv4 `members` and multiprotocol `mp-members`. The root and
leaf both include the same exact IPv4 and IPv6 prefixes. Each family has
seven concrete occurrences but **six distinct selectors**. The leaf also
contributes a unique fixed-length selector, so stopping one level early
cannot produce the right answer.

The text files contain one selector per line (ASCII, final LF), sorted by
numeric network bits, base length, minimum length and maximum length. A bare
CIDR matches only that exact announcement. `^+` includes the base and all
more-specifics; `^-` excludes the base; `^n` permits just length n, and
`^n-m` permits both endpoints and every length between them. Do not enumerate
subnets, summarize address coverage, or drop a nested selector.

The JSON files are test tables, not a CLI schema. A candidate must be a
subnet of or equal to a selector's `base` **and** have a length within its
`minLength` and `maxLength`. A match on **any** selector is sufficient.
Each family has 12 positive and 14 negative examples, including host routes.

For example, `192.0.2.0/24^26-27` and `192.0.2.0/25^28` overlap:

| Announcement | Match? | Reason |
|---|---|---|
| `192.0.2.64/26` | Yes | The parent's permission still applies inside the child. |
| `192.0.2.16/28` | Yes | The child adds /28 inside the left half. |
| `192.0.2.16/29` | No | Too specific for both. |
| `192.0.2.128/26` | Yes | The parent also covers the right half. |
| `192.0.2.128/28` | No | The child does not cover the right half. |

The IPv6 pair `2001:db8::/48^50-51` and `2001:db8::/49^52` exercises the
same distinction. The duplicate exact entries separately test that a more
specific announcement does not match just because its addresses are covered.

## Verification and scope

From the package root, run `python3 Tests/Fixtures/RS-LAB/verify.py`. It
checks the frozen graph, duplicate paths, selector bytes, numeric bounds,
and every announcement against the independent tables. It never rewrites
expected data or opens a socket.

For a future server comparison, select only `LABA` and request `!iRS-LAB,1`
with IPv4-only route-set compatibility disabled. Compare normalized results
per family, not wire ordering. This fixture covers concrete operators and
unmodified nested references. It does not test operators on symbolic names,
cycles, indirect membership, AS-origin expansion, or server completeness.
See [RFC 2622 §2](https://www.rfc-editor.org/rfc/rfc2622.html#section-2),
[RFC 4012 §4.2](https://www.rfc-editor.org/rfc/rfc4012.html#section-4.2)
and [IRRd recursive queries](https://irrd.readthedocs.io/en/stable/users/queries/whois/#irrd-style-queries).

# swift-irrd-client

`IRRdClient` is a Swift library for querying IRRd over its compact TCP
Whois protocol. Use `IRRdASSetClient` to resolve an AS-set to member ASNs
and `IRRdOriginRouteClient` to look up IPv4 or IPv6 route-object prefixes
for those ASNs. To match announcements against a route-set, use
`IRRdRouteSetClient`. For compact protocol replies, use
`IRRdSessionClient`.

The package has no executable. The `IRRdClient` target does not build or link
Argument Parser; SwiftPM resolves it for other targets declared by `swift-cidr`.
The `asroutes` CLI is the first consumer of this library.

## Add IRRdClient to a Swift package

For the 0.3 release line, add the repository as a dependency and the
`IRRdClient` product to your target. This example also uses types from
`swift-cidr` directly:

```swift
dependencies: [
    .package(
        url: "https://github.com/RouteObjects/swift-irrd-client.git",
        .upToNextMinor(from: "0.3.0")
    ),
    .package(
        url: "https://github.com/RouteObjects/swift-cidr.git",
        .upToNextMinor(from: "0.11.0")
    ),
],
targets: [
    .target(
        name: "MyApp",
        dependencies: [
            .product(name: "IRRdClient", package: "swift-irrd-client"),
            .product(name: "CIDR", package: "swift-cidr"),
        ]
    ),
]
```

The example below imports `CIDR`, so the manifest declares it directly.
If your module only imports `IRRdClient`, it needs only the
`swift-irrd-client` dependency and `IRRdClient` product.

The example requires a `0.3.x` Git tag and does not accept `0.4.0`.
To try the library locally before tagging, replace **only** the
`swift-irrd-client` URL declaration with
`.package(path: "../swift-irrd-client")`; the product and import stay the same.

If you use `.upToNextMinor(from: "0.2.0")`, change the minimum to
`"0.3.0"` to use route-sets. See the
[0.3.0 release notes](Documentation/ReleaseNotes/0.3.0.md) for details.
For the AS-set API introduced in 0.2.0, see the
[0.2.0 release notes](Documentation/ReleaseNotes/0.2.0.md).
Moving from the library bundled with `asroutes` 0.2.0? See the
[0.1.0 release notes](Documentation/ReleaseNotes/0.1.0.md) for the import
and configuration changes.

## Look up origin prefixes

```swift
import CIDR
import IRRdClient

func ipv4Snapshot() async throws -> [ASOriginIPv4Routes] {
    let client = IRRdOriginRouteClient(configuration: .init(host: "rr.ntt.net"))
    let origins = [AutonomousSystemNumber(701), AutonomousSystemNumber(3356)]
    return try await client.ipv4Routes(for: origins)
}
```

`ipv6Routes(for:)` works the same way and returns `[ASOriginIPv6Routes]`.
Each result carries an ASN and its prefixes. Distinct ASNs keep first-seen
order, including ASNs with no visible prefixes. Within each ASN, the client
removes exact duplicates and sorts numerically while retaining covered
more-specifics. A failed lookup throws instead of returning a partial snapshot.

`ASOriginIPv4Routes` and `ASOriginIPv6Routes` specialize
`ASOriginIPRoutes<Family>` for `V4` and `V6`. A shared family parameter
allows algorithms that cannot mix IPv4 addresses with IPv6 route sets:

```swift
func isCovered<Family: IPAddressFamily>(
    _ address: IPAddress<Family>, by routes: ASOriginIPRoutes<Family>
) -> Bool {
    routes.prefixes.contains { $0.contains(address: address) }
}
```

## Resolve AS-set membership

`IRRdASSetClient`, new in 0.2.0, asks IRRd to expand one AS-set
recursively and returns distinct
`AutonomousSystemNumber` values in numeric order. Membership has no IP
address family. To obtain prefixes, pass the members to the origin client:

```swift
import IRRdClient

// Use a lab IRRd endpoint loaded with the AS-LAB fixture in source LABA.
func labIPv4Routes(host: String, port: Int) async throws -> [ASOriginIPv4Routes] {
    let config = IRRdSessionConfiguration(host: host, port: port, sources: ["LABA"])
    let name = try ASSetName("AS-LAB")
    let result = try await IRRdASSetClient(configuration: config).resolveASSet(name)
    // AS-LAB: result.members contains AS64496 and AS64497, in that order.
    return try await IRRdOriginRouteClient(configuration: config).ipv4Routes(for: result.members)
}
```

The membership lookup sends one data query (`!iAS-LAB,1`); the server, not
the Swift client, follows nested sets. The result records the normalized
`name`, configured `host` and `port`, and effective ordered `selectedSources`.
These describe the query, not the source or traversal path of each member.
The origin lookup opens a separate session; together the calls are not an
atomic database snapshot.

`ASSetName` validates an AS-set operand before I/O; it does not verify that
an object of that class exists on the server. An empty or not-found reply
means *no visible members*. It does not distinguish a missing root from an
empty expansion. A malformed member or exceeded limit fails the lookup
without returning partial membership.

## Resolve route-set selectors

New in 0.3.0, `IRRdRouteSetClient.resolveRouteSet(_:)` tells you **which
announcements match** without a separate origin lookup. It returns a
`RouteSetResolution` with two arrays from one recursive query:
`ipv4Selectors` contains `NetworkPrefixRange<V4>` values and
`ipv6Selectors` contains `NetworkPrefixRange<V6>` values.

```swift
import CIDR
import IRRdClient

// Use a lab endpoint loaded with RS-LAB in source LABA.
func matchesLab(_ announcement: IPv4Network, host: String, port: Int) async throws -> Bool {
    let config = IRRdSessionConfiguration(host: host, port: port, sources: ["LABA"])
    let client = IRRdRouteSetClient(configuration: config)
    let result = try await client.resolveRouteSet(RouteSetName("RS-LAB"))
    return result.ipv4Selectors.contains { $0.contains(announcement) }
}
```

A bare CIDR matches only itself. The client accepts aligned CIDRs with
`^+`, `^-`, `^n` and `^n-m`, preserving the base and inclusive length
bounds without enumerating subnets. Each family is sorted numerically by
base, base length, minimum and maximum. Only identical predicates collapse;
overlapping selectors remain independent. In RS-LAB, `192.0.2.0/25^28`
adds `192.0.2.16/28` but not `192.0.2.128/28`.

`RouteSetName` accepts one to five colon-separated components with at least
one `RS-` name and otherwise canonical AS numbers. It excludes `RS-ANY`.
An unaligned base, invalid bound, host-length `^-`, or symbolic member
in the reply fails the whole lookup, including the other family.

[IRRd performs the recursion](https://irrd.readthedocs.io/en/stable/users/queries/whois/#irrd-style-queries)
for `!iRS-LAB,1` and may expand AS members into prefixes. The client validates
only the concrete terms it receives. The result records `name`, `host`,
`port` and `selectedSources`, not individual membership paths or provenance.
Empty and not-found replies mean no visible selectors. A server with
`compatibility.ipv4_only_route_set_members` enabled can omit IPv6; an empty
array does not establish that no IPv6 members exist.

## Read compact replies

```swift
import IRRdClient

func members(of key: IRRdSetKey, at endpoint: IRRdSessionConfiguration) async throws -> IRRdResponse {
    let client = IRRdSessionClient(configuration: endpoint, clientID: "example")
    let batch = try await client.execute([.recursiveMembers(key)]) { _, response in response }
    return batch.values[0] // One request produces one framed response.
}
```

The session API supports IPv4 origin (`!g`), IPv6 origin (`!6`), and
server-recursive set membership (`!i…,1`). Batches preserve command order,
and carry the effective list of sources. `IRRdSetKey` validates a wire
operand, not the full RPSL set grammar; the caller interprets the members.
The session exposes empty and not-found as distinct replies, whereas the
typed origin API interprets both as no visible prefixes for the requested ASN.

## Session defaults and limits

`IRRdSessionConfiguration()` uses `rr.ntt.net:43`, the server-selected
sources, a 10-second connect timeout, and a 30-second timeout per complete
response. The payload limits are 32 MiB per response and 64 MiB per session.
The limits count announced payload bytes, including the final LF. Provide an
ordered `sources` list when source selection matters to the comparison.

Both set clients default to 100,000 received member tokens and a 60-second
deadline for the entire lookup, including parsing and sorting. Repeated tokens
count before deduplication, with one budget across both route-set families.
Configure these with `maximumMemberTokens` and `operationTimeout`.

Port 43 is plaintext and unauthenticated. An IRR route object records
registered intent, not a route observed in live BGP. IRR databases change
and their authority varies. The compact origin queries return prefixes
without per-prefix source provenance.

## Development

The package uses Swift tools 6.2, Swift 6 mode, and minimum Apple deployment
targets of macOS 15 and iOS 18. Its development lockfile pins `swift-cidr`
0.11.0 and SwiftNIO 2.104.0. From this package's root:

```sh
swift build --target IRRdClient
./scripts/test.sh
python3 Tests/Fixtures/AS-LAB/verify.py
python3 Tests/Fixtures/RS-LAB/verify.py
```

The regression suite uses a loopback peer rather than a live public IRR.
The [AS-LAB fixture](Tests/Fixtures/AS-LAB/README.md) provides a reproducible
set with nested membership and prefixes shared between origins.
The [RS-LAB fixture](Tests/Fixtures/RS-LAB/README.md) records expected IPv4
and IPv6 selectors and announcement matches for a nested route-set. The
loopback test checks a scripted mixed reply against these independent
expectations; it does not test a live server's expansion of the RPSL objects.

## License

Apache License 2.0. See [LICENSE](LICENSE) and
[third-party notices](THIRD_PARTY_NOTICES.txt).

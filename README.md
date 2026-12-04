# swift-irrd-client

`IRRdClient` is a Swift library for querying IRRd over its compact TCP
Whois protocol. Use `IRRdOriginRouteClient` to look up typed IPv4 or IPv6
prefixes by origin ASN. Use `IRRdSessionClient` when you need compact
query replies, for example to distinguish an empty answer from a missing set.
The package has no executable. The `IRRdClient` target does not build or link
Argument Parser; SwiftPM resolves it for other targets declared by `swift-cidr`.
The `asroutes` CLI is the first consumer of this library.

## Add IRRdClient to a Swift package

For the 0.1 release line, add the repository as a dependency and the
`IRRdClient` product to your target. This example also uses types from
`swift-cidr` directly:

```swift
dependencies: [
    .package(
        url: "https://github.com/RouteObjects/swift-irrd-client.git",
        .upToNextMinor(from: "0.1.0")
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

SwiftPM resolves the versioned example from a Git tag: the requirement
accepts `0.1.x` updates but not `0.2.0`. To try an untagged checkout,
replace **only** the `swift-irrd-client` URL declaration with
`.package(path: "../swift-irrd-client")`; the product and import stay the same.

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
swift test
python3 Tests/Fixtures/AS-LAB/verify.py
```

The regression suite uses a loopback peer rather than a live public IRR.
The [AS-LAB fixture](Tests/Fixtures/AS-LAB/README.md) provides a reproducible
set with nested membership and prefixes shared between origins.

## License

Apache License 2.0. See [LICENSE](LICENSE) and
[third-party notices](THIRD_PARTY_NOTICES.txt).

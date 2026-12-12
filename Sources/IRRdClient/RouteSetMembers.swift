//===----------------------------------------------------------------------===//
//
// This source file is part of the swift-irrd-client project.
//
// Copyright (c) 2026 Craig A. Munro
//
// Licensed under the Apache License, Version 2.0.
// See the LICENSE file for details.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import CIDR

struct RouteSetMembers: Sendable {
    let ipv4: [NetworkPrefixRange<V4>]
    let ipv6: [NetworkPrefixRange<V6>]

    static func parse(
        _ payload: String,
        maximumMemberTokens: Int,
        checkProgress: () throws -> Void
    ) throws -> Self {
        var ipv4 = Set<NetworkPrefixRange<V4>>()
        var ipv6 = Set<NetworkPrefixRange<V6>>()

        // CHANGE: A single recursive response can mix families. Count every token
        // against one budget and reject the entire reply if either family is invalid.
        try scanSetMembers(
            payload,
            maximumMemberTokens: maximumMemberTokens,
            maximumTokenBytes: 57,  // Up to 45 IPv6 bytes, /128 and ^128-128.
            limitError: IRRdRouteSetClientError.memberLimitExceeded(limit: maximumMemberTokens),
            invalidMember: IRRdRouteSetClientError.invalidMember(position:),
            checkProgress: checkProgress
        ) { token in
            let text = String(decoding: token, as: UTF8.self)
            if text.contains(":") {
                guard let selector: NetworkPrefixRange<V6> = parseSelector(text) else { return false }
                ipv6.insert(selector)
            } else {
                guard let selector: NetworkPrefixRange<V4> = parseSelector(text) else { return false }
                ipv4.insert(selector)
            }
            return true
        }
        return try Self(
            ipv4: sortedSetMembers(ipv4, checkProgress: checkProgress, by: precedes),
            ipv6: sortedSetMembers(ipv6, checkProgress: checkProgress, by: precedes)
        )
    }

    private static func parseSelector<F: IPAddressFamily>(_ token: String) -> NetworkPrefixRange<F>? {
        let parts = token.split(separator: "^", maxSplits: 1, omittingEmptySubsequences: false)
        // CHANGE: Require an explicit length and check host bits before projecting
        // to a network. Masking an unaligned base could silently change the policy.
        guard parts[0].contains("/"), let address = IPAddress<F>(String(parts[0]), policy: .strict),
            address.address == address.network.prefix
        else { return nil }
        let base = address.network
        guard parts.count == 2 else { return base.exactly(base.prefixLength.intValue) }

        switch parts[1] {
        case "+": return base^+
        case "-": return base^-
        default:
            let bounds = parts[1].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            guard let lower = PrefixLength<F>(String(bounds[0])) else { return nil }
            guard bounds.count == 2 else { return base.exactly(lower.intValue) }
            guard let upper = PrefixLength<F>(String(bounds[1])) else { return nil }
            // CHANGE: The failable initializer rejects reversed bounds without
            // constructing a potentially invalid Swift ClosedRange.
            return NetworkPrefixRange(network: base, lowerPrefixLength: lower, upperPrefixLength: upper)
        }
    }

    private static func precedes<F: IPAddressFamily>(_ lhs: NetworkPrefixRange<F>, _ rhs: NetworkPrefixRange<F>) -> Bool
    {
        if lhs.network.prefix != rhs.network.prefix { return lhs.network.prefix < rhs.network.prefix }
        if lhs.network.prefixLength != rhs.network.prefixLength {
            return lhs.network.prefixLength < rhs.network.prefixLength
        }
        if lhs.lowerPrefixLength != rhs.lowerPrefixLength { return lhs.lowerPrefixLength < rhs.lowerPrefixLength }
        return lhs.upperPrefixLength < rhs.upperPrefixLength
    }
}

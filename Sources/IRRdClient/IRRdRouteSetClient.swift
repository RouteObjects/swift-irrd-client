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
import Foundation

/// The visible announcement selectors from one recursive route-set reply.
///
/// Both families share a query context. Within each family selectors are distinct
/// and sorted by network bits, base length, lower bound, then upper bound.
public struct RouteSetResolution: Sendable, Equatable {
    /// The normalized root name submitted to the server.
    public let name: RouteSetName
    /// IPv4 announcement selectors, including exact matches and overlapping ranges.
    public let ipv4Selectors: [NetworkPrefixRange<V4>]
    /// IPv6 announcement selectors. A server may suppress IPv6 results.
    public let ipv6Selectors: [NetworkPrefixRange<V6>]
    /// The configured endpoint hostname, after trimming surrounding whitespace.
    public let host: String
    /// The configured endpoint port.
    public let port: Int
    /// The ordered sources acknowledged for this session, not per-member provenance.
    public let selectedSources: [String]
}

/// Domain errors specific to route-set names, membership payloads and resolution budgets.
public enum IRRdRouteSetClientError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The operand is outside the client's strict route-set name profile.
    case invalidName
    /// A token is not a supported concrete prefix selector. Positions are one-based.
    case invalidMember(position: Int)
    /// The received token count, before deduplication, exceeded the configured ceiling.
    case memberLimitExceeded(limit: Int)
    /// The entire lookup, including parsing and sorting, exceeded its time budget.
    case operationTimedOut

    public var description: String {
        switch self {
        case .invalidName: "Invalid route-set name"
        case .invalidMember(let position): "Invalid route-set member at token \(position)"
        case .memberLimitExceeded(let limit): "Route-set response exceeded the \(limit)-token limit"
        case .operationTimedOut: "Route-set resolution timed out"
        }
    }
}

/// A typed client for recursive route-set membership on a compact-WHOIS IRRd endpoint.
public struct IRRdRouteSetClient: Sendable {
    /// The endpoint, source selection, response deadlines and byte ceilings.
    public let configuration: IRRdSessionConfiguration
    /// Maximum number of received tokens across both families, counting repeated occurrences.
    public let maximumMemberTokens: Int
    /// Monotonic time budget for the complete operation, in addition to session deadlines.
    public let operationTimeout: Duration

    /// Creates a client. Limits are checked before opening a connection.
    /// A zero token limit accepts only empty answers. Timeouts must fit positive Int64 nanoseconds.
    public init(
        configuration: IRRdSessionConfiguration = .init(),
        maximumMemberTokens: Int = 100_000,
        operationTimeout: Duration = .seconds(60)
    ) {
        self.configuration = configuration
        self.maximumMemberTokens = maximumMemberTokens
        self.operationTimeout = operationTimeout
    }

    /// Resolves one route-set with a single server-recursive query.
    ///
    /// Bare prefixes match exactly. Concrete RPSL length operators are preserved as
    /// inclusive bounds, never expanded into subnets. An invalid or symbolic member in
    /// either family fails the whole lookup. Empty and not-found replies have no visible
    /// selectors; compact replies cannot establish completeness or membership paths.
    /// - Throws: ``IRRdRouteSetClientError``, ``IRRdSessionError``, or `CancellationError`.
    public func resolveRouteSet(_ name: RouteSetName) async throws -> RouteSetResolution {
        let query = IRRdSetQuery(
            configuration: configuration, maximumMemberTokens: maximumMemberTokens, operationTimeout: operationTimeout)
        let result = try await query.execute(
            name.key, timeoutError: IRRdRouteSetClientError.operationTimedOut, parse: RouteSetMembers.parse)
        return RouteSetResolution(
            name: name,
            ipv4Selectors: result.members.ipv4,
            ipv6Selectors: result.members.ipv6,
            host: configuration.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: configuration.port,
            selectedSources: result.selectedSources
        )
    }
}

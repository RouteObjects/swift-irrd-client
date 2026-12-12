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

/// The visible terminal ASNs of one server-recursive AS-set query.
public struct ASSetResolution: Sendable, Equatable {
    /// The normalized root name submitted to the server.
    public let name: ASSetName
    /// Distinct members in numeric order. An empty answer does not prove the root is absent.
    public let members: [AutonomousSystemNumber]
    /// The configured endpoint hostname, after trimming surrounding whitespace.
    public let host: String
    /// The configured endpoint port.
    public let port: Int
    /// The ordered sources acknowledged for this session, not per-member provenance.
    public let selectedSources: [String]
}

/// Domain errors specific to AS-set names, membership payloads and resolution budgets.
public enum IRRdASSetClientError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The operand is outside the client's strict AS-set name profile.
    case invalidName
    /// A token is not a canonical AS-prefixed asplain number. Positions are one-based.
    case invalidMember(position: Int)
    /// The received token count, before deduplication, exceeded the configured ceiling.
    case memberLimitExceeded(limit: Int)
    /// The entire lookup, including parsing and sorting, exceeded its time budget.
    case operationTimedOut

    public var description: String {
        switch self {
        case .invalidName: "Invalid AS-set name"
        case .invalidMember(let position): "Invalid AS-set member at token \(position)"
        case .memberLimitExceeded(let limit): "AS-set response exceeded the \(limit)-token limit"
        case .operationTimedOut: "AS-set resolution timed out"
        }
    }
}

/// A typed client for recursive AS-set membership on a compact-WHOIS IRRd endpoint.
public struct IRRdASSetClient: Sendable {
    /// The endpoint, source selection, response deadlines and byte ceilings.
    public let configuration: IRRdSessionConfiguration
    /// Maximum number of received ASN tokens, counting repeated occurrences.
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

    /// Asks the server to recursively expand one AS-set and validates the complete answer.
    ///
    /// A successful empty payload, an empty success, and “not found” all mean no visible
    /// members. The compact answer cannot establish completeness or membership paths.
    /// No origin-prefix queries are performed and no partial answer is returned.
    /// - Throws: ``IRRdASSetClientError``, ``IRRdSessionError``, or `CancellationError`.
    public func resolveASSet(_ name: ASSetName) async throws -> ASSetResolution {
        let query = IRRdSetQuery(
            configuration: configuration, maximumMemberTokens: maximumMemberTokens, operationTimeout: operationTimeout)
        let result = try await query.execute(
            name.key, timeoutError: IRRdASSetClientError.operationTimedOut, parse: ASSetMembers.parse)
        return ASSetResolution(
            name: name,
            members: result.members,
            host: configuration.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: configuration.port,
            selectedSources: result.selectedSources
        )
    }
}

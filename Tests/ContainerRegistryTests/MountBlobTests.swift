//===----------------------------------------------------------------------===//
//
// This source file is part of the SwiftContainerPlugin open source project
//
// Copyright (c) 2026 Apple Inc. and the SwiftContainerPlugin project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of SwiftContainerPlugin project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation
@testable import ContainerRegistry
import Testing

// Stands in for a registry and its token server.   Statuses are turned into errors by
// the same code which checks real responses.
private final class FakeRegistry: HTTPClient {
    struct Reply {
        var status: HTTPResponse.Status
        var headers: [HTTPField.Name: String] = [:]
        var body = Data()
        var failure: (any Error)? = nil
        var cancelsTask = false
    }

    /// Requests other than the API check and token requests, in order
    private(set) var requests: [HTTPRequest] = []
    private(set) var tokenRequests: [HTTPRequest] = []
    private var replies: [Reply]
    private let challenge: String?
    private let tokenReply: (HTTPRequest) -> Reply

    init(
        _ replies: [Reply],
        challenge: String? = nil,
        tokenReply: @escaping (HTTPRequest) -> Reply = { _ in
            Reply(status: .ok, body: Data(#"{"token": "secret"}"#.utf8))
        }
    ) {
        self.replies = replies
        self.challenge = challenge
        self.tokenReply = tokenReply
    }

    private func reply(to request: HTTPRequest) throws -> Reply {
        let path = request.url!.path
        if path == "/v2" || path == "/v2/" {
            guard let challenge else { return Reply(status: .ok) }
            return Reply(status: .unauthorized, headers: [.wwwAuthenticate: challenge])
        }
        if path == "/token" {
            tokenRequests.append(request)
            return tokenReply(request)
        }
        requests.append(request)
        guard !replies.isEmpty else {
            Issue.record("Unexpected request: \(request.url!)")
            return Reply(status: .internalServerError)
        }
        return replies.removeFirst()
    }

    private func respond(to request: HTTPRequest, expecting status: HTTPResponse.Status) throws -> (Data, HTTPResponse)
    {
        let reply = try reply(to: request)
        if reply.cancelsTask { withUnsafeCurrentTask { $0?.cancel() } }
        if let failure = reply.failure { throw failure }

        var response = HTTPResponse(status: reply.status)
        for (name, value) in reply.headers { response.headerFields[name] = value }
        let checked = try URLSession.shared.validateAPIResponseThrowing(
            request: request,
            response: response,
            responseData: reply.body,
            expectingStatus: status
        )
        return (reply.body, checked)
    }

    func executeRequestThrowing(_ request: HTTPRequest, expectingStatus: HTTPResponse.Status) async throws -> (
        Data, HTTPResponse
    ) {
        try respond(to: request, expecting: expectingStatus)
    }

    func executeRequestThrowing(_ request: HTTPRequest, uploading: Data, expectingStatus: HTTPResponse.Status)
        async throws -> (Data, HTTPResponse)
    {
        try respond(to: request, expecting: expectingStatus)
    }
}

private struct DownloadFailed: Error {}

// The blob being mounted is the four bytes "test"
private let blob = Data("test".utf8)
private let blobDigest = "sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"

private func opened(_ session: String) -> FakeRegistry.Reply {
    .init(status: .accepted, headers: [.location: "/v2/destination/blobs/uploads/\(session)?_state=\(session)"])
}

private let created = FakeRegistry.Reply(status: .created)

private func summary(_ requests: [HTTPRequest]) -> [String] {
    requests.map { "\($0.method.rawValue) \($0.url!.path)?\($0.url!.query ?? "")" }
}

private let mountRequest = "POST /v2/destination/blobs/uploads?mount=\(blobDigest)&from=source"
private let plainPost = "POST /v2/destination/blobs/uploads?"
private func upload(_ session: String) -> String {
    "PUT /v2/destination/blobs/uploads/\(session)?_state=\(session)&digest=\(blobDigest)"
}

// Mounts the blob against a fake registry, returning the result and the number of downloads
private func mount(on registry: FakeRegistry) async throws -> (ContentDescriptor?, fetches: Int) {
    let client = try await RegistryClient(
        registry: URL(string: "http://registry.example")!,
        client: registry,
        auth: AuthHandler()
    )
    var fetches = 0
    let result = try await client.mountBlob(
        repository: ImageReference.Repository("destination"),
        digest: ImageReference.Digest(blobDigest),
        fromRepository: ImageReference.Repository("source")
    ) {
        fetches += 1
        return blob
    }
    return (result, fetches)
}

// Intent: containertool mounts base image layers when it can, and copies them as before when it cannot (issue #110)
struct MountBlobTests {
    @Test func testMountedBlobIsNotDownloaded() async throws {
        let registry = FakeRegistry([.init(status: .created, headers: [.dockerContentDigest: blobDigest])])

        let (result, fetches) = try await mount(on: registry)

        #expect(result == nil)
        #expect(fetches == 0)
        #expect(summary(registry.requests) == [mountRequest])
    }

    @Test func testUploadSessionOpenedByMountIsUsed() async throws {
        let registry = FakeRegistry([opened("first"), created])

        let (result, fetches) = try await mount(on: registry)

        #expect(result?.digest == blobDigest)
        #expect(result?.size == 4)
        #expect(fetches == 1)
        #expect(summary(registry.requests) == [mountRequest, upload("first")])
    }

    @Test func testFailedUploadIsRetriedOnceWithoutAnotherDownload() async throws {
        let registry = FakeRegistry([opened("first"), .init(status: .notFound), opened("second"), created])

        let (result, fetches) = try await mount(on: registry)

        #expect(result?.digest == blobDigest)
        #expect(fetches == 1)
        #expect(summary(registry.requests) == [mountRequest, upload("first"), plainPost, upload("second")])
    }

    @Test(arguments: [
        FakeRegistry.Reply(status: .unauthorized, headers: [.wwwAuthenticate: #"Basic realm="registry""#]),
        FakeRegistry.Reply(status: .forbidden),
        // An upload session without a location cannot be used
        FakeRegistry.Reply(status: .accepted),
    ])
    fileprivate func testRefusedMountIsCopied(refusal: FakeRegistry.Reply) async throws {
        let registry = FakeRegistry([refusal, opened("second"), created])

        let (result, fetches) = try await mount(on: registry)

        #expect(result?.digest == blobDigest)
        #expect(fetches == 1)
        #expect(summary(registry.requests) == [mountRequest, plainPost, upload("second")])
    }

    @Test func testDifferentDigestFromMountIsCopied() async throws {
        let other = "sha256:" + String(repeating: "a", count: 64)
        let registry = FakeRegistry([
            .init(status: .created, headers: [.dockerContentDigest: other]), opened("second"), created,
        ])

        let (result, fetches) = try await mount(on: registry)

        #expect(result?.digest == blobDigest)
        #expect(fetches == 1)
        #expect(summary(registry.requests) == [mountRequest, plainPost, upload("second")])
    }

    @Test func testFailedDownloadIsNotRepeated() async throws {
        let registry = FakeRegistry([opened("first")])
        let client = try await RegistryClient(registry: URL(string: "http://registry.example")!, client: registry)
        var fetches = 0

        await #expect(throws: DownloadFailed.self) {
            _ = try await client.mountBlob(
                repository: ImageReference.Repository("destination"),
                digest: ImageReference.Digest(blobDigest),
                fromRepository: ImageReference.Repository("source")
            ) {
                fetches += 1
                throw DownloadFailed()
            }
        }
        #expect(fetches == 1)
        #expect(summary(registry.requests) == [mountRequest])
    }

    @Test func testCancelledMountIsNotCopied() async {
        let outcome = await Task {
            let registry = FakeRegistry([
                .init(status: .created, failure: URLError(.cancelled), cancelsTask: true)
            ])
            do {
                _ = try await mount(on: registry)
                return "finished"
            } catch {
                return "\(type(of: error)) after \(registry.requests.count) requests"
            }
        }
        .value

        #expect(outcome == "CancellationError after 1 requests")
    }

    @Test func testCancelledUploadIsNotRetried() async {
        let outcome = await Task {
            let registry = FakeRegistry([
                opened("first"), .init(status: .created, failure: URLError(.cancelled), cancelsTask: true),
            ])
            do {
                _ = try await mount(on: registry)
                return "finished"
            } catch {
                return "\(type(of: error)) after \(registry.requests.count) requests"
            }
        }
        .value

        #expect(outcome == "CancellationError after 2 requests")
    }

    @Test func testTokenRequestAsksForDestinationThenSource() async throws {
        let registry = FakeRegistry(
            [created],
            challenge: #"Bearer realm="http://registry.example/token",service="registry""#
        )

        let (result, _) = try await mount(on: registry)

        #expect(result == nil)
        let request = try #require(registry.tokenRequests.first)
        let query = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: true)?.queryItems)
        #expect(
            query.filter { $0.name == "scope" }.map(\.value) == [
                "repository:destination:push,pull", "repository:source:pull",
            ]
        )
        #expect(registry.requests.first?.headerFields[.authorization] == "Bearer secret")
    }

    @Test func testRefusedTokenIsCopied() async throws {
        // The token server will not grant access to the source repository
        let registry = FakeRegistry(
            [opened("second"), created],
            challenge: #"Bearer realm="http://registry.example/token",service="registry""#
        ) { request in
            if request.url!.query!.contains("source") { return .init(status: .badRequest) }
            return .init(status: .ok, body: Data(#"{"token": "secret"}"#.utf8))
        }

        let (result, fetches) = try await mount(on: registry)

        #expect(result?.digest == blobDigest)
        #expect(fetches == 1)
        #expect(registry.tokenRequests.first?.url?.query?.contains("repository:source:pull") == true)
        #expect(summary(registry.requests) == [plainPost, upload("second")])
    }
}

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
@testable import ContainerRegistry
@testable import containertool
import Testing

private let baseLayer = Data("base layer".utf8)
private let baseLayerDigest = "\(ImageReference.Digest(of: baseLayer))"

private final class FakeSource: ImageSource {
    private(set) var fetchedBlobs: [String] = []

    func getBlob(repository: ImageReference.Repository, digest: ImageReference.Digest) async throws -> Data {
        fetchedBlobs.append("\(digest)")
        return baseLayer
    }

    func getManifest(repository: ImageReference.Repository, reference: any ImageReference.Reference) async throws -> (
        ImageManifest, ContentDescriptor
    ) {
        let layer = ContentDescriptor(mediaType: "layer", digest: baseLayerDigest, size: Int64(baseLayer.count))
        let config = ContentDescriptor(mediaType: "config", digest: baseLayerDigest, size: 0)
        return (ImageManifest(config: config, layers: [layer]), config)
    }

    func getIndex(repository: ImageReference.Repository, reference: any ImageReference.Reference) async throws
        -> ImageIndex
    {
        throw "This image has no index"
    }

    func getImageConfiguration(forImage image: ImageReference, digest: ImageReference.Digest) async throws
        -> ImageConfiguration
    {
        ImageConfiguration(architecture: "amd64", os: "linux", rootfs: .init(diff_ids: [baseLayerDigest]))
    }
}

private final class FakeDestination: ImageDestination {
    private(set) var mounts: [String] = []

    func blobExists(repository: ImageReference.Repository, digest: ImageReference.Digest) async throws -> Bool {
        false
    }

    func mountBlob(
        repository: ImageReference.Repository,
        digest: ImageReference.Digest,
        fromRepository sourceRepository: ImageReference.Repository,
        fetch: () async throws -> Data
    ) async throws -> ContentDescriptor? {
        mounts.append("\(digest) from \(sourceRepository) to \(repository)")
        return nil
    }

    func putBlob(repository: ImageReference.Repository, mediaType: String, data: Data) async throws
        -> ContentDescriptor
    {
        ContentDescriptor(mediaType: mediaType, digest: "\(ImageReference.Digest(of: data))", size: Int64(data.count))
    }

    func putBlob<Body: Encodable>(repository: ImageReference.Repository, mediaType: String, data: Body) async throws
        -> ContentDescriptor
    {
        try await putBlob(repository: repository, mediaType: mediaType, data: try JSONEncoder().encode(data))
    }

    func putManifest(
        repository: ImageReference.Repository,
        reference: (any ImageReference.Reference)?,
        manifest: ImageManifest
    ) async throws -> ContentDescriptor {
        ContentDescriptor(mediaType: "manifest", digest: baseLayerDigest, size: 0)
    }

    func putIndex(
        repository: ImageReference.Repository,
        reference: (any ImageReference.Reference)?,
        index: ImageIndex
    ) async throws -> ContentDescriptor {
        ContentDescriptor(mediaType: "index", digest: baseLayerDigest, size: 0)
    }
}

private func publish(base: String, destination destinationImage: String) async throws -> (FakeSource, FakeDestination) {
    let executable = FileManager.default.temporaryDirectory.appendingPathComponent("payload-\(UUID().uuidString)")
    try Data("payload".utf8).write(to: executable)
    defer { try? FileManager.default.removeItem(at: executable) }

    let source = FakeSource()
    let destination = FakeDestination()
    _ = try await publishContainerImage(
        baseImage: ImageReference(fromString: base),
        destinationImage: ImageReference(fromString: destinationImage),
        source: source,
        destination: destination,
        architecture: "amd64",
        os: "linux",
        entrypoint: nil,
        cmd: [],
        additionalEnv: [],
        resources: [],
        tag: nil,
        verbose: false,
        executableURL: executable
    )
    return (source, destination)
}

// Intent: base image layers are mounted only when both images are on the same registry (issue #110)
struct PublishMountTests {
    @Test func testBaseLayerIsMountedWithinOneRegistry() async throws {
        let (source, destination) = try await publish(
            base: "registry.example.com/base",
            destination: "registry.example.com/app"
        )

        #expect(destination.mounts == ["\(baseLayerDigest) from base to app"])
        #expect(source.fetchedBlobs == [])
    }

    @Test func testBaseLayerIsCopiedBetweenRegistries() async throws {
        let (source, destination) = try await publish(
            base: "registry.example.com/base",
            destination: "other.example.com/app"
        )

        #expect(destination.mounts == [])
        #expect(source.fetchedBlobs == [baseLayerDigest])
    }
}

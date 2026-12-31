//===----------------------------------------------------------------------===//
//
// This source file is part of the SwiftContainerPlugin open source project
//
// Copyright (c) 2024 Apple Inc. and the SwiftContainerPlugin project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of SwiftContainerPlugin project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import struct Foundation.Data
import ContainerRegistry

extension ImageSource {
    /// Copies a blob to a repository on another client, mounting it if possible.
    /// - Parameters:
    ///   - digest: The digest of the blob to copy.
    ///   - sourceRepository: The repository from which the blob should be copied.
    ///   - destClient: The client to which the blob should be copied.
    ///   - destRepository: The repository on this registry to which the blob should be copied.
    ///   - mountIfPossible: Try to mount the blob before copying it.   Only valid if both repositories
    ///     are on the same registry.
    /// - Throws: If the copy cannot be completed.
    func copyBlob(
        digest: ImageReference.Digest,
        fromRepository sourceRepository: ImageReference.Repository,
        toClient destClient: ImageDestination,
        toRepository destRepository: ImageReference.Repository,
        mountIfPossible: Bool
    ) async throws {
        if try await destClient.blobExists(repository: destRepository, digest: digest) {
            log("Layer \(digest): already exists")
            return
        }

        let fetch = { () async throws -> Data in
            log("Layer \(digest): fetching")
            let blob = try await self.getBlob(repository: sourceRepository, digest: digest)
            log("Layer \(digest): pushing")
            return blob
        }

        let uploaded: ContentDescriptor?
        if mountIfPossible {
            uploaded = try await destClient.mountBlob(
                repository: destRepository,
                digest: digest,
                fromRepository: sourceRepository,
                fetch: fetch
            )
        } else {
            uploaded = try await destClient.putBlob(repository: destRepository, data: try await fetch())
        }

        guard let uploaded else {
            log("Layer \(digest): mounted")
            return
        }
        log("Layer \(digest): done")

        guard "\(digest)" == uploaded.digest else {
            throw RegistryClientError.digestMismatch(expected: "\(digest)", registry: uploaded.digest)
        }
    }
}

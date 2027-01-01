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
import class Foundation.FileHandle
import struct Foundation.URL
import struct Foundation.URLQueryItem
import HTTPTypes

extension RegistryClient: ImageDestination {
    // Internal helper method to initiate a blob upload in 'two shot' mode
    func startBlobUploadSession(repository: ImageReference.Repository) async throws -> URL {
        // Upload in "two shot" mode.
        // See https://github.com/opencontainers/distribution-spec/blob/main/spec.md#post-then-put
        // - POST to obtain a session ID.
        // - Do not include the digest.
        // Response will include a 'Location' header telling us where to PUT the blob data.
        let httpResponse = try await executeRequestThrowing(
            .post(repository, path: "blobs/uploads/"),
            expectingStatus: .accepted,  // expected response code for a "two-shot" upload
            decodingErrors: [.notFound]
        )

        return try uploadLocation(from: httpResponse.response)
    }

    // The URL of the upload session which a response has opened
    private func uploadLocation(from response: HTTPResponse) throws -> URL {
        guard let location = response.headerFields[.location] else {
            throw HTTPClientError.missingResponseHeader("Location")
        }

        guard let locationURL = URL(string: location) else {
            throw RegistryClientError.invalidUploadLocation("\(location)")
        }

        // The location may be either an absolute URL or a relative URL
        // If it is relative we need to make it absolute
        guard locationURL.host != nil else {
            guard let absoluteURL = URL(string: location, relativeTo: registryURL) else {
                throw RegistryClientError.invalidUploadLocation("\(location)")
            }
            return absoluteURL
        }

        return locationURL
    }

    /// Checks whether a blob exists.
    ///
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - digest: Digest of the requested blob.
    /// - Returns: True if the blob exists, otherwise false.
    /// - Throws: If the destination encounters an error.
    public func blobExists(
        repository: ImageReference.Repository,
        digest: ImageReference.Digest
    ) async throws -> Bool {
        do {
            let _ = try await executeRequestThrowing(
                .head(repository, path: "blobs/\(digest)"),
                decodingErrors: [.notFound]
            )
            return true
        } catch HTTPClientError.unexpectedStatusCode(status: .notFound, _, _) { return false }
    }

    /// Uploads a blob to the registry.
    ///
    /// This function uploads a blob of unstructured data to the registry.
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - mediaType: mediaType field for returned ContentDescriptor.
    ///       On the wire, all blob uploads are `application/octet-stream'.
    ///   - data: Object to be uploaded.
    /// - Returns: An ContentDescriptor object representing the
    ///            uploaded blob.
    /// - Throws: If the blob cannot be encoded or the upload fails.
    public func putBlob(
        repository: ImageReference.Repository,
        mediaType: String = "application/octet-stream",
        data: Data
    ) async throws -> ContentDescriptor {
        // Ask the server to open a session and tell us where to upload our data
        let location = try await startBlobUploadSession(repository: repository)
        return try await uploadBlob(repository: repository, mediaType: mediaType, data: data, to: location)
    }

    // Uploads a blob to an open upload session
    private func uploadBlob(
        repository: ImageReference.Repository,
        mediaType: String,
        data: Data,
        to location: URL
    ) async throws -> ContentDescriptor {
        // Append the digest to the upload location, as the specification requires.
        // The server's URL is arbitrary and might already contain query items which we must not overwrite.
        // The URL could even point to a different host.
        let digest = ImageReference.Digest(of: data)
        let uploadURL = location.appending(queryItems: [.init(name: "digest", value: "\(digest)")])

        let httpResponse = try await executeRequestThrowing(
            // All blob uploads have Content-Type: application/octet-stream on the wire, even if mediatype is different
            .put(repository, url: uploadURL, contentType: "application/octet-stream"),
            uploading: data,
            expectingStatus: .created,
            decodingErrors: [.badRequest, .notFound]
        )

        // The registry could compute a different digest and we should use its value
        // as the canonical digest for linking blobs.   If the registry sends a digest we
        // should check that it matches our locally-calculated digest.
        if let serverDigest = httpResponse.response.headerFields[.dockerContentDigest] {
            assert("\(digest)" == serverDigest)
        }
        return .init(mediaType: mediaType, digest: "\(digest)", size: Int64(data.count))
    }

    /// Mounts a blob held by another repository on this registry, uploading it if the registry does not mount it.
    ///
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - digest: Digest of the blob.
    ///   - sourceRepository: Name of the repository which already holds the blob.
    ///   - fetch: Returns the blob's data.   It is only called if the blob has to be uploaded, and at most once.
    /// - Returns: `nil` if the blob was mounted, otherwise a ContentDescriptor representing the uploaded blob.
    /// - Throws: If the blob cannot be mounted and fetching or uploading it fails.
    public func mountBlob(
        repository: ImageReference.Repository,
        digest: ImageReference.Digest,
        fromRepository sourceRepository: ImageReference.Repository,
        fetch: () async throws -> Data
    ) async throws -> ContentDescriptor? {
        let uploadSession: URL?

        // Mounting only saves time, so no failure to mount is an error.   Nothing but the mount request
        // belongs in this do block, so that a failed download is never mistaken for a refused mount.
        do {
            guard
                let location = try await requestMount(
                    repository: repository,
                    digest: digest,
                    fromRepository: sourceRepository
                )
            else { return nil }
            uploadSession = location
        } catch {
            try Task.checkCancellation()
            warn("Layer \(digest): not mounted, copying: \(error)")
            uploadSession = nil
        }

        let data = try await fetch()

        if let uploadSession {
            do {
                return try await uploadBlob(
                    repository: repository,
                    mediaType: "application/octet-stream",
                    data: data,
                    to: uploadSession
                )
            } catch {
                // The session was opened before the download started, so it could have expired since.
                try Task.checkCancellation()
                warn("Layer \(digest): upload failed, retrying: \(error)")
            }
        }

        return try await putBlob(repository: repository, data: data)
    }

    // ContainerRegistry has no logger, and these failures are recovered from, so they cannot be thrown
    private func warn(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }

    // Returns nil if the blob was mounted.   If the registry did not mount it but opened a session
    // to which it can be uploaded, returns the session's URL.
    private func requestMount(
        repository: ImageReference.Repository,
        digest: ImageReference.Digest,
        fromRepository sourceRepository: ImageReference.Repository
    ) async throws -> URL? {
        // A full URL, because a subpath would have its '?' percent-encoded
        let url = registryURL.distributionEndpoint(forRepository: repository, andEndpoint: "blobs/uploads/")
            .appending(queryItems: [
                .init(name: "mount", value: "\(digest)"),
                .init(name: "from", value: "\(sourceRepository)"),
            ])

        do {
            let httpResponse = try await executeRequestThrowing(
                .post(repository, url: url, pullingFrom: sourceRepository),
                expectingStatus: .created,
                decodingErrors: []
            )
            if let serverDigest = httpResponse.response.headerFields[.dockerContentDigest], serverDigest != "\(digest)"
            {
                throw RegistryClientError.digestMismatch(expected: "\(digest)", registry: serverDigest)
            }
            return nil
        } catch HTTPClientError.unexpectedStatusCode(status: .accepted, let response, _) {
            return try uploadLocation(from: response)
        }
    }

    /// Uploads a blob to the registry.
    ///
    /// This function converts an encodable blob to an `application/octet-stream',
    /// calculates its digest and uploads it to the registry.
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - mediaType: mediaType field for returned ContentDescriptor.
    ///       On the wire, all blob uploads are `application/octet-stream'.
    ///   - data: Object to be uploaded.
    /// - Returns: An ContentDescriptor object representing the
    ///            uploaded blob.
    /// - Throws: If the blob cannot be encoded or the upload fails.
    ///
    ///  Some JSON objects, such as ImageConfiguration, are stored
    /// in the registry as plain blobs with MIME type "application/octet-stream".
    /// This function encodes the data parameter and uploads it as a generic blob.
    public func putBlob<Body: Encodable>(
        repository: ImageReference.Repository,
        mediaType: String = "application/octet-stream",
        data: Body
    ) async throws -> ContentDescriptor {
        let encoded = try encoder.encode(data)
        return try await putBlob(repository: repository, mediaType: mediaType, data: encoded)
    }

    /// Encodes and uploads an image manifest.
    ///
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - reference: Optional tag to apply to this manifest.
    ///   - manifest: Manifest to be uploaded.
    /// - Returns: An ContentDescriptor object representing the
    ///            uploaded manifest.
    /// - Throws: If the manifest cannot be encoded or the upload fails.
    ///
    /// Manifests are not treated as blobs by the distribution specification.
    /// They have their own MIME types and are uploaded to different
    public func putManifest(
        repository: ImageReference.Repository,
        reference: (any ImageReference.Reference)? = nil,
        manifest: ImageManifest
    ) async throws -> ContentDescriptor {
        // See https://github.com/opencontainers/distribution-spec/blob/main/spec.md#pushing-manifests

        let encoded = try encoder.encode(manifest)
        let digest = ImageReference.Digest(of: encoded)
        let mediaType = manifest.mediaType ?? "application/vnd.oci.image.manifest.v1+json"

        let _ = try await executeRequestThrowing(
            .put(
                repository,
                path: "manifests/\(reference ?? digest)",
                contentType: mediaType
            ),
            uploading: encoded,
            expectingStatus: .created,
            decodingErrors: [.notFound]
        )

        return ContentDescriptor(
            mediaType: mediaType,
            digest: "\(digest)",
            size: Int64(encoded.count)
        )
    }

    /// Encodes and uploads an image index.
    ///
    /// - Parameters:
    ///   - repository: Name of the destination repository.
    ///   - reference: Optional tag to apply to this index.
    ///   - index: Index to be uploaded.
    /// - Returns: An ContentDescriptor object representing the
    ///            uploaded index.
    /// - Throws: If the index cannot be encoded or the upload fails.
    ///
    /// An index is a type of manifest.   Manifests are not treated as blobs
    /// by the distribution specification.   They have their own MIME types
    /// and are uploaded to different endpoint.
    public func putIndex(
        repository: ImageReference.Repository,
        reference: (any ImageReference.Reference)? = nil,
        index: ImageIndex
    ) async throws -> ContentDescriptor {
        // See https://github.com/opencontainers/distribution-spec/blob/main/spec.md#pushing-manifests

        let encoded = try encoder.encode(index)
        let digest = ImageReference.Digest(of: encoded)
        let mediaType = index.mediaType ?? "application/vnd.oci.image.index.v1+json"

        let _ = try await executeRequestThrowing(
            .put(
                repository,
                path: "manifests/\(reference ?? digest)",
                contentType: mediaType
            ),
            uploading: encoded,
            expectingStatus: .created,
            decodingErrors: [.notFound]
        )

        return ContentDescriptor(
            mediaType: mediaType,
            digest: "\(digest)",
            size: Int64(encoded.count)
        )
    }
}

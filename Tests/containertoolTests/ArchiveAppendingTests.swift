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
@testable import Tar
@testable import containertool
import Testing

struct ArchiveAppendingTests {
    // Resource names must be stored as they appear on disk, not percent-encoded as they would be in a URL.
    @Test(arguments: ["plain.txt", "with space.txt", "100%.txt", "caf\u{e9}.txt"])
    func testResourceNames(filename: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let directory = root.appending(path: "sub dir")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = directory.appending(path: filename)
        try Data("test".utf8).write(to: file)

        let tree = try Archive().appendingRecursively(atPath: root.path)
        #expect(tree.members.map(\.header.name) == ["/sub dir", "/sub dir/\(filename)"])
        #expect(tree.members.last?.contents == [UInt8]("test".utf8))

        let single = try Archive().appendingFile(at: file, to: URL(filePath: "/\(filename)"))
        #expect(single.members.map(\.header.name) == ["/\(filename)"])
    }
}

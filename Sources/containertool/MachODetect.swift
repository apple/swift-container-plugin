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

import class Foundation.FileHandle
import struct Foundation.URL

/// Mach-O header
///
/// - https://en.wikipedia.org/wiki/Mach-O
///
/// This struct only defines enough of the Mach-O header to identify a
/// file as a Mach-O binary (a macOS executable) and to distinguish
/// single-architecture binaries from universal ("fat") binaries which
/// contain code for more than one architecture.
struct MachO: Equatable {
    /// Minimum number of bytes needed to identify a Mach-O file:
    /// the magic number at the start of the header.
    static let minHeaderLength = 4

    /// Whether the file contains code for a single architecture or for multiple architectures.
    enum Kind: Equatable {
        /// A Mach-O binary for a single architecture.
        case thin

        /// A universal binary containing Mach-O images for multiple architectures.
        case universal
    }

    var kind: Kind
}

extension MachO {
    /// Mach-O magic numbers, as they appear at the start of the file.
    ///
    /// The 32-bit and 64-bit Mach-O magic numbers (`MH_MAGIC` and `MH_MAGIC_64`)
    /// are stored in the byte order of the architecture for which the binary was
    /// built, so both byte orders are recognised.   Universal binaries store
    /// `FAT_MAGIC` in big-endian byte order, but the byte-swapped forms
    /// (`FAT_CIGAM` and `FAT_CIGAM_64`) are also recognised.
    private static let magics: [(magic: [UInt8], kind: Kind)] = [
        ([0xfe, 0xed, 0xfa, 0xce], .thin),  // MH_MAGIC
        ([0xce, 0xfa, 0xed, 0xfe], .thin),  // MH_CIGAM
        ([0xfe, 0xed, 0xfa, 0xcf], .thin),  // MH_MAGIC_64
        ([0xcf, 0xfa, 0xed, 0xfe], .thin),  // MH_CIGAM_64
        ([0xca, 0xfe, 0xba, 0xbe], .universal),  // FAT_MAGIC
        ([0xbe, 0xba, 0xfe, 0xca], .universal),  // FAT_CIGAM
        ([0xca, 0xfe, 0xba, 0xbf], .universal),  // FAT_MAGIC_64
        ([0xbf, 0xba, 0xfe, 0xca], .universal),  // FAT_CIGAM_64
    ]

    /// Read enough of a Mach-O header from bytes to identify the file as Mach-O.
    static func read(_ bytes: [UInt8]) -> MachO? {
        guard bytes.count >= minHeaderLength else {
            return nil
        }

        let magic = [UInt8](bytes[0..<minHeaderLength])
        guard let entry = magics.first(where: { $0.magic == magic }) else {
            return nil
        }

        return MachO(kind: entry.kind)
    }

    /// Read enough of a Mach-O header from a file to identify it as Mach-O.
    static func read(at path: URL) throws -> MachO? {
        let handle = try FileHandle(forReadingFrom: path)
        guard let header = try handle.read(upToCount: minHeaderLength) else {
            return nil
        }
        return read([UInt8](header))
    }
}

extension MachO {
    /// Returns a warning if this Mach-O executable would be packaged in a container image for `operatingSystem`.
    ///
    /// Mach-O executables can only run on macOS.   Packaging one on top of a Linux base image
    /// creates an image which cannot run, and the runtime error messages are not always clear.
    /// Warning before the image is built makes the problem easier to diagnose.   No warning is
    /// produced for other operating systems: a Mach-O executable may be valid in an image which
    /// targets macOS.
    ///
    /// - Parameters:
    ///   - executablePath: Path of the executable, included in the warning to help identify it.
    ///   - operatingSystem: Operating system of the container image being built.
    /// - Returns: A warning message, or `nil` if no warning is needed.
    func warning(executablePath: String, operatingSystem: String) -> String? {
        guard operatingSystem.lowercased() == "linux" else {
            return nil
        }

        let binaryType =
            switch kind {
            case .thin: "Mach-O"
            case .universal: "universal Mach-O"
            }

        return "Warning: '\(executablePath)' is a \(binaryType) executable, but the image is being built for Linux. "
            + "A Mach-O executable cannot run in a Linux container, so the resulting image will not run. "
            + "Build a Linux executable using a Swift SDK (for example, `swift build --swift-sdk <sdk-id>`)."
    }
}

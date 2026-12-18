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
import Testing

@testable import containertool

@Suite struct MachODetectUnitTests {
    // 64-bit x86_64 Mach-O executable (little-endian)
    let macho_x86_64: [UInt8] = [
        0xcf, 0xfa, 0xed, 0xfe, 0x07, 0x00, 0x00, 0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
        0x10, 0x00, 0x00, 0x00, 0x38, 0x03, 0x00, 0x00, 0x85, 0x00, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]

    // 64-bit arm64 Mach-O executable (little-endian)
    let macho_arm64: [UInt8] = [
        0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
        0x10, 0x00, 0x00, 0x00, 0x38, 0x03, 0x00, 0x00, 0x85, 0x00, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]

    // 32-bit x86 Mach-O executable (little-endian)
    let macho_32: [UInt8] = [
        0xce, 0xfa, 0xed, 0xfe, 0x07, 0x00, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
        0x08, 0x00, 0x00, 0x00, 0x0c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]

    // 64-bit PowerPC Mach-O executable (big-endian)
    let macho_64_be: [UInt8] = [
        0xfe, 0xed, 0xfa, 0xcf, 0x01, 0x00, 0x00, 0x12, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02,
        0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x03, 0x38, 0x00, 0x00, 0x00, 0x85, 0x00, 0x20, 0x00, 0x00,
    ]

    // Universal binary containing x86_64, arm64e and arm64e.x1 slices (from /usr/bin/true on macOS)
    let universal: [UInt8] = [
        0xca, 0xfe, 0xba, 0xbe, 0x00, 0x00, 0x00, 0x03, 0x01, 0x00, 0x00, 0x07, 0x00, 0x00, 0x00, 0x03,
        0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0x58, 0x40, 0x00, 0x00, 0x00, 0x0e, 0x01, 0x00, 0x00, 0x0c,
    ]

    // 64-bit universal binary header (FAT_MAGIC_64)
    let universal_64: [UInt8] = [
        0xca, 0xfe, 0xba, 0xbf, 0x00, 0x00, 0x00, 0x02, 0x01, 0x00, 0x00, 0x0c, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]

    // x86-64 ELF executable (64-bit, little-endian)
    let linux_x86_64: [UInt8] = [
        0x7f, 0x45, 0x4c, 0x46, 0x02, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x02, 0x00, 0x3e, 0x00, 0x01, 0x00, 0x00, 0x00, 0x10, 0xa9, 0x31, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x28, 0x88, 0x8a, 0x02, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x40, 0x00, 0x38, 0x00, 0x09, 0x00, 0x40, 0x00, 0x32, 0x00, 0x30, 0x00,
    ]

    let invalid_magic: [UInt8] = [
        0x12, 0x34, 0x56, 0x78, 0x00, 0x00, 0x00, 0x00,
    ]

    let invalid_length: [UInt8] = [
        0xcf, 0xfa, 0xed,
    ]

    @Test func testReadMachOX86_64() async throws {
        #expect(MachO.read(macho_x86_64) == MachO(kind: .thin))
    }

    @Test func testReadMachOArm64() async throws {
        #expect(MachO.read(macho_arm64) == MachO(kind: .thin))
    }

    @Test func testReadMachO32() async throws {
        #expect(MachO.read(macho_32) == MachO(kind: .thin))
    }

    @Test func testReadMachO64BigEndian() async throws {
        #expect(MachO.read(macho_64_be) == MachO(kind: .thin))
    }

    @Test func testReadUniversal() async throws {
        #expect(MachO.read(universal) == MachO(kind: .universal))
    }

    @Test func testReadUniversal64() async throws {
        #expect(MachO.read(universal_64) == MachO(kind: .universal))
    }

    @Test func testReadInvalidMagic() async throws {
        #expect(MachO.read(invalid_magic) == nil)
    }

    @Test func testReadInvalidLength() async throws {
        #expect(MachO.read(invalid_length) == nil)
    }

    @Test func testELFIsNotMachO() async throws {
        #expect(MachO.read(linux_x86_64) == nil)
    }

    @Test func testMachOIsNotELF() async throws {
        #expect(ELF.read(macho_x86_64) == nil)
        #expect(ELF.read(universal) == nil)
    }

    @Test func testReadFromFile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("containertool-macho-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let executable = directory.appendingPathComponent("hello")
        try Data(macho_x86_64).write(to: executable)
        #expect(try MachO.read(at: executable) == MachO(kind: .thin))

        let elf = directory.appendingPathComponent("hello-linux")
        try Data(linux_x86_64).write(to: elf)
        #expect(try MachO.read(at: elf) == nil)
    }

    @Test func testLinuxBaseImageWarningForMachO() async throws {
        let warning = try #require(
            MachO(kind: .thin).warning(executablePath: "/tmp/hello", operatingSystem: "linux")
        )
        #expect(warning.contains("Warning: "))
        #expect(warning.contains("'/tmp/hello'"))
        #expect(warning.contains("Mach-O executable"))
        #expect(warning.contains("Linux"))
    }

    @Test func testLinuxBaseImageWarningForUniversalBinary() async throws {
        let warning = try #require(
            MachO(kind: .universal).warning(executablePath: "/tmp/hello", operatingSystem: "linux")
        )
        #expect(warning.contains("universal Mach-O executable"))
    }

    @Test func testLinuxBaseImageWarningIsCaseInsensitive() async throws {
        #expect(MachO(kind: .thin).warning(executablePath: "/tmp/hello", operatingSystem: "Linux") != nil)
    }

    @Test func testNoWarningForNonLinuxBaseImage() async throws {
        #expect(MachO(kind: .thin).warning(executablePath: "/tmp/hello", operatingSystem: "darwin") == nil)
        #expect(MachO(kind: .thin).warning(executablePath: "/tmp/hello", operatingSystem: "windows") == nil)
    }
}

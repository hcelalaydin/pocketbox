import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Pocketbox

final class KeyBarTests: XCTestCase {
    func testAgentKeyBytes() {
        let shortcuts: [(KeyBarLayout.Key, [UInt8])] = [
            (.shiftTab, [0x1B, 0x5B, 0x5A]),
            (.doubleEscape, [0x1B, 0x1B]),
            (.newline, [0x1B, 0x0D]),
            (.reverseSearch, [0x12]),
            (.endOfInput, [0x04]),
            (.redraw, [0x0C]),
            (.suspend, [0x1A]),
        ]
        for (key, bytes) in shortcuts {
            XCTAssertEqual(KeyBarLayout.bytes(for: key), bytes, key.label.spoken)
        }
    }

    func testAgentLayoutKeepsStandardKeysAndMovesPromptCharactersForward() throws {
        let standard = KeyBarLayout(codingAgentKeys: false).keys
        let expanded = KeyBarLayout(codingAgentKeys: true).keys
        let shortcuts: [KeyBarLayout.Key] = [.shiftTab, .doubleEscape, .newline, .reverseSearch, .endOfInput, .redraw, .suspend]
        let slash = KeyBarLayout.Key.character("/", alternate: "\\")
        let at = KeyBarLayout.Key.character("@", alternate: "^")
        let interrupt = try XCTUnwrap(expanded.firstIndex(of: .interrupt))

        XCTAssertEqual(Array(expanded.dropFirst(interrupt + 1).prefix(shortcuts.count)), shortcuts)
        XCTAssertEqual(Array(expanded.prefix(6)), [.escape, .tab, .control, .option, slash, at])
        XCTAssertEqual(expanded.count, standard.count + shortcuts.count)
        XCTAssertEqual(Set(expanded).subtracting(shortcuts), Set(standard))
        XCTAssertEqual(KeyBarLayout.bytes(for: slash), [0x2F])
        XCTAssertEqual(KeyBarLayout.bytes(for: at), [0x40])
    }

    func testControlKeysKeepTheirExistingMappings() {
        XCTAssertEqual(KeyBarLayout.control(for: "r"), "\u{12}")
        XCTAssertEqual(KeyBarLayout.control(for: "@"), "\u{00}")
        XCTAssertEqual(KeyBarLayout.control(for: "\\"), "\u{1C}")
        XCTAssertNil(KeyBarLayout.control(for: "*"))
    }

    func testClipboardImageTypesPreferRasterAndKeepOtherImageRepresentations() {
        let svg = UTType.svg.identifier
        let jpeg = UTType.jpeg.identifier
        let png = UTType.png.identifier
        let webP = UTType.webP.identifier
        let advertised = [UTType.plainText.identifier, svg, jpeg, UTType.url.identifier, png, webP]

        XCTAssertEqual(TerminalAttachments.clipboardImageTypes(advertised), [jpeg, png, webP, svg])
        XCTAssertTrue(TerminalAttachments.clipboardImageTypes([UTType.plainText.identifier]).isEmpty)
    }

    @MainActor
    func testAttachmentPastesTheQuotedAbsoluteProjectsPathWithoutReturn() {
        let environment = LinuxEnvironment(settings: EnvironmentSettings())
        let file = AppPaths.projects.appending(path: ".attachments/2026-12-08-0112.png")
        XCTAssertEqual(TerminalAttachments.pasteText(for: file, in: environment),
                       "'/root/projects/.attachments/2026-12-08-0112.png' ")

        let apostrophe = AppPaths.projects.appending(path: ".attachments/phone's screenshot.png")
        XCTAssertEqual(TerminalAttachments.pasteText(for: apostrophe, in: environment),
                       #"'/root/projects/.attachments/phone'\''s screenshot.png' "#)

        let outside = AppPaths.projects.deletingLastPathComponent().appending(path: "Projects-backup/photo.png")
        XCTAssertNil(TerminalAttachments.pasteText(for: outside, in: environment))
    }

    func testSavesOrientedPNGAndConcurrentAttachmentsGetSeparateNames() async throws {
        let projects = try temporaryProjects()
        defer { try? FileManager.default.removeItem(at: projects) }
        let photo = try rotatedJPEG()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        async let first = TerminalAttachments.save(photo, in: projects, now: now)
        async let second = TerminalAttachments.save(photo, in: projects, now: now)
        let files = try await [first, second]

        XCTAssertNotEqual(files[0], files[1])
        for file in files {
            XCTAssertEqual(file.deletingLastPathComponent().path, projects.appending(path: ".attachments").path)
            try assertOrientedPNG(at: file)
        }
    }

    func testHEICIsConvertedToPNG() async throws {
        let photo = try XCTUnwrap(Data(base64Encoded: Self.rotatedHEIC, options: .ignoreUnknownCharacters))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(photo as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
        let image = CGImageSourceCreateImageAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil)
        try XCTSkipUnless(image?.dataProvider?.data != nil, "The test host cannot decode HEIC pixels.")

        let projects = try temporaryProjects()
        defer { try? FileManager.default.removeItem(at: projects) }
        let file = try await TerminalAttachments.save(photo, in: projects)
        try assertOrientedPNG(at: file)
    }

    func testPruningKeepsFreshFilesAndOnlyRemovesOldAttachments() throws {
        let manager = FileManager.default
        let projects = try temporaryProjects()
        defer { try? manager.removeItem(at: projects) }
        let attachments = projects.appending(path: ".attachments")
        let directory = attachments.appending(path: "directory.png")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let expired = attachments.appending(path: "expired.png")
        let staged = attachments.appending(path: ".pocketbox-expired.tmp")
        let edge = attachments.appending(path: "exactly-seven-days.png")
        let fresh = attachments.appending(path: "fresh.png")
        let notes = attachments.appending(path: "notes.txt")
        let outside = projects.appending(path: "outside.png")
        let link = attachments.appending(path: "link.png")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)

        for file in [expired, staged, edge, fresh, notes, outside] { try Data().write(to: file) }
        for file in [expired, staged, notes, outside, directory] {
            try manager.setAttributes([.modificationDate: cutoff.addingTimeInterval(-1)], ofItemAtPath: file.path)
        }
        try manager.setAttributes([.modificationDate: cutoff], ofItemAtPath: edge.path)
        try manager.setAttributes([.modificationDate: now], ofItemAtPath: fresh.path)
        try manager.createSymbolicLink(at: link, withDestinationURL: outside)

        TerminalAttachments.prune(in: projects, now: now)

        XCTAssertFalse(manager.fileExists(atPath: expired.path))
        XCTAssertFalse(manager.fileExists(atPath: staged.path))
        for file in [edge, fresh, notes, outside, link, directory] { XCTAssertTrue(manager.fileExists(atPath: file.path)) }
    }

    func testSaveAndPruneLeaveASymlinkedAttachmentDirectoryAlone() async throws {
        let manager = FileManager.default
        let projects = try temporaryProjects()
        defer { try? manager.removeItem(at: projects) }
        let other = projects.appending(path: "other")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        let file = other.appending(path: "old.png")
        try Data().write(to: file)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: file.path)
        try manager.createSymbolicLink(at: projects.appending(path: ".attachments"), withDestinationURL: other)

        TerminalAttachments.prune(in: projects)
        let photo = try rotatedJPEG()
        do {
            _ = try await TerminalAttachments.save(photo, in: projects)
            XCTFail("Saved into a symbolic link")
        } catch let error as POSIXError {
            XCTAssertTrue([.ENOTDIR, .ELOOP].contains(error.code))
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: other.path), ["old.png"])
    }

    func testOutputSearchFindsEachMatchingLineInOrderAndPreservesItsText() async throws {
        let search = await TerminalOutputSearch(transcript: "Start\r\n  Error: ERROR\r\n\r\nerror: retry\nDone")
        let results = try await search.matches(for: "eRrOr")

        XCTAssertEqual(results.map(\.id), [1, 3])
        XCTAssertEqual(results.map(\.text), ["  Error: ERROR", "error: retry"])
    }

    func testEmptyAndUnmatchedOutputQueriesReturnNothing() async throws {
        let search = await TerminalOutputSearch(transcript: "Ready\nDone")
        let empty = try await search.matches(for: "")
        let unmatched = try await search.matches(for: "error")
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(unmatched.isEmpty)
    }

    func testOutputSearchPreservesCanonicalUnicodeMatching() async throws {
        let search = await TerminalOutputSearch(transcript: "cafe\u{301}\nCAFÉ\ncafe")
        let results = try await search.matches(for: "CAFÉ")

        XCTAssertEqual(results.map(\.id), [0, 1])
    }

    func testOutputSearchStopsWhenCancelled() async throws {
        let search = await TerminalOutputSearch(transcript: "Ready\nDone")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await search.matches(for: "Ready")
        }

        do {
            _ = try await task.value
            XCTFail("A cancelled search returned results")
        } catch is CancellationError {
        }
    }

    private func temporaryProjects() throws -> URL {
        let projects = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        return projects
    }

    private func assertOrientedPNG(at file: URL, line: UInt = #line) throws {
        XCTAssertEqual(file.pathExtension, "png", line: line)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil), line: line)
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier, line: line)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), line: line)
        XCTAssertEqual(image.width, 64, line: line)
        XCTAssertEqual(image.height, 32, line: line)
        XCTAssertNotNil(image.dataProvider?.data, line: line)
    }

    private func rotatedJPEG() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 64))
        let image = try XCTUnwrap(context.makeImage())
        let jpeg = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 8] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return jpeg as Data
    }

    // A synthetic 32×64 solid colour image with a 90° rotation in its container.
    private static let rotatedHEIC = """
        AAAAGGZ0eXBoZWljAAAAAG1pZjFoZWljAAABRW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBp
        Y3QAAAAAAAAAAAAAAAAAAAAADnBpdG0AAAAAAAEAAAAeaWxvYwAAAABEAAABAAEAAAABAAAB
        ZQAAABMAAAAjaWluZgAAAAAAAQAAABVpbmZlAgAAAAABAABodmMxAAAAAMlpcHJwAAAAqmlw
        Y28AAAB1aHZjQwEBYAAAAJAAAAAAAB7wAPz9+PgAAA8DoAABABhAAQwB//8BYAAAAwCQAAAD
        AAADAB6VmAmhAAEAKUIBAQFgAAADAJAAAAMAAAMAHqBCBBZZWa5MrwFoCAAAAwAIAAADAMhA
        ogABAAZEAcFz0IkAAAAUaXNwZQAAAAAAAAAgAAAAQAAAABBwaXhpAAAAAAMICAgAAAAJaXJv
        dAEAAAAXaXBtYQAAAAAAAAABAAEEgQIDBAAAABttZGF0AAAADygBrx2A7zAh/5Ah/gy3cA==
        """
}

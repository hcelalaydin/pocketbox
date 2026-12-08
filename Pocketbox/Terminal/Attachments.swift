import Darwin
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

nonisolated enum TerminalAttachments {
    private static let folderName = ".attachments"
    private static let temporaryPrefix = ".pocketbox-"
    private static let retention: TimeInterval = 7 * 24 * 60 * 60
    private static let clipboardRasterTypes = Set([UTType.png, .jpeg, .heic, .heif, .tiff, .gif, .webP].map(\.identifier))

    enum Failure: LocalizedError {
        case unreadableImage, emptyClipboard, terminalClosed

        var errorDescription: String? {
            switch self {
            case .unreadableImage: "Could not open this image."
            case .emptyClipboard: "No image to paste."
            case .terminalClosed: "The terminal is no longer running."
            }
        }
    }

    /// The first window starts cleanup. Other windows share the same task.
    static let launchPrune = Task.detached(priority: .utility) { prune() }

    static func clipboardImageTypes(_ identifiers: [String]) -> [String] {
        let raster = identifiers.filter(clipboardRasterTypes.contains)
        let other = identifiers.filter { identifier in
            guard !clipboardRasterTypes.contains(identifier) else { return false }
            return identifier == UTType.svg.identifier || UTType(identifier)?.conforms(to: .image) == true
        }
        return raster + other
    }

    @MainActor
    static func saveFromClipboard(_ pasteboard: UIPasteboard = .general) async throws -> URL {
        // Metadata checks avoid reading the contents of a text-only clipboard.
        guard pasteboard.hasImages || (pasteboard.types(forItemSet: nil) ?? []).contains(where: {
            !clipboardImageTypes($0).isEmpty
        }) else { throw Failure.emptyClipboard }

        for provider in pasteboard.itemProviders {
            for type in clipboardImageTypes(provider.registeredTypeIdentifiers) {
                try Task.checkCancellation()
                let data: Data? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                        continuation.resume(returning: error == nil ? data : nil)
                    }
                }
                guard let data else { continue }
                do {
                    return try await save(data)
                } catch Failure.unreadableImage {
                    continue
                }
            }
        }

        try Task.checkCancellation()
        if let data = pasteboard.image?.pngData() {
            return try await save(data)
        }
        throw Failure.unreadableImage
    }

    @concurrent
    static func save(_ image: Data, in projects: URL = AppPaths.projects, now: Date = .now) async throws -> URL {
        try Task.checkCancellation()
        let png = try pngData(from: image)
        try Task.checkCancellation()

        let directory = try openDirectory(in: projects, create: true)
        defer { close(directory) }
        let temporary = temporaryPrefix + UUID().uuidString + ".tmp"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw ContainedFile.posixError() }
        defer {
            close(fd)
            unlinkat(directory, temporary, 0)
        }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: png)
        try Task.checkCancellation()

        let timestamp = now.formatted(.iso8601.year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: true).timeSeparator(.omitted))
        var name = timestamp + ".png"
        let exclusive = UInt32(RENAME_EXCL)
        if renameatx_np(directory, temporary, directory, name, exclusive) != 0 {
            let error = ContainedFile.posixError()
            guard error.code == .EEXIST else { throw error }
            name = timestamp + "-" + UUID().uuidString + ".png"
            guard renameatx_np(directory, temporary, directory, name, exclusive) == 0 else {
                throw ContainedFile.posixError()
            }
        }

        return projects.appending(component: folderName, directoryHint: .isDirectory).appending(component: name)
    }

    @MainActor
    static func pasteText(for file: URL, in environment: LinuxEnvironment) -> String? {
        guard let path = environment.guestPath(forHostURL: file) else { return nil }
        // Single quotes let paths work in a shell and at an agent prompt. A quoted tilde would be literal.
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "' "
    }

    static func prune(in projects: URL = AppPaths.projects, now: Date = .now) {
        guard let directory = try? openDirectory(in: projects, create: false) else { return }
        guard let stream = fdopendir(directory) else {
            close(directory)
            return
        }
        defer { closedir(stream) }

        let cutoff = now.addingTimeInterval(-retention).timeIntervalSince1970
        while let entry = readdir(stream) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name, name.hasSuffix(".png") || (name.hasPrefix(temporaryPrefix) && name.hasSuffix(".tmp")) else { continue }
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG else { continue }
            let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
            if modified < cutoff { unlinkat(directory, name, 0) }
        }
    }

    /// Keep file operations relative to real directories even if Linux changes a path mid-operation.
    private static func openDirectory(in projects: URL, create: Bool) throws -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = open(projects.path, flags)
        guard root >= 0 else { throw ContainedFile.posixError() }
        defer { close(root) }
        if create, mkdirat(root, folderName, 0o755) != 0, errno != EEXIST {
            throw ContainedFile.posixError()
        }
        let directory = openat(root, folderName, flags)
        guard directory >= 0 else { throw ContainedFile.posixError() }
        return directory
    }

    private static func pngData(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.unreadableImage }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int else { throw Failure.unreadableImage }
        // Bake orientation into the pixels at full resolution and omit source metadata.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(width, height)] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { throw Failure.unreadableImage }

        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return png as Data
    }
}

struct AttachImageSheet: View {
    let session: TerminalSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var photo: PhotosPickerItem?
    @State private var attachmentTask: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                        Label("Choose Photo", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    Button {
                        attach { try await TerminalAttachments.saveFromClipboard() }
                    } label: {
                        Label("Paste Image", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
                .disabled(attachmentTask != nil)

                if attachmentTask != nil {
                    ProgressView("Preparing image…")
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                }
            }
            .navigationTitle("Attach Image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                attach {
                    guard let data = try? await item.loadTransferable(type: Data.self) else {
                        throw TerminalAttachments.Failure.unreadableImage
                    }
                    return try await TerminalAttachments.save(data)
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .onDisappear { attachmentTask?.cancel() }
    }

    private func attach(save: @escaping @MainActor () async throws -> URL) {
        guard attachmentTask == nil else { return }
        problem = nil
        attachmentTask = Task {
            defer { attachmentTask = nil }
            do {
                guard session.isAlive, session.status == .running else { throw TerminalAttachments.Failure.terminalClosed }
                let file = try await save()
                try Task.checkCancellation()
                guard session.isAlive, session.status == .running else { throw TerminalAttachments.Failure.terminalClosed }
                guard let text = TerminalAttachments.pasteText(for: file, in: model.environment) else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                session.paste(text)
                dismiss()
                model.showToast("Image attached", symbol: "paperclip")
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? TerminalAttachments.Failure)?.errorDescription ?? "Could not save image."
                problem = message
                UIAccessibility.post(notification: .announcement, argument: message)
            }
        }
    }
}

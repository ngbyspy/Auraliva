import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A single atomic file, separate from the music catalog and its migrations.
struct HomeProfile: Codable, Equatable, Sendable {
    var name = ""
    var avatar: Data?
    var displayName: String { name.isEmpty ? appText("听友") : name }
    static let byteLimit = 20_000_000
    static var file: URL {
        URL.applicationSupportDirectory.appending(path: "Home", directoryHint: .isDirectory)
            .appending(path: ScreenshotFixture.enabled ? "test-profile.plist" : "profile.plist")
    }

    static func read(from url: URL) throws -> HomeProfile {
        guard FileManager.default.fileExists(atPath: url.path) else { return HomeProfile() }
        return try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func write(to url: URL) throws {
        var copy = self
        copy.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(copy).write(to: url, options: .atomic)
    }

    static func thumbnail(_ data: Data) throws -> Data {
        guard data.count <= byteLimit else { throw ImageError.large }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.91) else { throw ImageError.invalid }
        return jpeg
    }
    enum ImageError: Error { case large, invalid }
}

struct HomeAvatar: View {
    let data: Data?
    let side: CGFloat
    @State private var decoded: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 1, green: 0.82, blue: 0.57),
                                    Color(red: 0.89, green: 0.39, blue: 0.57), .indigo],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let decoded {
                Image(uiImage: decoded).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").font(.system(size: side * 0.51)).foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.72), lineWidth: 1.3))
        .background(Circle().fill(.white.opacity(0.22)).padding(-4))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .accessibilityHidden(true)
        .onChange(of: data, initial: true) { _, bytes in decoded = bytes.flatMap { UIImage(data: $0) } }
    }
}

struct HomeProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: HomeProfile
    let saved: (HomeProfile) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var files = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HomeAvatar(data: draft.avatar, side: 120)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                    TextField("名字", text: $draft.name)
                        .accessibilityIdentifier("home.name")
                        .onChange(of: draft.name) { _, name in draft.name = String(name.prefix(48)) }
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("从照片选择", systemImage: "photo")
                    }
                    Button("从文件选择", systemImage: "folder") { files = true }
                    Button("恢复默认头像", systemImage: "arrow.counterclockwise") { draft.avatar = nil }
                        .disabled(draft.avatar == nil)
                } footer: {
                    Text("头像和名字仅保存在此设备上。")
                }
            }
            .navigationTitle("编辑主页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).accessibilityIdentifier("home.save")
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
            .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                busy = true
                Task {
                    defer { busy = false; photo = nil }
                    do {
                        guard let bytes = try await item.loadTransferable(type: Data.self) else {
                            throw HomeProfile.ImageError.invalid
                        }
                        draft.avatar = try await Task.detached(priority: .userInitiated) {
                            try HomeProfile.thumbnail(bytes)
                        }.value
                    } catch { report(error) }
                }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let url = try result.get()
                        draft.avatar = try await Task.detached(priority: .userInitiated) {
                            let scoped = url.startAccessingSecurityScopedResource()
                            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                            let reader = try FileHandle(forReadingFrom: url)
                            defer { try? reader.close() }
                            return try HomeProfile.thumbnail(try reader.read(upToCount: HomeProfile.byteLimit + 1) ?? Data())
                        }.value
                    } catch { report(error) }
                }
            }
            .alert("无法完成操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func report(_ problem: Error) {
        if (problem as? CocoaError)?.code == .userCancelled || problem is CancellationError { return }
        if case HomeProfile.ImageError.large = problem { error = appText("请选择 20MB 以内的图片。") }
        else { error = appText("无法读取这张图片，请重新选择。") }
    }

    private func save() {
        guard !busy else { return }
        busy = true
        var profile = draft
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = profile
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority: .userInitiated) { try value.write(to: HomeProfile.file) }.value
                saved(value)
                dismiss()
            } catch { self.error = appText("未能保存主页，原来的头像和名字已保留。") }
        }
    }
}

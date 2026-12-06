//
//  GameLibrary.swift
//  管理游戏数据的安装位置：
//    <Documents>/Game/www        ← 导入的游戏（prepare_game.py 产出的 www）
//    <Documents>/Save/*.rpgsave  ← 存档镜像（可选，与 PC 版同格式）
//    <App.app>/GameData/www      ← 内嵌的游戏（rsync 进 bundle，只读）
//

import Foundation
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

final class GameLibrary {

    enum ImportError: LocalizedError {
        case zipUnavailable
        case noWebRoot
        case unsafePath(String)
        case systemStillEncrypted
        case cancelled

        var errorDescription: String? {
            switch self {
            case .zipUnavailable:
                return "未链接 ZIPFoundation，无法解压 zip；请改用“选择 www 文件夹”导入。"
            case .noWebRoot:
                return "压缩包里没有找到 index.html（应当指向 www/ 目录）。"
            case .unsafePath(let path):
                return "压缩包内含有非法路径：\(path)"
            case .systemStillEncrypted:
                return "这个包是加密原始版（System.json 里 hasEncryptedImages/hasEncryptedAudio 仍为 true）。请先运行 prepare_game.py 生成解密转码后的 www 再导入。"
            case .cancelled:
                return "已取消"
            }
        }
    }

    static let shared = GameLibrary()

    private let fm = FileManager.default

    var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var gameRoot: URL { documents.appendingPathComponent("Game", isDirectory: true) }
    var importedWWW: URL { gameRoot.appendingPathComponent("www", isDirectory: true) }
    var saveRoot: URL { documents.appendingPathComponent("Save", isDirectory: true) }
    var bundleWWW: URL { Bundle.main.bundleURL.appendingPathComponent("GameData/www", isDirectory: true) }
    var bundleSaveSeed: URL { Bundle.main.bundleURL.appendingPathComponent("GameData/SaveSeed", isDirectory: true) }

    var wwwRoot: URL? {
        if hasIndex(importedWWW) { return importedWWW }
        if hasIndex(bundleWWW) { return bundleWWW }
        return nil
    }

    var hasGame: Bool { wwwRoot != nil }
    var isImported: Bool { hasIndex(importedWWW) }

    func hasIndex(_ directory: URL) -> Bool {
        fm.fileExists(atPath: directory.appendingPathComponent("index.html").path)
    }

    func prepareDirectories() throws {
        try fm.createDirectory(at: saveRoot, withIntermediateDirectories: true)
    }

    /// 首次启动时把内嵌的存档示例拷到 Documents/Save（不覆盖已有文件）。
    func seedSavesIfNeeded() {
        guard fm.fileExists(atPath: bundleSaveSeed.path) else { return }
        try? prepareDirectories()
        let items = (try? fm.contentsOfDirectory(at: bundleSaveSeed, includingPropertiesForKeys: nil)) ?? []
        for item in items {
            let target = saveRoot.appendingPathComponent(item.lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: item, to: target)
            }
        }
    }

    /// 导入后校验：仍是加密包就直接报错，避免进游戏后满屏 404。
    func validate(_ www: URL) throws {
        let systemURL = www.appendingPathComponent("data/System.json")
        guard let data = try? Data(contentsOf: systemURL),
              let object = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            return
        }
        let encryptedImages = object["hasEncryptedImages"] as? Bool ?? false
        let encryptedAudio = object["hasEncryptedAudio"] as? Bool ?? false
        if encryptedImages || encryptedAudio {
            throw ImportError.systemStillEncrypted
        }
    }

    func removeImportedGame() {
        try? fm.removeItem(at: gameRoot)
    }

    // MARK: - 导入 zip

    func install(zipAt url: URL, progress: @escaping (Double, String) -> Void) throws {
        #if canImport(ZIPFoundation)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let work = fm.temporaryDirectory.appendingPathComponent("pszip-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ImportError.noWebRoot
        }
        let entries = Array(archive)
        let total = max(entries.count, 1)

        for (index, entry) in entries.enumerated() {
            let rawPath = entry.path
            // 注意：游戏里有 `_167_....m4a` 这种正常文件名，不能按子串判 `..`
            let components = rawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if rawPath.hasPrefix("/") || rawPath.contains("\\")
                || components.contains("..") || components.contains(".") {
                throw ImportError.unsafePath(rawPath)
            }
            if rawPath.hasPrefix("__MACOSX") { continue }
            let destination = work.appendingPathComponent(rawPath)
            if entry.type == .directory {
                try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = try archive.extract(entry, to: destination, skipCRC32: true, progress: nil)
            }
            if index % 64 == 0 || index == entries.count - 1 {
                progress(Double(index + 1) / Double(total), "解压 \(rawPath)")
            }
        }
        progress(1.0, "定位 www 目录…")
        try installPreparedTree(from: work)
        #else
        throw ImportError.zipUnavailable
        #endif
    }

    // MARK: - 导入文件夹（www 目录）

    func install(folder url: URL, progress: @escaping (Double, String) -> Void) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let work = fm.temporaryDirectory.appendingPathComponent("psdir-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let sourceRoot = hasIndex(url) ? url : (locateWebRoot(in: url, depth: 0) ?? url)
        let total = max(countFiles(in: sourceRoot), 1)
        var copied = 0
        try copyTree(from: sourceRoot, to: work, total: total, copied: &copied, progress: progress)
        try installPreparedTree(from: work)
    }

    private func installPreparedTree(from work: URL) throws {
        guard let webRoot = locateWebRoot(in: work, depth: 0) else {
            throw ImportError.noWebRoot
        }
        try validate(webRoot)
        try? prepareDirectories()
        // game.zip 里可能附带 SaveSeed/（PC 存档），先灌进 Documents/Save 再搬 www
        seedSaves(from: work.appendingPathComponent("SaveSeed", isDirectory: true))
        try? fm.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        if fm.fileExists(atPath: importedWWW.path) {
            try? fm.removeItem(at: importedWWW)
        }
        do {
            try fm.moveItem(at: webRoot, to: importedWWW)
        } catch {
            try fm.copyItem(at: webRoot, to: importedWWW)
        }
    }

    /// 把某个目录里的 .rpgsave 非覆盖地拷进 Documents/Save
    func seedSaves(from directory: URL) {
        guard fm.fileExists(atPath: directory.path) else { return }
        try? prepareDirectories()
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.pathExtension.lowercased() == "rpgsave" {
            let target = saveRoot.appendingPathComponent(item.lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: item, to: target)
            }
        }
    }

    private func locateWebRoot(in directory: URL, depth: Int) -> URL? {
        if hasIndex(directory) { return directory }
        guard depth < 4 else { return nil }
        let items = (try? fm.contentsOfDirectory(at: directory,
                                                 includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        for item in items {
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory, let found = locateWebRoot(in: item, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private func countFiles(in directory: URL) -> Int {
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        var count = 0
        for case let item as URL in enumerator {
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDirectory { count += 1 }
        }
        return count
    }

    private func copyTree(from source: URL, to destination: URL, total: Int, copied: inout Int,
                          progress: (Double, String) -> Void) throws {
        let items = (try? fm.contentsOfDirectory(at: source,
                                                 includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [])) ?? []
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for item in items {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                try copyTree(from: item, to: target, total: total, copied: &copied, progress: progress)
            } else {
                try? fm.copyItem(at: item, to: target)
                copied += 1
                if copied % 32 == 0 {
                    progress(min(0.99, Double(copied) / Double(total)), "复制 \(item.lastPathComponent)")
                }
            }
        }
    }
}

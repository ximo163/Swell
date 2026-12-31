import XCTest

@testable import SwellCore

final class LocalizationTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// 源码里（不算注释和译表）全部含汉字的字符串。
    private func sourceStrings() throws -> [(file: String, text: String)] {
        var found: [(String, String)] = []
        for folder in ["Sources", "App"] {
            let files = FileManager.default.enumerator(at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift", !file.lastPathComponent.hasPrefix("Strings"),
                    file.lastPathComponent != "Localization.swift"
                else { continue }
                for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                    guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
                    for match in line.matches(of: try Regex(#""((?:[^"\\]|\\.)*)""#, as: (Substring, Substring).self))
                    where match.output.1.unicodeScalars.contains(where: { (0x3000...0x9FFF).contains($0.value) }) {
                        found.append((file.lastPathComponent, String(match.output.1)))
                    }
                }
            }
        }
        return found
    }

    func testEveryTextIsTranslated() throws {
        let strings = try sourceStrings()
        XCTAssertGreaterThan(strings.count, 200)
        for language in Language.allCases where language != .simplifiedChinese {
            for (file, text) in strings {
                guard let translation = language.table[text] else {
                    XCTFail("\(language.rawValue) 缺少（\(file)）：\(text)")
                    continue
                }
                for index in 0..<4 where text.contains("{\(index)}") {
                    XCTAssertTrue(translation.contains("{\(index)}"), "\(language.rawValue) 丢了参数：\(text)")
                }
            }
        }
    }

    func testNoLeftoverTranslations() throws {
        let used = Set(try sourceStrings().map(\.text))
        for language in Language.allCases {
            for key in language.table.keys { XCTAssertTrue(used.contains(key), "\(language.rawValue) 多余：\(key)") }
        }
    }

    func testPreferredLanguage() {
        XCTAssertEqual(Language.preferred(["zh-Hans-CN", "en-US"]), .simplifiedChinese)
        XCTAssertEqual(Language.preferred(["zh-Hant-TW"]), .traditionalChinese)
        XCTAssertEqual(Language.preferred(["zh_HK"]), .traditionalChinese)
        XCTAssertEqual(Language.preferred(["fr-FR", "en-GB"]), .english)
        XCTAssertEqual(Language.preferred(["fr-FR"]), .english)
    }

    func testArguments() {
        XCTAssertEqual(tr("没有这句 {0} {1}", 3, "x"), "没有这句 3 x")
    }

    /// 核心层不依赖界面：换一套界面时这里一行都不用动。
    func testCoreDoesNotImportUIFrameworks() throws {
        let files = FileManager.default.enumerator(at: Self.root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in ["SwiftUI", "AppKit", "SwiftTerm"] {
                XCTAssertFalse(text.contains("import \(name)"), "\(file.lastPathComponent) 引入了 \(name)")
            }
        }
    }
}

import Foundation
import TerrapinIPC
import XCTest
@testable import TerrapinCore

final class SyncFolderRulesTests: XCTestCase {
    private let home = "/Users/kana"

    private func overlap(_ path: String) -> SyncFolderRules.Overlap? {
        SyncFolderRules.overlap(of: path, home: home)
    }

    func testICloudDrive() {
        XCTAssertEqual(overlap("/Users/kana/Library/Mobile Documents"), .inside(.iCloudDrive))
        XCTAssertEqual(overlap("/Users/kana/Library/Mobile Documents/com~apple~CloudDocs/sample-shop"), .inside(.iCloudDrive))
    }

    func testCloudStorageKeepsFolderName() {
        XCTAssertEqual(overlap("/Users/kana/Library/CloudStorage/Dropbox/sample-shop"), .inside(.cloudStorage("Dropbox")))
        XCTAssertEqual(overlap("/Users/kana/Library/CloudStorage/OneDrive-Personal"), .inside(.cloudStorage("OneDrive-Personal")))
        XCTAssertEqual(
            overlap("/Users/kana/Library/CloudStorage/GoogleDrive-test@example.com/My Drive/sample-shop"),
            .inside(.cloudStorage("GoogleDrive-test@example.com"))
        )
    }

    func testLegacyDropbox() {
        XCTAssertEqual(overlap("/Users/kana/Dropbox"), .inside(.dropbox))
        XCTAssertEqual(overlap("/Users/kana/Dropbox/work/sample-shop"), .inside(.dropbox))
    }

    func testFoldersContainingSyncFolders() {
        XCTAssertEqual(overlap("/Users/kana"), .containsSyncFolder)
        XCTAssertEqual(overlap("/Users/kana/Library"), .containsSyncFolder)
        // CloudStorage そのものは、どのアプリのフォルダでもなく、全部を含む。
        XCTAssertEqual(overlap("/Users/kana/Library/CloudStorage"), .containsSyncFolder)
        XCTAssertEqual(overlap("/Users"), .containsSyncFolder)
    }

    func testOrdinaryFoldersAreNotSyncFolders() {
        XCTAssertNil(overlap("/Users/kana/Developer/sample-shop"))
        XCTAssertNil(overlap("/Users/kana/Library/Caches/sample-shop"))
        // 名前の一部が同じだけのものは別のフォルダ。
        XCTAssertNil(overlap("/Users/kana/Dropbox-old/sample-shop"))
        XCTAssertNil(overlap("/Users/kana/Library/CloudStorageBackup/Dropbox"))
        XCTAssertNil(overlap("/Users/kanako/Dropbox"))
        // 別の人のホームの中は、この人の同期フォルダではない。
        XCTAssertNil(overlap("/Users/other/Library/CloudStorage/Dropbox"))
        XCTAssertNil(overlap("/Volumes/Work/Dropbox"))
    }

    func testCaseInsensitiveAndKeepsOriginalName() {
        XCTAssertEqual(overlap("/users/KANA/library/cloudstorage/dropbox/sample-shop"), .inside(.cloudStorage("dropbox")))
        XCTAssertEqual(overlap("/Users/kana/library/mobile documents/x"), .inside(.iCloudDrive))
        XCTAssertEqual(overlap("/Users/kana/DROPBOX"), .inside(.dropbox))
    }

    func testExtraSlashes() {
        XCTAssertEqual(overlap("/Users/kana/Library/CloudStorage/Dropbox/"), .inside(.cloudStorage("Dropbox")))
        XCTAssertEqual(overlap("//Users//kana/Dropbox//sample-shop/"), .inside(.dropbox))
        XCTAssertEqual(SyncFolderRules.overlap(of: "/Users/kana/Dropbox", home: "/Users/kana/"), .inside(.dropbox))
    }

    func testInvalidInputs() {
        XCTAssertNil(overlap("Library/CloudStorage/Dropbox"), "相対パスは判定しない")
        XCTAssertNil(overlap(""))
        XCTAssertNil(SyncFolderRules.overlap(of: "/Users/kana/Dropbox", home: ""))
        XCTAssertNil(SyncFolderRules.overlap(of: "/Users/kana/Dropbox", home: "/"))
        XCTAssertNil(SyncFolderRules.overlap(of: "/Users/kana/Dropbox", home: "Users/kana"))
    }

    /// 呼び出し側の正規化（`PathKey.normalize`）でリンクを解決すると、リンクの先で判定される。
    /// 解決しないままのパスは、リンクの名前の場所として判定される（ここではリンクを辿らない）。
    func testSymbolicLinksAreJudgedAfterNormalization() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("sync-rules-\(UUID().uuidString)")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let homeURL = base.appendingPathComponent("home")
        let synced = homeURL.appendingPathComponent("Library/CloudStorage/Dropbox/sample-shop")
        try fm.createDirectory(at: synced, withIntermediateDirectories: true)
        // File Provider へ移った同期アプリは、元の場所から CloudStorage へのリンクを作ることがある。
        let legacyLink = homeURL.appendingPathComponent("Dropbox")
        try fm.createSymbolicLink(at: legacyLink, withDestinationURL: homeURL.appendingPathComponent("Library/CloudStorage/Dropbox"))
        // 同期フォルダの外から中を指すリンク。
        let outsideLink = homeURL.appendingPathComponent("Developer-link")
        try fm.createSymbolicLink(at: outsideLink, withDestinationURL: synced)

        let normalizedHome = PathKey.normalize(homeURL)
        let viaLegacy = PathKey.normalize(legacyLink.appendingPathComponent("sample-shop"))
        let viaOutside = PathKey.normalize(outsideLink)

        XCTAssertEqual(SyncFolderRules.overlap(of: viaLegacy, home: normalizedHome), .inside(.cloudStorage("Dropbox")))
        XCTAssertEqual(SyncFolderRules.overlap(of: viaOutside, home: normalizedHome), .inside(.cloudStorage("Dropbox")))
        XCTAssertNil(
            SyncFolderRules.overlap(of: outsideLink.path, home: normalizedHome),
            "正規化しないリンクの名前だけでは、同期フォルダの中と分からない"
        )
    }
}

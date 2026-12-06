import XCTest
@testable import EgoKit

final class EoSitesTests: XCTestCase {
    private let owner = "egot1yruwq2gw9jq7gzn6dedlpf5ce4tw4tekxyn2mqgg"
    private let cid = "egocid14b64d9ef9cb1a5a7dd619bc4400576dfda77d4db8ba4370a3b4d1e0175b0974d"

    private func manifest(signature: String = "d642c1c723afbb38da5e9ae6c7d90a0cf344b16b2aecf2348bd122fa8f82391a980b78180874cad2b4fb3e450518c67d8f9d0fabd67d3ca2874290e9dc2da00e") -> EoManifest {
        EoManifest(owner: owner, name: "myshop", domain: "myshop.eo",
                   files: [EoSiteFile(path: "/index.html", cid: cid, mime: "text/html", size: 14)],
                   updatedAt: 1_800_000_000,
                   pubkey: "6e7a1cdd29b0b78fd13af4c5598feff4ef2a97166e3ca6f2e4fbfccd80505bf1",
                   signature: signature)
    }

    func testTheDesktopVectorsMatch() {
        XCTAssertEqual(EoSites.cid(of: Array("<h1>hello</h1>".utf8)), cid)
        XCTAssertEqual(EgoAddress.from(publicKey: Hex.decode("6e7a1cdd29b0b78fd13af4c5598feff4ef2a97166e3ca6f2e4fbfccd80505bf1")!), owner)
        let expected = "ego/site-manifest/v1\n\(owner)\nmyshop\nmyshop.eo\n1800000000\n/index.html\t\(cid)\ttext/html\t14\n"
        XCTAssertEqual(EoSites.signingBytes(manifest()), Array(expected.utf8))
        XCTAssertTrue(EoSites.verify(manifest(), name: "myshop", owner: owner))
    }

    func testAForgedOrMisplacedFileListIsRefused() {
        XCTAssertFalse(EoSites.verify(manifest(), name: "othershop", owner: owner))
        XCTAssertFalse(EoSites.verify(manifest(), name: "myshop", owner: "egot1someoneelse"))
        XCTAssertFalse(EoSites.verify(manifest(signature: String(repeating: "0", count: 128)), name: "myshop", owner: owner))
        let swapped = EoManifest(owner: owner, name: "myshop", domain: "myshop.eo",
                                 files: [EoSiteFile(path: "/index.html", cid: "egocid1" + String(repeating: "a", count: 64), mime: "text/html", size: 14)],
                                 updatedAt: 1_800_000_000, pubkey: manifest().pubkey, signature: manifest().signature)
        XCTAssertFalse(EoSites.verify(swapped, name: "myshop", owner: owner))
    }

    func testNamesAreCheckedLikeTheDesktop() {
        XCTAssertEqual(EoSites.name(from: " MyShop.eo "), "myshop")
        XCTAssertEqual(EoSites.name(from: "my-shop"), "my-shop")
        XCTAssertNil(EoSites.name(from: "ab"))
        XCTAssertNil(EoSites.name(from: "-shop"))
        XCTAssertNil(EoSites.name(from: "a.b.eo"))
        XCTAssertNil(EoSites.name(from: "shöp"))
    }

    func testPathsFindTheirFiles() {
        let files = ["/index.html", "/about.html", "/docs/index.html", "/css/style.css"].map {
            EoSiteFile(path: $0, cid: cid, mime: "", size: 1)
        }
        let m = EoManifest(owner: owner, name: "myshop", domain: "myshop.eo", files: files, updatedAt: 1, pubkey: "", signature: "")
        XCTAssertEqual(EoSites.lookup(m, path: "/")?.path, "/index.html")
        XCTAssertEqual(EoSites.lookup(m, path: "/about.html?x=1")?.path, "/about.html")
        XCTAssertEqual(EoSites.lookup(m, path: "/docs/")?.path, "/docs/index.html")
        XCTAssertEqual(EoSites.lookup(m, path: "/docs")?.path, "/docs/index.html")
        XCTAssertEqual(EoSites.lookup(m, path: "/shop/cart")?.path, "/index.html")
        XCTAssertNil(EoSites.lookup(m, path: "/missing.png"))
        XCTAssertEqual(EoSites.mime(for: files[3]), "text/css")
    }

    func testTypedAddressesBecomeSitesOrSearches() {
        XCTAssertEqual(EoSites.target(for: "myshop.eo"), .eo(name: "myshop", path: "/"))
        XCTAssertEqual(EoSites.target(for: "MyShop.eo/about.html"), .eo(name: "myshop", path: "/about.html"))
        XCTAssertEqual(EoSites.target(for: "http://myshop.eo/a"), .eo(name: "myshop", path: "/a"))
        XCTAssertEqual(EoSites.target(for: "google.com"), .web(URL(string: "https://google.com")!))
        XCTAssertEqual(EoSites.target(for: "http://example.org/x"), .web(URL(string: "https://example.org/x")!))
        XCTAssertEqual(EoSites.target(for: "ego blockchain"), .web(URL(string: "https://www.google.com/search?q=ego%20blockchain")!))
        XCTAssertNil(EoSites.target(for: "  "))
        XCTAssertEqual(EoSites.display(EoSites.url(name: "myshop")), "myshop.eo")
        XCTAssertEqual(EoSites.display(EoSites.url(name: "myshop", path: "/about.html")), "myshop.eo/about.html")
        XCTAssertEqual(EoSites.display(URL(string: "https://google.com/")), "https://google.com")
        XCTAssertEqual(EoSites.url(name: "myshop", path: "/a b")?.absoluteString, "eo://myshop/a%20b")
        XCTAssertEqual(EoSites.url(name: "myshop", path: "/ö{x}")?.host, "myshop")
        XCTAssertEqual(EoSites.display(EoSites.url(name: "myshop", path: "/about?x=1")), "myshop.eo/about?x=1")
        if case .eo(let name, let path) = EoSites.target(for: "myshop.eo/a|b") {
            XCTAssertNotNil(EoSites.url(name: name, path: path))
        } else {
            XCTFail("an .eo address with odd characters still opens")
        }
    }
}

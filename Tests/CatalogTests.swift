import XCTest
@testable import DroidBox

final class CatalogTests: XCTestCase {
    func testImageIDsAreUniqueAndBrandsPointAtRealImages() {
        let ids = ROMCatalog.images.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
        for b in ROMCatalog.brands {
            XCTAssertNotNil(ROMCatalog.image(b.closestImageID), "brand \(b.id) points at a missing image")
        }
    }

    func testAllLinksAreHTTPS() {
        for i in ROMCatalog.images {
            XCTAssertEqual(i.downloadPage.scheme, "https", i.id)
            if let n = i.notesPage { XCTAssertEqual(n.scheme, "https", i.id) }
            if let d = i.download { XCTAssertEqual(d.url.scheme, "https", i.id) }
        }
        for b in ROMCatalog.brands {
            for s in b.firmware { XCTAssertEqual(s.url.scheme, "https", "\(b.id)/\(s.id)") }
        }
    }

    func testBrandIDsAndFirmwareLinksAreUnique() {
        let ids = ROMCatalog.brands.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
        for b in ROMCatalog.brands {
            let srcIDs = b.firmware.map { $0.id }
            XCTAssertEqual(Set(srcIDs).count, srcIDs.count, "duplicate firmware id in \(b.id)")
            XCTAssertFalse(b.firmware.isEmpty, "\(b.id) has no official firmware link")
            XCTAssertFalse(b.families.isEmpty, "\(b.id) has no model lines")
        }
    }

    func testEveryBrandOffersADownloadableReplacement() {
        for b in ROMCatalog.brands {
            let images = ROMCatalog.images(for: b)
            XCTAssertEqual(images.count, 1, "\(b.id) should offer exactly one replacement")
            XCTAssertTrue(images[0].canDownload, "\(b.id)'s replacement has no direct download")
            XCTAssertEqual(images[0].group, .pcAndroid)
        }
    }

    func testDownloadsLookLikeRealISOs() {
        for i in ROMCatalog.images {
            guard let d = i.download else { continue }
            XCTAssertTrue(d.fileName.hasSuffix(".iso"), i.id)
            XCTAssertEqual(d.url.lastPathComponent, "download", i.id)
            XCTAssertGreaterThan(d.sizeBytes, 500_000_000, i.id)
            XCTAssertEqual(i.group, .pcAndroid, "\(i.id) is the only group with direct downloads")
        }
        XCTAssertNil(ROMCatalog.image("aosp-gsi-arm64")?.download, "the GSI needs extra files, so it must not offer a one-tap download")
    }

    func testBrandDetectionFromFileNames() {
        XCTAssertEqual(ROMCatalog.detectBrand(names: ["AP_G991BXXU1AUD7_CL12345.tar.md5"])?.id, "samsung")
        XCTAssertEqual(ROMCatalog.detectBrand(names: ["miui_VAYUGlobal_V14_fastboot.tgz", "flash_all.bat"])?.id, "xiaomi")
        XCTAssertEqual(ROMCatalog.detectBrand(names: ["sunfish-sp1a-factory-abc123.zip", "flash-all.sh"])?.id, "pixel")
        XCTAssertNil(ROMCatalog.detectBrand(names: ["android-x86_64-9.0-r2.iso"]))
    }

    func testIncompatibleReportCarriesTheBrand() {
        var f = InspectedFile(url: URL(fileURLWithPath: "/x/AP_G991B.tar.md5"), origin: .extracted, name: "AP_G991B.tar.md5", size: 1)
        f.role = .vendorContainer
        let r = CompatibilityChecker.evaluate(files: [f], zips: [], requestedProfile: nil)
        XCTAssertEqual(r.verdict, .incompatible)
        XCTAssertEqual(r.brand?.id, "samsung")
    }
}

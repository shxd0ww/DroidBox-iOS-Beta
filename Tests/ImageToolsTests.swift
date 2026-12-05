import XCTest
@testable import DroidBox

final class ImageToolsTests: XCTestCase {
    private func tmp(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)") }

    func testQcow2HeaderFields() throws {
        let u = tmp("t.qcow2")
        try Qcow2.createEmpty(at: u, virtualSize: 16 << 30)
        let d = try Data(contentsOf: u)
        XCTAssertEqual(Array(d.prefix(4)), [0x51, 0x46, 0x49, 0xfb])
        XCTAssertEqual(Qcow2.virtualSize(of: u), 16 << 30)
        XCTAssertEqual(d.count % Qcow2.clusterSize, 0)
    }

    func testSparseExpandsRawFillAndHole() throws {
        let bs = 4096
        func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        func le16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        var img = Data()
        let header = [le32(SparseImage.magic), le16(1), le16(0), le16(28), le16(12),
                      le32(UInt32(bs)), le32(3), le32(3), le32(0)]
        for chunk in header { img.append(chunk) }
        let raw = Data(repeating: 0xAB, count: bs)
        img += le16(0xCAC1) + le16(0) + le32(1) + le32(UInt32(12 + bs)) + raw                      // RAW
        img += le16(0xCAC2) + le16(0) + le32(1) + le32(16) + Data([0x11, 0x22, 0x33, 0x44])         // FILL
        img += le16(0xCAC3) + le16(0) + le32(1) + le32(12)                                          // DONT_CARE
        let src = tmp("s.img"), dst = tmp("d.img")
        try img.write(to: src)
        try SparseImage.convert(src, to: dst)
        let out = try Data(contentsOf: dst)
        XCTAssertEqual(out.count, 3 * bs)
        XCTAssertEqual(out.prefix(bs), raw)
        XCTAssertEqual(out[bs..<(bs + 8)], Data([0x11, 0x22, 0x33, 0x44, 0x11, 0x22, 0x33, 0x44]))
        XCTAssertEqual(out.suffix(bs), Data(count: bs))
    }

    func testAndroidInfoBoards() {
        let t = "require board=sunfish|redfin\nrequire version-bootloader=abc\n"
        XCTAssertEqual(ImportSession.parseBoards(t), ["sunfish", "redfin"])
    }

    func testRoleFromName() {
        XCTAssertEqual(ImageClassifier.roleFromName("system.img"), .system)
        XCTAssertEqual(ImageClassifier.roleFromName("vendor_boot.img"), .vendorBoot)
        XCTAssertEqual(ImageClassifier.roleFromName("payload.bin"), .otaPayload)
        XCTAssertEqual(ImageClassifier.roleFromName("AP_G991B.tar.md5"), .vendorContainer)
    }

    func testOTAIsIncompatible() {
        var f = InspectedFile(url: URL(fileURLWithPath: "/x/payload.bin"), origin: .extracted, name: "payload.bin", size: 1)
        f.role = .otaPayload
        let r = CompatibilityChecker.evaluate(files: [f], zips: [], requestedProfile: nil)
        XCTAssertEqual(r.verdict, .incompatible)
    }

    func testFactoryImageBoardIsIncompatible() {
        var z = ZipFindings(zip: URL(fileURLWithPath: "/x/image.zip")); z.boards = ["sunfish"]
        let r = CompatibilityChecker.evaluate(files: [], zips: [z], requestedProfile: nil)
        XCTAssertEqual(r.verdict, .incompatible)
    }

    func testBareGSIAsksForMoreFiles() {
        var f = InspectedFile(url: URL(fileURLWithPath: "/x/system.img"), origin: .extracted, name: "system.img", size: 1)
        f.role = .system; f.arch = .arm64
        let r = CompatibilityChecker.evaluate(files: [f], zips: [], requestedProfile: nil)
        XCTAssertEqual(r.verdict, .needsMoreFiles)
    }

    func testX86ISOIsSupported() {
        var f = InspectedFile(url: URL(fileURLWithPath: "/x/android-x86_64-9.0.iso"), origin: .extracted, name: "android-x86_64-9.0.iso", size: 1)
        f.role = .iso; f.arch = .x86_64
        XCTAssertEqual(CompatibilityChecker.evaluate(files: [f], zips: [], requestedProfile: nil).verdict, .supported)
    }
}

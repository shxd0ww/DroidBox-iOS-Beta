import Foundation

/// A directly downloadable file for one catalog entry. Only entries whose bytes were checked (HTTP 200, real
/// Content-Length, ISO 9660 image) carry one; everything else links to the project's page instead.
struct CatalogDownload: Equatable {
    let url: URL
    let fileName: String
    let sizeBytes: Int64
    var sizeText: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
}

/// An image DroidBox can point you to. DroidBox hosts and mirrors nothing: every entry links to the project's own page,
/// and the optional `download` goes straight to that project's own file host.
/// Sources checked while writing this list: blissos.org, sourceforge.net/projects/blissos-x86 (RSS listing),
/// android-x86.org, sourceforge.net/projects/android-x86, developer.android.com/topic/generic-system-image/releases.
struct CatalogImage: Identifiable, Equatable {
    enum Group: String, CaseIterable {
        case pcAndroid = "PC Android (x86_64)"
        case arm64 = "Experimental · arm64 (needs extra files)"
    }
    enum Status { case expected, experimental }

    let id: String
    let title: String
    let android: String
    let arch: String
    let group: Group
    let status: Status
    let summary: String
    let tips: [String]
    let fileExample: String?      // a file name seen on the project's download pages; names change, so treat as an example
    let downloadPage: URL
    let notesPage: URL?
    let sourceName: String
    let download: CatalogDownload?
    let recommendedRAMMB: Int

    var subtitle: String { "\(android) · \(arch)" }
    var statusText: String {
        switch status {
        case .expected: return "Expected to boot, slowly. Not yet verified inside DroidBox."
        case .experimental: return "Experimental. May not boot."
        }
    }
    var canDownload: Bool { download != nil }
}

/// A place the maker publishes its own firmware or its open-source parts. DroidBox only links; it never mirrors.
struct FirmwareSource: Identifiable, Equatable {
    let id: String
    let title: String
    let url: URL
    let note: String
}

/// A phone maker whose firmware people ask about. These pages exist to explain, honestly, why that firmware can't run here,
/// and to hand you the closest image that can.
struct PhoneBrand: Identifiable, Equatable {
    let id: String
    let name: String
    let aliases: [String]            // other names people search for (Redmi, POCO, iQOO…)
    let osName: String
    let families: [String]           // model lines, shown as a plain list; no per-model links are invented
    let formats: [String]            // what that firmware usually looks like
    let whyItCantRun: String
    let closestImageID: String
    let closestNote: String
    let firmware: [FirmwareSource]
    let namePrefixes: [String]       // lowercase file-name hints used by the import checker
    let nameContains: [String]
}

enum ROMCatalog {
    private static func link(_ s: String) -> URL { URL(string: s)! }

    private static let blissSite = link("https://blissos.org")
    private static let blissDocs = link("https://docs.blissos.org/")
    private static let x86Home = link("https://www.android-x86.org/")

    private static func blissISO(_ path: String, _ size: Int64, _ name: String) -> CatalogDownload {
        CatalogDownload(url: link("https://sourceforge.net/projects/blissos-x86/files/\(path)/download"),
                        fileName: name, sizeBytes: size)
    }
    private static func x86ISO(_ path: String, _ size: Int64, _ name: String) -> CatalogDownload {
        CatalogDownload(url: link("https://sourceforge.net/projects/android-x86/files/\(path)/download"),
                        fileName: name, sizeBytes: size)
    }

    static let blissTips: [String] = [
        "Pick an x86_64-v2 build. The v3 builds assume newer CPU features than a virtual CPU should be asked to provide.",
        "Choose the .iso. DroidBox boots ISOs directly, and live mode needs no install.",
        "The Go and FOSS builds use less RAM and are the best choice on a phone.",
        "The first boot is long. Watch the Logs screen for the guest's own output."
    ]

    private static let androidX86Tips: [String] = [
        "Download the 64-bit ISO (the file name contains x86_64).",
        "The project's home page has a Download button that leads to its SourceForge and FossHub mirrors."
    ]

    static let images: [CatalogImage] = [
        CatalogImage(id: "bliss-16-gapps", title: "BlissOS 16.9.7 (Google apps)", android: "Android 13", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The newest BlissOS 16 line on the project's site, with Google apps included. Its site calls the 16.x builds beta.",
                     tips: blissTips, fileExample: "Bliss-v16.9.7-x86_64-OFFICIAL-gapps-20241011.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS16/Gapps/Generic", 2_429_550_592,
                                        "Bliss-v16.9.7-x86_64-OFFICIAL-gapps-20241011.iso"),
                     recommendedRAMMB: 3072),
        CatalogImage(id: "bliss-16-foss", title: "BlissOS 16.9.7 (FOSS, no Google apps)", android: "Android 13", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The same Android 13 base without Google apps. The FOSS builds ship microG and a few extra apps.",
                     tips: blissTips, fileExample: "Bliss-v16.9.7-x86_64-OFFICIAL-foss-20241011.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS16/FOSS/Generic", 2_342_518_784,
                                        "Bliss-v16.9.7-x86_64-OFFICIAL-foss-20241011.iso"),
                     recommendedRAMMB: 3072),
        CatalogImage(id: "bliss-16-go", title: "BlissOS Go 16.9.7 (lightweight)", android: "Android 13 (Go)", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "Android Go edition aimed at low-end x86_64-v2 hardware. The lightest option here, which matters under emulation.",
                     tips: blissTips, fileExample: "Bliss-Go-v16.9.7-x86_64-OFFICIAL-gapps-20240911.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS16/Gapps/Go", 2_348_810_240,
                                        "Bliss-Go-v16.9.7-x86_64-OFFICIAL-gapps-20240911.iso"),
                     recommendedRAMMB: 2048),
        CatalogImage(id: "bliss-15", title: "BlissOS 15.9.2 (Google apps)", android: "Android 12L", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The BlissOS 15.x line, which the project describes as stable.",
                     tips: blissTips, fileExample: "Bliss-v15.9.2-x86_64-OFFICIAL-gapps-20241012.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS15/Gapps/Generic", 2_078_277_632,
                                        "Bliss-v15.9.2-x86_64-OFFICIAL-gapps-20241012.iso"),
                     recommendedRAMMB: 3072),
        CatalogImage(id: "bliss-14", title: "BlissOS 14.10.3 (FOSS)", android: "Android 11", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "An older, lighter BlissOS line. Useful if newer builds are too slow for your device.",
                     tips: blissTips, fileExample: "Bliss-v14.10.3-x86_64-OFFICIAL-foss-20241012.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS14/FOSS/Generic", 2_040_528_896,
                                        "Bliss-v14.10.3-x86_64-OFFICIAL-foss-20241012.iso"),
                     recommendedRAMMB: 2560),
        CatalogImage(id: "bliss-14-go", title: "BlissOS Go 14.10.3 (lightest Bliss)", android: "Android 11 (Go)", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The smallest BlissOS build listed here. Fewest background services, so the best chance of a usable desktop under TCG.",
                     tips: blissTips, fileExample: "Bliss-Go-v14.10.3-x86_64-OFFICIAL-foss-20241012.iso",
                     downloadPage: blissSite, notesPage: blissDocs, sourceName: "blissos.org",
                     download: blissISO("Official/BlissOS14/FOSS/Go", 2_045_771_776,
                                        "Bliss-Go-v14.10.3-x86_64-OFFICIAL-foss-20241012.iso"),
                     recommendedRAMMB: 2048),
        CatalogImage(id: "androidx86-9", title: "Android-x86 9.0-r2", android: "Android 9 (Pie)", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The last 9.0 release from the Android-x86 project. Small, and a good first test.",
                     tips: androidX86Tips, fileExample: "android-x86_64-9.0-r2.iso",
                     downloadPage: x86Home, notesPage: link("https://www.android-x86.org/releases/releasenote-9-0-r2"),
                     sourceName: "android-x86.org",
                     download: x86ISO("Release%209.0/android-x86_64-9.0-r2.iso", 965_738_496, "android-x86_64-9.0-r2.iso"),
                     recommendedRAMMB: 2048),
        CatalogImage(id: "androidx86-8", title: "Android-x86 8.1-r6", android: "Android 8.1 (Oreo)", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "A security-update release of the 8.1 line. Older Android, lighter on the emulated CPU.",
                     tips: androidX86Tips, fileExample: "android-x86_64-8.1-r6.iso",
                     downloadPage: x86Home, notesPage: link("https://www.android-x86.org/releases/releasenote-8-1-r6"),
                     sourceName: "android-x86.org",
                     download: x86ISO("Release%208.1/android-x86_64-8.1-r6.iso", 888_143_872, "android-x86_64-8.1-r6.iso"),
                     recommendedRAMMB: 2048),
        CatalogImage(id: "androidx86-7", title: "Android-x86 7.1-r5", android: "Android 7.1 (Nougat)", arch: "x86_64",
                     group: .pcAndroid, status: .expected,
                     summary: "The oldest release listed here. Lightest, but many current apps no longer support Android 7.",
                     tips: androidX86Tips, fileExample: "android-x86_64-7.1-r5.iso",
                     downloadPage: x86Home, notesPage: link("https://www.android-x86.org/releases/releasenote-7-1-r5"),
                     sourceName: "android-x86.org",
                     download: x86ISO("Release%207.1/android-x86_64-7.1-r5.iso", 921_698_304, "android-x86_64-7.1-r5.iso"),
                     recommendedRAMMB: 1536),
        CatalogImage(id: "aosp-gsi-arm64", title: "AOSP Generic System Image (arm64)", android: "Android (current GSI)", arch: "arm64",
                     group: .arm64, status: .experimental,
                     summary: "Google's generic system image. A system.img by itself cannot boot: DroidBox will ask for a kernel and ramdisk (and normally a vendor image) built for virtual hardware.",
                     tips: ["Downloading requires accepting Google's licence on its page; the licence limits use to app testing and development.",
                            "Expect DroidBox's \"not enough files\" screen until you add a virtio-capable arm64 kernel and matching ramdisk and vendor images.",
                            "Nothing here is checked for you: a kernel command line that doesn't match the build will simply hang."],
                     fileExample: nil,
                     downloadPage: link("https://developer.android.com/topic/generic-system-image/releases"), notesPage: nil,
                     sourceName: "developer.android.com",
                     download: nil, recommendedRAMMB: 2048)
    ]

    static func image(_ id: String) -> CatalogImage? { images.first { $0.id == id } }

    private static let commonWhy = "A phone ROM is built for the exact chip, bootloader and hardware of one model. A virtual machine has none of that hardware, so the kernel and drivers inside the firmware have nothing to run on."

    private static func src(_ id: String, _ title: String, _ url: String, _ note: String) -> FirmwareSource {
        FirmwareSource(id: id, title: title, url: link(url), note: note)
    }

    static let brands: [PhoneBrand] = [
        PhoneBrand(id: "samsung", name: "Samsung", aliases: ["Galaxy"],
                   osName: "One UI",
                   families: ["Galaxy S", "Galaxy Note", "Galaxy Z (foldables)", "Galaxy A", "Galaxy M", "Galaxy Tab"],
                   formats: ["Odin packages: .tar.md5 files named AP_, BL_, CP_, CSC_", "Multi-CSC .zip updates"],
                   whyItCantRun: "Samsung firmware is made for the Exynos or Snapdragon chip in one Galaxy model, with a matching bootloader. The Odin packages are for Samsung's flashing tool, not for booting. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps, the same Android generation as One UI 5. The look and features are different.",
                   firmware: [src("ss-dl", "Samsung download centre", "https://www.samsung.com/us/support/downloads/", "Manuals, Smart Switch and firmware notes for US models."),
                              src("ss-ss", "Smart Switch", "https://www.samsung.com/us/support/owners/app/smart-switch", "Samsung's own tool that can update and back up a phone's firmware.")],
                   namePrefixes: ["ap_", "bl_", "cp_", "csc_", "home_csc_"], nameContains: [".tar.md5", "samsung", "odin"]),
        PhoneBrand(id: "xiaomi", name: "Xiaomi", aliases: ["Redmi", "POCO"],
                   osName: "HyperOS / MIUI",
                   families: ["Xiaomi numbered series", "Redmi Note", "Redmi numbered", "POCO X / F / M", "Xiaomi Pad"],
                   formats: ["Fastboot ROM archives (.tgz) with flash scripts", "Recovery ROM .zip files"],
                   whyItCantRun: "Xiaomi ROMs target a specific Snapdragon or MediaTek device and are installed with fastboot or recovery. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A clean Android 13 base without Google apps. HyperOS's interface isn't included.",
                   firmware: [src("mi-support", "Xiaomi support", "https://www.mi.com/global/support/", "Official support hub for MIUI and HyperOS updates."),
                              src("mi-hyperos", "HyperOS", "https://www.mi.com/global/hyperos/", "Xiaomi's page for the current OS line.")],
                   namePrefixes: [], nameContains: ["miui", "hyperos", "xiaomi", "redmi", "poco", "flash_all"]),
        PhoneBrand(id: "oppo", name: "Oppo", aliases: ["Find", "Reno"],
                   osName: "ColorOS",
                   families: ["Find X / N", "Reno", "A series", "K series"],
                   formats: ["Encrypted .ofp or .ozip packages", "OTA .zip files"],
                   whyItCantRun: "Oppo packages are encrypted or wrapped for their own flashing tools, and the contents are built for one chipset. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. ColorOS's interface isn't included.",
                   firmware: [src("oppo-sup", "Oppo support", "https://www.oppo.com/en/support/", "Official software updates and service centre.")],
                   namePrefixes: [], nameContains: [".ofp", ".ozip", "coloros", "oppo"]),
        PhoneBrand(id: "realme", name: "Realme", aliases: [],
                   osName: "realme UI",
                   families: ["GT series", "Number series", "Narzo", "C series"],
                   formats: [".ozip packages", "OTA .zip files"],
                   whyItCantRun: "Realme uses the same encrypted package format as Oppo, tied to one device and chipset. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. realme UI's interface isn't included.",
                   firmware: [src("rm-faq", "Realme support", "https://www.realme.com/global/support/faq", "Official support and update help."),
                              src("rm-home", "realme.com", "https://www.realme.com/global/", "Product and software pages.")],
                   namePrefixes: [], nameContains: ["realme", ".ozip"]),
        PhoneBrand(id: "oneplus", name: "OnePlus", aliases: [],
                   osName: "OxygenOS",
                   families: ["OnePlus numbered flagships", "Nord", "Ace"],
                   formats: ["Full OTA .zip files (containing payload.bin)"],
                   whyItCantRun: "OnePlus updates are OTA packages for one device: update data in a payload, not a disk image. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps, a close match for a light, stock-style experience.",
                   firmware: [src("op-update", "OnePlus software update", "https://www.oneplus.com/us/support/software-update", "Official OxygenOS update downloads and notes.")],
                   namePrefixes: [], nameContains: ["oneplus", "oxygenos", "hydrogenos"]),
        PhoneBrand(id: "vivo", name: "Vivo", aliases: ["iQOO"],
                   osName: "Funtouch OS / OriginOS",
                   families: ["X series", "V series", "Y series", "iQOO numbered"],
                   formats: ["Vendor update packages"],
                   whyItCantRun: "Vivo firmware is tied to the phone's chipset and its vendor flashing process. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. Vivo's interface isn't included.",
                   firmware: [src("vivo-sup", "Vivo support", "https://www.vivo.com/en/support/", "Official software update and service pages.")],
                   namePrefixes: [], nameContains: ["vivo", "funtouch", "originos", "iqoo"]),
        PhoneBrand(id: "pixel", name: "Google Pixel", aliases: ["Pixel"],
                   osName: "Pixel Android",
                   families: ["Pixel numbered", "Pixel a-series", "Pixel Fold / Tablet"],
                   formats: ["Factory image .zip (bootloader, radio, image zip, flash-all script)"],
                   whyItCantRun: "Pixel is the closest thing to stock Android, but its factory images are still built for Pixel hardware (Tensor chip, Pixel bootloader and radio). DroidBox reads android-info.txt, sees the Pixel board name and refuses. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A clean Android 13 base. The Google GSI is the official generic build but needs extra kernel files (see its catalog entry).",
                   firmware: [src("px-images", "Pixel factory images", "https://developers.google.com/android/images", "Google's own factory images and full OTA images for every Pixel.")],
                   namePrefixes: [], nameContains: ["-factory-", "pixel", "flash-all"]),
        PhoneBrand(id: "motorola", name: "Motorola", aliases: ["Moto"],
                   osName: "My UX",
                   families: ["Edge", "Razr", "Moto G", "Moto E"],
                   formats: ["Fastboot packages with flashfile.xml / servicefile.xml"],
                   whyItCantRun: "Motorola packages are fastboot flashing sets for one device. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps; both stay close to stock Android in look.",
                   firmware: [src("moto-sup", "Motorola support", "https://www.motorola.com/us/support", "Official software and repair support.")],
                   namePrefixes: [], nameContains: ["flashfile.xml", "servicefile.xml", "motorola"]),
        PhoneBrand(id: "huawei", name: "Huawei", aliases: ["Honor"],
                   osName: "EMUI / HarmonyOS",
                   families: ["P series", "Mate series", "Nova", "Enjoy"],
                   formats: ["UPDATE.APP inside update packages (dload)"],
                   whyItCantRun: "Huawei packages target their own Kirin or partner chips. Newer HarmonyOS versions are not Android-based at all. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A build that doesn't depend on Google apps, like Huawei's devices. The interface differs.",
                   firmware: [src("hw-sup", "Huawei support", "https://consumer.huawei.com/en/support/", "Official EMUI / HarmonyOS update pages.")],
                   namePrefixes: [], nameContains: ["update.app", "huawei", "honor", "emui", "harmonyos"]),
        PhoneBrand(id: "honor", name: "Honor", aliases: [],
                   osName: "MagicOS",
                   families: ["Magic series", "Number series", "X series"],
                   formats: ["Vendor update packages"],
                   whyItCantRun: "Honor builds MagicOS for specific Snapdragon or MediaTek chips and flashes it with the vendor's own tool. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A build that doesn't depend on Google apps. MagicOS's interface isn't included.",
                   firmware: [src("hn-sup", "Honor support", "https://www.honor.com/global/support/", "Official support and software updates.")],
                   namePrefixes: [], nameContains: ["magicos", "honor"]),
        PhoneBrand(id: "sony", name: "Sony", aliases: ["Xperia"],
                   osName: "Xperia Android",
                   families: ["Xperia 1", "Xperia 5", "Xperia 10"],
                   formats: [".ftf files for Flashtool and similar vendor packages"],
                   whyItCantRun: "Xperia firmware is built for Sony's device and bootloader. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A clean Android 13 base, like Sony's near-stock interface.",
                   firmware: [src("sy-open", "Sony Open Devices", "https://developer.sony.com/develop/open-devices/", "Sony's official AOSP program for Xperia: sources, binaries and flashing guides.")],
                   namePrefixes: [], nameContains: [".ftf", "xperia", "sony"]),
        PhoneBrand(id: "nothing", name: "Nothing", aliases: [],
                   osName: "Nothing OS",
                   families: ["Phone (1)", "Phone (2)", "Phone (2a)", "CMF by Nothing"],
                   formats: ["OTA .zip files and fastboot images"],
                   whyItCantRun: "Nothing OS builds are made for one Nothing phone. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A clean Android 13 base. Nothing OS's interface isn't included.",
                   firmware: [src("nt-home", "Nothing", "https://nothing.tech/pages/support", "Official support and software update notes.")],
                   namePrefixes: [], nameContains: ["nothingos", "nothing_os", "nothing-os"]),
        PhoneBrand(id: "asus", name: "Asus", aliases: ["ROG Phone", "Zenfone"],
                   osName: "ZenUI / ROG UI",
                   families: ["ROG Phone", "Zenfone", "Zenfone Max"],
                   formats: ["OTA .zip files", "Raw firmware packages from Asus support"],
                   whyItCantRun: "Asus packages are built for one model's chipset and flashed with Asus's own tools. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. ZenUI's interface isn't included.",
                   firmware: [src("as-sup", "Asus support", "https://www.asus.com/support/", "Official firmware and driver downloads.")],
                   namePrefixes: [], nameContains: ["zenfone", "asus", "rog"]),
        PhoneBrand(id: "lg", name: "LG", aliases: [],
                   osName: "LG UX",
                   families: ["G series", "V series", "Velvet", "Wing"],
                   formats: [".kdz and .dz firmware files for LG's flashing tools"],
                   whyItCantRun: "LG firmware ships in .kdz containers for LG's own tool, built for one model. LG no longer makes phones, so updates have stopped. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. LG UX's interface isn't included.",
                   firmware: [src("lg-sup", "LG support", "https://www.lg.com/global/support/", "Official support archive (mobile section is historical).")],
                   namePrefixes: [], nameContains: [".kdz", "lge", "lg-"]),
        PhoneBrand(id: "hmd", name: "HMD / Nokia", aliases: ["Nokia"],
                   osName: "Android One / HMD UI",
                   families: ["Nokia X", "Nokia G", "Nokia C", "HMD Pulse"],
                   formats: ["OTA .zip files", "Fastboot images for some models"],
                   whyItCantRun: "Nokia and HMD images are built for the specific model's chipset. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A near-stock Android 13 base, closest to Android One's look.",
                   firmware: [src("hmd-sup", "HMD support", "https://www.hmd.com/en_int/support", "Official support and software updates.")],
                   namePrefixes: [], nameContains: ["nokia", "hmd"]),
        PhoneBrand(id: "tecno", name: "Tecno", aliases: ["Infinix", "itel", "Transsion"],
                   osName: "HiOS / XOS",
                   families: ["Camon", "Pova", "Phantom", "Infinix Note / Hot", "itel numbered"],
                   formats: ["Vendor update packages and OTA .zip files"],
                   whyItCantRun: "Tecno, Infinix and itel firmware is built for MediaTek or Unisoc chips in one model, and distributed through the vendor's own tool. " + commonWhy,
                   closestImageID: "bliss-16-go",
                   closestNote: "The lightweight Android Go build suits the low-end hardware these phones target.",
                   firmware: [src("tc-sup", "Tecno support", "https://www.tecno-mobile.com/support/", "Official support and software pages.")],
                   namePrefixes: [], nameContains: ["tecno", "infinix", "itel", "hios", "xos"]),
        PhoneBrand(id: "zte", name: "ZTE", aliases: ["Nubia", "RedMagic"],
                   osName: "MyOS / RedMagic OS",
                   families: ["Axon", "Blade", "Nubia Z", "RedMagic"],
                   formats: ["Vendor update packages"],
                   whyItCantRun: "ZTE and Nubia builds target one model's chipset and bootloader. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. MyOS's interface isn't included.",
                   firmware: [src("zte-sup", "ZTE support", "https://www.ztedevices.com/en/support.html", "Official support and software downloads.")],
                   namePrefixes: [], nameContains: ["zte", "nubia", "redmagic"]),
        PhoneBrand(id: "lenovo", name: "Lenovo", aliases: ["Motorola"],
                   osName: "ZUI",
                   families: ["Legion Phone", "K series", "Tab"],
                   formats: ["Fastboot packages", "OTA .zip files"],
                   whyItCantRun: "Lenovo phone firmware is built for one model's chipset and flashed with fastboot. " + commonWhy,
                   closestImageID: "bliss-16-gapps",
                   closestNote: "Android 13 with Google apps. ZUI's interface isn't included.",
                   firmware: [src("len-sup", "Lenovo support", "https://support.lenovo.com/", "Official firmware and driver downloads.")],
                   namePrefixes: [], nameContains: ["lenovo", "zui", "legion"]),
        PhoneBrand(id: "htc", name: "HTC", aliases: [],
                   osName: "Sense",
                   families: ["U series", "Desire"],
                   formats: ["RUU .exe / .zip packages", "OTA .zip files"],
                   whyItCantRun: "HTC RUU packages are signed for one model and flashed by HTC's tool. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A near-stock Android 13 base.",
                   firmware: [src("htc-sup", "HTC support", "https://www.htc.com/us/support/", "Official support archive.")],
                   namePrefixes: [], nameContains: ["htc", "ruu", "sense"]),
        PhoneBrand(id: "fairphone", name: "Fairphone", aliases: [],
                   osName: "Fairphone OS",
                   families: ["Fairphone 4", "Fairphone 5"],
                   formats: ["OTA .zip files", "Factory images for some models"],
                   whyItCantRun: "Fairphone publishes unusually complete firmware, but it still targets the phone's Snapdragon SoC and its bootloader. " + commonWhy,
                   closestImageID: "bliss-16-foss",
                   closestNote: "A clean Android 13 base, closest to Fairphone's near-stock build.",
                   firmware: [src("fp-sup", "Fairphone support", "https://support.fairphone.com/hc/en-us", "Official support, OS releases and repair guides.")],
                   namePrefixes: [], nameContains: ["fairphone"]),
        PhoneBrand(id: "tcl", name: "TCL", aliases: ["Alcatel"],
                   osName: "TCL UI",
                   families: ["TCL 20 / 30 / 40 series", "Alcatel models"],
                   formats: ["Vendor update packages"],
                   whyItCantRun: "TCL and Alcatel packages are built for one model and flashed with the vendor's tool. " + commonWhy,
                   closestImageID: "bliss-16-go",
                   closestNote: "The lightweight Android Go build suits this class of hardware.",
                   firmware: [src("tcl-sup", "TCL support", "https://www.tcl.com/global/en/support", "Official support and software pages.")],
                   namePrefixes: [], nameContains: ["tcl", "alcatel"])
    ]

    static func brand(_ id: String) -> PhoneBrand? { brands.first { $0.id == id } }

    /// Every bootable image offered as a replacement, best first.
    static func images(for brand: PhoneBrand) -> [CatalogImage] {
        [brand.closestImageID].compactMap { image($0) }
    }

    /// Best guess at which maker an import came from, using only file and zip-entry names. nil when nothing matches.
    static func detectBrand(names: [String]) -> PhoneBrand? {
        let lower = names.map { $0.lowercased() }
        var best: PhoneBrand?
        var bestScore = 0
        for b in brands {
            var score = 0
            for n in lower {
                let byPrefix = b.namePrefixes.contains { n.hasPrefix($0) }
                let byPart = b.nameContains.contains { n.contains($0) }
                if byPrefix || byPart { score += 1 }
            }
            if score > bestScore { best = b; bestScore = score }
        }
        return best
    }
}

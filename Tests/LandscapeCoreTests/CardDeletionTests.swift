import Foundation
import Testing
@testable import LandscapeCore

/// Löschen beim Sichten. Nichts landet im echten Papierkorb: „Papierkorb“ ist ein Ordner im Temp-Verzeichnis.
@Suite struct CardDeletionTests {
    private final class Box {
        let root: URL
        let card: URL
        let dcim: URL
        let bin: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("CardDeletion-\(UUID().uuidString)")
                .resolvingSymlinksInPath()
            card = root.appendingPathComponent("Karte")
            dcim = card.appendingPathComponent("DCIM/100NZ")
            bin = root.appendingPathComponent("Papierkorb")
            for d in [dcim, bin, root.appendingPathComponent("Ordner")] {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            }
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        @discardableResult
        func file(_ path: String, _ content: String = "x") throws -> URL {
            let u = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: u)
            return u
        }

        func onCard(_ name: String, _ content: String = "x") throws -> URL { try file("Karte/DCIM/100NZ/" + name, content) }

        func exists(_ u: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: u.path)) != nil }
        func binned(_ name: String) -> Bool { exists(bin.appendingPathComponent(name)) }

        /// Die Karte ist `Karte`; `failing` lässt das Löschen dieser Dateinamen scheitern.
        func deletion(failing: Set<String> = []) -> CardDeletion {
            let card = card, bin = bin
            struct Refused: LocalizedError { var errorDescription: String? { "verweigert" } }
            return CardDeletion(
                cardRoot: { $0.path.hasPrefix(card.path) ? card : nil },
                remove: { u in
                    if failing.contains(u.lastPathComponent) { throw Refused() }
                    try FileManager.default.removeItem(at: u)
                },
                trash: { u in
                    if failing.contains(u.lastPathComponent) { throw Refused() }
                    try FileManager.default.moveItem(at: u, to: bin.appendingPathComponent(u.lastPathComponent))
                })
        }
    }

    @Test func sharedSidecarStaysWithRaw() throws {
        let b = try Box()
        let jpg = try b.onCard("A.JPG"), raw = try b.onCard("A.NEF"), xmp = try b.onCard("A.xmp")
        let own = try b.onCard("A.JPG.dop"), rawOwn = try b.onCard("A.NEF.dop")
        let r = b.deletion().delete([jpg])
        #expect(r.deleted == [jpg] && r.permanent == [jpg])
        #expect(!b.exists(jpg) && !b.exists(own))
        #expect(b.exists(raw) && b.exists(xmp) && b.exists(rawOwn))
    }

    @Test func sharedSidecarGoesWithLastFile() throws {
        let b = try Box()
        let jpg = try b.onCard("A.JPG"), raw = try b.onCard("A.NEF"), xmp = try b.onCard("A.XMP")
        let r = b.deletion().delete([jpg, raw])
        #expect(r.isComplete && r.deleted.count == 2)
        #expect(!b.exists(xmp))
    }

    @Test func otherMediaIsFoundIgnoringCase() throws {
        let b = try Box()
        let jpg = try b.onCard("A.jpg")
        _ = try b.onCard("a.NEF")
        let xmp = try b.onCard("A.xmp")
        _ = b.deletion().delete([jpg])
        #expect(b.exists(xmp))
    }

    @Test func videoTakesItsThumbnail() throws {
        let b = try Box()
        let mov = try b.onCard("V.MOV"), thm = try b.onCard("V.thm")
        _ = b.deletion().delete([mov])
        #expect(!b.exists(mov) && !b.exists(thm))
    }

    @Test func failedImageKeepsSidecars() throws {
        let b = try Box()
        let raw = try b.onCard("A.NEF"), xmp = try b.onCard("A.xmp"), own = try b.onCard("A.NEF.xmp")
        let r = b.deletion(failing: ["A.NEF"]).delete([raw])
        #expect(r.deleted.isEmpty && r.gone.isEmpty)
        #expect(r.failed.map(\.url) == [raw] && r.failed.first?.reason == "verweigert")
        #expect(b.exists(raw) && b.exists(xmp) && b.exists(own))
    }

    @Test func failedSidecarIsReported() throws {
        let b = try Box()
        let raw = try b.onCard("A.NEF"), xmp = try b.onCard("A.xmp")
        let r = b.deletion(failing: ["A.xmp"]).delete([raw])
        #expect(r.deleted == [raw] && r.sidecarFailed.map(\.url.lastPathComponent) == [xmp.lastPathComponent])
        #expect(!r.isComplete)
    }

    @Test func folderGoesToTrash() throws {
        let b = try Box()
        let jpg = try b.file("Ordner/A.JPG"), xmp = try b.file("Ordner/A.xmp")
        let r = b.deletion().delete([jpg])
        #expect(r.deleted == [jpg] && r.permanent.isEmpty)
        #expect(!b.exists(jpg) && !b.exists(xmp))
        #expect(b.binned("A.JPG") && b.binned("A.xmp"))
    }

    @Test func failedTrashKeepsFile() throws {
        let b = try Box()
        let jpg = try b.file("Ordner/A.JPG"), xmp = try b.file("Ordner/A.xmp")
        let r = b.deletion(failing: ["A.JPG"]).delete([jpg])
        #expect(r.failed.count == 1)
        #expect(b.exists(jpg) && b.exists(xmp))
    }

    @Test func cardVolumeOutsideDCIMGoesToTrash() throws {
        let b = try Box()
        let jpg = try b.file("Karte/Archiv/A.JPG")
        let near = try b.file("Karte/DCIM-alt/B.JPG")
        let d = b.deletion()
        #expect(!d.isOnCard(jpg) && !d.isOnCard(near))
        let r = d.delete([jpg, near])
        #expect(r.permanent.isEmpty && b.binned("A.JPG") && b.binned("B.JPG"))
    }

    @Test func linkedFolderInDCIMIsNotTheCard() throws {
        let b = try Box()
        let real = try b.file("Ordner/A.JPG")
        let link = b.card.appendingPathComponent("DCIM/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real.deletingLastPathComponent())
        #expect(!b.deletion().isOnCard(link.appendingPathComponent("A.JPG")))
    }

    @Test func symlinkKeepsItsTarget() throws {
        let b = try Box()
        let real = try b.file("Ordner/Original.JPG")
        let link = b.dcim.appendingPathComponent("A.JPG")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        _ = b.deletion().delete([link])
        #expect(!b.exists(link) && b.exists(real))
    }

    @Test func foldersAreNeverDeleted() throws {
        let b = try Box()
        _ = try b.onCard("A.JPG")
        let r = b.deletion().delete([b.dcim])
        #expect(r.failed.count == 1 && b.exists(b.dcim.appendingPathComponent("A.JPG")))
    }

    @Test func missingFileCountsAsGone() throws {
        let b = try Box()
        let u = b.dcim.appendingPathComponent("weg.JPG")
        let r = b.deletion().delete([u])
        #expect(r.missing == [u] && r.failed.isEmpty && r.deleted.isEmpty)
    }

    @Test func differingCopyIsKept() throws {
        let b = try Box()
        // Gleiche Größe, Unterschied erst im zweiten Block.
        let same = String(repeating: "a", count: 5 << 20)
        let src = try b.onCard("A.NEF", same + "1"), dst = try b.file("Ziel/A.NEF", same + "2")
        let r = b.deletion().deleteImported([(src, dst)])
        #expect(r.kept == [src] && r.deleted.isEmpty && !r.isComplete)
        #expect(b.exists(src))
    }

    @Test func identicalCopyIsDeleted() throws {
        let b = try Box()
        let body = String(repeating: "a", count: 5 << 20)
        let src = try b.onCard("A.NEF", body), dst = try b.file("Ziel/Neu.NEF", body)
        let r = b.deletion().deleteImported([(src, dst)])
        #expect(r.isComplete && r.deleted == [src])
        #expect(!b.exists(src) && b.exists(dst))
    }

    @Test func missingCopyIsKept() throws {
        let b = try Box()
        let src = try b.onCard("A.NEF")
        let r = b.deletion().deleteImported([(src, b.root.appendingPathComponent("Ziel/A.NEF"))])
        #expect(r.kept == [src] && b.exists(src))
    }

    @Test func sameFileIsNoCopy() throws {
        let b = try Box()
        let src = try b.onCard("A.NEF")
        let hard = b.root.appendingPathComponent("hart.NEF"), soft = b.root.appendingPathComponent("weich.NEF")
        try FileManager.default.linkItem(at: src, to: hard)
        try FileManager.default.createSymbolicLink(at: soft, withDestinationURL: src)
        let r = b.deletion().deleteImported([(src, src), (src, hard), (src, soft)])
        #expect(r.kept.count == 3 && r.deleted.isEmpty && b.exists(src))
    }

    @Test func symlinkSourceComparesItsTarget() throws {
        let b = try Box()
        let real = try b.file("Ordner/Original.NEF", "inhalt")
        let link = b.dcim.appendingPathComponent("A.NEF")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let dst = try b.file("Ziel/A.NEF", "inhalt")
        let r = b.deletion().deleteImported([(link, dst)])
        #expect(r.deleted == [link] && !b.exists(link) && b.exists(real))
    }

    @Test func uncopiedOwnSidecarStaysAfterImport() throws {
        let b = try Box()
        let src = try b.onCard("A.NEF"), dop = try b.onCard("A.NEF.dop", "Bearbeitung")
        let dst = try b.file("Ziel/A.NEF")
        let r = b.deletion().deleteImported([(src, dst)])
        #expect(r.deleted == [src] && r.isComplete && b.exists(dop))
    }

    @Test func deletionAfterImportNeedsCompleteRun() {
        #expect(CardDeletion.mayDeleteAfterImport(requested: true, stopped: false, copied: 3, toCopy: 3))
        #expect(!CardDeletion.mayDeleteAfterImport(requested: true, stopped: false, copied: 2, toCopy: 3))
        #expect(!CardDeletion.mayDeleteAfterImport(requested: true, stopped: true, copied: 3, toCopy: 3))
        #expect(!CardDeletion.mayDeleteAfterImport(requested: false, stopped: false, copied: 3, toCopy: 3))
    }
}

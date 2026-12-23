import XCTest
@testable import LandscapeCore

/// Szenenerkennung der Schnellbearbeitung und Entwicklung für Tierfotos.
final class SceneTests: XCTestCase {
    private func scene(_ labels: [String: Float], subject: Subject? = nil, focal: Double? = 50, iso: Double = 100,
                       p50: Double = 0.45, sat: Double = 0.3, warm: Double = 0) -> SceneKind {
        AutoDevelopEngine.detectScene(labels: labels, subject: subject, focalLength: focal, iso: iso, exposureTime: 0.01,
                                      p50: p50, p95: 0.8, p05: 0.1, satP90: sat, haze: 0.1, skyContrast: 1, warmRatio: warm)
    }

    private func subject(_ labels: [String: Float] = [:], area: Double = 0.03, luma: Double = 0.4) -> Subject {
        Subject(area: area, luma: luma, labels: labels, mask: nil)
    }

    private func analysis(_ scene: SceneKind, subject: Subject?, labels: [String: Float] = [:], p50: Double = 0.45,
                          iso: Double = 100) -> ImageAnalysis {
        ImageAnalysis(url: URL(fileURLWithPath: "/x"), p01: 0.02, p05: 0.1, p50: p50, p95: 0.7, p99: 0.8, clipHigh: 0, clipLow: 0,
                      satP50: 0.2, satP90: 0.4, hazeIndex: 0.1, skyContrast: 1, neutralRGB: nil, asShotTemperature: nil,
                      asShotTint: nil, scene: scene, iso: iso, exposureTime: 0.01, labels: labels, subject: subject)
    }

    func testWholeWordsOnly() {
        XCTAssertEqual(scene(["seal": 0.9]), .general)
        XCTAssertEqual(scene(["husky": 0.9]), .general)
        XCTAssertEqual(scene(["skyscraper": 0.9]), .general)
        XCTAssertEqual(scene(["starfish": 0.9]), .general)
        XCTAssertEqual(scene(["blue_sky": 0.9]), .landscape)
        XCTAssertEqual(scene(["night_sky": 0.9]), .nightSky)
        XCTAssertEqual(scene(["sunset_sunrise": 0.5]), .goldenHour)
        XCTAssertEqual(scene(["ocean": 0.5]), .seascape)
        XCTAssertEqual(AutoDevelopEngine.confidence("night_sky", in: ["blue_sky": 0.9, "night": 0.9]), 0)
    }

    func testAnimalsBeforeNightAndGoldenHour() {
        let bird = subject(["animal": 0.3, "bird": 0.3])
        XCTAssertEqual(scene([:], subject: bird, focal: 600, iso: 12800, p50: 0.1), .wildlife)
        XCTAssertEqual(scene([:], subject: bird, focal: 600, sat: 0.6, warm: 0.5), .wildlife)
        // Kleiner Vogel, den Vision nicht benennt.
        XCTAssertEqual(scene(["grass": 0.5], subject: subject(), focal: 500), .wildlife)
        // Ohne Angabe zur Brennweite entscheidet das erkannte Tier.
        XCTAssertEqual(scene([:], subject: bird, focal: nil), .wildlife)
    }

    func testNotEverySubjectIsAnAnimal() {
        XCTAssertEqual(scene(["sky": 0.9], subject: subject(["building": 0.4]), focal: 400), .landscape)
        XCTAssertEqual(scene([:], subject: subject(["moon": 0.8]), focal: 600, iso: 1600, p50: 0.05), .nightSky)
        XCTAssertEqual(scene(["hill": 0.6], subject: subject(["animal": 0.29, "cow": 0.28], area: 0.007), focal: 30), .landscape)
        XCTAssertEqual(scene(["hill": 0.6], subject: subject(), focal: 28), .landscape)
        XCTAssertEqual(scene(["hill": 0.6], focal: 600), .landscape)
        XCTAssertEqual(scene(["sunset_sunrise": 0.6], subject: subject(["animal": 0.5]), focal: 600), .goldenHour)
    }

    func testExposureFollowsTheAnimal() {
        let p = BulkPreset.builtIns[0]
        // Heller Himmel dahinter: nicht abdunkeln, wenn das Tier selbst dunkel ist.
        let sky = AutoDevelopEngine.developSettings(for: analysis(.wildlife, subject: subject(luma: 0.3), p50: 0.9), preset: p)
        XCTAssertGreaterThan(sky.exposure, 0)
        // Dunkler Wald, Tier richtig belichtet: nicht aufhellen.
        let wood = AutoDevelopEngine.developSettings(for: analysis(.wildlife, subject: subject(luma: 0.4), p50: 0.1), preset: p)
        XCTAssertEqual(wood.exposure, 0, accuracy: 0.05)
    }

    func testWildlifeLook() {
        let p = BulkPreset.builtIns[0]
        XCTAssertEqual(AutoDevelopEngine.wildlifeLook(for: analysis(.wildlife, subject: subject(), labels: ["blue_sky": 0.9]), preset: p)?.id, "bird-in-sky")
        XCTAssertEqual(AutoDevelopEngine.wildlifeLook(for: analysis(.wildlife, subject: subject(), labels: ["grass": 0.5, "land": 0.5]), preset: p)?.id, "natural-wildlife")
        XCTAssertNil(AutoDevelopEngine.wildlifeLook(for: analysis(.wildlife, subject: nil), preset: p))
        XCTAssertNil(AutoDevelopEngine.wildlifeLook(for: analysis(.wildlife, subject: subject()), preset: p, sceneOverride: .landscape))
        XCTAssertNotNil(AutoDevelopEngine.wildlifeLook(for: analysis(.landscape, subject: subject()), preset: p, sceneOverride: .wildlife))
        var fixed = p; fixed.adaptive = false
        XCTAssertNil(AutoDevelopEngine.wildlifeLook(for: analysis(.wildlife, subject: subject()), preset: fixed))
    }

    func testAutoLayersReplaceOnlyThemselves() {
        var list: [Adjustment] = [.layer(filled: true, name: "Eigene")]
        AutoDevelopEngine.setWildlife(.naturalWildlife, strength: 0.75, in: &list)
        AutoDevelopEngine.setWildlife(.birdInSky, strength: 0, in: &list)
        XCTAssertEqual(list.filter { $0.lookID != nil }.map(\.name), [AutoDevelopEngine.wildlifeLayerName])
        XCTAssertEqual(list.lookGroup?.opacity, 0)
        AutoDevelopEngine.setWildlife(nil, strength: 1, in: &list)
        XCTAssertEqual(list.map(\.name), ["Eigene"])
        // Selbst gewählter Look bleibt.
        list.applyLook(.lowKeyWildlife)
        let own = list
        AutoDevelopEngine.setWildlife(.birdInSky, strength: 1, in: &list)
        AutoDevelopEngine.setWildlife(nil, strength: 1, in: &list)
        XCTAssertEqual(list, own)
    }

    func testComponentsLargestFirst() {
        let on = [true, false, false, false,
                  false, false, true, true,
                  false, false, true, true]
        XCTAssertEqual(AutoDevelopEngine.components(on, 4, 3), [CGRect(x: 2, y: 1, width: 2, height: 2), CGRect(x: 0, y: 0, width: 1, height: 1)])
    }
}

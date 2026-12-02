import XCTest

// ORBIT SIM CRAWL. Runs on the iPhone 16e simulator in CI (.github/workflows/sim.yml), with no phone attached.
// 1. Pairs with a fake PC (an unreachable .invalid host), the same as a phone whose PC is offline.
// 2. Opens every orbit:// route and every Lens tool directly (the `-orbitRoute` launch argument), screenshots it,
//    and fails if the app stops running.
// 3. Taps every reachable button on the main screens one level deep, relaunching between taps.
// The simulator has no camera, ARKit or Neural Engine parity: camera tools are checked for graceful handling only.

final class OrbitCrawlTests: XCTestCase {
    static let routes = ["here", "powerhour", "walkin", "money", "crew", "brainlab", "pipeline", "rose", "timelapse",
                         "vision", "core", "palette", "capture", "missions", "copilot", "briefing", "radio",
                         "live", "deck", "whisper", "wingman", "talk", "halo", "spar", "studio", "hunt", "shield", "eye", "bio", "looks", "ghost",
                         "genesis", "town", "avatar", "highlights"]
    static let tools = ["spatial", "measure", "objects", "text", "lookup", "lift", "docs", "brand", "filters",
                        "body", "air", "translate", "insight", "count"]

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(route: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-orbitUITest", "1"]
        if let route { app.launchArguments += ["-orbitRoute", route] }
        app.launch()
        sleep(5)
        allowSystemPrompts()
        return app
    }

    /// Speech recognition isn't covered by `simctl privacy grant all`: answer iOS's own permission alerts (the phone
    /// itself already has these granted), so the screens underneath get screenshotted.
    private func allowSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let allow = springboard.buttons["Allow"]
            guard allow.waitForExistence(timeout: 1.5) else { return }
            allow.tap()
            sleep(1)
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func alive(_ app: XCUIApplication, after what: String) -> Bool {
        if app.state == .runningForeground { return true }
        print("CRAWL CRASH after \(what): state \(app.state.rawValue)")
        XCTFail("App stopped running after \(what)")
        return false
    }

    private func safeName(_ s: String) -> String {
        let cleaned = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
        return String(String(cleaned).prefix(32))
    }

    /// Pairs with a host that can't exist, so every network call fails fast like an offline PC.
    private func pairIfNeeded(_ app: XCUIApplication) {
        let field = app.textFields.firstMatch
        guard app.buttons["Pair"].exists, field.exists else { return }
        field.tap()
        field.typeText("orbit://pair?u=https://orbit-uitest.invalid&k=" + String(repeating: "u", count: 40))
        app.buttons["Pair"].tap()
        sleep(4)
        print("CRAWL paired with the fake PC")
    }

    func test01LaunchAndPair() {
        let app = launch()
        shot(app, "00-first-launch")
        alive(app, after: "launch")
        pairIfNeeded(app)
        sleep(4)
        shot(app, "01-home")
        alive(app, after: "pairing")
        app.terminate()
    }

    func test02Routes() {
        pairIfNeeded(launch())
        for r in Self.routes {
            let app = launch(route: r)
            sleep(3)
            shot(app, "route-" + r)
            print("CRAWL route \(r)")
            alive(app, after: "route \(r)")
            app.terminate()
        }
    }

    func test03LensTools() {
        pairIfNeeded(launch())
        for t in Self.tools {
            let app = launch(route: t)
            sleep(4)
            shot(app, "tool-" + t)
            print("CRAWL tool \(t)")
            alive(app, after: "tool \(t)")
            app.terminate()
        }
    }

    /// A button by its identifier, scrolling down to it (Studio's grid is lazy: tiles below the fold aren't there yet).
    private func scrolled(_ app: XCUIApplication, to id: String) -> XCUIElement? {
        let e = app.buttons[id]
        // Fully on screen, clear of the status bar and home indicator: a sliver at the bottom edge counts as
        // hittable, but a tap at its centre lands off screen.
        let screen: CGRect = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 44)
        func ready() -> Bool { e.exists && e.isHittable && screen.contains(e.frame) }
        for _ in 0..<6 {
            if ready() { return e }
            app.swipeUp()
            sleep(1)
        }
        return ready() ? e : nil
    }

    /// ORBIT 3.0 phase 5 in Studio: Sign Mockup, Listing Kit and 3D Capture through their details to the camera
    /// screen (3D Capture says it needs ARKit here), then Rave's list.
    func test05HoloStudio() {
        pairIfNeeded(launch())
        for kind in ["sign", "listing", "capture"] {
            let app = launch(route: "studio")
            guard let tile = scrolled(app, to: "studio.kind." + kind) else {
                XCTFail("No Studio tile for \(kind)")
                app.terminate()
                continue
            }
            tile.tap()
            sleep(2)
            shot(app, "studio-" + kind + "-details")
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 3) {
                field.tap()
                field.typeText("Oak Street Tire\n")
                sleep(1)
            }
            if let go = scrolled(app, to: "Start shooting") {
                go.tap()
                sleep(3)
                allowSystemPrompts()
            } else {
                XCTFail("No Start shooting for \(kind)")
            }
            shot(app, "studio-" + kind + "-shoot")
            print("CRAWL studio \(kind)")
            alive(app, after: "studio \(kind)")
            app.terminate()
        }
        let app = launch(route: "studio")
        if let rave = scrolled(app, to: "studio.rave") {
            rave.tap()
            sleep(3)
            shot(app, "studio-rave")
            print("CRAWL studio rave")
            alive(app, after: "rave")
        } else {
            XCTFail("No Rave entry in Studio")
        }
        app.terminate()
    }

    /// ORBIT 3.0 #4 Find Anything: Spatial's Find sheet (no ARKit here, so Remember things stays off) and a search.
    func test06FindAnything() {
        pairIfNeeded(launch())
        let app = launch(route: "find")
        let find = app.buttons["Find"].firstMatch
        if find.waitForExistence(timeout: 6) && find.isHittable {
            find.tap()
            sleep(2)
            shot(app, "find-sheet")
            let keys = app.buttons["keys"].firstMatch
            if keys.waitForExistence(timeout: 3) {
                keys.tap()
                sleep(4)
                shot(app, "find-keys")
            }
            print("CRAWL find")
        } else {
            XCTFail("No Find button in Spatial")
        }
        alive(app, after: "find")
        app.terminate()
    }

    /// ORBIT 3.0 #28 Room OS, #11 Holo Table, #12 Rose: Spatial's Place sheet lists the live panels and the holograms.
    func test07RoomOS() {
        pairIfNeeded(launch())
        let app = launch(route: "roomos")
        let place = app.buttons["Place"].firstMatch
        if place.waitForExistence(timeout: 6) && place.isHittable {
            place.tap()
            sleep(2)
            shot(app, "place-sheet")
            XCTAssertTrue(app.buttons["place.table"].firstMatch.waitForExistence(timeout: 4), "No Holo Table row")
            XCTAssertTrue(app.buttons["place.rose"].firstMatch.exists, "No Rose row")
            print("CRAWL place")
        } else {
            XCTFail("No Place button in Spatial")
        }
        alive(app, after: "place")
        app.terminate()
    }

    func test08LockIn() {
        pairIfNeeded(launch())
        let app = launch(route: "lockin")
        let card = app.buttons["lockin.card"].firstMatch
        if card.waitForExistence(timeout: 6) && card.isHittable {
            card.tap()
            sleep(2)
            shot(app, "lockin-sheet")
            XCTAssertTrue(app.buttons["lockin.save"].firstMatch.waitForExistence(timeout: 4), "No Save on the Lock-In sheet")
            print("CRAWL lockin")
        } else {
            XCTFail("No Lock-In card on Power Hour")
        }
        alive(app, after: "lockin")
        app.terminate()
    }

    /// ORBIT 3.0 #29 Shield: the screen opens and says something (the fake PC is offline, so it says that).
    func test09Shield() {
        pairIfNeeded(launch())
        let app = launch(route: "shield")
        let status = app.staticTexts["shield.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Shield status line")
        sleep(2)
        shot(app, "shield")
        print("CRAWL shield")
        alive(app, after: "shield")
        app.terminate()
    }

    /// ORBIT 3.0 #25 Rose's Eye: the screen opens and says something (the fake PC is offline, so the camera stays off).
    func test10Eye() {
        pairIfNeeded(launch())
        let app = launch(route: "eye")
        let status = app.staticTexts["eye.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Eye status line")
        sleep(2)
        shot(app, "eye")
        print("CRAWL eye")
        alive(app, after: "eye")
        app.terminate()
    }

    /// ORBIT 3.0 #17 Bio Mode: the screen opens with its pulse card (the camera only starts on a tap).
    func test11Bio() {
        pairIfNeeded(launch())
        let app = launch(route: "bio")
        let status = app.staticTexts["bio.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Bio status line")
        sleep(1)
        shot(app, "bio")
        print("CRAWL bio")
        alive(app, after: "bio")
        app.terminate()
    }

    /// ORBIT 3.0 #16 Shape-shifter: the screen opens and says which look is worn (the fake PC is offline).
    func test12Looks() {
        pairIfNeeded(launch())
        let app = launch(route: "looks")
        let status = app.staticTexts["looks.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Shape-shifter status line")
        sleep(1)
        shot(app, "looks")
        print("CRAWL looks")
        alive(app, after: "looks")
        app.terminate()
    }

    /// ORBIT 3.0 #15 Ghost Hands: the screen opens and says what Rose is doing on the phone (the fake PC is offline).
    func test13Ghost() {
        pairIfNeeded(launch())
        let app = launch(route: "ghost")
        let status = app.staticTexts["ghost.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Ghost Hands status line")
        sleep(1)
        shot(app, "ghost")
        print("CRAWL ghost")
        alive(app, after: "ghost")
        app.terminate()
    }

    /// ORBIT 3.0 #22 Genesis: the screen opens, and a tool's page runs in its walled-off web view with ORBIT's bridge
    /// (saved data, haptics) while its no-network policy holds. Under -orbitUITest the app carries one built-in tool,
    /// "Bridge check", that tests exactly that and says "Bridge OK" (the fake PC is offline).
    func test14Genesis() {
        pairIfNeeded(launch())
        var app = launch(route: "genesis")
        let status = app.staticTexts["genesis.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No Genesis status line")
        sleep(1)
        shot(app, "genesis")
        print("CRAWL genesis")
        alive(app, after: "genesis")
        app.terminate()

        app = launch(route: "genesis?id=uitest-bridge")
        let ok = app.staticTexts["Bridge OK"].firstMatch
        let passed = ok.waitForExistence(timeout: 20)
        if !passed {
            let said = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Bridge' OR label BEGINSWITH 'Checking'")).firstMatch
            print("CRAWL genesis tool says: " + (said.exists ? said.label : "nothing"))
        }
        XCTAssertTrue(passed, "The Genesis bridge check didn't pass")
        shot(app, "genesis-tool")
        print("CRAWL genesis tool")
        alive(app, after: "genesis tool")
        app.terminate()
    }

    /// ORBIT 3.0 #23 Roseburg in a Box: the screen opens and says it's simulated, even with the PC offline.
    func test15Town() {
        pairIfNeeded(launch())
        let app = launch(route: "town")
        let badge = app.staticTexts["town.simulated"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 8), "No Simulated badge")
        XCTAssertTrue(app.staticTexts["town.status"].firstMatch.exists, "No line saying how far to trust it")
        XCTAssertTrue(app.textFields["town.line"].firstMatch.exists || app.textViews["town.line"].firstMatch.exists,
                      "No box for the line or price")
        sleep(1)
        shot(app, "town")
        print("CRAWL town")
        alive(app, after: "town")
        app.terminate()
    }

    /// ORBIT 3.0 #26 Avatar + The Show: the character draws and idles (the simulator has no face sensor), the screen
    /// says why, and recording stays off without face tracking.
    func test16Avatar() {
        pairIfNeeded(launch())
        let app = launch(route: "avatar")
        let status = app.staticTexts["avatar.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8), "No avatar status line")
        XCTAssertTrue(status.label.hasPrefix("Face tracking needs"), "Says: " + status.label)
        let record = app.buttons["avatar.record"].firstMatch
        XCTAssertTrue(record.exists && !record.isEnabled, "Record should be off without a face sensor")
        sleep(2)
        shot(app, "avatar")
        print("CRAWL avatar")
        alive(app, after: "avatar")
        app.terminate()
    }

    /// ORBIT 3.0 #44 Highlight Factory: the game form asks who gave the OK to film, and filming stays off until that's
    /// filled in and the family-only rule is ticked.
    func test17Highlights() {
        pairIfNeeded(launch())
        let app = launch(route: "highlights")
        let ok = app.textFields["highlights.permission"].firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 8), "No 'who said yes' field")
        let start = app.buttons["highlights.start"].firstMatch
        XCTAssertTrue(start.exists && !start.isEnabled, "Filming should be off until someone said yes")
        sleep(1)
        shot(app, "highlights")
        print("CRAWL highlights")
        alive(app, after: "highlights")
        app.terminate()
    }

    /// The tab bar, then every hittable button on Home, one tap each from a fresh launch.
    func test04Buttons() {
        pairIfNeeded(launch())
        var app = launch()
        let tabs = app.buttons.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.minY > 700 }.map { $0.label }
        print("CRAWL tab-ish buttons: \(tabs)")
        for (n, label) in tabs.enumerated() where !label.isEmpty {
            let b = app.buttons[label].firstMatch
            guard b.exists, b.isHittable else { continue }
            b.tap()
            sleep(3)
            shot(app, String(format: "tab-%02d-%@", n, safeName(label)))
            alive(app, after: "tab \(label)")
        }
        app.terminate()

        app = launch()
        let targets: [(Int, String)] = app.buttons.allElementsBoundByIndex.enumerated().compactMap { i, b in
            guard b.exists, b.isHittable else { return nil }
            return (i, b.label.isEmpty ? "button\(i)" : b.label)
        }
        print("CRAWL home: \(targets.count) buttons: \(targets.map { $0.1 })")
        for (n, target) in targets.prefix(24).enumerated() {
            app.terminate()
            app = launch()
            let b = app.buttons.element(boundBy: target.0)
            guard b.exists, b.isHittable, b.label == target.1 || target.1.hasPrefix("button") else {
                print("CRAWL skip \(target.1) (moved)")
                continue
            }
            b.tap()
            sleep(3)
            let name = String(format: "home-%02d-%@", n, safeName(target.1))
            shot(app, name)
            print("CRAWL tapped \(name)")
            alive(app, after: "tapping '\(target.1)' on Home")
        }
        app.terminate()
    }
}

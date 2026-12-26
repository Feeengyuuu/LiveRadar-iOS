import XCTest

/// Walks through the app with real rooms, muted. The app is closed after every test.
final class WatchTests: XCTestCase {
    private var app: XCUIApplication!
    /// Someone who is live now, on a platform with a system player. ROOM and NAME choose another, as in `TEST_RUNNER_ROOM="twitch|jinnytty" TEST_RUNNER_NAME=Jinnytty ./check.sh ...`
    private let room = ProcessInfo.processInfo.environment["ROOM"] ?? "twitch|xqc", star = ProcessInfo.processInfo.environment["NAME"] ?? "xQc"

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // HINGE=180 runs a folding phone opened up, 90 half open. Closed otherwise.
        if let hinge = XCUIDevice.shared.hinge {
            // The system counts in radians.
            let angle = (Double(ProcessInfo.processInfo.environment["HINGE"] ?? "") ?? 0) * .pi / 180
            if abs(hinge.angle - angle) > 0.02 { hinge.angle = angle; sleep(3) }
            opened = angle > 0
        }
        lay(.portrait)
    }
    /// Opened up, a folding phone held upright has a screen that is wider than high.
    private var opened = false
    private func lay(_ way: UIDeviceOrientation) { XCUIDevice.shared.orientation = opened ? (way.isPortrait ? .landscapeLeft : .portrait) : way }

    override func tearDown() { app.terminate() }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-mute", "YES", "-scratch", "YES"] + arguments
        app.launch()
    }
    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Beside the middle, where the pause button is, and below the comments, because touching one opens its menu.
    private func touchPicture() { app.buttons["画面"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.66)).tap() }

    /// The controls hide by themselves, so they are brought back when needed.
    private func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = button(name)
        for _ in 0..<4 where !(target.exists && target.isHittable) {
            touchPicture()
            _ = target.waitForExistence(timeout: 1.5)
        }
        if !target.exists { keep("no " + name) }
        XCTAssertTrue(target.exists, "no \(name)", file: file, line: line)
        target.tap()
    }

    func testControls() {
        launch("-open", room)
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        press("暂停")
        XCTAssertTrue(button("播放").waitForExistence(timeout: 3))
        press("播放")
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 12))
        press("关闭弹幕")
        XCTAssertTrue(button("打开弹幕").waitForExistence(timeout: 3))
        press("打开弹幕")
        press("全屏")
        XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 5) || { touchPicture(); return button("退出全屏").waitForExistence(timeout: 3) }())
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(app.buttons["画面"].firstMatch.frame.height, window.height * 0.8)
        XCTAssertLessThanOrEqual(app.buttons["画面"].firstMatch.frame.width, app.windows.firstMatch.frame.width + 1, "a row of controls has made the picture too wide")
        sleep(1)
        keep("full")
        // Only a narrow screen is turned on its side.
        if min(window.width, window.height) < max(window.width, window.height) * 0.6 { XCTAssertGreaterThan(window.width, window.height) }
        press("退出全屏")
        press("返回")
        XCTAssertTrue(app.navigationBars["直播"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["画面"].exists)
    }

    /// Showing and hiding the controls must leave the picture exactly where it was.
    func testPictureStaysPut() {
        // Held sideways a large screen has no full-screen button, and the test before may have left it so.
        lay(.portrait)
        launch("-open", room, "-hold", "YES")
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        func check(_ place: String) {
            press("关闭弹幕")
            press("打开弹幕")
            let shown = picture.frame
            sleep(1)
            keep(place)
            // They may have gone by themselves by now.
            if button("返回").exists { touchPicture() }
            sleep(1)
            keep(place + " hidden")
            let hidden = picture.frame
            print("FRAME \(place) shown \(shown) hidden \(hidden) window \(app.windows.firstMatch.frame)")
            XCTAssertEqual(shown, hidden, place)
        }
        continueAfterFailure = true
        check("upright")
        press("全屏")
        sleep(2)
        check("full")
        press("退出全屏")
        sleep(2)
        lay(.landscapeLeft)
        sleep(2)
        check("turned")
    }

    /// The comic page: a live card opens the player and comes back, and someone can be taken out from its menu.
    /// A star takes a card to the front of its part, and nobody without one ever stands before a favourite.
    func testFavourites() {
        launch()
        let cards = app.buttons.matching(identifier: "card"), first = cards.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        sleep(5)
        func ordered() -> Bool {
            let live = cards.allElementsBoundByIndex.map(\.label).filter { $0.contains("，直播中") }.map { $0.contains("，最爱，") }
            return zip(live, live.dropFirst()).allSatisfy { $0 || !$1 }
        }
        XCTAssertTrue(ordered())
        // Starts from the second card without a star, so that it has somewhere to go.
        let plain = cards.matching(NSPredicate(format: "label CONTAINS '，直播中，' AND NOT label CONTAINS '，最爱，'"))
        XCTAssertGreaterThan(plain.count, 1)
        let card = plain.element(boundBy: 1), name = String(card.label.prefix { $0 != "，" }) + "，" + card.label.split(separator: "，")[1]
        // Just far enough to have its top in the middle of the screen.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), far = card.frame.minY - app.frame.midY
        if far > 0 { middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -min(far, app.frame.height * 0.4))), withVelocity: .slow, thenHoldForDuration: 0.4) }
        card.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -25, dy: 25)).tap()
        sleep(2)
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        let chosen = cards.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 5))
        XCTAssertTrue(chosen.label.contains("，最爱"), chosen.label)
        XCTAssertTrue(ordered())
        keep("favourites")
        chosen.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == '移出最爱' AND identifier != 'star'")).firstMatch.waitForExistence(timeout: 4))
        app.buttons.matching(NSPredicate(format: "label == '移出最爱' AND identifier != 'star'")).firstMatch.tap()
        sleep(2)
        XCTAssertTrue(ordered())
    }

    /// Half open, on a table and like a book: one room.
    func testHalfOpen() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=90")
        for (name, way) in [("table", UIDeviceOrientation.portrait), ("book", .landscapeLeft)] {
            lay(way)
            launch("-open", room, "-hold", "YES")
            let picture = app.buttons["画面"].firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 10))
            sleep(7)
            if button("显示聊天").exists { press("显示聊天"); sleep(2) }
            keep("\(name) one")
            let window = app.windows.firstMatch.frame, back = button("返回").frame
            print("PROBE", name, window, picture.frame, back)
            if name == "table" {
                XCTAssertLessThan(picture.frame.maxY, window.midY + 2, "the picture stands")
                XCTAssertGreaterThan(back.minY, window.midY - 2, "what is touched lies")
                picture.tap()
                XCTAssertTrue(button("返回").isHittable, "nothing hides them there")
            } else if button("收起聊天").exists { XCTAssertLessThan(picture.frame.maxX, window.midX + 2, "the picture has the left half") }
            app.terminate()
        }
    }

    /// Folded while a room is being watched, a step at a time, closed, and opened again.
    func testFoldsWhileWatching() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=180")
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        launch("-open", room)
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        sleep(6)
        keep("0 open")
        for (index, angle) in [130.0, 90, 50, 0, 90, 180].enumerated() {
            hinge.angle = angle * .pi / 180
            sleep(3)
            keep("\(index + 1) at \(Int(angle))")
            let window = app.windows.firstMatch.frame, below = [90, 130, 50].contains(angle)
            if below {
                XCTAssertLessThan(picture.frame.maxY, window.midY + 2)
                XCTAssertEqual(picture.frame.width, window.width, accuracy: 2, "it is in its place already")
                XCTAssertGreaterThan(button("返回").frame.minY, window.midY - 2)
            }
            print("PROBE", Int(angle), app.windows.firstMatch.frame, picture.frame, button("返回").exists ? button("返回").frame : .zero)
        }
    }

    /// The same held like a book, with the chat beside the picture.
    func testFoldsLikeABook() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=180")
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        lay(.landscapeLeft)
        launch("-open", room, "-hold", "YES")
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        sleep(5)
        if button("显示聊天").exists { press("显示聊天"); sleep(1) }
        keep("0 open")
        for (index, angle) in [120.0, 90, 0, 90, 180].enumerated() {
            hinge.angle = angle * .pi / 180
            sleep(3)
            keep("\(index + 1) at \(Int(angle))")
            let window = app.windows.firstMatch.frame
            print("PROBE", Int(angle), window, picture.frame)
            if angle == 120 || angle == 90, window.width > window.height { XCTAssertLessThan(picture.frame.maxX, window.midX + 2, "the chat has the other half") }
        }
    }

    /// Half open with several rooms, which a match brings together.
    func testHalfTogether() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=90")
        gather()
        for (name, way) in [("table", UIDeviceOrientation.portrait), ("book", .landscapeLeft)] {
            lay(way)
            sleep(name == "table" ? 9 : 4)
            // Both are remembered from the last time.
            if button("一大几小").exists { press("一大几小"); sleep(1) }
            if button("显示聊天").exists { press("显示聊天"); sleep(1) }
            keep("\(name) chat")
            apart(name)
            press("收起聊天")
            sleep(1)
            keep("\(name) pictures")
            apart(name)
            press("平分画面")
            sleep(1)
            keep("\(name) even")
            apart(name)
        }
    }

    /// No picture lies across the bend in the middle.
    private func apart(_ name: String) {
        let window = app.windows.firstMatch.frame, tiles = app.buttons.matching(identifier: "tile").allElementsBoundByIndex.map(\.frame)
        XCTAssertGreaterThan(tiles.count, 1)
        for tile in tiles {
            let (low, high, middle) = name == "table" ? (tile.minY, tile.maxY, window.midY) : (tile.minX, tile.maxX, window.midX)
            XCTAssertFalse(low < middle - 2 && high > middle + 2, "\(name): \(tile) lies across \(middle)")
        }
    }

    private func gather() {
        launch("-tab", "3", "-hold", "YES", "-match", ProcessInfo.processInfo.environment["MATCH"] ?? "妹jor|7|甲队|乙队|21144080")
        XCTAssertTrue(app.buttons["match"].firstMatch.waitForExistence(timeout: 20))
        let together = app.buttons.matching(identifier: "gather").firstMatch
        XCTAssertTrue(together.waitForExistence(timeout: 20))
        keep("card")
        together.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "tile").element(boundBy: 1).waitForExistence(timeout: 10))
    }

    /// From a match to several of its rooms: by the button on the card, and by the one in the list of rooms.
    func testGather() {
        gather()
        let sounds = app.buttons.matching(NSPredicate(format: "identifier == 'sound' AND label BEGINSWITH '关闭'"))
        XCTAssertEqual(sounds.count, 1)
        sleep(10)
        keep("tiles")
        press("增减直播间")
        XCTAssertTrue(app.buttons.matching(identifier: "join").firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        keep("more")
        app.terminate()
        launch("-tab", "3", "-hold", "YES", "-match", ProcessInfo.processInfo.environment["MATCH"] ?? "妹jor|7|甲队|乙队|21144080")
        let match = app.buttons["match"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20))
        sleep(6)
        // Beside the small button.
        match.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "where").firstMatch.waitForExistence(timeout: 8))
        sleep(2)
        keep("where")
        app.buttons.matching(identifier: "gather").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "tile").element(boundBy: 1).waitForExistence(timeout: 12))
        keep("from the list")
    }

    // MARK: the pictures of the README

    /// Official channels only, and nobody's own list.
    private static let channels = "twitch|bobross*|BobRoss,douyu|288016|英雄联盟赛事,huya|660000|虎牙英雄联盟赛事,bilibili|21144080|哔哩哔哩王者荣耀赛事,twitch|eslcs|ESLCS,huya|660002|王者荣耀赛事,"
        + "bilibili|22908869|无畏契约赛事,twitch|gamesdonequick|GamesDoneQuick,douyu|100|斗鱼吃鸡赛事,bilibili|5555|第五人格赛事,kick|eslcs|ESLCS,"
        + "bilibili|7734200|哔哩哔哩英雄联盟赛事,bilibili|1|哔哩哔哩直播,douyu|6867600|斗鱼吃鸡活动,twitch|riotgames,twitch|monstercat,twitch|chess,twitch|rocketleague,twitch|warframe,youtube|@SpaceX,youtube|@LCK"
    private static let viewers = "海盐汽水=这个颜色好舒服|路过的猫=晚上好呀|北极星=小树画得真好看|三分糖=边吃饭边看|月球车=今天也来了|小鱼干=好治愈|南极企鹅=我也想学画画|一颗糖=这片湖太美了"
    private static let fans = "海盐汽水=这波配合太漂亮了|路过的猫=晚上好呀|北极星=这枪好稳|三分糖=边吃饭边看|月球车=今天也来了|小鱼干=决胜局了吗|南极企鹅=加油加油|一颗糖=这个残局打得好"
    private static let words = "This is a sample caption, with its translation below|这是一行示例字幕，下面是它的译文"

    private func show(_ arguments: String...) {
        app.launchArguments = ["-mute", "YES", "-scratch", "YES", "-fresh", "YES", "-alone", "YES", "-rank", "5"] + arguments
        app.launch()
    }

    /// Captions stay as they were left the last time.
    private func captions(_ on: Bool) {
        let line = app.descendants(matching: .any)["字幕行"].firstMatch
        guard line.exists != on else { return }
        press("字幕")
        let item = app.buttons["显示字幕"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        sleep(1)
    }

    private var live: XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS '，直播中'")).firstMatch }

    func testReadmeHome() {
        show("-list", Self.channels, "-hold", "YES")
        XCTAssertTrue(live.waitForExistence(timeout: 25))
        sleep(9)
        keep("home")
        app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS 'BobRoss'")).firstMatch.tap()
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
        sleep(6)
        press("返回")
        XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 5))
        sleep(5)
        keep("home corner")
        button("关闭小窗").tap()
        for page in 1...3 { app.swipeUp(velocity: 500); sleep(3); keep("home below \(page)") }
        app.terminate()
        show("-list", Self.channels, "-tab", "2")
        choose("深色")
        app.buttons["直播"].firstMatch.tap()
        XCTAssertTrue(live.waitForExistence(timeout: 25))
        sleep(9)
        keep("home dark")
        app.buttons["设置"].firstMatch.tap()
        choose("跟随系统")
        app.terminate()
        show()
        XCTAssertTrue(app.buttons["看看谁在播"].firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        keep("welcome")
    }

    func testReadmePlayer() {
        show("-hold", "YES", "-open", "twitch|bobross", "-sample", Self.viewers)
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 25))
        captions(false)
        for step in 1...3 { sleep(5); keep("player \(step)") }
        press("弹幕设置")
        sleep(2)
        keep("comment settings")
        app.terminate()
        // Without the controls, which cover much of a small screen.
        show("-open", "twitch|eslcs", "-sample", Self.fans, "-caption", Self.words)
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 25))
        captions(true)
        sleep(6)
        for step in 1...2 { sleep(5); keep("captions \(step)") }
        lay(.landscapeLeft)
        sleep(3)
        if !button("显示聊天").exists, !button("收起聊天").exists { touchPicture(); sleep(1) }
        if button("收起聊天").exists { press("收起聊天") }
        sleep(6)
        for step in 1...4 { sleep(4); keep("wide \(step)") }
        lay(.portrait)
        sleep(2)
        captions(false)
    }

    func testReadmeTogether() {
        show("-together", "douyu|288016,huya|660000,twitch|eslcs,twitch|bobross", "-sample", Self.fans)
        XCTAssertTrue(app.buttons.matching(identifier: "tile").element(boundBy: 3).waitForExistence(timeout: 20))
        if button("一大几小").exists { press("一大几小") }
        if button("显示聊天").exists { press("显示聊天") }
        for step in 1...2 { sleep(12); keep("together large \(step)") }
        if !button("平分画面").exists { app.buttons.matching(identifier: "tile").firstMatch.tap(); sleep(1) }
        press("平分画面")
        if button("收起聊天").exists { press("收起聊天") }
        lay(.landscapeLeft)
        for step in 1...4 { sleep(7); keep("together wide \(step)") }
        lay(.portrait)
    }

    func testReadmeFolded() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=90 or 180")
        show("-hold", "YES", "-open", "twitch|bobross", "-sample", Self.viewers)
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 20))
        sleep(8)
        if button("显示聊天").exists { press("显示聊天"); sleep(2) }
        for step in 1...3 { sleep(5); keep("room \(step)") }
        guard ProcessInfo.processInfo.environment["HINGE"] != "90" else { return }
        lay(.landscapeLeft)
        sleep(4)
        for step in 1...2 { sleep(5); keep("room wide \(step)") }
        app.terminate()
        lay(.portrait)
        show("-list", Self.channels)
        XCTAssertTrue(live.waitForExistence(timeout: 25))
        sleep(9)
        keep("home")
    }

    func testReadmeMore() {
        show("-tab", "3")
        XCTAssertTrue(app.buttons["搜索和全部"].firstMatch.waitForExistence(timeout: 25))
        app.buttons["搜索和全部"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["赛事"].waitForExistence(timeout: 5))
        sleep(5)
        keep("matches")
        app.buttons["体育"].firstMatch.tap()
        XCTAssertTrue(app.buttons["NBA"].firstMatch.waitForExistence(timeout: 25))
        sleep(4)
        keep("sports")
        app.terminate()
        show("-gallery", "YES")
        XCTAssertTrue(app.descendants(matching: .any)["醒目留言"].firstMatch.waitForExistence(timeout: 20))
        sleep(5)
        for page in 1...3 { keep("gifts \(page)"); app.swipeUp(velocity: 700); sleep(2) }
        app.terminate()
        // Made-up weeks. The first start gives the channels their names and faces.
        show("-tab", "2", "-stats", "YES", "-list", Self.channels)
        sleep(3)
        keep("settings")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '观看统计'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["total"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        keep("statistics")
        app.swipeUp()
        sleep(2)
        keep("statistics below")
    }

    /// The pictures of the film: made-up viewers in the room that ROOM names, half open.
    func testFilmPictures() throws {
        try XCTSkipUnless(opened, "only on a folding phone, with HINGE=90")
        launch("-fresh", "YES", "-alone", "YES", "-rank", "5", "-hold", "YES", "-open", room, "-sample", "海盐汽水=这个颜色好舒服|路过的猫=晚上好呀|北极星=放在桌上看刚刚好|三分糖=边吃饭边看|月球车=今天也来了|小鱼干=好治愈")
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        for step in 1...4 { sleep(9); keep("half \(step)") }
    }

    /// The star beside the title is lit for a favourite, and a touch changes it.
    func testStarInRoom() {
        launch("-open", room)
        let lit = button("移出最爱"), plain = button("加入最爱")
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(lit.waitForExistence(timeout: 5) || plain.exists)
        sleep(4)
        for _ in 0..<2 {
            let was = lit.exists
            keep(was ? "lit" : "plain")
            (was ? lit : plain).tap()
            XCTAssertTrue((was ? plain : lit).waitForExistence(timeout: 4))
            sleep(1)
        }
    }

    /// On its side a swipe to the left brings the chat, one to the right sends it off, and neither leaves the player.
    func testSwipesForChat() {
        launch("-open", room)
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        lay(.landscapeLeft)
        sleep(3)
        func swipe(_ from: CGFloat, _ by: CGFloat) {
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: by, dy: 6)), withVelocity: .default, thenHoldForDuration: 0.05)
            sleep(2)
        }
        // The app itself still has its old frame after turning a phone that was opened up.
        let whole = app.windows.firstMatch.frame.width
        // The last test may have left the chat open.
        if picture.frame.width < whole * 0.85 { swipe(0.3, 200) }
        swipe(0.6, -200)
        XCTAssertLessThan(picture.frame.width, whole * 0.85, "the chat did not come")
        keep("chat in")
        swipe(0.3, 200)
        XCTAssertTrue(picture.exists, "the player left")
        XCTAssertGreaterThan(picture.frame.width, whole * 0.85, "the chat stayed")
        keep("chat out")
        // Starting on the chat works as well.
        swipe(0.6, -200)
        swipe(0.8, 150)
        XCTAssertGreaterThan(picture.frame.width, whole * 0.85, "the chat stayed when swiped itself")
        XCTAssertTrue(picture.exists)
        swipe(0.6, -200)
    }

    /// From the left edge to the right leaves the player, wherever it starts. A short or withdrawn pull does not.
    func testEdgeLeaves() {
        lay(.portrait)
        launch("-open", room)
        let picture = app.buttons["画面"].firstMatch, mini = app.buttons["mini"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        func pull(_ height: CGFloat, _ by: CGFloat, _ speed: XCUIGestureVelocity = .default, hold: Double = 0.3) {
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: height)).withOffset(CGVector(dx: 1, dy: 0))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: by, dy: 4)), withVelocity: speed, thenHoldForDuration: hold)
        }
        func left(_ name: String) {
            XCTAssertTrue(picture.waitForNonExistence(timeout: 5), name)
            XCTAssertTrue(mini.waitForExistence(timeout: 5), name)
            sleep(1)
        }
        func back() { mini.tap(); XCTAssertTrue(picture.waitForExistence(timeout: 6)); sleep(2) }
        sleep(4)
        pull(0.2, 45, .slow)
        sleep(1)
        XCTAssertTrue(picture.exists, "a short pull closed it")
        pull(0.2, 170); left("on the picture"); back()
        pull(0.7, 170); left("on the chat"); back()
        lay(.landscapeLeft)
        sleep(3)
        // The chat beside the picture must be as it was.
        let before = picture.frame.width
        pull(0.5, 45, .slow)
        sleep(1)
        XCTAssertEqual(picture.frame.width, before, accuracy: 2)
        pull(0.5, 200); left("sideways")
        keep("corner")
        lay(.portrait)
        sleep(2)
        button("关闭小窗").tap()
        app.terminate()
        launch("-open", "youtube|@LofiGirl")
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 25))
        sleep(5)
        pull(0.2, 170)
        XCTAssertTrue(mini.waitForExistence(timeout: 5), "YouTube")
    }

    /// The comment settings come and go, by the button and by pulling, upright and sideways.
    func testDanmakuSettings() {
        lay(.portrait)
        launch("-open", room, "-hold", "YES")
        let done = button("完成"), title = app.staticTexts["弹幕设置"].firstMatch, picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
        sleep(4)
        // What is hidden from VoiceOver is still listed for a test, so the place on the screen decides.
        func shown() -> Bool { done.exists && app.frame.contains(CGPoint(x: done.frame.midX, y: done.frame.midY)) }
        func turns(_ wanted: Bool) -> Bool { for _ in 0..<16 { if shown() == wanted { return true }; usleep(250_000) }; return false }
        for place in ["upright", "sideways"] {
            if place == "sideways" { lay(.landscapeLeft); sleep(3) }
            for round in 0..<2 {
                press("弹幕设置")
                XCTAssertTrue(turns(true))
                sleep(2)
                if round == 0 {
                    keep("settings " + place)
                    done.tap()
                } else {
                    // A slider keeps its finger, and neither the volume nor the chat beside it answers.
                    let slider = app.sliders["弹幕速度"].firstMatch, wide = picture.frame.width
                    slider.adjust(toNormalizedSliderPosition: 0.4)
                    let before = slider.value as? String
                    slider.adjust(toNormalizedSliderPosition: 0.75)
                    XCTAssertTrue(shown(), "the slider closed it")
                    XCTAssertNotEqual(slider.value as? String, before)
                    slider.adjust(toNormalizedSliderPosition: 0.4)
                    // Scrolled away from its beginning, the list comes back first.
                    let list = app.staticTexts["不透明度"].firstMatch
                    func pull(_ x: CGFloat, _ y: CGFloat) { let from = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 60)); from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: x, dy: y)), withVelocity: .default, thenHoldForDuration: 0) }
                    if place == "upright" { list.swipeUp(velocity: .slow); sleep(1); pull(0, 60); sleep(1); XCTAssertTrue(shown(), "scrolling back closed it"); for _ in 0..<2 where shown() { app.sliders["弹幕速度"].firstMatch.exists ? () : app.swipeDown() } }
                    XCTAssertEqual(picture.frame.width, wide, accuracy: 2)
                    if shown() { place == "upright" ? pull(0, 260) : pull(230, 0) }
                }
                XCTAssertTrue(turns(false), place + " \(round)")
                XCTAssertTrue(picture.exists)
                sleep(2)
            }
        }
    }

    /// Captions are turned on in the player, keep clear of the controls and go away again.
    func testCaptions() {
        lay(.portrait)
        launch("-open", room, "-caption", "他说这一局一定要赢，不然今天就不下播了|He said they have to win this one or he is not ending the stream")
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        func turn() {
            press("字幕")
            let item = app.buttons["显示字幕"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4))
            keep("caption menu")
            item.tap()
        }
        let caption = app.descendants(matching: .any)["字幕行"].firstMatch
        if caption.exists { turn(); sleep(1) }
        XCTAssertFalse(caption.exists)
        turn()
        XCTAssertTrue(caption.waitForExistence(timeout: 4))
        sleep(1)
        keep("caption")
        sleep(5)
        keep("caption alone")
        turn()
        sleep(1)
        XCTAssertFalse(caption.exists)
    }

    /// Beside the chat there is little room, and the controls may take two rows. The caption stands above both.
    func testCaptionAboveControls() {
        launch("-hold", "YES", "-fresh", "YES", "-alone", "YES", "-open", "twitch|eslcs", "-caption", "他说这一局一定要赢，不然今天就不下播了|He said they have to win this one or he is not ending the stream")
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 25))
        captions(true)
        lay(.landscapeLeft)
        sleep(3)
        let caption = app.descendants(matching: .any)["字幕行"].firstMatch
        for chat in ["显示聊天", "收起聊天"] {
            if button(chat).exists { press(chat); sleep(2) }
            XCTAssertTrue(caption.waitForExistence(timeout: 4))
            keep("caption \(chat)")
            for name in ["写弹幕", "重新载入"] { XCTAssertLessThanOrEqual(caption.frame.maxY, button(name).frame.minY, "\(chat): \(name)") }
            XCTAssertFalse(caption.frame.intersects(button("暂停").frame), chat)
        }
        captions(false)
        lay(.portrait)
    }

    /// Held sideways, a large screen is full screen already, so only the chat button is left.
    func testSidewaysNeedsNoFullScreen() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone)
        lay(.landscapeLeft)
        launch("-open", room)
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        if button("显示聊天").exists { press("显示聊天"); sleep(1) }
        press("关闭弹幕")
        press("打开弹幕")
        XCTAssertFalse(button("全屏").exists || button("退出全屏").exists)
        keep("sideways")
        let narrow = picture.frame.width
        press("收起聊天")
        sleep(1)
        XCTAssertGreaterThan(picture.frame.width, narrow + 150)
        keep("sideways alone")
        press("显示聊天")
        press("返回")
        XCTAssertTrue(app.navigationBars["直播"].waitForExistence(timeout: 5))
    }

    /// Whoever scrolls up to read keeps their place while new comments arrive.
    func testReadingKeepsItsPlace() {
        launch("-open", room)
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        sleep(20)
        let height = app.frame.height
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 220)), withVelocity: .default, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["回到最新"].firstMatch.waitForExistence(timeout: 4))
        sleep(1)
        let rows = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '：'")).allElementsBoundByIndex.filter { $0.frame.minY > height * 0.5 && $0.frame.maxY < height * 0.8 }
        guard let row = rows.first else { return XCTFail("no comments") }
        let words = row.label, place = row.frame.minY
        keep("reading")
        sleep(15)
        keep("reading later")
        let now = app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch
        XCTAssertTrue(now.exists)
        XCTAssertEqual(now.frame.minY, place, accuracy: 3)
    }

    /// Needs a room that is not live. The notice over its picture must not keep touches from the picture.
    func testNoticeLetsTouchesThrough() {
        launch("-open", room, "-typing", "YES")
        let notice = app.staticTexts["主播没有开播"].firstMatch, field = app.textFields["发弹幕"].firstMatch, keys = app.keyboards.firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20), "this test needs a room that is not live")
        for (name, touch) in [("words", { notice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }),
                              ("ground", { self.app.buttons["画面"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap() }),
                              ("button", { self.button("重试").tap() })] {
            field.tap()
            XCTAssertTrue(keys.waitForExistence(timeout: 5))
            sleep(1)
            touch()
            XCTAssertTrue(keys.waitForNonExistence(timeout: 4), "a touch on the notice's \(name) puts the keyboard away")
        }
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        keep("notice")
    }

    /// The keyboard may move the text field, never the picture.
    func testTypingLeavesPicture() {
        launch("-open", room, "-typing", "YES")
        let picture = app.buttons["画面"].firstMatch, field = app.textFields["发弹幕"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10) && field.waitForExistence(timeout: 5))
        let before = picture.frame
        field.tap()
        let keys = app.keyboards.firstMatch
        XCTAssertTrue(keys.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(picture.frame, before)
        XCTAssertLessThanOrEqual(field.frame.maxY, keys.frame.minY + 1)
        keep("typing")
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        XCTAssertTrue(keys.waitForNonExistence(timeout: 4), "a touch on the picture puts the keyboard away")
        lay(.landscapeLeft)
        defer { lay(.portrait) }
        sleep(3)
        press("写弹幕")
        XCTAssertTrue(keys.waitForExistence(timeout: 5))
        sleep(1)
        let wide = app.textFields["发弹幕"].firstMatch
        XCTAssertLessThanOrEqual(wide.frame.maxY, keys.frame.minY + 1)
        XCTAssertGreaterThan(picture.frame.maxY, keys.frame.minY + 40, "the picture was squeezed by the keyboard")
        wide.typeText("hi")
        keep("typing sideways")
    }

    /// Douyu and Douyin take comments only from their own page, so the room opens there, and the picture goes on when it is closed.
    func testWritesOnSite() {
        launch("-open", room, "-typing", "YES")
        let field = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '去' AND label ENDSWITH '官网发弹幕'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        sleep(5)
        keep("upright")
        field.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15))
        sleep(12)
        keep("chat of the page")
        button("整个页面").tap()
        sleep(2)
        keep("whole page")
        // A panel that is put away has a button of that name, too.
        app.buttons.matching(identifier: "完成").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 5))
        lay(.landscapeLeft)
        defer { lay(.portrait) }
        sleep(3)
        if !button("写弹幕").exists { touchPicture(); sleep(1) }
        keep("wide")
        press("写弹幕")
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15))
    }

    /// The page's own sign-in would not be seen beside its chat, so asking for it opens the app's. Nothing is entered.
    func testSiteAsksForSignIn() {
        launch("-open", room, "-typing", "YES")
        let field = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '去' AND label ENDSWITH '官网发弹幕'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        sleep(12)
        let ask = page.descendants(matching: .any).matching(NSPredicate(format: "label == '登录'")).allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(ask)
        ask?.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH '登录'")).firstMatch.waitForExistence(timeout: 5))
        sleep(6)
        keep("sign-in")
        button("取消").tap()
        XCTAssertTrue(button("整个页面").waitForExistence(timeout: 5))
        sleep(8)
        keep("back in the chat")
    }

    /// Two side by side on a narrow screen and three on a wide one, all of one size, however many are live.
    func testCardsShareTheRow() {
        defer { lay(.portrait) }
        // Up to where the cards may go: a folding phone keeps the clock and the tabs beside them.
        var room: CGFloat = 0, across = 0
        for (turn, few) in [(UIDeviceOrientation.portrait, 0), (.portrait, 2), (.landscapeLeft, 0)] {
            lay(turn)
            launch("-few", "\(few)")
            let cards = app.buttons.matching(identifier: "card")
            XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 25))
            sleep(4)
            keep("live \(few) \(turn.isPortrait ? "upright" : "sideways")")
            let live = cards.allElementsBoundByIndex.filter { $0.label.contains("，直播中") }.map(\.frame)
            let rows = Dictionary(grouping: live) { Int($0.minY.rounded()) }.sorted { $0.key < $1.key }.map { $0.value.count }
            // What the clock and the tabs of a folding phone leave free counts.
            if few == 0 { across = (live.map(\.maxX).max() ?? 0) - (live.map(\.minX).min() ?? 0) + 32 < 600 ? 2 : 3 }
            for row in rows.dropLast() { XCTAssertEqual(row, across) }
            // On its side a phone keeps its edges free.
            if let first = live.first, turn.isPortrait {
                if few == 0 { room = (live.map(\.maxX).max() ?? 0) + first.minX }
                XCTAssertGreaterThan(room, app.frame.width * 0.75)
                XCTAssertEqual(first.width, room / CGFloat(across), accuracy: room * 0.08)
                // A favourite has its shadow besides.
                for one in live { XCTAssertEqual(one.width, first.width, accuracy: 8); XCTAssertEqual(one.height, first.height, accuracy: 8) }
            }
            app.terminate()
        }
    }

    /// Left rooms go on in the corner, can be moved, opened again and closed.
    func testMiniPlayer() {
        launch("-hold", "YES")
        let picture = app.buttons["画面"].firstMatch, mini = app.buttons["mini"].firstMatch
        let card = app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS '，直播中'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25))
        sleep(4)
        card.tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 15))
        press("返回")
        XCTAssertTrue(mini.waitForExistence(timeout: 4))
        XCTAssertTrue(picture.waitForNonExistence(timeout: 4))
        XCTAssertTrue(button("暂停播放").waitForExistence(timeout: 5), "not playing in the corner")
        sleep(2)
        keep("corner")
        let before = mini.frame
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)), withVelocity: .default, thenHoldForDuration: 0.1)
        sleep(1)
        XCTAssertLessThan(mini.frame.midX, before.midX)
        XCTAssertLessThan(mini.frame.midY, before.midY)
        keep("moved")
        button("暂停播放").tap()
        XCTAssertTrue(button("继续播放").waitForExistence(timeout: 3))
        button("继续播放").tap()
        XCTAssertTrue(button("暂停播放").waitForExistence(timeout: 12))
        mini.tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        sleep(2)
        keep("opened again")
        press("返回")
        XCTAssertTrue(mini.waitForExistence(timeout: 4) && picture.waitForNonExistence(timeout: 4))
        sleep(1)
        keep("corner again")
        button("关闭小窗").tap()
        XCTAssertTrue(mini.waitForNonExistence(timeout: 3))
    }

    /// The button at the top right: the room goes on in the corner, over the pages, upright and sideways.
    func testShrinks() {
        launch("-hold", "YES")
        let picture = app.buttons["画面"].firstMatch, mini = app.buttons["mini"].firstMatch
        let card = app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS '，直播中'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25))
        sleep(4)
        card.tap()
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
        XCTAssertFalse(button("画中画").exists)
        keep("button")
        press("缩成小窗")
        XCTAssertTrue(mini.waitForExistence(timeout: 4) && picture.waitForNonExistence(timeout: 4))
        XCTAssertTrue(button("暂停播放").waitForExistence(timeout: 5), "not playing in the corner")
        XCTAssertTrue(card.isHittable || app.buttons.matching(identifier: "card").count > 0, "not over the pages")
        sleep(1)
        keep("corner")
        mini.tap()
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 10))
        lay(.landscapeLeft)
        sleep(3)
        press("缩成小窗")
        XCTAssertTrue(mini.waitForExistence(timeout: 5) && picture.waitForNonExistence(timeout: 5))
        XCTAssertTrue(button("暂停播放").waitForExistence(timeout: 5), "not playing in the corner")
        lay(.portrait)
        sleep(2)
        keep("corner after sideways")
        button("关闭小窗").tap()
        XCTAssertTrue(mini.waitForNonExistence(timeout: 3))
    }

    /// From the corner to the home screen and back, where the system can show its own window. The room must still be there and open again.
    func testMiniPlayerAndHome() {
        launch("-open", room, "-hold", "YES")
        let picture = app.buttons["画面"].firstMatch, mini = app.buttons["mini"].firstMatch
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
        press("返回")
        XCTAssertTrue(button("暂停播放").waitForExistence(timeout: 6))
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(4)
        keep("home")
        app.activate()
        sleep(3)
        keep("back")
        if mini.exists { mini.tap() } else { app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS %@", star)).firstMatch.tap() }
        XCTAssertTrue(picture.waitForExistence(timeout: 6))
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 12))
        sleep(2)
        keep("open")
        press("返回")
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
    }

    /// A flick to either side sends the small window off. A calm drag to the other side does not.
    func testMiniPlayerFlick() {
        launch("-open", room, "-hold", "YES")
        let mini = app.buttons["mini"].firstMatch, card = app.buttons.matching(identifier: "card").firstMatch
        for way in [CGFloat(1), -1] {
            XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
            press("返回")
            XCTAssertTrue(mini.waitForExistence(timeout: 5))
            sleep(2)
            let middle = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            if way < 0 {
                middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -app.frame.width * 0.48, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
                sleep(1)
                XCTAssertTrue(mini.exists, "a calm drag closed it")
                XCTAssertLessThan(mini.frame.midX, app.frame.midX)
            }
            let from = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: way * 90, dy: 4)), withVelocity: 1800, thenHoldForDuration: 0)
            XCTAssertTrue(mini.waitForNonExistence(timeout: 3), "still there after \(way)")
            if way > 0 { XCTAssertTrue(card.waitForExistence(timeout: 15)); app.terminate(); launch("-open", room, "-hold", "YES") }
        }
    }

    /// Comments and captions go along to the corner and come back.
    func testMiniPlayerWords() {
        launch("-open", room, "-caption", "他说这一局一定要赢，不然今天就不下播了|He said they have to win this one or he is not ending the stream")
        let mini = app.buttons["mini"].firstMatch
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 20))
        let caption = app.descendants(matching: .any)["字幕行"].firstMatch, already = caption.exists
        func turn() { press("字幕"); XCTAssertTrue(app.buttons["显示字幕"].firstMatch.waitForExistence(timeout: 4)); app.buttons["显示字幕"].firstMatch.tap(); sleep(1) }
        if !already { turn() }
        XCTAssertTrue(caption.waitForExistence(timeout: 4))
        press("返回")
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        sleep(7)
        keep("corner words")
        mini.tap()
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 6))
        sleep(7)
        XCTAssertTrue(caption.exists)
        keep("open again")
        press("返回")
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        sleep(5)
        keep("corner once more")
        // As it was, for the other tests.
        mini.tap()
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 6))
        if !already { turn() }
    }

    /// YouTube's own player goes to the corner and back as well.
    func testMiniPlayerYouTube() {
        launch("-open", "youtube|@LofiGirl")
        let mini = app.buttons["mini"].firstMatch
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 25))
        sleep(7)
        keep("youtube")
        button("返回").tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        sleep(3)
        keep("youtube corner")
        mini.tap()
        XCTAssertTrue(button("返回").waitForExistence(timeout: 5))
        sleep(3)
        keep("youtube again")
        button("返回").tap()
        XCTAssertTrue(button("关闭小窗").waitForExistence(timeout: 5))
        sleep(1)
        button("关闭小窗").tap()
        XCTAssertTrue(mini.waitForNonExistence(timeout: 3))
    }

    /// On the settings page.
    private func choose(_ name: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '主题'")).firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        row.tap()
        let item = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        sleep(1)
    }

    /// The theme changes at once and back again.
    func testThemes() {
        launch("-tab", "2")
        choose("深色")
        keep("dark settings")
        app.buttons["直播"].firstMatch.tap()
        sleep(10)
        keep("dark wall")
        app.buttons["关注"].firstMatch.tap()
        sleep(2)
        keep("dark follows")
        app.buttons["推荐"].firstMatch.tap()
        let all = app.buttons["搜索和全部"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        sleep(4)
        keep("dark matches")
        app.buttons["体育"].firstMatch.tap()
        sleep(5)
        keep("dark sports")
        app.buttons["设置"].firstMatch.tap()
        choose("浅色")
        keep("light settings")
        choose("跟随系统")
        keep("system settings")
    }

    func testWallAndFollows() {
        launch()
        XCTAssertTrue(app.buttons.matching(identifier: "card").firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        keep("wall")
        for _ in 0..<9 { app.swipeUp(velocity: .fast) }
        sleep(1)
        keep("offline")
        app.terminate()
        launch("-tab", "1")
        XCTAssertTrue(app.buttons.matching(identifier: "small").firstMatch.waitForExistence(timeout: 5))
        sleep(6)
        keep("follows")
        app.terminate()
        launch("-tab", "2")
        sleep(1)
        keep("settings")
    }

    private var platforms: XCUIElementQuery { app.buttons.matching(identifier: "platform") }
    private func chosen() -> Int? { platforms.allElementsBoundByIndex.firstIndex { $0.isSelected } }
    private func swipeCards(_ by: CGFloat, height: CGFloat = 0.5, down: CGFloat = 6, _ speed: XCUIGestureVelocity = .default) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: by < 0 ? 0.75 : 0.25, dy: height))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: by, dy: down)), withVelocity: speed, thenHoldForDuration: 0.05)
        sleep(1)
    }

    /// A swipe on the cards goes to the next platform and back. The first one is the end, scrolling and the row of platforms stay as they are, and no room opens.
    func testSwipesForPlatforms() {
        launch()
        let card = app.buttons.matching(identifier: "card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        sleep(4)
        XCTAssertGreaterThan(platforms.count, 2)
        XCTAssertEqual(chosen(), 0)
        swipeCards(170)
        XCTAssertEqual(chosen(), 0, "went on before the first")
        swipeCards(-40, .slow)
        XCTAssertEqual(chosen(), 0, "a short swipe was enough")
        swipeCards(-170)
        XCTAssertEqual(chosen(), 1, "did not go on")
        keep("second")
        swipeCards(-170)
        XCTAssertEqual(chosen(), 2)
        keep("third")
        swipeCards(170); swipeCards(170)
        XCTAssertEqual(chosen(), 0, "did not go back")
        XCTAssertFalse(app.buttons["画面"].exists, "a room opened")
        // Mostly upwards is scrolling.
        let before = card.frame.minY
        swipeCards(-60, height: 0.7, down: -260)
        XCTAssertEqual(chosen() ?? 0, 0, "scrolling went on")
        XCTAssertTrue(!card.exists || card.frame.minY < before - 60, "did not scroll")
        // From further down, the platforms come back into sight.
        app.swipeUp()
        swipeCards(-170)
        XCTAssertEqual(chosen(), 1)
        XCTAssertTrue(platforms.element(boundBy: 1).isHittable, "the platforms are out of sight")
    }

    /// The last platform is the end. From its short page a search begins at the top of all of them, and a swipe then neither goes on nor opens a room.
    func testLastPlatform() {
        launch()
        XCTAssertTrue(app.buttons.matching(identifier: "card").firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        let last = platforms.count - 1
        for _ in 0..<last { swipeCards(-170) }
        XCTAssertEqual(chosen(), last)
        XCTAssertTrue(platforms.element(boundBy: last).isHittable, "the chosen one is out of sight")
        swipeCards(-170)
        XCTAssertEqual(chosen(), last, "went past the last")
        keep("last")
        // Without the platforms in sight there is nothing to go through.
        if button("搜索").exists {
            button("搜索").tap()
            sleep(1)
            XCTAssertTrue(button("取消").isHittable, "the page did not begin at its top")
            swipeCards(-170, height: 0.4)
            XCTAssertFalse(app.buttons["画面"].exists, "a swipe opened a room")
            button("取消").tap()
            sleep(1)
            XCTAssertEqual(chosen(), 0, "went on while searching")
        }
    }

    /// The moons go round the lamp in the corner, and a shooting star comes by. Pictures in a row show both.
    func testSky() {
        launch("-stars", "YES")
        XCTAssertTrue(app.buttons.matching(identifier: "card").firstMatch.waitForExistence(timeout: 20))
        for index in 0..<14 { keep(String(format: "sky%02d", index)) }
        // It goes on after the app was away, on another page, and in the dark.
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
        XCUIDevice.shared.appearance = .dark
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.buttons.matching(identifier: "card").firstMatch.waitForExistence(timeout: 10))
        for index in 0..<10 { keep(String(format: "sky%02d", 20 + index)) }
        app.buttons["关注"].firstMatch.tap()
        sleep(1)
        keep("sky40")
        sleep(5)
        keep("sky41")
        app.buttons["直播"].firstMatch.tap()
        sleep(1)
        keep("sky50")
        sleep(5)
        keep("sky51")
    }

    /// People to discover: another set, one followed, one never shown again, and one opened.
    func testSuggest() {
        launch()
        XCTAssertTrue(button("推荐").waitForExistence(timeout: 10))
        button("推荐").tap()
        let cards = app.buttons.matching(identifier: "suggestion"), follow = app.buttons.matching(identifier: "follow").firstMatch
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 30))
        sleep(5)
        keep("suggest")
        let first = cards.firstMatch.label
        XCTAssertFalse(app.navigationBars["推荐"].buttons["刷新"].exists)
        // Clear of the tabs.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.3)
        keep("next")
        app.buttons.matching(NSPredicate(format: "label ENDSWITH '换一批'")).firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(cards.firstMatch.label, first)
        let name = follow.label.replacingOccurrences(of: "关注", with: "")
        // On the small outer screen the first card may have gone past the top, where a touch only reaches the status bar.
        if follow.frame.minY < 100 { app.swipeDown(velocity: .slow); sleep(1) }
        follow.tap()
        XCTAssertTrue(button("已关注" + name).waitForExistence(timeout: 3))
        let second = cards.element(boundBy: 1), gone = second.label
        second.press(forDuration: 1.2)
        XCTAssertTrue(button("不感兴趣").waitForExistence(timeout: 4))
        keep("menu")
        button("不感兴趣").tap()
        sleep(2)
        XCTAssertFalse(app.buttons[gone].exists)
        app.swipeUp()
        sleep(4)
        keep("more")
        app.swipeDown(); app.swipeDown()
        cards.firstMatch.tap()
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 8))
        sleep(9)
        keep("open")
    }

    func testAddByLinkAndRemove() {
        launch()
        button("添加主播").tap()
        let field = app.textFields["直播间链接或房间号"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://kick.com/xqc")
        button("查找").tap()
        XCTAssertTrue(button("进入直播间").waitForExistence(timeout: 15))
        app.buttons["follow"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["直播"].waitForExistence(timeout: 5))
        let search = app.textFields["名字或房间号"].firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["搜索"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("xqc")
        // Twitch has a room of the same name; the added one is the Kick card.
        let kick = app.buttons.matching(NSPredicate(format: "identifier IN {'small', 'card'} AND label CONTAINS '，Kick，'")).firstMatch
        XCTAssertTrue(kick.waitForExistence(timeout: 8))
        keep("search")
        // Scrolling puts the keyboard away.
        if app.keyboards.firstMatch.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))); XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3)) }
        kick.press(forDuration: 1)
        XCTAssertTrue(button("取消关注").waitForExistence(timeout: 3))
        button("取消关注").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["取消关注"].firstMatch.tap()
        XCTAssertTrue(kick.waitForNonExistence(timeout: 5))
    }

    /// Sliding on the left half changes the volume and on the right half the brightness. Neither closes the player, from a card or without one.
    func testSlidesForVolumeAndBrightness() {
        launch("-linger", "4")
        let card = app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS %@", star)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let picture = app.buttons["画面"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 6))
        sleep(2)
        let level = app.descendants(matching: .any).matching(identifier: "调节").firstMatch
        func slide(_ side: CGFloat, _ by: CGFloat, _ name: String) -> Int {
            let start = picture.coordinate(withNormalizedOffset: CGVector(dx: side, dy: by < 0 ? 0.75 : 0.3))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: by)), withVelocity: .default, thenHoldForDuration: 0.2)
            XCTAssertTrue(level.waitForExistence(timeout: 3), name)
            XCTAssertEqual(level.label, name)
            let value = Int(level.value as? String ?? "") ?? -1
            keep(name + " \(by)")
            XCTAssertTrue(level.waitForNonExistence(timeout: 6), "still there")
            XCTAssertTrue(picture.exists, "the player closed")
            return value
        }
        for place in ["upright", "sideways"] {
            if place == "sideways" { lay(.landscapeLeft); sleep(3) }
            _ = slide(0.2, 90, "音量")
            _ = slide(0.2, -60, "音量")
            let dark = slide(0.8, 90, "亮度"), bright = slide(0.8, -60, "亮度")
            XCTAssertGreaterThan(bright, dark, place)
        }
        // Hard pulls, as they used to close it.
        for side in [0.3, 0.5, 0.7] {
            picture.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.3)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
            XCTAssertTrue(picture.exists, "closed by a pull at \(side)")
        }
        lay(.portrait)
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        XCTAssertTrue(picture.exists, "closed by a pull on the chat")
        press("返回")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }

    /// Opens a card and leaves by the button, again and again, at moments around the arrival of the picture.
    func testCardOpensAndCloses() {
        launch("-hold", "YES")
        let card = app.buttons.matching(NSPredicate(format: "identifier == 'card' AND label CONTAINS %@", star)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        for round in 0..<6 {
            card.tap()
            let picture = app.buttons["画面"].firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 6))
            Thread.sleep(forTimeInterval: 0.6 + Double(round) * 0.4)
            press("返回")
            XCTAssertTrue(picture.waitForNonExistence(timeout: 3), "round \(round)")
            XCTAssertTrue(card.waitForExistence(timeout: 5) && card.isHittable)
        }
    }

    /// Pastes a made-up sign-in, finds it again after a restart, and signs out. Huya cannot tell that it is made up. Douyin can, and it is turned down.
    func testPasteKeepAndSignOut() {
        launch("-tab", "2")
        func open() { app.buttons.matching(NSPredicate(format: "label BEGINSWITH '平台账号'")).firstMatch.tap() }
        open()
        app.buttons["粘贴登录凭证"].firstMatch.tap()
        UIPasteboard.general.string = "nothing useful"
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'粘贴', 'Paste'}")), saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '已保存'"))
        XCTAssertTrue(paste.firstMatch.waitForExistence(timeout: 5))
        // In the order of the list: Bilibili, Douyu, Huya, Douyin.
        paste.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '没有找到虎牙'")).firstMatch.waitForExistence(timeout: 5))
        UIPasteboard.general.string = "yyuid=1234; udb_biztoken=made-up"
        paste.element(boundBy: 2).tap()
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        // One after another, without leaving the page. This one is a bare token that the platform does not know.
        UIPasteboard.general.string = "0123456789abcdef0123456789abcdef"
        paste.element(boundBy: 3).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '失效'")).firstMatch.waitForExistence(timeout: 12))
        keep("paste")
        button("完成").tap()
        app.terminate()
        app.launch()
        open()
        for name in ["虎牙"] {
            let options = app.buttons["\(name)账号选项"].firstMatch
            XCTAssertTrue(options.waitForExistence(timeout: 5), "lost after a restart")
            options.tap()
            app.buttons["退出登录"].firstMatch.tap()
            XCTAssertTrue(app.buttons["退出登录"].firstMatch.waitForExistence(timeout: 3))
            app.buttons["退出登录"].firstMatch.tap()
            XCTAssertTrue(app.buttons["登录\(name)"].firstMatch.waitForExistence(timeout: 5))
        }
    }

    /// Every sign-in page opens on its own site.
    func testSignInOne() { openSignIn("虎牙", "Kick", "斗鱼") }
    func testSignInKick() { openSignIn("Kick") }
    func testSignInTwo() { openSignIn("哔哩哔哩", "Twitch", "抖音", "YouTube") }

    func testSignInThree() { openSignIn("AcFun", "快手", "YY", "央视网") }
    func testSignInFour() { openSignIn("咪咕视频", "小红书", "腾讯体育") }
    func testSignInFive() { openSignIn("TikTok", "Rumble", "ESPN") }

    /// Where nothing tells that a sign-in worked, the person says so, and can sign out again. The site itself opens as well.
    func testSignInByHand() {
        launch("-tab", "2")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '平台账号'")).firstMatch.tap()
        let open = app.buttons["登录Rumble"].firstMatch, options = app.buttons["Rumble账号选项"].firstMatch
        reach(open)
        open.tap()
        XCTAssertTrue(button("我已登录").waitForExistence(timeout: 8))
        button("我已登录").tap()
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        keep("signed")
        options.tap()
        app.buttons["退出登录"].firstMatch.tap()
        XCTAssertTrue(app.buttons["退出登录"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["退出登录"].firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        let site = app.buttons["打开ESPN官网"].firstMatch
        reach(site)
        site.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8))
        sleep(6)
        keep("site")
        button("完成").tap()
        XCTAssertTrue(site.waitForExistence(timeout: 5))
    }

    /// Television channels are picked from a list, and a room in a web page opens with the way to the page itself.
    func testChannelAndPage() {
        launch()
        button("添加主播").tap()
        let field = app.textFields["直播间链接或房间号"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '平台'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["平台"].waitForExistence(timeout: 5))
        sleep(1)
        keep("platforms")
        // The sheet of an iPad is shorter than the list.
        let television = app.buttons["央视网"].firstMatch
        for _ in 0..<3 where !(television.exists && television.isHittable) { app.swipeUp() }
        television.tap()
        XCTAssertTrue(app.buttons["CCTV-5 体育"].firstMatch.waitForExistence(timeout: 5))
        keep("channels")
        app.buttons["CCTV-13 新闻"].firstMatch.tap()
        XCTAssertTrue(button("进入直播间").waitForExistence(timeout: 10))
        button("进入直播间").tap()
        XCTAssertTrue(app.buttons["打开官方网页"].firstMatch.waitForExistence(timeout: 10))
        sleep(14)
        keep("room")
        app.buttons["打开官方网页"].firstMatch.tap()
        let site = app.navigationBars["央视网"]
        XCTAssertTrue(site.waitForExistence(timeout: 5))
        site.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["打开官方网页"].firstMatch.waitForExistence(timeout: 5))
        button("返回").tap()
        XCTAssertTrue(app.navigationBars["直播"].waitForExistence(timeout: 8))
    }

    /// The coming matches are on the suggestions page, can be searched by game, and open their room.
    /// The whole time is on every card, upright and sideways.
    func testMatchTimes() {
        launch("-tab", "3")
        XCTAssertTrue(app.buttons["match"].firstMatch.waitForExistence(timeout: 20))
        for (name, way) in [("upright", UIDeviceOrientation.portrait), ("sideways", .landscapeLeft)] {
            lay(way)
            sleep(3)
            keep("strip \(name)")
        }
        app.buttons["搜索和全部"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["赛事"].waitForExistence(timeout: 5))
        sleep(2)
        keep("all sideways")
        app.buttons["已结束"].firstMatch.tap()
        sleep(3)
        keep("over sideways")
        lay(.portrait)
    }

    /// The leagues beside the esports: the page, one league, a search by the Chinese name, and a match's own page.
    func testSports() {
        launch("-tab", "3")
        let all = app.buttons["搜索和全部"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        let sport = app.buttons["体育"].firstMatch
        XCTAssertTrue(sport.waitForExistence(timeout: 5))
        sport.tap()
        let nba = app.buttons["NBA"].firstMatch
        XCTAssertTrue(nba.waitForExistence(timeout: 25))
        sleep(3)
        keep("sports")
        nba.tap()
        sleep(2)
        keep("nba")
        app.buttons["已结束"].firstMatch.tap()
        sleep(2)
        keep("nba over")
        app.buttons["接下来"].firstMatch.tap()
        sleep(1)
        let field = app.searchFields.firstMatch
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) { field.tap(); sleep(2) }
        field.typeText("湖人")
        let one = app.buttons.matching(NSPredicate(format: "identifier == 'match' AND label CONTAINS '湖人'")).firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 6))
        keep("found")
        one.tap()
        sleep(6)
        keep("page")
        lay(.landscapeLeft)
        sleep(3)
        keep("page sideways")
        lay(.portrait)
    }

    /// What somebody sees who has just installed the app: no list, no SimHei, something to begin with.
    func testFreshStart() {
        launch("-fresh", "YES")
        let look = app.buttons["看看谁在播"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["card"].exists)
        sleep(1)
        keep("welcome")
        app.buttons["关注"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["还没有关注主播"].waitForExistence(timeout: 4))
        keep("follows")
        app.buttons["直播"].firstMatch.tap()
        look.tap()
        let card = app.buttons.matching(identifier: "suggestion").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25))
        sleep(3)
        keep("suggest")
        app.buttons["设置"].firstMatch.tap()
        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '关于 LiveRadar'")).firstMatch
        for _ in 0..<8 where !(about.exists && about.isHittable) { app.swipeUp() }
        about.tap()
        XCTAssertTrue(app.navigationBars["关于"].waitForExistence(timeout: 5))
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        keep("about")
    }

    func testBrand() {
        launch()
        XCTAssertTrue(app.buttons.matching(identifier: "card").firstMatch.waitForExistence(timeout: 20))
        sleep(3)
        keep("wall")
        app.buttons["设置"].firstMatch.tap()
        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '关于 LiveRadar'")).firstMatch
        for _ in 0..<8 where !(about.exists && about.isHittable) { app.swipeUp() }
        keep("settings")
        about.tap()
        XCTAssertTrue(app.navigationBars["关于"].waitForExistence(timeout: 5))
        sleep(1)
        keep("about")
    }

    func testMatches() {
        launch("-tab", "3")
        let match = app.buttons["match"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20))
        keep("strip")
        app.buttons["搜索和全部"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["赛事"].waitForExistence(timeout: 5))
        sleep(2)
        keep("all")
        app.buttons["已结束"].firstMatch.tap()
        sleep(3)
        keep("over")
        app.buttons["接下来"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        // The list may still be moving into place, and then the first tap is lost.
        sleep(1)
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) { field.tap(); sleep(2) }
        field.typeText("没有这支队")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '没有找到'")).firstMatch.waitForExistence(timeout: 6))
        field.buttons.firstMatch.tap()
        // An iPad puts the keyboard away when the field is cleared.
        sleep(1)
        if !app.keyboards.firstMatch.exists { field.tap(); sleep(1) }
        field.typeText("KPL")
        let one = app.buttons.matching(NSPredicate(format: "identifier == 'match' AND label CONTAINS 'KPL'")).firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 6))
        keep("found")
        one.tap()
        XCTAssertTrue(button("返回").waitForExistence(timeout: 10))
        sleep(6)
        keep("room")
    }

    /// A pretended match with a name many streamers write in their titles now: the choice of rooms, and the way into one.
    func testWhereToWatch() {
        launch("-tab", "3", "-match", ProcessInfo.processInfo.environment["MATCH"] ?? "妹jor|7|甲队|乙队|21144080")
        let match = app.buttons["match"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20))
        sleep(6)
        keep("card")
        match.tap()
        let rows = app.buttons.matching(identifier: "where")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        sleep(3)
        keep("where")
        XCTAssertGreaterThan(rows.count, 1)
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(button("返回").waitForExistence(timeout: 12))
        sleep(6)
        keep("room")
    }

    /// Made-up weeks, to look at the page and its three stretches.
    func testStats() {
        launch("-tab", "2", "-stats", "YES")
        sleep(1)
        keep("settings")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '观看统计'")).firstMatch.tap()
        let total = app.staticTexts["total"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let week = total.label
        keep("week")
        app.swipeUp()
        keep("week2")
        app.swipeDown()
        app.buttons["30 天"].firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(total.label, week)
        keep("month")
        app.swipeUp(); app.swipeUp()
        let clear = app.buttons["清除全部记录"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        clear.tap()
        app.buttons["清除"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["还没有观看记录"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Badges, paid words and gifts in every platform's own style, all made up.
    func testTributes() {
        app.launchArguments = ["-mute", "YES", "-scratch", "YES", "-gallery", "YES"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["醒目留言"].firstMatch.waitForExistence(timeout: 20))
        sleep(6)
        for page in 1...4 { keep("gallery\(page)"); app.swipeUp(velocity: 700); sleep(2) }
    }

    /// The same in a room: tokens over the chat, cards over a picture that fills the screen.
    func testTributesInRoom() {
        launch("-tributes", "YES", "-open", room)
        let token = app.buttons["醒目牌"].firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 40))
        sleep(4)
        keep("upright")
        token.tap()
        sleep(1)
        keep("opened")
        lay(.landscapeLeft)
        sleep(3)
        // An earlier test may have put the chat away already.
        if !button("收起聊天").exists, !button("显示聊天").exists { touchPicture(); sleep(1) }
        if !button("显示聊天").exists { press("收起聊天") }
        for step in 1...3 { sleep(5); keep("wide\(step)") }
        XCTAssertTrue(app.descendants(matching: .any)["醒目留言"].firstMatch.waitForExistence(timeout: 15))
        lay(.portrait)
    }

    /// How solid gifts over the picture are is chosen beside a made-up one.
    func testGiftOpacity() {
        launch("-tab", "2")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '弹幕设置'")).firstMatch, slider = app.sliders["卡片和礼物的不透明度"].firstMatch
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 20))
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(velocity: 700) }
        row.tap()
        XCTAssertTrue(app.navigationBars["弹幕设置"].waitForExistence(timeout: 5))
        for _ in 0..<8 where !(slider.exists && slider.isHittable) { app.swipeUp(velocity: 500) }
        XCTAssertTrue(slider.isHittable)
        keep("default")
        slider.adjust(toNormalizedSliderPosition: 1)
        keep("solid")
        let solid = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0)
        keep("faint")
        XCTAssertNotEqual(slider.value as? String, solid)
        slider.adjust(toNormalizedSliderPosition: 0.5)
    }

    /// Touching a flying comment stops it and offers what can be done with it; so does a long press in the chat.
    func testDanmakuMenu() {
        launch("-open", room, "-hold", "YES", "-sample", "Hello from the radar|How is everyone doing tonight|What a play that was")
        XCTAssertTrue(app.buttons["画面"].firstMatch.waitForExistence(timeout: 10))
        sleep(6)
        let menu = app.descendants(matching: .any)["弹幕菜单"].firstMatch
        func touch() {
            let picture = app.buttons["画面"].firstMatch
            for step in 0..<40 where !menu.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.35 + 0.1 * Double(step % 4), dy: [0.14, 0.3, 0.42][step % 3])).tap() }
            if !menu.exists { keep("no comment") }
            XCTAssertTrue(menu.exists, "no comment could be touched")
        }
        touch()
        sleep(1)
        keep("upright")
        button("复制").tap()
        XCTAssertTrue(app.staticTexts["已复制"].waitForExistence(timeout: 3))
        XCTAssertFalse(menu.exists)
        lay(.landscapeLeft)
        sleep(4)
        touch()
        sleep(1)
        keep("sideways")
        button("TA 的发言").tap()
        XCTAssertTrue(button("完成").waitForExistence(timeout: 5))
        sleep(1)
        keep("person")
        // The settings beside the screen have a button of this name as well.
        app.buttons.matching(NSPredicate(format: "label == '完成'")).allElementsBoundByIndex.first { app.frame.contains($0.frame) }?.tap()
        sleep(1)
        touch()
        button("屏蔽此人").tap()
        XCTAssertTrue(button("撤销").waitForExistence(timeout: 3))
        keep("blocked")
        button("撤销").tap()
        sleep(1)
        touch()
        button("屏蔽词").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        keep("word")
        app.alerts.buttons["取消"].tap()
        lay(.portrait)
    }

    /// Several rooms at once: picked from the wall, each with its own sound, in both layouts, down to one again.
    func testTogether() {
        launch("-hold", "YES")
        press("同屏观看")
        let rows = app.buttons.matching(identifier: "join")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 30))
        let many = min(4, rows.count)
        for index in 0..<many { rows.element(boundBy: index).tap() }
        keep("picking")
        button("开始").tap()
        let tiles = app.buttons.matching(identifier: "tile"), sounds = app.buttons.matching(identifier: "sound")
        XCTAssertTrue(tiles.element(boundBy: many - 1).waitForExistence(timeout: 8))
        func loud() -> Int { app.buttons.matching(NSPredicate(format: "identifier == 'sound' AND label BEGINSWITH '关闭'")).count }
        XCTAssertEqual(loud(), 1)
        // Both are remembered from the last time.
        if button("显示聊天").exists { press("显示聊天") }
        if button("一大几小").exists { press("一大几小") }
        sleep(12)
        keep("main")
        let second = tiles.matching(NSPredicate(format: "label == %@", tiles.element(boundBy: 1).label)).firstMatch
        XCTAssertFalse(second.isSelected)
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        sleep(1)
        // Its edge is lit now, and no longer a little later.
        keep("picked")
        sleep(4)
        keep("picked, at rest")
        XCTAssertTrue(second.isSelected)
        XCTAssertEqual(loud(), 1, "the sound comes along")
        sounds.matching(NSPredicate(format: "label BEGINSWITH '打开'")).firstMatch.tap()
        sleep(1)
        XCTAssertEqual(loud(), 2, "two can be heard at once")
        keep("second")
        press("平分画面")
        sleep(2)
        keep("even")
        lay(.landscapeLeft)
        sleep(4)
        keep("even sideways")
        press("一大几小")
        sleep(2)
        keep("main sideways")
        press("收起聊天")
        sleep(2)
        keep("no chat")
        press("显示聊天")
        lay(.portrait)
        sleep(3)
        keep("upright again")
        press("返回")
        XCTAssertTrue(app.descendants(matching: .any)["mini"].firstMatch.waitForExistence(timeout: 6), "the one that was picked goes on in the corner")
        sleep(2)
        keep("corner")
        app.buttons["关闭小窗"].firstMatch.tap()
    }

    /// Plays, breaks off, says why and plays again without a touch.
    /// The delay is shown, and once the picture is far behind a touch takes it to live.
    func testCatchesUp() {
        launch("-open", room, "-hold", "YES", "-rehearse", "late|16|23")
        let delay = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '延迟' OR label BEGINSWITH '缓冲'")).firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: 15))
        keep("delay")
        let live = app.buttons.matching(NSPredicate(format: "label ENDSWITH '追到最新直播'")).firstMatch
        XCTAssertFalse(live.exists)
        XCTAssertTrue(live.waitForExistence(timeout: 30))
        keep("behind")
        live.tap()
        XCTAssertTrue(live.waitForNonExistence(timeout: 4))
        sleep(4)
        keep("live again")
        let seconds = Double(delay.label.filter { $0.isNumber || $0 == "." }) ?? 99
        XCTAssertLessThan(seconds, 2.5, "the picture goes on from live")
        XCTAssertTrue(button("暂停").exists)
    }

    private func comesBack(_ rehearsal: String, says words: String, within seconds: Double, back: Double) {
        launch("-open", room, "-hold", "YES", "-rehearse", rehearsal)
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 12), "it plays at first")
        XCTAssertTrue(app.staticTexts[words].firstMatch.waitForExistence(timeout: seconds))
        keep("gone")
        XCTAssertFalse(button("暂停").exists)
        XCTAssertTrue(button("暂停").waitForExistence(timeout: back), "it plays again by itself")
        XCTAssertFalse(app.staticTexts[words].exists)
        sleep(4)
        XCTAssertTrue(button("暂停").exists)
        keep("back")
    }
    func testComesBackAfterOutage() { comesBack("outage|14|26", says: "没有网络，恢复后接着播", within: 20, back: 25) }
    func testComesBackOnAir() { comesBack("offair|14|32", says: "开播后会自动播放", within: 20, back: 60) }
    func testComesBackAfterFault() { comesBack("fault|14|62", says: "会继续自动重试", within: 70, back: 60) }

    /// The sleep timer belongs to the app: it outlives the room it was set in, and stops all that play at once.
    func testSleepTimer() {
        launch("-open", room, "-hold", "YES")
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 15))
        press("定时关闭")
        let item = app.buttons["30 分钟后"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        sleep(1)
        func set() -> Bool { (button("定时关闭").value as? String)?.contains("关闭") == true }
        XCTAssertTrue(set())
        press("同屏观看")
        let rows = app.buttons.matching(identifier: "join")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 30))
        rows.element(boundBy: 1).tap()
        rows.element(boundBy: 2).tap()
        button("开始").tap()
        let tiles = app.buttons.matching(identifier: "tile")
        XCTAssertTrue(tiles.element(boundBy: 2).waitForExistence(timeout: 10))
        sleep(6)
        XCTAssertTrue(set(), "it is shown with several rooms too")
        keep("several")
        button(tiles.matching(NSPredicate(format: "isSelected == YES")).firstMatch.label + "的更多操作").tap()
        let out = app.buttons["移出同屏"].firstMatch
        XCTAssertTrue(out.waitForExistence(timeout: 4))
        out.tap()
        sleep(2)
        XCTAssertEqual(tiles.count, 2)
        XCTAssertTrue(set(), "the room it was set in is gone, the timer is not")
        keep("without the first")
    }

    func testSleepStopsAll() {
        let other = ProcessInfo.processInfo.environment["OTHER"] ?? "twitch|jinnytty"
        launch("-together", room + "," + other, "-hold", "YES", "-sleep", "0.5")
        XCTAssertTrue(app.buttons.matching(identifier: "tile").element(boundBy: 1).waitForExistence(timeout: 10))
        sleep(12)
        keep("before")
        XCTAssertTrue((button("定时关闭").value as? String)?.contains("关闭") == true)
        sleep(24)
        keep("stopped")
        XCTAssertFalse((button("定时关闭").value as? String)?.contains("关闭") == true, "it has run out")
    }

    /// Every picture has captions of its own, and one alone can do without.
    func testTogetherCaptions() {
        launch("-hold", "YES", "-caption", "他说这一局一定要赢，不然今天就不下播了|He said they have to win this one or he is not ending the stream")
        press("同屏观看")
        let rows = app.buttons.matching(identifier: "join")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 30))
        let many = min(4, rows.count)
        for index in 0..<many { rows.element(boundBy: index).tap() }
        button("开始").tap()
        XCTAssertTrue(app.buttons.matching(identifier: "tile").element(boundBy: many - 1).waitForExistence(timeout: 8))
        sleep(10)
        let captions = app.descendants(matching: .any).matching(identifier: "字幕行")
        func turn() { press("字幕"); let item = app.buttons["显示字幕"].firstMatch; XCTAssertTrue(item.waitForExistence(timeout: 4)); keep("caption menu"); item.tap(); sleep(2) }
        if captions.count > 0 { turn() }
        XCTAssertEqual(captions.count, 0)
        turn()
        keep("captions")
        // Before version 27 the system listens to two at most.
        let most = min(many, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? 4 : 2)
        // One that is still loading has none yet.
        for _ in 0..<20 where captions.count < most { sleep(1) }
        XCTAssertEqual(captions.count, most)
        let more = app.buttons.matching(NSPredicate(format: "label ENDSWITH '的更多操作'")).firstMatch
        more.tap()
        let own = app.buttons["显示这里的字幕"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        keep("own menu")
        own.tap()
        sleep(2)
        XCTAssertEqual(captions.count, min(many - 1, most), "the place goes to another one")
        keep("one without")
        lay(.landscapeLeft)
        sleep(4)
        keep("sideways")
        lay(.portrait)
        sleep(2)
        turn()
        XCTAssertEqual(captions.count, 0)
    }

    /// Comments in another language fly translated, and the chat shows both. The translations are pretended.
    func testTalk() {
        launch("-open", room, "-hold", "YES", "-fakeTalk", "YES", "-talk", "YES", "-sample", "Hello from the radar|How is everyone doing tonight|What a play that was")
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '这是译文'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 25))
        sleep(3)
        keep("upright")
        // Brought back by a touch and then let settle: it cannot be pressed while it is still coming in.
        if !button("弹幕设置").exists { touchPicture(); sleep(1) }
        press("弹幕设置")
        let option = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '自动翻译成'")).firstMatch
        func seen() -> Bool { option.exists && option.frame.minY > 0 && option.frame.maxY < app.frame.maxY - 60 }
        for _ in 0..<8 where !seen() { app.swipeUp(velocity: .slow) }
        keep("settings")
        XCTAssertTrue(seen())
    }

    /// A little watching is written down, and shows up in the statistics under its room.
    func testWatchingIsCounted() {
        launch("-open", room)
        sleep(32)
        press("返回")
        let mini = app.buttons["关闭小窗"].firstMatch
        if mini.waitForExistence(timeout: 5) { mini.tap() }
        app.buttons["设置"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS '观看统计'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["total"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", star)).firstMatch.exists)
        keep("counted")
    }

    /// The system's window over the home screen carries comments and captions, and the picture in it moves on. Only an iPad simulator has such a window.
    func testWindowWithWords() { inWindow("-open", room) }
    func testWindowWithWordsHLS() { inWindow("-open", ProcessInfo.processInfo.environment["HLSROOM"] ?? "twitch|jinnytty") }

    private func inWindow(_ arguments: String...) {
        app.launchArguments = ["-mute", "YES", "-scratch", "YES", "-hold", "YES", "-sample", "小窗里的弹幕|第二条弹幕", "-caption", "小窗里的字幕"] + arguments
        app.launch()
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 25))
        sleep(3)
        keep("room")
        XCUIDevice.shared.press(.home)
        for step in 1...4 { sleep(3); keep("window\(step)") }
        app.activate()
        sleep(3)
        keep("back")
        XCTAssertTrue(button("暂停").waitForExistence(timeout: 10))
        press("返回")
        XCTAssertTrue(app.buttons["mini"].firstMatch.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(5)
        keep("frommini")
        app.activate()
        sleep(3)
        keep("miniback")
    }

    private func reach(_ one: XCUIElement) { for _ in 0..<5 where !one.exists || !one.isHittable { app.swipeUp() } }

    /// A sign-in that is complete on YouTube's page counts here too, and signing out ends it for good.
    func testYouTubeIsNoticed() {
        launch("-tab", "2", "-seed", "YES")
        func open() { app.buttons.matching(NSPredicate(format: "label BEGINSWITH '平台账号'")).firstMatch.tap() }
        open()
        let menu = app.buttons["YouTube账号选项"].firstMatch
        if !menu.waitForExistence(timeout: 6) { app.swipeUp() }
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(menu.isHittable || { app.swipeUp(); return menu.isHittable }())
        keep("youtube")
        menu.tap()
        app.buttons["退出登录"].firstMatch.tap()
        let sure = app.buttons.matching(NSPredicate(format: "label == '退出登录'")).firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 3))
        sure.tap()
        XCTAssertTrue(app.buttons["登录YouTube"].firstMatch.waitForExistence(timeout: 5))
        launch("-tab", "2")
        open()
        sleep(3)
        XCTAssertFalse(menu.exists)
    }

    private func openSignIn(_ names: String...) {
        launch("-tab", "2")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '平台账号'")).firstMatch.tap()
        for name in names {
            let open = app.buttons["登录" + name].firstMatch
            if open.waitForExistence(timeout: 4) == false || !open.isHittable { reach(open) }
            open.tap()
            XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8), name)
            sleep(name == "虎牙" || name == "Kick" ? 9 : 5)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
            button("取消").tap()
        }
    }
}

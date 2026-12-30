import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class GlyphInspectorTests: XCTestCase {
    private let rule = FontTable.LanguageRule(script: .chineseSimplified, fontName: "PingFangSC-Regular",
                                              scalePercent: 110, baselineOffset: 1.5)

    private func prepare(_ fixture: TerminalWindowTestFixture, _ text: String,
                         entries: [FontTable.Entry] = []) throws -> PTYTextView {
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let config = FontTable.Config(entries: entries, languageRules: [rule])
        let font = try XCTUnwrap(NSFont(name: "Menlo", size: 14))
        let table = FontTable(defaultFont: PTYFontInfo(font: font), nonAsciiFont: nil,
                              configString: config.stringValue)
        view.setFontTable(table, horizontalSpacing: 1, verticalSpacing: 1)
        // The fixture has no running task draining the token queue. Execute
        // the parser's tokens synchronously, including SGR and complex cells.
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(text.utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        return view
    }

    private func point(_ column: CGFloat, in view: PTYTextView) -> NSPoint {
        let top = view.enclosingScrollView?.documentVisibleRect.minY ?? 0
        return NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + column * view.charWidth, y: top + view.lineHeight / 2)
    }

    private func cell(_ column: CGFloat, in view: PTYTextView) throws -> GlyphCell {
        try XCTUnwrap(GlyphCell(at: point(column, in: view), in: view))
    }

    func testHitsEntireWideCellAndReportsWinningLanguageRule() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "A骨B")
        XCTAssertEqual(try cell(0.99, in: view).text, "A")
        let wide = try cell(2.99, in: view)
        XCTAssertEqual(wide.codePoints, "U+9AA8")
        XCTAssertEqual(wide.columns, 2)
        XCTAssertEqual(wide.rect.width, 2 * view.charWidth)
        XCTAssertEqual(wide.rect, try cell(1.01, in: view).rect)
        let face = try XCTUnwrap(GlyphFace(wide))
        XCTAssertEqual(face.origin, .language(rule))
        XCTAssertEqual(face.info.languageCode, "zh-Hans")
        XCTAssertEqual(face.info.customBaselineOffset, 1.5)
        XCTAssertEqual(face.info.font.pointSize, 15.5)
        XCTAssertFalse(face.glyphs.isEmpty)
        XCTAssertEqual(try cell(3.1, in: view).text, "B")
    }

    func testExplicitRemapPrecedesLanguageWithoutChangingSourceCodePoint() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let entry = FontTable.Entry(start: 65, count: 1, destination: 0x9aa8, fontName: "Menlo", pointSize: 14)
        let view = try prepare(fixture, "骨A", entries: [entry])
        let source = try cell(0.5, in: view)
        let face = try XCTUnwrap(GlyphFace(source))
        XCTAssertEqual(source.text, "骨")
        XCTAssertEqual(face.origin, .exception(entry))
        XCTAssertEqual(face.remapped, 65)
        XCTAssertEqual(face.glyphs, try GlyphFace(cell(2.5, in: view))?.glyphs)
        let details = GlyphInspectorView(cell: source, interactive: true).details
        XCTAssertTrue(details.contains("U+9AA8"))
        XCTAssertTrue(details.contains("U+0041"))
    }

    func testCombinedCellEmojiFallbackAndNativeDrawing() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "x\u{301}─🦊")
        let combined = try cell(0.5, in: view)
        XCTAssertEqual(combined.codePoints, "U+0078 U+0301")
        XCTAssertEqual(combined.columns, 1)
        XCTAssertNil(try GlyphFace(cell(1.5, in: view)))
        let emoji = try cell(2.5, in: view)
        XCTAssertEqual(emoji.codePoints, "U+1F98A")
        let face = try XCTUnwrap(GlyphFace(emoji))
        XCTAssertEqual(face.origin, .primary)
        XCTAssertFalse(face.fonts.isEmpty)
        XCTAssertFalse(face.fonts.contains(face.info.font.fontName))
        let report = GlyphInspectorView(cell: emoji, interactive: true).details
        XCTAssertTrue(report.contains(face.info.font.fontName))
        XCTAssertTrue(report.contains(try XCTUnwrap(face.fonts.first)))
    }

    func testCopyMenuPreservesJoinedEmojiAndCombiningMarks() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "👩‍💻x\u{301}")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func check(_ column: CGFloat, _ expected: [String]) throws {
            let inspector = try GlyphInspectorView(cell: cell(column, in: view), interactive: true)
            inspector.copyPasteboard = board
            let button = try XCTUnwrap(inspector.subviews.compactMap { $0 as? NSComboButton }.first)
            let menu = button.menu
            XCTAssertEqual(menu.items.prefix { !$0.isSeparatorItem }.count, expected.count)
            for (item, value) in zip(menu.items, expected) {
                XCTAssertEqual(item.subtitle, value)
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
                XCTAssertEqual(board.string(forType: .string), value)
            }
        }
        try check(1.5, ["👩‍💻", "U+1F469 U+200D U+1F4BB", "F0 9F 91 A9 E2 80 8D F0 9F 92 BB",
                        "\\u{1F469}\\u{200D}\\u{1F4BB}"])
        try check(2.5, ["x\u{301}", "U+0078 U+0301", "78 CC 81", "\\u{0078}\\u{0301}"])
    }

    func testJoinedEmojiAndNativePowerlineToggle() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "👩‍💻\u{e0b0}")
        let emoji = try cell(1.5, in: view)
        XCTAssertEqual(emoji.columns, 2)
        XCTAssertEqual(emoji.codePoints, "U+1F469 U+200D U+1F4BB")
        XCTAssertEqual(emoji.rect, try cell(0.5, in: view).rect)
        let details = GlyphInspectorView(cell: emoji, interactive: true).details
        XCTAssertTrue(details.contains(emoji.codePoints))
        view.useNativePowerlineGlyphs = true
        XCTAssertNil(try GlyphFace(cell(2.5, in: view)))
        view.useNativePowerlineGlyphs = false
        XCTAssertNotNil(try GlyphFace(cell(2.5, in: view)))
    }

    func testZoomPreservesPrimaryAndNonASCIIFontRules() throws {
        let font = try XCTUnwrap(NSFont(name: "Menlo", size: 14))
        for separate in [false, true] {
            var table = FontTable(defaultFont: PTYFontInfo(font: font),
                                  nonAsciiFont: separate ? PTYFontInfo(font: font) : nil, configString: nil)
            for delta: CGFloat in [1, 2, -3] {
                table = table.fontTable(grownBy: delta)
                XCTAssertEqual(table.origin(for: 0x41), .primary)
                XCTAssertEqual(table.origin(for: 0x03BB), separate ? .nonASCII : .primary)
                XCTAssertEqual(table.asciiFont.font.pointSize, table.defaultNonASCIIFont?.font.pointSize)
            }
        }
    }

    func testMixedDirectionTextUsesVisualPositions() throws {
        let saved = iTermPreferences.bool(forKey: kPreferenceKeyBidi)
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer {
            fixture.close()
            iTermPreferences.setBool(saved, forKey: kPreferenceKeyBidi)
            XCTAssertTrue(fixture.waitUntil("Restored Bidi preference") { iTermPreferences.bidiEnabled() == saved })
        }
        iTermPreferences.setBool(true, forKey: kPreferenceKeyBidi)
        XCTAssertTrue(fixture.waitUntil("Enabled bidi") { iTermPreferences.bidiEnabled() })
        let view = try prepare(fixture, "abc אבג xyz\r\n")
        _ = view.refresh()
        let bidi = try XCTUnwrap(view.dataSource.bidiInfo(forLine: 0))
        let visual = bidi.visualForLogical(4)
        XCTAssertNotEqual(visual, 4)
        let x = CGFloat(visual) + 0.5
        let glyph = try cell(x, in: view)
        XCTAssertEqual(glyph.text, "א")
        XCTAssertTrue(glyph.rect.contains(point(x, in: view)))
    }

    func testScrolledViewportReadsTheVisibleRow() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let lines = (0..<100).map { "\($0) 骨" }.joined(separator: "\r\n")
        let view = try prepare(fixture, lines)
        _ = view.refresh()
        let top = view.dataSource.numberOfScrollbackLines()
        XCTAssertGreaterThan(top, 0)
        let hit = try cell(0.5, in: view)
        XCTAssertEqual(hit.text, String(String(top).prefix(1)))
        XCTAssertTrue(hit.rect.contains(point(0.5, in: view)))
        XCTAssertEqual(try cell(CGFloat(String(top).count) + 2.5, in: view).text, "骨")
    }

    func testANSIPaletteComparison() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "\u{1b}[38;2;255;255;255;48;2;0;0;0mX")
        let point = point(0.5, in: view)
        XCTAssertTrue(try XCTUnwrap(GlyphCell(at: point, in: view)).palette.isEmpty)
        let target = try XCTUnwrap(GlyphCell(at: point, in: view, forContextMenu: true))
        let inspector = GlyphInspectorView(cell: target, interactive: true)
        let original = inspector.details
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        inspector.copyPasteboard = board
        let open = try XCTUnwrap(inspector.subviews.compactMap { $0 as? NSButton }.first { $0.title == "ANSI…" })
        XCTAssertTrue(open.sendAction(open.action, to: open.target))
        let mode = try XCTUnwrap(inspector.subviews.flatMap { $0.subviews }
            .compactMap { $0 as? NSSegmentedControl }.first { $0.target === inspector })
        let panel = try XCTUnwrap(mode.superview)
        let rows = panel.subviews.compactMap { $0 as? NSButton }.filter { !$0.isBordered }
        XCTAssertEqual(rows.count, 16)
        let first = try XCTUnwrap(rows.first)
        let before = try XCTUnwrap(first.toolTip)
        XCTAssertTrue(first.sendAction(first.action, to: first.target))
        let copied = try XCTUnwrap(board.string(forType: .string))
        XCTAssertEqual(copied.count, 7)
        XCTAssertTrue(before.contains(copied))
        XCTAssertTrue(inspector.details.contains(before))
        try capture(inspector, name: "ANSI Foreground")
        mode.selectedSegment = 1
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        XCTAssertNotEqual(first.toolTip, before)
        try capture(inspector, name: "ANSI Background")
        let back = try XCTUnwrap(panel.subviews.compactMap { $0 as? NSButton }.first { $0.isBordered })
        XCTAssertTrue(back.sendAction(back.action, to: back.target))
        XCTAssertEqual(inspector.details, original)
        XCTAssertFalse(open.isHidden)
    }

    func testColorInspector() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let text = "\u{1b}[38;5;196;48;2;0;0;0mX\u{1b}[38;2;255;255;255mY" +
            "\u{1b}[38;2;0;0;0mZ\u{1b}[31mA\u{1b}[38;2;128;128;128mG"
        let view = try prepare(fixture, text)
        let red = try cell(0.5, in: view)
        XCTAssertEqual(red.colorSources.foreground, .indexed(196))
        XCTAssertEqual(red.colorSources.background, .rgb(0, 0, 0))
        XCTAssertEqual(try cell(3.5, in: view).colorSources.foreground, .indexed(1))
        let inspector = GlyphInspectorView(cell: red, interactive: true)
        try capture(inspector, name: "Color Inspector")
        let white = try GlyphInspectorView(cell: cell(1.5, in: view), interactive: true)
        XCTAssertTrue(white.details.contains("21.00:1"), white.details)
        let black = try GlyphInspectorView(cell: cell(2.5, in: view), interactive: true)
        XCTAssertTrue(black.details.contains("1.00:1"), black.details)
        let gray = try GlyphInspectorView(cell: cell(4.5, in: view), interactive: true)
        XCTAssertTrue(gray.details.contains("5.32:1"), gray.details)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        white.copyPasteboard = board
        let button = try XCTUnwrap(white.subviews.compactMap { $0 as? NSComboButton }.first)
        for (item, value) in zip(button.menu.items.suffix(2), ["#FFFFFF", "#000000"]) {
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
            XCTAssertEqual(board.string(forType: .string), value)
        }
    }

    func testSGRColorsAndNoInspectionOfConcealedOrEmptyCells() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "\u{1b}[38;2;255;0;0;48;2;0;0;255mX\u{1b}[8mY")
        let visible = try cell(0.5, in: view)
        let details = GlyphInspectorView(cell: visible, interactive: true).details
        XCTAssertTrue(details.contains("(sRGB)"))
        XCTAssertFalse(details.contains("P3#"))
        let fg = try XCTUnwrap(visible.colors.foreground.usingColorSpace(.sRGB))
        let bg = try XCTUnwrap(visible.colors.background.usingColorSpace(.sRGB))
        XCTAssertEqual(fg.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(bg.blueComponent, 1, accuracy: 0.01)
        for x: CGFloat in [-0.1, 1.5, 2.5, 10000] {
            XCTAssertNil(GlyphCell(at: point(x, in: view), in: view))
        }
    }

    func testDECWideLineDoesNotExposeSpacerCells() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "\u{1b}#6A骨B")
        for column: CGFloat in [0.5, 1.5] {
            let latin = try cell(column, in: view)
            XCTAssertEqual(latin.text, "A")
            XCTAssertEqual(latin.columns, 2)
            XCTAssertTrue(latin.doubleWidthLine)
        }
        for column: CGFloat in [2.5, 3.5, 4.5, 5.5] {
            let han = try cell(column, in: view)
            XCTAssertEqual(han.text, "骨")
            XCTAssertEqual(han.columns, 4)
        }
    }

    func testHoverRespondsToViewEventsAndLossOfKeyWindow() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        // Exercise PTYTextView's actual responder entry points without
        // requiring this test process to activate itself over another app.
        final class KeyWindow: NSWindow {
            override var isKeyWindow: Bool { true }
            var pointer = NSPoint.zero
            override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
        }
        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultProfile())
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.profile = profile
        let frame = NSRect(x: 40, y: 40, width: 600, height: 320)
        let parent = iTermHeadlessWindowController(frame: frame)
        session.setScreenSize(frame.size, parent: parent)
        session.setPreferencesFromAddressBookEntry(profile)
        session.loadInitialColorTableAndResetCursorGuide()
        let window = KeyWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = session.view
        window.orderFront(nil)
        defer { window.close() }
        let view = try XCTUnwrap(session.textview)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.appendString(atCursor: "AB")
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let chord: NSEvent.ModifierFlags = [.control, .option, .command]
        func flags(_ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers,
                                           timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        }
        func hover() -> GlyphInspectorView? {
            window.childWindows?.compactMap { $0.contentView as? GlyphInspectorView }.first
        }
        window.pointer = view.convert(point(0.5, in: view), to: nil)
        view.flagsChanged(with: try flags(chord))
        XCTAssertTrue(try XCTUnwrap(hover()).details.contains("U+0041"))
        XCTAssertNotNil(view.glyphHoverRefresh)
        view.flagsChanged(with: try flags(chord.union(.shift)))
        XCTAssertTrue(try XCTUnwrap(hover()).details.contains("(sRGB)"))
        view.flagsChanged(with: try flags(chord))
        XCTAssertFalse(try XCTUnwrap(hover()).details.contains("(sRGB)"))
        // A running command can repaint the cell with no mouse movement.
        TerminalTestHarness.feedEscapeSequence(Array("\rXB".utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        _ = view.refresh()
        XCTAssertTrue(try XCTUnwrap(hover()).details.contains("U+0058"))
        let updated = hover()
        view.glyphHoverRefresh?()
        XCTAssertIdentical(hover(), updated)
        let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(point(1.5, in: view), to: nil),
                                                    modifierFlags: chord, timestamp: 0, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
        view.mouseMoved(with: move)
        XCTAssertTrue(try XCTUnwrap(hover()).details.contains("U+0042"))
        view.flagsChanged(with: try flags([.command, .option]))
        XCTAssertNil(hover())
        XCTAssertNil(view.glyphHoverRefresh)
        view.mouseMoved(with: move)
        XCTAssertNotNil(hover())
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNil(hover())
        XCTAssertNil(view.glyphHoverRefresh)
    }

    private func capture(_ view: GlyphInspectorView, name: String) throws {
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testProgrammingLigaturesRespectNeighborsAndStyleBoundaries() throws {
        guard let font = NSFont(name: "JetBrainsMono-Regular", size: 14) else {
            throw XCTSkip("JetBrains Mono is not installed")
        }
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let view = try prepare(fixture, "a<-->b !== !\u{1b}[31m==")
        let table = FontTable(defaultFont: PTYFontInfo(font: font), nonAsciiFont: nil, configString: nil)
        view.setFontTable(table, horizontalSpacing: 1, verticalSpacing: 1)
        func operatorCell(_ x: CGFloat) throws -> GlyphCell {
            try XCTUnwrap(GlyphCell(at: point(x, in: view), in: view, forContextMenu: true),
                          "Point \(point(x, in: view)) in \(view.visibleRect), adjusted to \(view.adjustedDocumentVisibleRect())")
        }
        view.asciiLigatures = false
        XCTAssertNil(try operatorCell(2.5).operatorSample())
        view.asciiLigatures = true
        XCTAssertNil(try cell(2.5, in: view).operatorSample())
        // Different font releases can shape <--> as a four-cell ligature
        // or as a standalone less-than sign followed by a three-cell arrow.
        let anchor = try operatorCell(1.5)
        let joined = try XCTUnwrap(GlyphFace(anchor, sample: "<-->"))
        let left = try XCTUnwrap(GlyphFace(anchor))
        let right = try XCTUnwrap(GlyphFace(anchor, sample: "-->"))
        let separate = joined.glyphs == left.glyphs + right.glyphs
        let arrow = separate ? "-->" : "<-->"
        if separate { XCTAssertNil(anchor.operatorSample()) }
        for i in (separate ? 2 : 1)...4 {
            let sample = try operatorCell(CGFloat(i) + 0.5).operatorSample()
            XCTAssertEqual(sample?.sample, arrow)
            XCTAssertEqual(sample?.sampleIndex, i - (separate ? 2 : 1))
        }
        XCTAssertNil(try operatorCell(5.5).operatorSample())
        XCTAssertEqual(try operatorCell(8.5).operatorSample()?.sample, "!==")
        XCTAssertNil(try operatorCell(11.5).operatorSample())
        let inspector = try GlyphInspectorView(cell: operatorCell(3.5), interactive: true)
        XCTAssertTrue(inspector.details.contains(arrow))
        XCTAssertFalse(inspector.details.contains("a<-->b"))
        let button = try XCTUnwrap(inspector.subviews.compactMap { $0 as? NSComboButton }.first)
        XCTAssertEqual(button.menu.items.prefix(2).compactMap { $0.representedObject as? String }, ["-", arrow])
        inspector.appearance = NSAppearance(named: .darkAqua)
        try capture(inspector, name: "Programming ligature")
    }

    func testHoverTracksPointerWithoutTakingFocusAndContextMenuUsesClickedCell() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let view = try prepare(fixture, "A骨B🦊─")
        let window = fixture.window
        let focus = window.firstResponder
        let chord: NSEvent.ModifierFlags = [.control, .option, .command]
        func event(_ x: CGFloat, _ flags: NSEvent.ModifierFlags, type: NSEvent.EventType = .mouseMoved) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point(x, in: view), to: nil),
                                             modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func hover() -> GlyphInspectorView? {
            window.childWindows?.compactMap { $0.contentView as? GlyphInspectorView }.first
        }
        // Background test hosts cannot make a key window. Drive the same event
        // handler directly, without stealing focus from another application.
        func move(_ x: CGFloat, _ flags: NSEvent.ModifierFlags) throws {
            GlyphInspector.shared.update(with: try event(x, flags), in: view)
        }
        if !window.isKeyWindow {
            view.mouseMoved(with: try event(1.5, chord))
            XCTAssertNil(hover())
        }
        try move(1.5, [.option, .command])
        XCTAssertNil(hover())
        try move(1.5, chord)
        let han = try XCTUnwrap(hover())
        XCTAssertTrue(han.details.contains("U+9AA8"))
        XCTAssertEqual(han.window?.ignoresMouseEvents, true)
        XCTAssertIdentical(window.firstResponder, focus)
        try move(2.8, chord)
        XCTAssertIdentical(hover(), han)
        try move(2.8, chord.union(.shift))
        let colors = try XCTUnwrap(hover())
        XCTAssertTrue(colors.details.contains("(sRGB)"))
        XCTAssertIdentical(window.firstResponder, focus)
        try capture(colors, name: "Color hover")
        try move(2.8, chord)
        XCTAssertFalse(try XCTUnwrap(hover()).details.contains("(sRGB)"))
        try move(4.5, chord)
        let emoji = try XCTUnwrap(hover())
        XCTAssertTrue(emoji.details.contains("U+1F98A"))
        emoji.appearance = NSAppearance(named: .darkAqua)
        try capture(emoji, name: "Emoji fallback")
        try move(6.5, chord)
        let box = try XCTUnwrap(hover())
        XCTAssertTrue(box.details.contains("U+2500"))
        try capture(box, name: "Box drawing")
        try move(6.5, [])
        XCTAssertNil(hover())
        XCTAssertIdentical(window.firstResponder, focus)

        let menu = try XCTUnwrap(view.menu(for: event(2.7, [], type: .rightMouseDown)))
        menu.update()
        let item = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("inspectGlyph:") })
        XCTAssertTrue(item.isEnabled)
        // The menu represents a snapshot. Redrawing the line while it is
        // open must not change the character the user chose to inspect.
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        TerminalTestHarness.feedEscapeSequence(Array("\rA字B".utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        XCTAssertEqual(try cell(1.5, in: view).text, "字")
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let inspector = try XCTUnwrap(GlyphInspector.shared.popover)
        defer { inspector.close() }
        let pinned = try XCTUnwrap(inspector.contentViewController?.view as? GlyphInspectorView)
        XCTAssertTrue(pinned.details.contains("U+9AA8"))
        XCTAssertFalse(pinned.details.contains("U+0042"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pinned.copyPasteboard = pasteboard
        let copy = try XCTUnwrap(pinned.subviews.compactMap { $0 as? NSComboButton }.first)
        XCTAssertTrue(copy.sendAction(copy.action, to: copy.target))
        XCTAssertEqual(pasteboard.string(forType: .string), pinned.details)
        pinned.appearance = NSAppearance(named: .aqua)
        try capture(pinned, name: "Inspect Glyph")
        let compare = try XCTUnwrap(pinned.subviews.compactMap { $0 as? NSButton }.first {
            $0.action == #selector(GlyphInspectorView.toggleComparison(_:))
        })
        let original = pinned.details
        let initialTable = view.fontTable
        compare.performClick(nil)
        let comparison = try XCTUnwrap(pinned.subviews.compactMap { $0 as? GlyphComparisonView }.first)
        XCTAssertFalse(comparison.report.isEmpty)
        try capture(pinned, name: "Compare Fonts")
        let picker = try XCTUnwrap(comparison.subviews.compactMap { $0 as? NSPopUpButton }.first)
        picker.selectItem(withTitle: "Menlo")
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertTrue(pinned.details.contains("Menlo"))
        let steppers = comparison.subviews.compactMap { $0 as? NSStepper }
        XCTAssertEqual(steppers.count, 2)
        for stepper in steppers {
            let before = comparison.report
            stepper.doubleValue += stepper.increment
            XCTAssertTrue(stepper.sendAction(stepper.action, to: stepper.target))
            XCTAssertNotEqual(comparison.report, before)
        }
        compare.performClick(nil)
        XCTAssertEqual(pinned.details, original)
        XCTAssertIdentical(initialTable, view.fontTable)
        XCTAssertEqual(try GlyphFace(cell(1.5, in: view))?.info.customBaselineOffset, 1.5)
    }
}

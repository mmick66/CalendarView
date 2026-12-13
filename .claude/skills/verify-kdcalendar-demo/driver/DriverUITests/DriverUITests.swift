import XCTest

/// The entry point `scripts/kdverify ui` runs. It reads steps from the file named by `KDV_STEPS`,
/// performs them on the running demo app and writes a log and any evidence into `KDV_OUT`.
final class DriverUITests: XCTestCase {

    @MainActor
    func testRun() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        let stepsPath = try XCTUnwrap(environment["KDV_STEPS"], "KDV_STEPS is not set")
        let outPath = try XCTUnwrap(environment["KDV_OUT"], "KDV_OUT is not set")
        let steps = try String(contentsOfFile: stepsPath, encoding: .utf8)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        let driver = try Driver(out: URL(fileURLWithPath: outPath))
        if let failure = driver.run(steps) {
            XCTFail(failure)
        }
    }
}

struct DriverError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// One element query: an optional element type and an optional match on one attribute.
///
/// `button:label=Next`, `cell:label^=Monday, December 14`, `label*=events`, `id=save`,
/// `collectionView`.
struct Selector {

    static let types: [String: XCUIElement.ElementType] = [
        "any": .any, "alert": .alert, "button": .button, "cell": .cell, "collectionView": .collectionView,
        "datePicker": .datePicker, "image": .image, "key": .key, "keyboard": .keyboard,
        "navigationBar": .navigationBar, "other": .other, "picker": .picker, "popover": .popover,
        "scrollView": .scrollView, "secureTextField": .secureTextField,
        "segmentedControl": .segmentedControl, "sheet": .sheet, "staticText": .staticText,
        "switch": .switch, "tabBar": .tabBar, "table": .table, "textField": .textField,
        "toolbar": .toolbar, "window": .window,
    ]

    static let grammar =
        "a selector is [type:]label=TEXT, label^=PREFIX, label*=PART, id=…, value=… or a bare type; "
        + "types: " + types.keys.sorted().joined(separator: " ")

    var type: XCUIElement.ElementType = .any
    var predicate: NSPredicate?

    init(_ text: String) throws {
        var rest = text.trimmingCharacters(in: .whitespaces)
        if let type = Self.types[rest] {
            self.type = type
            return
        }
        if let colon = rest.firstIndex(of: ":"), let type = Self.types[String(rest[..<colon])] {
            self.type = type
            rest = String(rest[rest.index(after: colon)...])
        }
        let attributes = [("label", "label"), ("id", "identifier"), ("value", "value")]
        let operators = [("^=", "BEGINSWITH"), ("*=", "CONTAINS"), ("=", "==")]
        for (name, key) in attributes {
            for (symbol, comparison) in operators where rest.hasPrefix(name + symbol) {
                let value = String(rest.dropFirst(name.count + symbol.count))
                predicate = NSPredicate(format: "\(key) \(comparison) %@", value)
                return
            }
        }
        throw DriverError("cannot read the selector '\(text)': \(Self.grammar)")
    }
}

@MainActor
final class Driver {

    private let app = XCUIApplication(bundleIdentifier: "com.karmadust.KDCalendarDemo")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let out: URL
    private let logURL: URL

    init(out: URL) throws {
        self.out = out
        self.logURL = out.appendingPathComponent("log.txt")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    /// Runs the steps in order and stops at the first that fails.
    ///
    /// - Returns: The failure, or `nil` when every step passed.
    func run(_ steps: [String]) -> String? {
        // The driver only attaches. `kdverify launch` starts the app, so its arguments stay in force.
        if app.state != .runningForeground {
            app.activate()
        }
        guard app.wait(for: .runningForeground, timeout: 20) else {
            let failure = "the demo app did not come to the foreground"
            record("FAIL  \(failure)")
            return failure
        }
        for (index, step) in steps.enumerated() {
            let number = String(format: "%02d", index + 1)
            do {
                let note = try perform(step)
                record("\(number) ok    \(step)" + (note.isEmpty ? "" : "\n         \(note)"))
            } catch {
                record("\(number) FAIL  \(step)\n         \(error)")
                try? screenshot(named: "failure")
                try? tree(named: "failure-tree")
                record("         see failure.png and failure-tree.txt; the remaining steps did not run")
                return "step \(number) failed: \(step): \(error)"
            }
        }
        return nil
    }

    // MARK: Steps

    private func perform(_ step: String) throws -> String {
        let (verb, argument) = split(step)
        switch verb {
        case "tap":
            let element = try hittable(argument)
            let description = describe(element)
            element.tap()
            return "tapped \(description)"
        case "tap-at":
            // A point on the screen rather than an element, such as the status bar, which scrolls
            // the scroll view that has scrollsToTop on back to its top.
            let (xText, yText) = split(argument)
            guard let x = Double(xText), let y = Double(yText) else {
                throw DriverError("tap-at takes x and y in screen points, such as 'tap-at 100 20'")
            }
            springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
            return "tapped the screen at (\(xText), \(yText))"
        case "longpress":
            let element = try hittable(argument)
            let description = describe(element)
            element.press(forDuration: 1.0)
            return "pressed \(description)"
        case "swipe":
            let (direction, target) = split(argument)
            let element = target.isEmpty ? app.windows.firstMatch : try present(target)
            switch direction {
            case "left": element.swipeLeft()
            case "right": element.swipeRight()
            case "up": element.swipeUp()
            case "down": element.swipeDown()
            default: throw DriverError("swipe takes left, right, up or down, not '\(direction)'")
            }
            return ""
        case "type":
            app.typeText(argument)
            return ""
        case "wait", "assert-exists":
            return "found \(describe(try present(argument, timeout: 10)))"
        case "assert-missing":
            let query = try query(argument, in: app)
            let deadline = Date().addingTimeInterval(5)
            while query.firstMatch.exists {
                guard Date() < deadline else {
                    throw DriverError("still on screen: \(describe(query.firstMatch))")
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            return ""
        case "assert-selected", "assert-not-selected":
            let element = try present(argument)
            let expected = verb == "assert-selected"
            guard element.isSelected == expected else { throw DriverError("it is \(describe(element))") }
            return describe(element)
        case "assert-enabled", "assert-disabled":
            let element = try present(argument)
            let expected = verb == "assert-enabled"
            guard element.isEnabled == expected else { throw DriverError("it is \(describe(element))") }
            return describe(element)
        case "assert-count":
            let (count, selector) = split(argument)
            guard let expected = Int(count) else { throw DriverError("assert-count takes a number first") }
            let found = try query(selector, in: app).count
            guard found == expected else { throw DriverError("\(found) elements match, not \(expected)") }
            return ""
        case "find":
            let elements = try query(argument, in: app).allElementsBoundByIndex
            let lines = elements.prefix(60).map(describe)
            return (["\(elements.count) match"] + lines).joined(separator: "\n         ")
        case "screenshot":
            try screenshot(named: argument)
            return "wrote \(argument).png"
        case "tree":
            try tree(named: argument)
            return "wrote \(argument).txt"
        case "sleep":
            guard let seconds = TimeInterval(argument) else { throw DriverError("sleep takes seconds") }
            Thread.sleep(forTimeInterval: seconds)
            return ""
        case "system-tap":
            // A permission prompt belongs to the system, not to the app.
            let button = springboard.buttons[argument].firstMatch
            guard button.waitForExistence(timeout: 10) else {
                throw DriverError("the system shows no button labelled '\(argument)'")
            }
            button.tap()
            return ""
        default:
            throw DriverError(
                "unknown step '\(verb)'; steps: tap tap-at longpress swipe type wait assert-exists assert-missing "
                    + "assert-selected assert-not-selected assert-enabled assert-disabled assert-count find "
                    + "screenshot tree sleep system-tap")
        }
    }

    // MARK: Elements

    private func query(_ text: String, in root: XCUIApplication) throws -> XCUIElementQuery {
        let selector = try Selector(text)
        let query = root.descendants(matching: selector.type)
        return selector.predicate.map { query.matching($0) } ?? query
    }

    /// The first match that can be tapped, waiting for one to appear.
    ///
    /// A paging calendar keeps cells for the months next to the one on screen, so several elements
    /// can carry the same label; only the one on screen is hittable.
    private func hittable(_ text: String, timeout: TimeInterval = 10) throws -> XCUIElement {
        let query = try query(text, in: app)
        let deadline = Date().addingTimeInterval(timeout)
        var count = 0
        repeat {
            let elements = query.allElementsBoundByIndex
            count = elements.count
            if let element = elements.first(where: { $0.isHittable }) { return element }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        throw DriverError(
            count == 0 ? "no element matches '\(text)'" : "\(count) elements match '\(text)' but none is on screen")
    }

    /// The match on screen when there is one, and otherwise the first match.
    private func present(_ text: String, timeout: TimeInterval = 5) throws -> XCUIElement {
        let query = try query(text, in: app)
        guard query.firstMatch.waitForExistence(timeout: timeout) else {
            throw DriverError("no element matches '\(text)'")
        }
        return query.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? query.firstMatch
    }

    private func describe(_ element: XCUIElement) -> String {
        let type = Selector.types.first(where: { $0.value == element.elementType })?.key ?? "element"
        var parts = ["\(type) \"\(element.label)\""]
        if !element.identifier.isEmpty { parts.append("id=\(element.identifier)") }
        if let value = element.value as? String, !value.isEmpty { parts.append("value=\"\(value)\"") }
        parts.append(element.isSelected ? "selected" : "not selected")
        parts.append(element.isEnabled ? "enabled" : "disabled")
        parts.append(element.isHittable ? "on screen" : "off screen")
        return parts.joined(separator: ", ")
    }

    // MARK: Evidence

    private func screenshot(named name: String) throws {
        guard !name.isEmpty else { throw DriverError("screenshot takes a file name without its extension") }
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("\(name).png"))
    }

    private func tree(named name: String) throws {
        guard !name.isEmpty else { throw DriverError("tree takes a file name without its extension") }
        try app.debugDescription.write(to: out.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    }

    /// Appends to the log at once, so a run that dies half way still leaves what it did.
    private func record(_ line: String) {
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }

    private func split(_ text: String) -> (String, String) {
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
    }
}

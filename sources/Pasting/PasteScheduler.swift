import Cocoa

/// Paste speeds and progress historically use UTF-16 offsets. Consume an immutable
/// snapshot without copying the whole paste into a second mutable string.
struct PasteStream {
    private static let open = "\u{1b}[200~"
    private static let close = "\u{1b}[201~"
    private static let newlines = CharacterSet(charactersIn: "\r\n")

    private let source: NSString
    private let bracket: Bool
    private let perLine: Bool
    private let commands: Bool
    private var offset = 0
    private(set) var isBracketOpen = false

    init(_ text: String, bracket: Bool, perLine: Bool, commands: Bool) {
        source = text as NSString
        self.bracket = bracket
        // A shell cannot produce the next prompt while the command's
        // terminator is still inside a bracketed paste.
        self.perLine = bracket && (perLine || commands)
        self.commands = commands
    }

    var remaining: Int { source.length - offset }

    mutating func closeOpenBracket() -> String? {
        guard isBracketOpen else { return nil }
        isBracketOpen = false
        return Self.close
    }

    /// Keep the framing sequences intact, even with a one-unit chunk size.
    /// When pasting commands a CRLF consumes exactly one prompt.
    mutating func next(limit: Int) -> (text: String, waitForPrompt: Bool) {
        var result = ""
        var budget = max(1, limit)
        while remaining > 0 && budget > 0 {
            if bracket && !isBracketOpen {
                result += Self.open
                budget -= Self.open.utf16.count
                isBracketOpen = true
            }
            var count = min(remaining, max(1, budget))
            var terminator = 0
            if perLine || commands {
                let newline = source.rangeOfCharacter(from: Self.newlines,
                                                       range: NSRange(location: offset, length: count))
                if newline.location != NSNotFound {
                    count = newline.location - offset
                    let crlf = source.character(at: newline.location) == 13 &&
                        newline.location + 1 < source.length && source.character(at: newline.location + 1) == 10
                    terminator = crlf ? 2 : 1
                }
            }
            if count > 0 {
                if count < remaining && CFStringIsSurrogateHighCharacter(source.character(at: offset + count - 1)) {
                    count += 1
                }
                result += source.substring(with: NSRange(location: offset, length: count))
                offset += count
                budget -= count
            }
            if remaining == 0 || terminator > 0, let close = closeOpenBracket() {
                result += close
                budget -= close.utf16.count
            }
            if terminator > 0 {
                result += source.substring(with: NSRange(location: offset, length: terminator))
                offset += terminator
                budget -= terminator
                if commands { return (result, remaining > 0) }
            }
        }
        return (result, false)
    }
}

/// One ordered stream of pastes and intercepted key presses per session.
/// Delegate calls can synchronously abort, replace the job or start another
/// paste. Only the transfer that issued a callback may resume after it.
@objc final class PasteScheduler: NSObject {
    private final class Transfer {
        let context: PasteContext
        var stream: PasteStream

        init(event: PasteEvent, text: String) {
            context = PasteContext(pasteEvent: event)
            stream = PasteStream(text, bracket: event.flags.contains(.pasteFlagsBracket),
                                 perLine: event.shouldPasteNewlinesOutsideBrackets,
                                 commands: context.blockAtNewline)
        }
    }

    private enum Item {
        case event(NSEvent)
        case operation(iTermPasteOperation)
    }

    private weak var helper: iTermPasteHelper?
    private let indicator: iTermPasteViewManager
    private var pending = FIFOQueue<Item>()
    private var operation: iTermPasteOperation?
    private var active: Transfer?
    private weak var timer: Timer?
    private var draining = false
    private var preparing = false

    @objc private(set) var generation: UInt = 0
    @objc var pasteContext: PasteContext? { active?.context }
    @objc var isPasting: Bool { preparing || active != nil || operation != nil }

    @objc(initWithHelper:viewManager:)
    init(helper: iTermPasteHelper, viewManager: iTermPasteViewManager) {
        self.helper = helper
        self.indicator = viewManager
    }

    @objc func enqueue(_ event: NSEvent) {
        pending.enqueue(.event(event))
    }

    @objc func enqueueOperation(_ operation: iTermPasteOperation) {
        pending.enqueue(.operation(operation))
        drain()
    }

    @objc func submit(_ event: PasteEvent) {
        if isPasting {
            enqueue(event)
        } else {
            begin(event)
            drain()
        }
    }

    private func drain() {
        guard !draining else { return }
        draining = true
        defer { draining = false }
        while !isPasting, let item = pending.dequeue() {
            switch item {
            case .event(let paste as PasteEvent):
                begin(paste)
            case .event(let event):
                // A key binding can start its own paste before the next key.
                helper?.delegate?.pasteHelperKeyDown(event)
            case .operation(let writer):
                operation = writer
                writer.start { [weak self, weak writer] in
                    guard let self, let writer, self.operation === writer else { return }
                    self.operation = nil
                    self.drain()
                }
            }
        }
    }

    private func begin(_ event: PasteEvent) {
        guard let delegate = helper?.delegate else { return }
        preparing = true
        let epoch = generation
        if event.isUpload || !delegate.pasteHelperShouldBracket() {
            event.flags.remove(.pasteFlagsBracket)
        }
        iTermPasteHelper.sanitize(event, encoding: delegate.pasteHelperEncoding())
        guard epoch == generation else { return }
        guard let text = event.string, !text.isEmpty else {
            preparing = false
            return
        }
        let transfer = Transfer(event: event, text: text)
        active = transfer
        preparing = false
        let context = transfer.context
        if !event.isUpload {
            PasteboardHistory.sharedInstance()?.save(text)
            guard active === transfer else { return }
            let length = transfer.stream.remaining
            let delay = Double(context.delayBetweenCalls) * Double(length) / Double(context.bytesPerCall)
            if context.blockAtNewline || delay + Double(length / 10_000) > 3 {
                indicator.pasteContext = context
                indicator.bufferLength = UInt(length)
                indicator.start(in: delegate.pasteHelperViewForIndicator(),
                                statusBar: delegate.pasteHelperStatusBarViewController())
                guard active === transfer else { return }
            }
        }
        if context.blockAtNewline && delegate.pasteHelperShouldWaitForPrompt() {
            context.isBlocked = true
        } else if event.initialDelay.isFinite && event.initialDelay > 0 {
            schedule(transfer, after: event.initialDelay)
        } else {
            advance(transfer)
        }
    }

    private func advance(_ transfer: Transfer) {
        guard active === transfer else { return }
        let context = transfer.context
        let chunk = transfer.stream.next(limit: Int(context.bytesPerCall))
        // PTYSession inspects the pre-write count to recognize the first chunk.
        helper?.delegate?.pasteHelperWrite(chunk.text)
        guard active === transfer else { return }
        context.bytesWritten += chunk.text.utf16.count
        context.progress?(context.bytesWritten)
        guard active === transfer else { return }
        indicator.remainingLength = Int32(clamping: transfer.stream.remaining)
        guard active === transfer else { return }
        if transfer.stream.remaining == 0 {
            finish()
            return
        }
        context.updateValues()
        if chunk.waitForPrompt {
            context.isBlocked = true
        } else {
            schedule(transfer, after: TimeInterval(context.delayBetweenCalls))
        }
    }

    private func schedule(_ transfer: Transfer, after delay: TimeInterval) {
        guard active === transfer, let helper else { return }
        let next = helper.schedulePasteTimer(interval: delay, target: self,
                                             selector: #selector(fired(_:)), userInfo: nil, repeats: false)
        timer = next
        if transfer.context.isUpload, let next {
            RunLoop.current.add(next, forMode: .common)
        }
    }

    @objc private func fired(_ sender: Timer) {
        guard sender === timer, let transfer = active else { return }
        timer = nil
        advance(transfer)
        drain()
    }

    @objc func unblock() {
        guard let transfer = active, transfer.context.isBlocked else { return }
        transfer.context.isBlocked = false
        advance(transfer)
        drain()
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        active = nil
        indicator.didStop()
    }

    /// User cancellation preserves subsequent keystrokes. Put the receiving
    /// application back in normal input mode before dispatching those keys.
    @objc func cancelCurrentPaste() {
        guard let transfer = active else { return }
        timer?.invalidate()
        timer = nil
        if let close = transfer.stream.closeOpenBracket() {
            helper?.delegate?.pasteHelperWrite(close)
            guard active === transfer else { return }
        }
        finish()
        drain()
    }

    /// A job boundary discards everything, including a delayed submit key.
    /// Sending even a closing marker here could reach the replacement job.
    @objc func abort() {
        generation &+= 1
        let discarded = pending
        pending.removeAll()
        let writer = operation
        operation = nil
        preparing = false
        finish()
        writer?.abort()
        for case .operation(let queued) in discarded {
            queued.abort()
        }
    }
}

//
//  CommandInfoViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/23/23.
//

import Cocoa

@objc(iTermCommandInfoViewControllerDelegate)
protocol CommandInfoViewControllerDelegate: AnyObject {
    @objc func commandInfoSend(_ string: String)
    @objc func commandInfoOpenInCompose(_ string: String)
    @objc func commandInfoSelectOutput(_ mark: VT100ScreenMarkReading)
}

@objc(iTermCommandInfoViewController)
class CommandInfoViewController: NSViewController {
    private(set) var proxyIcon: DraggableImageView!
    private(set) var command: NSTextField!
    private(set) var directory: NSTextField!
    private(set) var returnCode: NSTextField!
    private(set) var runningTime: NSTextField!
    private(set) var output: NSTextField!
    private(set) var sendCommand: NSButton!
    private(set) var copyCommand: NSButton!
    private(set) var sendDirectory: NSButton!
    private(set) var copyDirectory: NSButton!
    private(set) var copyOutput: NSButton!
    private(set) var shareCommand: NSButton!
    private(set) var progressIndicator: NSProgressIndicator!
    private(set) var startedAtStackView: NSStackView!
    private(set) var startedAt: NSTextField!
    private(set) var stackView: NSStackView!
    private(set) var copiedView: CopiedView!

    weak var delegate: CommandInfoViewControllerDelegate?

    private let _command: String
    private let _directory: String?
    private let _remoteHost: VT100RemoteHostReading?
    private let _returnCode: iTermPromise<NSNumber>
    private let _runningTime: TimeInterval?
    private let _size: Int
    private let _lines: Int
    private let _outputPromise: iTermRenegablePromise<NSString>
    private let _outputProgress: Progress
    private let _startDate: Date?
    private weak var enclosingPopover: NSPopover?
    private var timer: Timer?
    private var runtimeConstraint: NSLayoutConstraint?
    private var _mark: VT100ScreenMarkReading

    @objc(presentMark:date:directory:remoteHost:outputSize:outputLines:outputPromise:outputProgress:inView:at:delegate:)
    static func present(mark: VT100ScreenMarkReading,
                        date: Date?,
                        directory: String?,
                        remoteHost: VT100RemoteHostReading?,
                        outputSize: Int,
                        outputLines: Int,
                        outputPromise: iTermRenegablePromise<NSString>,
                        outputProgress: Progress,
                        inView view: NSView,
                        at p: NSPoint,
                        delegate: CommandInfoViewControllerDelegate?) {
        let mark = mark
        let runningTime: TimeInterval?
        let codePromise: iTermPromise<NSNumber>
        if let endDate = mark.endDate, let startDate = mark.startDate {
            runningTime = endDate.timeIntervalSince(startDate)
            codePromise = iTermPromise(value: NSNumber(value: Int(mark.code)))
        } else if let startDate = mark.startDate {
            runningTime = -startDate.timeIntervalSinceNow
            codePromise = mark.returnCodePromise;
        } else {
            runningTime = nil
            codePromise = mark.returnCodePromise
        }

        // The popover renders `command` in an NSTextField (single line) and
        // the "Send" button echoes it back unmodified, so the displayed
        // string is also the one that gets re-run. Use the first-line
        // preview here until the popover learns to render multi-line input
        // (NSTextView). Re-run Command, Copy Command, and Share use
        // fullCommand directly.
        let viewController = CommandInfoViewController(
            mark: mark,
            command: mark.firstLineOfCommand ?? "",
            directory: directory,
            remoteHost: remoteHost,
            returnCode: codePromise,
            runningTime: runningTime,
            size: outputSize,
            lines: outputLines,
            outputPromise: outputPromise,
            outputProgress: outputProgress,
            startDate: date)
        viewController.delegate = delegate
        viewController.loadViewIfNeeded()
        viewController.sizeToFit()
        let popover = NSPopover()
        viewController.enclosingPopover = popover
        popover.contentViewController = viewController
        popover.behavior = .transient
        popover.show(relativeTo: NSRect(origin: p, size: NSSize(width: 1.0, height: 1.0)),
                     of: view,
                     preferredEdge: .minY)
    }

    init(mark: VT100ScreenMarkReading,
         command: String,
         directory: String?,
         remoteHost: VT100RemoteHostReading?,
         returnCode: iTermPromise<NSNumber>,
         runningTime: TimeInterval?,
         size: Int,
         lines: Int,
         outputPromise: iTermRenegablePromise<NSString>,
         outputProgress: Progress,
         startDate: Date?) {
        _mark = mark
        _command = command
        _directory = directory
        _remoteHost = remoteHost
        _returnCode = returnCode
        _runningTime = runningTime
        _size = size
        _lines = lines
        _outputPromise = outputPromise
        _outputProgress = outputProgress
        _startDate = startDate

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        _outputPromise.renege()
        timer?.invalidate()
    }

    private func timerDidFire() {
        updateRunningTime()
        if _returnCode.hasValue {
            timer?.invalidate()
            timer = nil
            return
        }
        if let runtimeConstraint {
            runtimeConstraint.constant = max(runtimeConstraint.constant,
                                             runningTime.intrinsicContentSize.width)
        } else {
            runtimeConstraint = NSLayoutConstraint(item: runningTime!,
                                                   attribute: .width,
                                                   relatedBy: .greaterThanOrEqual,
                                                   toItem: nil,
                                                   attribute: .notAnAttribute,
                                                   multiplier: 1,
                                                   constant: runningTime.intrinsicContentSize.width)
            runningTime.addConstraint(runtimeConstraint!)
        }
    }

    private func commandDidFinish(returnCode code: Int) {
        returnCode.stringValue = String(code)
        if code != 0 {
            returnCode.textColor = .red
            returnCode.stringValue += " 🛑"
        } else {
            returnCode.stringValue += " ✅"
        }
    }

    private func updateRunningTime() {
        guard let _startDate else {
            return
        }
        if let endDate = _mark.endDate, let startDate = _mark.startDate {
            runningTime.stringValue = endDate.timeIntervalSince(startDate).formattedHMS
        } else {
            runningTime.stringValue = (-_startDate.timeIntervalSinceNow).formattedHMS
        }
    }

    private func makeTitleLabel(_ title: String, font: NSFont) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.font = font
        label.lineBreakMode = .byClipping
        label.focusRingType = .none
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeMonoValueLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.alignment = .left
        label.font = NSFont(name: "SFMono-Regular", size: 13) ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        label.focusRingType = .none
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 800).isActive = true
        return label
    }

    private func makeValueLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.alignment = .left
        label.lineBreakMode = .byClipping
        label.focusRingType = .none
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
        label.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeIconButton(symbol: SFSymbol,
                                toolTip: String,
                                action: Selector,
                                verticalHugging: Float = 1000) -> NSButton {
        let image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: toolTip) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.setButtonType(.momentaryPushIn)
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyUpOrDown
        button.focusRingType = .none
        button.toolTip = toolTip
        button.setContentHuggingPriority(NSLayoutConstraint.Priority(500), for: .horizontal)
        button.setContentHuggingPriority(NSLayoutConstraint.Priority(verticalHugging), for: .vertical)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func makeSpacerView() -> NSView {
        let spacer = NSView(frame: .zero)
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spacer.translatesAutoresizingMaskIntoConstraints = false
        return spacer
    }

    override func loadView() {
        let rootView = CommandInfoView(frame: NSRect(x: 0, y: 0, width: 420, height: 143))
        rootView.autoresizingMask = [.maxXMargin, .minYMargin]

        let semiboldFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let boldFont = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)

        let verticalStack = NSStackView(frame: .zero)
        verticalStack.orientation = .vertical
        verticalStack.alignment = .centerX
        verticalStack.distribution = .fill
        verticalStack.detachesHiddenViews = true
        verticalStack.setHuggingPriority(NSLayoutConstraint.Priority(250), for: .horizontal)
        verticalStack.setHuggingPriority(NSLayoutConstraint.Priority(250), for: .vertical)
        verticalStack.setContentHuggingPriority(NSLayoutConstraint.Priority(1000), for: .vertical)
        verticalStack.translatesAutoresizingMaskIntoConstraints = false
        stackView = verticalStack

        // Row 1: Command
        let commandTitle = makeTitleLabel("Command:", font: semiboldFont)
        let commandField = makeMonoValueLabel()
        command = commandField
        let commandMiddleSpacer = makeSpacerView()
        let sendCmdButton = makeIconButton(symbol: .paperplaneFill,
                                           toolTip: "Write command to terminal",
                                           action: #selector(sendCommand(_:)))
        sendCommand = sendCmdButton
        let copyCmdButton = makeIconButton(symbol: .rectanglePortraitOnRectanglePortrait,
                                           toolTip: "Copy command to clipboard",
                                           action: #selector(copyCommand(_:)))
        copyCommand = copyCmdButton
        let editCmdButton = makeIconButton(symbol: .squareAndPencil,
                                           toolTip: "Open command in Composer",
                                           action: #selector(openInComposer(_:)))
        let shareCmdButton = makeIconButton(symbol: .squareAndArrowUp,
                                            toolTip: "Share command…",
                                            action: #selector(shareCommand(_:)))
        shareCommand = shareCmdButton
        let commandTrailingSpacer = makeSpacerView()

        let commandRow = NSStackView(views: [
            commandTitle, commandField, commandMiddleSpacer,
            sendCmdButton, copyCmdButton, editCmdButton, shareCmdButton,
            commandTrailingSpacer
        ])
        commandRow.orientation = .horizontal
        commandRow.alignment = .top
        commandRow.distribution = .fillProportionally
        commandRow.detachesHiddenViews = true
        commandRow.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        commandRow.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(250), for: .vertical)
        commandRow.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            commandField.firstBaselineAnchor.constraint(equalTo: commandTitle.firstBaselineAnchor),
            copyCmdButton.centerYAnchor.constraint(equalTo: commandField.centerYAnchor),
            sendCmdButton.centerYAnchor.constraint(equalTo: commandField.centerYAnchor),
            shareCmdButton.centerYAnchor.constraint(equalTo: commandTitle.centerYAnchor),
            editCmdButton.centerYAnchor.constraint(equalTo: commandTitle.centerYAnchor)
        ])

        // Row 2: Directory
        let directoryTitle = makeTitleLabel("Directory:", font: semiboldFont)
        let directoryField = makeMonoValueLabel()
        directory = directoryField
        let directoryMiddleSpacer = makeSpacerView()
        let folderIcon = DraggableImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        folderIcon.image = NSImage(systemSymbolName: SFSymbol.placeholdertextFill.rawValue,
                                   accessibilityDescription: "Draggable Folder")
        folderIcon.imageAlignment = .alignLeft
        folderIcon.imageScaling = .scaleProportionallyDown
        folderIcon.refusesFirstResponder = true
        folderIcon.focusRingType = .none
        folderIcon.toolTip = "Draggable Folder"
        folderIcon.setContentHuggingPriority(NSLayoutConstraint.Priority(501), for: .horizontal)
        folderIcon.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .vertical)
        folderIcon.translatesAutoresizingMaskIntoConstraints = false
        proxyIcon = folderIcon

        let sendDirButton = makeIconButton(symbol: .paperplaneFill,
                                           toolTip: "Write directory to terminal",
                                           action: #selector(sendDirectory(_:)),
                                           verticalHugging: 900)
        sendDirectory = sendDirButton
        let copyDirButton = makeIconButton(symbol: .rectanglePortraitOnRectanglePortrait,
                                           toolTip: "Copy directory",
                                           action: #selector(copyDirectory(_:)))
        copyDirectory = copyDirButton
        let directoryTrailingSpacer = makeSpacerView()

        let directoryRow = NSStackView(views: [
            directoryTitle, directoryField, directoryMiddleSpacer,
            folderIcon, sendDirButton, copyDirButton, directoryTrailingSpacer
        ])
        directoryRow.orientation = .horizontal
        directoryRow.alignment = .top
        directoryRow.distribution = .fill
        directoryRow.detachesHiddenViews = true
        directoryRow.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        directoryRow.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(250), for: .vertical)
        directoryRow.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            folderIcon.widthAnchor.constraint(equalToConstant: 16),
            folderIcon.heightAnchor.constraint(equalToConstant: 16),
            sendDirButton.heightAnchor.constraint(equalToConstant: 16),
            copyDirButton.heightAnchor.constraint(equalToConstant: 16),
            folderIcon.centerYAnchor.constraint(equalTo: directoryField.centerYAnchor),
            directoryField.firstBaselineAnchor.constraint(equalTo: directoryTitle.firstBaselineAnchor),
            sendDirButton.centerYAnchor.constraint(equalTo: directoryField.centerYAnchor),
            copyDirButton.centerYAnchor.constraint(equalTo: directoryField.centerYAnchor)
        ])

        // Row 3: Output
        let outputTitle = makeTitleLabel("Output:", font: semiboldFont)
        let outputField = makeValueLabel()
        output = outputField
        let outputMiddleSpacer = makeSpacerView()
        let selectOutButton = makeIconButton(symbol: .textRedaction,
                                             toolTip: "Select command’s output",
                                             action: #selector(selectOutput(_:)))
        let copyOutButton = makeIconButton(symbol: .rectanglePortraitOnRectanglePortrait,
                                           toolTip: "Copy command’s output",
                                           action: #selector(copyOutput(_:)))
        copyOutput = copyOutButton
        let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.maxValue = 1.0
        indicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator = indicator
        let outputTrailingSpacer = makeSpacerView()

        let outputRow = NSStackView(views: [
            outputTitle, outputField, outputMiddleSpacer,
            selectOutButton, copyOutButton, indicator, outputTrailingSpacer
        ])
        outputRow.orientation = .horizontal
        outputRow.alignment = .top
        outputRow.distribution = .fill
        outputRow.detachesHiddenViews = true
        outputRow.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(250), for: .vertical)
        outputRow.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            outputField.firstBaselineAnchor.constraint(equalTo: outputTitle.firstBaselineAnchor),
            selectOutButton.centerYAnchor.constraint(equalTo: outputTitle.centerYAnchor),
            copyOutButton.centerYAnchor.constraint(equalTo: outputField.centerYAnchor)
        ])

        // Row 4: Return Code and Running Time
        let returnCodeTitle = makeTitleLabel("Return Code:", font: boldFont)
        let returnCodeField = makeValueLabel()
        returnCode = returnCodeField
        let returnCodeStack = NSStackView(views: [returnCodeTitle, returnCodeField])
        returnCodeStack.orientation = .horizontal
        returnCodeStack.alignment = .top
        returnCodeStack.distribution = .fill
        returnCodeStack.detachesHiddenViews = true
        returnCodeStack.translatesAutoresizingMaskIntoConstraints = false

        let midSpacer = NSView(frame: NSRect(x: 0, y: 0, width: 12, height: 1))
        midSpacer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            midSpacer.widthAnchor.constraint(equalToConstant: 12),
            midSpacer.heightAnchor.constraint(equalToConstant: 1)
        ])

        let runningTimeTitle = makeTitleLabel("Running Time:", font: boldFont)
        let runningTimeField = makeValueLabel()
        runningTime = runningTimeField
        let runningTimeStack = NSStackView(views: [runningTimeTitle, runningTimeField])
        runningTimeStack.orientation = .horizontal
        runningTimeStack.alignment = .top
        runningTimeStack.distribution = .fill
        runningTimeStack.detachesHiddenViews = true
        runningTimeStack.translatesAutoresizingMaskIntoConstraints = false

        let statusRow = NSStackView(views: [returnCodeStack, midSpacer, runningTimeStack])
        statusRow.orientation = .horizontal
        statusRow.alignment = .top
        statusRow.distribution = .fill
        statusRow.detachesHiddenViews = true
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        // Row 5: Started At
        let startedAtField = NSTextField(labelWithString: "")
        startedAtField.lineBreakMode = .byClipping
        startedAtField.focusRingType = .none
        startedAtField.setContentHuggingPriority(NSLayoutConstraint.Priority(251), for: .horizontal)
        startedAtField.setContentHuggingPriority(NSLayoutConstraint.Priority(750), for: .vertical)
        startedAtField.translatesAutoresizingMaskIntoConstraints = false
        startedAt = startedAtField

        let innerStartedAtStack = NSStackView(views: [startedAtField])
        innerStartedAtStack.orientation = .horizontal
        innerStartedAtStack.alignment = .top
        innerStartedAtStack.distribution = .fill
        innerStartedAtStack.detachesHiddenViews = true
        innerStartedAtStack.translatesAutoresizingMaskIntoConstraints = false
        startedAtStackView = innerStartedAtStack

        let outerStartedAtStack = NSStackView(views: [innerStartedAtStack])
        outerStartedAtStack.orientation = .horizontal
        outerStartedAtStack.alignment = .top
        outerStartedAtStack.distribution = .fill
        outerStartedAtStack.detachesHiddenViews = true
        outerStartedAtStack.translatesAutoresizingMaskIntoConstraints = false

        verticalStack.addArrangedSubview(commandRow)
        verticalStack.addArrangedSubview(directoryRow)
        verticalStack.addArrangedSubview(outputRow)
        verticalStack.addArrangedSubview(statusRow)
        verticalStack.addArrangedSubview(outerStartedAtStack)

        rootView.addSubview(verticalStack)

        let toastView = CopiedView(frame: NSRect(x: 0, y: 4, width: 56, height: 24))
        toastView.autoresizingMask = [.maxXMargin, .minYMargin]
        toastView.isHidden = true
        rootView.addSubview(toastView)
        copiedView = toastView

        NSLayoutConstraint.activate([
            verticalStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            verticalStack.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 20),
            rootView.bottomAnchor.constraint(equalTo: verticalStack.bottomAnchor, constant: 20),
            rootView.trailingAnchor.constraint(equalTo: verticalStack.trailingAnchor, constant: 20),

            commandRow.leadingAnchor.constraint(equalTo: verticalStack.leadingAnchor, constant: 10),
            verticalStack.trailingAnchor.constraint(equalTo: commandRow.trailingAnchor, constant: 10),
            directoryRow.leadingAnchor.constraint(equalTo: verticalStack.leadingAnchor, constant: 10),
            verticalStack.trailingAnchor.constraint(equalTo: directoryRow.trailingAnchor, constant: 10),
            outputRow.leadingAnchor.constraint(equalTo: verticalStack.leadingAnchor, constant: 10),
            verticalStack.trailingAnchor.constraint(equalTo: outputRow.trailingAnchor, constant: 10),

            directoryTitle.trailingAnchor.constraint(equalTo: commandTitle.trailingAnchor),
            outputTitle.trailingAnchor.constraint(equalTo: directoryTitle.trailingAnchor),
            directoryMiddleSpacer.trailingAnchor.constraint(equalTo: commandMiddleSpacer.trailingAnchor),
            outputMiddleSpacer.trailingAnchor.constraint(equalTo: directoryMiddleSpacer.trailingAnchor)
        ])

        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        proxyIcon.url = _directory.map { URL(fileURLWithPath: $0) }
        command.stringValue = _command
        directory.stringValue = _directory ?? ""
        sendDirectory.isEnabled = (_directory != nil)
        copyDirectory.isEnabled = (_directory != nil)
        if let codeNumber = _returnCode.maybeValue {
            commandDidFinish(returnCode: codeNumber.intValue)
        } else {
            returnCode.stringValue = "Still Running"
            if _startDate != nil {
                timer = Timer.scheduledTimer(withTimeInterval: 0.017, repeats: true) { [weak self] timer in
                    self?.timerDidFire()
                }
            }
            _returnCode.then { [weak self] number in
                self?.commandDidFinish(returnCode: number.intValue)
            }
        }
        if let _runningTime {
            runningTime.stringValue = String(_runningTime.formattedHMS)
        } else {
            runningTime.stringValue = "Unknown"
        }
        let numberFormatter = NumberFormatter()
        numberFormatter.numberStyle = .decimal
        let formattedLines = numberFormatter.string(from: NSNumber(value: _lines)) ?? "\(_lines)"
        output.stringValue = NSString.stringWithHumanReadableSize(UInt64(_size)) as String + " (\(formattedLines) line\(_lines != 1 ? "s" : ""))"
        copyOutput.isEnabled = false
        progressIndicator.isHidden = false
        _outputProgress.addObserver(owner: self, queue: .main) { [weak self] progress in
            self?.updateOutputProgress(progress)
        }
        _outputPromise.then { [weak self] _ in
            DispatchQueue.main.async {
                self?.outputDidBecomeAvailable()
            }
        }
        if let _startDate {
            startedAt.stringValue = "Started at " + formattedDate(_startDate)
        } else {
            if let row = startedAtStackView.superview {
                row.isHidden = true
                if stackView.arrangedSubviews.contains(row) {
                    stackView.removeArrangedSubview(row)
                }
                row.removeFromSuperview()
            }
            startedAtStackView.isHidden = true
            startedAtStackView.removeFromSuperview()
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "h:mm:ss 'on' MMM d, yyyy"
        return dateFormatter.string(from: date)
    }

    private func updateOutputProgress(_ progress: Double) {
        progressIndicator.doubleValue = progress
        if progress >= 1.0 {
            progressIndicator.isHidden = true
        }
    }

    private func outputDidBecomeAvailable() {
        _outputProgress.removeObservers(for: self)
        copyOutput.isEnabled = true
        progressIndicator.isHidden = true
    }

    func sizeToFit() {
        _ = self.view
        var rect = view.frame
        rect.size = view.fittingSize
        view.frame = rect
    }

    private var largestWidth: CGFloat {
        let controls: [NSTextField] = [command, directory, returnCode, runningTime]
        let xs = controls.map {
            $0.bounds.size.width
        }
        return xs.max()!
    }

    @IBAction func selectOutput(_ sender: Any) {
        delegate?.commandInfoSelectOutput(_mark)
    }

    @IBAction func sendCommand(_ sender: Any) {
        send(_command)
    }

    @IBAction func copyCommand(_ sender: Any) {
        copyString(command.stringValue)
        if let view = sender as? NSView {
            showCopiedToast(view)
        }
    }

    @objc
    static func popShareMenu(command: String,
                             directory: String?,
                             remoteHost: VT100RemoteHostReading?,
                             event: NSEvent,
                             view: NSView) {
        let menu = SimpleContextMenu()
        menu.addItem(title: "Add Command as Snippet") {
            let snippet = iTermSnippet(title: command, value: command, guid: UUID().uuidString, tags: [], escaping: .none, version: iTermSnippet.currentVersion())
            iTermSnippetsModel.sharedInstance().addSnippet(snippet)
            if let window = view.window {
                ToastWindowController.showToast(withMessage: "Snippet Added",
                                                duration: 1,
                                                screenCoordinate: window.convertPoint(toScreen: event.locationInWindow), pointSize: 12.0)
            }
        }

        var components = URLComponents()
        components.scheme = "iterm2"
        components.path = "/command"
        var queryItems = [URLQueryItem(name: "c", value: command)]
        if let directory {
            queryItems.append(URLQueryItem(name: "d", value: directory))
        }
        if let remoteHost, let hostname = remoteHost.hostname, !remoteHost.isLocalhost {
            components.host = hostname
            if let username = remoteHost.username {
                components.user = username
            }
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            return
        }

        menu.addItem(title: "Copy Command URL to Clipboard") {
            Self.copyURL(url)
        }
        menu.addItem(title: "Open Share Sheet…") {
            let viewRect = NSRect(origin: event.locationInWindow, size: .zero)
            let picker = NSSharingServicePicker(items: [url])
            picker.show(relativeTo: viewRect, of: view, preferredEdge: .minY)
        }
        menu.show(in: view, for: event)
    }

    private static func copyURL(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        _ = pasteboard.writeObjects([url as NSURL, url.absoluteString as NSString])
    }

    @IBAction func shareCommand(_ sender: Any) {
        Self.popShareMenu(command: _command,
                          directory: _directory,
                          remoteHost: _remoteHost,
                          event: NSApp.currentEvent!,
                          view: view)
    }

    @IBAction func sendDirectory(_ sender: Any) {
        if let _directory {
            send(_directory)
        }
    }

    @IBAction func copyDirectory(_ sender: Any) {
        copyString(directory.stringValue)
        if let view = sender as? NSView {
            showCopiedToast(view)
        }
    }

    @IBAction func copyOutput(_ sender: Any) {
        _outputPromise.wait().whenFirst { string in
            self.copyString(string as String)
            if let view = sender as? NSView {
                showCopiedToast(view)
            }
        }
    }

    private func showCopiedToast(_ view: NSView) {
        var frame = copiedView.frame
        let viewFrame = copiedView.superview!.convert(view.bounds, from: view)
        frame.origin.x = NSMidX(viewFrame) - frame.width / 2.0
        frame.origin.y = NSMinY(viewFrame) - frame.height - 2.0
        copiedView.frame = frame
        copiedView.alphaValue = 0.8
        copiedView.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSView.animate(withDuration: 0.25) {
                self.copiedView.animator().alphaValue = 0.0
            } completion: { _ in
                self.copiedView.alphaValue = 1.0
                self.copiedView.isHidden = true
            }
        }
    }

    @IBAction func openInComposer(_ sender: Any) {
        var lines = [String]()
        if let _directory {
            lines.append("cd " + (_directory as NSString).withEscapedShellCharacters(includingNewlines: true))
        }
        lines.append(_command)
        delegate?.commandInfoOpenInCompose(lines.joined(separator: "\n"))
        enclosingPopover?.close()
    }

    private func copyString(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    private func send(_ string: String) {
        delegate?.commandInfoSend(string)
    }
}

extension TimeInterval {
    var formattedHMS: String {
        let intfloor = Int(floor(self))
        let hours = Int(floor(self / 3600))
        let minutes = (intfloor % 3600) / 60
        let seconds = intfloor % 60
        let millis = Int(floor((self - floor(self)) * 1000))
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%d:%02d.%03d", minutes, seconds, millis)
        }
    }
}

@objc(iTermDraggableImageView)
class DraggableImageView: NSImageView {
    @objc var url: URL? {
        didSet {
            if let url {
                let workspace = NSWorkspace.shared
                image = workspace.icon(forFile: url.path)
            } else {
                image = nil
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        registerForDraggedTypes([.fileURL])
    }

    private enum DragState {
        case ground
        case pending(NSPoint)
        case dragging
    }
    private var draggingState = DragState.ground

    override func mouseDown(with event: NSEvent) {
        draggingState = .ground
        guard url != nil else {
            return
        }

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setDataProvider(self, forTypes: [NSPasteboard.PasteboardType.fileURL])

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: image)

        let draggingSession = beginDraggingSession(with: [draggingItem],
                                                   event: event,
                                                   source: self)
        draggingSession.draggingFormation = .none
    }


    override func mouseUp(with event: NSEvent) {
        draggingState = .ground
        if event.clickCount == 1, let url {
            NSWorkspace.shared.open(url)
        }
    }

    private func haveDraggedFarEnough(_ event: NSEvent) -> Bool {
        switch draggingState {
        case .ground, .dragging:
            return false
        case .pending(let draggingStart):
            let windowPoint = event.locationInWindow
            let point = convert(windowPoint, from: nil)
            let distance = draggingStart.distance(to: point)
            return distance > 2
        }
    }

    override func mouseDragged(with event: NSEvent) {
        switch draggingState {
        case .ground:
            if url != nil {
                draggingState = .pending(event.locationInWindow)
            }
            return
        case .pending:
            if haveDraggedFarEnough(event) {
                startDrag(event)
            } else {
                return
            }
        case .dragging:
            return
        }
    }

    private func startDrag(_ event: NSEvent) {
        guard url != nil else {
            draggingState = .ground
            return
        }
        draggingState = .dragging

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setDataProvider(self, forTypes: [NSPasteboard.PasteboardType.fileURL])

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: image)

        let draggingSession = beginDraggingSession(with: [draggingItem],
                                                   event: event,
                                                   source: self)
        draggingSession.draggingFormation = .none
    }
}

extension DraggableImageView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .link
    }
}

extension DraggableImageView: NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?,
                    item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        if type == NSPasteboard.PasteboardType.fileURL, let url {
            pasteboard?.setData(url.dataRepresentation, forType: .fileURL)
        }
    }
}

@objc
class CommandInfoView: NSView {
}

@objc
class CopiedView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayer()

        let label = NSTextField(labelWithString: "Copied")
        label.frame = NSRect(x: 4, y: 4, width: 48, height: 16)
        label.autoresizingMask = [.maxXMargin, .minYMargin]
        label.lineBreakMode = .byClipping
        label.focusRingType = .none
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayer()
    }

    private func configureLayer() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.textColor.cgColor
        layer?.borderWidth = 1.0
        layer?.cornerRadius = 4.0
    }
}

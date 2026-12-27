//
//  MainViewController.swift
//  BetterFontPicker
//
//  Created by George Nachman on 4/7/19.
//  Copyright © 2019 George Nachman. All rights reserved.
//

import AppKit

enum FontPickerResources {
    static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        // The standalone Xcode demo still builds this source as a framework.
        return Bundle(for: MainViewController.self)
        #endif
    }()
}

fileprivate var tokenCache: NSCache<NSString, NSArray> = {
    let value = NSCache<NSString, NSArray>()
    value.countLimit = 2000
    return value
}()

extension String {
    var normalizedTokens: [String] {
        if let cached = tokenCache.object(forKey: self as NSString) {
            return cached as! [String]
        }
        var words: [String] = []
        enumerateSubstrings(in: startIndex..<endIndex,
                            options: .byWords) { (substring, substringRange, enclosingRange, stop) in
                                if let substring = substring {
                                    words.append(substring.localizedLowercase)
                                }
        }
        tokenCache.setObject(words as NSArray, forKey: self as NSString)
        return words
    }

    func matchesTableViewSearchQueryTokens(_ queryTokens: [String]) -> Bool {
        if queryTokens.count == 0 {
            return true
        }
        let docTokens = self.normalizedTokens
        if docTokens.count == 0 {
            return true
        }
        if queryTokens.count == 0 {
            return true
        }
        for q in queryTokens {
            var ok = false
            for d in docTokens {
                if d.hasPrefix(q) {
                    ok = true
                    break
                }
            }
            if !ok {
                return false
            }
        }
        return true
    }
}

@objc(BFPMainViewControllerDelegate)
public protocol MainViewControllerDelegate {
    func mainViewController(_ mainViewController: MainViewController,
                            didSelectFontWithName name: String)
}

@objc(BFPMainViewController)
public class MainViewController: NSViewController, NSSearchFieldDelegate, TableViewControllerDelegate {
    @IBOutlet public weak var tableView: FontListTableView!
    @IBOutlet public weak var searchField: NSSearchField!
    var desiredWidth: CGFloat {
        tableViewController?.desiredWidth ?? 0.0
    }
    @objc(delegate) @IBOutlet public weak var delegate: MainViewControllerDelegate?
    @objc public var systemFontDataSources: [FontListDataSource] = [SystemFontsDataSource()] {
        didSet {
            tableViewController?.invalidateDataSources()
        }
    }
    private var internalFamilyName: String?
    public var fontFamilyName: String? {
        get {
            return internalFamilyName
        }
        set {
            internalFamilyName = newValue
            tableViewController?.select(name: newValue)
        }
    }
    public var insets: NSEdgeInsets {
        let frame = view.convert(searchField.bounds, from: searchField)
        return NSEdgeInsets(top: NSMaxY(view.bounds) - NSMaxY(frame),
                            left: NSMinX(frame),
                            bottom: 0,
                            right: NSMaxX(view.bounds) - NSMaxX(frame))
    }

    public var tableViewController: TableViewController?

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    public override func loadView() {
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 497, height: 272))
        rootView.autoresizingMask = [.width, .height]

        let searchField = NSSearchField(frame: NSRect(x: 7, y: 242, width: 483, height: 22))
        searchField.wantsLayer = true
        searchField.bezelStyle = .roundedBezel
        searchField.usesSingleLineMode = true
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.delegate = self
        searchField.autoresizingMask = [.width, .minYMargin]
        rootView.addSubview(searchField)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 497, height: 236))
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.usesPredominantAxisScrolling = false
        scrollView.horizontalLineScroll = 19
        scrollView.horizontalPageScroll = 10
        scrollView.verticalLineScroll = 19
        scrollView.verticalPageScroll = 10
        scrollView.autoresizingMask = [.width, .height]

        let tableView = FontListTableView(frame: NSRect(x: 0, y: 0, width: 495, height: 234))
        tableView.headerView = nil
        tableView.allowsExpansionToolTips = true
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = false
        tableView.allowsMultipleSelection = false
        tableView.allowsTypeSelect = false
        tableView.rowSizeStyle = .default
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .controlBackgroundColor
        tableView.gridColor = .gridColor
        tableView.autoresizingMask = [.width, .height]

        let checkmarkColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("checkmark"))
        checkmarkColumn.width = 21
        checkmarkColumn.minWidth = 21
        checkmarkColumn.maxWidth = 21
        tableView.addTableColumn(checkmarkColumn)

        let fontNameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("fontname"))
        fontNameColumn.width = 302
        fontNameColumn.minWidth = 40
        fontNameColumn.maxWidth = 1000
        tableView.addTableColumn(fontNameColumn)

        let starColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("star"))
        starColumn.width = 21
        starColumn.minWidth = 21
        starColumn.maxWidth = 21
        tableView.addTableColumn(starColumn)

        scrollView.documentView = tableView
        rootView.addSubview(scrollView)

        self.searchField = searchField
        self.tableView = tableView
        self.view = rootView
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        if tableViewController == nil, let tableView = tableView {
            tableViewController = TableViewController(tableView: tableView, delegate: self)
            if let name = fontFamilyName {
                tableViewController?.select(name: name)
            }
        }
    }

    public override func awakeFromNib() {
        super.awakeFromNib()
        if tableViewController == nil, let tableView = tableView {
            tableViewController = TableViewController(tableView: tableView, delegate: self)
            if let name = fontFamilyName {
                tableViewController?.select(name: name)
            }
        }
    }

    @objc(controlTextDidChange:)
    public func controlTextDidChange(_ obj: Notification) {
        tableViewController?.filter = searchField.stringValue
    }

    public override func viewWillAppear() {
        view.window?.makeFirstResponder(searchField)
    }
    // Mark:- TableViewControllerDelegate

    func tableViewController(_ tableViewController: TableViewController,
                             didSelectFontWithName name: String) {
        internalFamilyName = name
        delegate?.mainViewController(self, didSelectFontWithName: name)
        view.window?.orderOut(nil)
    }

    func tableViewControllerDataSources(_ tableViewController: TableViewController) -> [FontListDataSource] {
        return systemFontDataSources
    }
}

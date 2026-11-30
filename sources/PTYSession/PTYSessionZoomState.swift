//
//  PTYSessionZoomState.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/7/21.
//

import Foundation

@objc class PTYSessionZoomState: NSObject {
    @objc var firstVisibleAbsoluteLineNumber: Int64
    @objc var searchQuery: String?

    @objc(initWithFirstVisibleAbsoluteLineNumber:searchQuery:)
    init(firstVisibleAbsoluteLineNumber: Int64,
         searchQuery: String?) {
        self.firstVisibleAbsoluteLineNumber = firstVisibleAbsoluteLineNumber
        self.searchQuery = searchQuery
    }
}

extension PTYSession {
    @objc var stateToSaveForZoom: PTYSessionZoomState? {
        guard filter == nil else { return nil }
        let query = view?.findDriver?.findString
        return PTYSessionZoomState(firstVisibleAbsoluteLineNumber: textview?.firstVisibleAbsoluteLineNumber ?? 0,
                                   searchQuery: query?.isEmpty == false ? query : nil)
    }

    @objc(restoreStateForZoom:)
    func restoreState(forZoom state: PTYSessionZoomState?) {
        guard let state else { return }
        textview?.scroll(toAbsoluteOffset: state.firstVisibleAbsoluteLineNumber, height: screen.height())
        if let query = state.searchQuery, !query.isEmpty {
            view?.findDriver?.setFindStringUnconditionally(query)
        }
    }
}

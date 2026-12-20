//
//  ContentSubscriber.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/1/21.
//

import Foundation

/// The screen passes borrowed cells and metadata. Keep both alive across
/// main-queue delivery and any subsequent filter refinement queue.
final class ContentDelivery {
    let array: ScreenCharArray
    let metadata: iTermImmutableMetadata
    let lineBufferGeneration: Int64

    init(_ array: ScreenCharArray, metadata: iTermImmutableMetadata, lineBufferGeneration: Int64) {
        array.makeSafe()
        self.array = array
        iTermImmutableMetadataRetain(metadata)
        self.metadata = metadata
        self.lineBufferGeneration = lineBufferGeneration
    }

    deinit {
        iTermImmutableMetadataRelease(metadata)
    }
}

protocol ContentSubscriber: AnyObject {
    func deliver(_ delivery: ContentDelivery)
    func updateMetadata(absLineRange: NSRange, cumulativeOverflow: Int64)
}

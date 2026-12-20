import Foundation

/// Screen side effects cannot join the mutation queue. Deliver on a later
/// main-queue turn, yielding between batches when a filter falls behind.
@objc final class PTYSessionContentPublisher: NSObject {
    private weak var session: PTYSession?
    private var subscribers: [ContentSubscriber] = []
    private var pending = FIFOQueue<ContentDelivery>()
    private var scheduled = false
    private static let newline = ScreenCharArray.emptyLine(ofLength: 0)

    init(session: PTYSession) {
        self.session = session
    }

    @objc var hasSubscribers: Bool { !subscribers.isEmpty }

    func subscribe(_ subscriber: ContentSubscriber) {
        guard !subscribers.contains(where: { $0 === subscriber }) else { return }
        subscribers.append(subscriber)
        if subscribers.count == 1 {
            session?.sync()
        }
    }

    func unsubscribe(_ subscriber: ContentSubscriber) {
        guard let index = subscribers.firstIndex(where: { $0 === subscriber }) else { return }
        subscribers.remove(at: index)
        if subscribers.isEmpty {
            // A replacement filter starts from its own fresh screen snapshot.
            pending.removeAll()
            session?.sync()
        }
    }

    @objc(publishNewlineWithLineBufferGeneration:)
    func publishNewline(lineBufferGeneration: Int64) {
        guard hasSubscribers else { return }
        publish(Self.newline, metadata: iTermImmutableMetadataDefault(), lineBufferGeneration: lineBufferGeneration)
    }

    @objc(publishScreenCharArray:metadata:lineBufferGeneration:)
    func publish(_ array: ScreenCharArray, metadata: iTermImmutableMetadata, lineBufferGeneration: Int64) {
        guard hasSubscribers else { return }
        pending.enqueue(ContentDelivery(array, metadata: metadata, lineBufferGeneration: lineBufferGeneration))
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.drain() }
    }

    private func drain() {
        guard let session else { return }
        let deadline = DeadlineMonitor(duration: 0.1)
        // Keep scheduled set across callbacks. They may publish more output
        // or change the subscriptions while the current snapshot is in use.
        while deadline.pending, let delivery = pending.dequeue() {
            let range = session.textview?.findOnPageHelper.absLineRange ?? NSRange()
            let overflow = session.screen.totalScrollbackOverflow()
            for subscriber in subscribers {
                subscriber.updateMetadata(absLineRange: range, cumulativeOverflow: overflow)
                subscriber.deliver(delivery)
            }
        }
        if pending.isEmpty {
            scheduled = false
        } else {
            DLog("Deferring \(pending.count) content deliveries")
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) { [weak self] in self?.drain() }
        }
    }
}

import Foundation

extension VT100Screen {
    var taskInputGate: PTYInputGate { mutableState.tokenExecutor.inputGate }

    @objc(threadedReadTask:length:)
    public func threadedReadTask(_ buffer: UnsafePointer<CChar>, length: Int32) {
        threadedReadTask(buffer, length: length, permit: nil)
    }

    /// Read synchronously on the producer thread. The buffer belongs to the
    /// caller and can be reused as soon as the parser has consumed it.
    func threadedReadTask(_ buffer: UnsafePointer<CChar>, length: Int32, permit: PTYInputPermit?) {
        let state = mutableState
        guard length > 0, let terminal = state.terminal else { return }
        terminal.parser.putStreamData(buffer, length: length)
        state.enqueue(from: terminal.parser, length: Int(length), injected: false, permit: permit)
    }
}

extension VT100ScreenMutableState {
    /// Trigger output uses a fresh parser so an unfinished sequence in the
    /// PTY stream can only be completed by subsequent bytes from that PTY.
    @objc(injectData:)
    func inject(_ data: Data) {
        guard let length = Int32(exactly: data.count), length > 0 else { return }
        let parser = VT100Parser()
        if let terminal { parser.encoding = terminal.encoding }
        data.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                parser.putStreamData(base.assumingMemoryBound(to: CChar.self), length: length)
            }
        }
        enqueue(from: parser, length: data.count, injected: true, permit: nil)
    }

    fileprivate func enqueue(from parser: VT100Parser, length: Int, injected: Bool, permit: PTYInputPermit?) {
        var vector = CVector()
        CVectorCreate(&vector, 100)
        let nonSignalingLength = parser.addParsedTokens(to: &vector)
        guard vector.count > 0 else {
            CVectorDestroy(&vector)
            return
        }
        echoProbe.observe(&vector)
        let slot = injected ? nil : (permit ?? tokenExecutor.inputGate.reserveForChannel())
        let tokens = TokenArray(vector,
                                lengthTotal: length,
                                lengthExcludingInBandSignaling: injected ? length : Int(nonSignalingLength),
                                permit: slot)
        tokenExecutor.enqueue(tokens, injected: injected)
    }
}

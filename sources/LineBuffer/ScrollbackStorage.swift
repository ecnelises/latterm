import Foundation

/// Each LineBlock has its own handle, confined to the same queue as the
/// block. Forks share an allocation, never another block or its lifetime.
/// Cell pointers and line ends always detach together.
@objc(ScrollbackStorage)
final class ScrollbackStorage: NSObject {
    private final class Allocation {
        var cells: UnsafeMutablePointer<screen_char_t>
        var ends: UnsafeMutablePointer<Int32>
        var size: Int32
        var rowCapacity: Int32

        init(size: Int32, rowCapacity: Int32) {
            self.size = size
            self.rowCapacity = rowCapacity
            cells = Self.allocate(size)
            ends = Self.allocate(rowCapacity)
        }

        private static func allocate<Element>(_ count: Int32) -> UnsafeMutablePointer<Element> {
            iTermUninitializedCalloc(Int(count), MemoryLayout<Element>.stride)
                .bindMemory(to: Element.self, capacity: Int(count))
        }

        deinit {
            free(ends)
            free(cells)
        }

        func duplicate(offset: Int32, end: Int32, rows: Int32) -> Allocation {
            it_assert(offset >= 0 && offset <= end && end <= size && rows >= 0 && rows <= rowCapacity)
            let copy = Allocation(size: size, rowCapacity: rowCapacity)
            if offset > 0 {
                memset(copy.cells, 0, Int(offset) * MemoryLayout<screen_char_t>.stride)
            }
            if end > offset {
                copy.cells.advanced(by: Int(offset)).initialize(from: cells.advanced(by: Int(offset)),
                                                                count: Int(end - offset))
            }
            if rows > 0 { copy.ends.initialize(from: ends, count: Int(rows)) }
            return copy
        }
    }

    private var allocation: Allocation

    @objc(initWithSize:rowCapacity:)
    init(size: Int32, rowCapacity: Int32) {
        allocation = Allocation(size: size, rowCapacity: rowCapacity)
    }

    @objc(initWithArchive:)
    convenience init(archive: ScrollbackArchive) {
        self.init(size: archive.capacity, rowCapacity: max(1, archive.count))
        if !archive.cells.isEmpty {
            archive.cells.copyBytes(to: UnsafeMutableRawBufferPointer(start: allocation.cells,
                                                                       count: archive.cells.count))
        }
    }

    private init(sharing allocation: Allocation) {
        self.allocation = allocation
    }

    @objc var size: Int32 { allocation.size }
    @objc var pointer: UnsafePointer<screen_char_t> { UnsafePointer(allocation.cells) }
    @objc var mutablePointer: UnsafeMutablePointer<screen_char_t> { allocation.cells }
    @objc var lineEnds: UnsafeMutablePointer<Int32> { allocation.ends }

    @objc func fork() -> ScrollbackStorage { ScrollbackStorage(sharing: allocation) }

    @objc(sharesAllocationWith:)
    func sharesAllocation(with other: ScrollbackStorage) -> Bool {
        allocation === other.allocation
    }

    // A peer may be writing its own fork concurrently. Keep the original
    // alive until the last copy from its borrowed pointers is complete.
    @objc(prepareForWriteFrom:end:rows:)
    func prepareForWrite(from offset: Int32, end: Int32, rows: Int32) {
        guard !isKnownUniquelyReferenced(&allocation) else { return }
        allocation = withExtendedLifetime(allocation) {
            allocation.duplicate(offset: offset, end: end, rows: rows)
        }
    }

    @objc(resize:)
    func resize(_ count: Int32) {
        guard count != allocation.size else { return }
        allocation.cells = iTermRealloc(allocation.cells, Int(count), MemoryLayout<screen_char_t>.stride)
            .bindMemory(to: screen_char_t.self, capacity: Int(count))
        allocation.size = count
    }

    @objc(growRowsTo:)
    func growRows(to count: Int32) -> UnsafeMutablePointer<Int32> {
        it_assert(count > allocation.rowCapacity)
        allocation.ends = iTermRealloc(allocation.ends, Int(count), MemoryLayout<Int32>.stride)
            .bindMemory(to: Int32.self, capacity: Int(count))
        allocation.rowCapacity = count
        return allocation.ends
    }

    @objc(dataFromOffset:end:)
    func data(from offset: Int32, end: Int32) -> NSData {
        it_assert(offset >= 0 && offset <= end && end <= size)
        let stride = MemoryLayout<screen_char_t>.stride
        if offset == 0 { return NSData(bytes: pointer, length: Int(end) * stride) }
        // Search positions are absolute within the block. Keep the prefix
        // coordinates without persisting text the terminal has dropped.
        var data = Data(count: Int(offset) * stride)
        let bytes = UnsafeRawBufferPointer(start: pointer.advanced(by: Int(offset)), count: Int(end - offset) * stride)
        data.append(contentsOf: bytes)
        return data as NSData
    }
}

/// A row can hold strong Objective-C references inside a C struct, so
/// LineBlockMetadataStorage owns their ARC operations. Each reader gets a
/// separate handle. A shared allocation stays alive throughout duplication.
@objc(ScrollbackRowSnapshot)
final class ScrollbackRowSnapshot: NSObject {
    private final class SharedRows {
        let storage: LineBlockMetadataStorage

        init(_ storage: LineBlockMetadataStorage) {
            self.storage = storage
        }
    }

    private var shared: SharedRows

    @objc(initWithRows:)
    init(rows: LineBlockMetadataStorage) {
        shared = SharedRows(rows)
    }

    private init(sharing rows: SharedRows) {
        shared = rows
    }

    @objc func fork() -> ScrollbackRowSnapshot {
        ScrollbackRowSnapshot(sharing: shared)
    }

    /// The caller discards this handle before writing to the result.
    @objc func rowsForWriting() -> LineBlockMetadataStorage {
        if isKnownUniquelyReferenced(&shared) { return shared.storage }
        return withExtendedLifetime(shared) { shared.storage.duplicate() }
    }
}

/// Copy-on-write slab storage for `VT100Grid` cell rows.
/// Snapshots (`copy()` and full/scrolled `copyDirtyFromGrid:`) fork the handle
/// in O(1); the first subsequent write on a shared handle duplicates the slab.
@objc(GridCellStorage)
final class GridCellStorage: NSObject {
    private final class Allocation {
        let bytes: UnsafeMutableRawPointer
        let byteCount: Int

        init(byteCount: Int) {
            self.byteCount = byteCount
            let allocated = max(1, byteCount)
            bytes = iTermUninitializedCalloc(allocated, 1)
        }

        deinit {
            free(bytes)
        }

        func duplicate() -> Allocation {
            let copy = Allocation(byteCount: byteCount)
            if byteCount > 0 {
                memcpy(copy.bytes, bytes, byteCount)
            }
            return copy
        }
    }

    private var allocation: Allocation

    @objc(initWithByteCount:)
    init(byteCount: Int) {
        allocation = Allocation(byteCount: max(0, byteCount))
    }

    private init(sharing allocation: Allocation) {
        self.allocation = allocation
    }

    @objc var byteCount: Int { allocation.byteCount }
    @objc var pointer: UnsafePointer<screen_char_t> {
        UnsafePointer(allocation.bytes.assumingMemoryBound(to: screen_char_t.self))
    }
    @objc var mutablePointer: UnsafeMutablePointer<screen_char_t> {
        allocation.bytes.assumingMemoryBound(to: screen_char_t.self)
    }
    @objc var backingOwner: AnyObject { allocation }

    @objc func fork() -> GridCellStorage {
        GridCellStorage(sharing: allocation)
    }

    @objc(sharesAllocationWith:)
    func sharesAllocation(with other: GridCellStorage) -> Bool {
        allocation === other.allocation
    }

    @objc func prepareForWrite() {
        guard !isKnownUniquelyReferenced(&allocation) else { return }
        allocation = withExtendedLifetime(allocation) { allocation.duplicate() }
    }
}

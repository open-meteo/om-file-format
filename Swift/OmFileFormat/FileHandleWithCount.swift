import Foundation

/**
 A FileHandle with its length in bytes. This is required because there is no thread safe way to get the length
 */
public struct FileHandleWithCount: Sendable {
    public let fileHandle: FileHandle
    public let count: Int
    /// Prefetches are rounded out to blocks of this many bytes. 0 prefetches exactly the range asked for
    let prefetchBlock: Int
    
    public init(_ fileHandle: FileHandle, prefetchBlock: Int = 0) throws {
        self.fileHandle = fileHandle
        self.prefetchBlock = prefetchBlock
        try fileHandle.seek(toOffset: 0)
        self.count = Int(try fileHandle.seekToEnd())
    }
}

/// Rounds a byte range out to whole blocks, clamped to the file size. A block of 0 keeps the range as asked for
func roundToBlocks(offset: Int, count: Int, block: Int, fileCount: Int) -> (start: Int, end: Int) {
    guard block > 0 else { return (offset, offset + count) }
    return (offset / block * block, min((offset + count + block - 1) / block * block, fileCount))
}

extension FileHandleWithCount: OmFileReaderBackend {
    public func prefetchData(offset: Int, count: Int) async throws {
        #if os(Linux)
        /// Asks the kernel to read ahead so that cold reads of several ranges overlap. The result is advice only
        // Without a block size nothing is prefetched
        guard prefetchBlock > 0 else { return }
        let (start, end) = roundToBlocks(offset: offset, count: count, block: prefetchBlock, fileCount: self.count)
        // A length of 0 would mean "until the end of the file"
        guard end > start else { return }
        _ = posix_fadvise(fileHandle.fileDescriptor, off_t(start), off_t(end - start), POSIX_FADV_WILLNEED)
        #endif
    }
    
    public func getData(offset: Int, count: Int) async throws -> Data {
        var data = Data(repeating: 0, count: count)
        let err = data.withUnsafeMutableBytes({ data in
            /// Pread is thread safe
            pread(fileHandle.fileDescriptor, data.baseAddress, count, off_t(offset))
        })
        guard err == count else {
            let error = String(cString: strerror(errno))
            throw OmFileFormatSwiftError.cannotReadFile(errno: errno, error: error)
        }
        return data
    }
    
    public func withData<T>(offset: Int, count: Int, fn: (UnsafeRawBufferPointer) throws -> T) async throws -> T {
        return try await getData(offset: offset, count: count).withUnsafeBytes(fn)
    }
}

extension OmFileReader where Backend == FileHandleWithCount {
    public init(file: String) async throws {
        let fn = try FileHandle.openFileReading(file: file)
        let mmap = try FileHandleWithCount(fn)
        try await self.init(fn: mmap)
    }
}

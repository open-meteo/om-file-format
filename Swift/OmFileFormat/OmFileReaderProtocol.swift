import Foundation


/// OmFileReader can read data from this backend
public protocol OmFileReaderBackend: Sendable {
    /// The return data can be a directly a pointer or a `Data` class that retains data.
    associatedtype DataType: ContiguousBytes & Sendable
    
    // Length in bytes
    var count: Int { get }

    /// Prefect data for future access. E.g. madvice on memory mapped files
    func prefetchData(offset: Int, count: Int) async throws
    
    /// Advise a backend about access to a byte range. Backends without memory mapping may ignore this.
    func adviseData(offset: Int, count: Int, advice: MmapFile.MAdvice)

    /// Read data. Data will be retained of type `DataType`. Reads must be thread safe.
    func getData(offset: Int, count: Int) async throws -> DataType
    
    /// Read data. Data is only temporarily read inside the callback without async
    func withData<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) async throws -> T
}

extension OmFileReaderBackend {
    public func adviseData(offset: Int, count: Int, advice: MmapFile.MAdvice) {}

    func getDataChecked(offset: Int, count: Int) async throws -> DataType {
        guard offset >= 0, count >= 0, offset <= self.count, count <= self.count - offset else {
            throw OmFileFormatSwiftError.omDecoder(error: "Read out of bounds")
        }
        let data = try await getData(offset: offset, count: count)
        let actual = data.withUnsafeBytes { $0.count }
        guard actual == count else {
            throw OmFileFormatSwiftError.omDecoder(error: "Expected \(count) bytes from backend, received \(actual)")
        }
        return data
    }
    
    func withDataChecked<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) async throws -> T {
        guard offset >= 0, count >= 0, offset <= self.count, count <= self.count - offset else {
            throw OmFileFormatSwiftError.omDecoder(error: "Read out of bounds")
        }
        // Empty chunks contain only NaNs. Decode them without issuing an
        // invalid zero-byte range request to the backend.
        if count == 0 {
            return try fn(UnsafeRawBufferPointer(start: nil, count: 0))
        }
        return try await withData(offset: offset, count: count) { data in
            guard data.count == count else {
                throw OmFileFormatSwiftError.omDecoder(error: "Expected \(count) bytes from backend, received \(data.count)")
            }
            return try fn(data)
        }
    }
}

/// The number of axes and the length of each axis in an array or chunk.
public protocol OmArrayDimensionShape: Sendable {
    var count: Int { get }
    func dimension(at index: Int) -> UInt64
}

extension OmArrayDimensionShape {
    public subscript(_ index: Int) -> UInt64 { dimension(at: index) }
}

extension InlineArray: OmArrayDimensionShape where Element == UInt64 {
    public func dimension(at index: Int) -> UInt64 { span[index] }
}

/// A prepared read with the backend erased. The shape type preserves the rank of the slice.
public protocol OmFilePreparedReadProtocol<OmType, Shape>: Sendable {
    associatedtype OmType: OmFileArrayDataTypeProtocol
    associatedtype Shape: OmArrayDimensionShape

    /// Dimensions of the full source array.
    var dimensions: Shape { get }
    /// Chunk dimensions of the source array.
    var chunks: Shape { get }

    func read() async throws -> [OmType]
    func read(into: UnsafeMutablePointer<OmType>, intoCubeOffset: Shape?, intoCubeDimension: Shape?) async throws
}

extension OmFilePreparedReadProtocol {
    public func read(into: UnsafeMutablePointer<OmType>) async throws {
        try await read(into: into, intoCubeOffset: nil, intoCubeDimension: nil)
    }
}

/// Protocol for `OmFileReaderArray` to type erase the underlaying backend implementation
public protocol OmFileReaderArrayProtocol<OmType>: Sendable {
    associatedtype OmType: OmFileArrayDataTypeProtocol
    
    var compression: OmCompressionType { get }
    var scaleFactor: Float { get }
    var addOffset: Float { get }
    
    func withDimensions<R>(_ body: (_: UnsafeBufferPointer<UInt64>) -> R) -> R
    func withChunkDimensions<R>(_ body: (_: UnsafeBufferPointer<UInt64>) -> R) -> R
    func getDimensionsCount() -> UInt64
    func getDimensions() -> [UInt64]
    func getChunkDimensions() -> [UInt64]
    func getDimensionsInline<let nDimensions: Int>() -> InlineArray<nDimensions, UInt64>
    func getChunkDimensionsInline<let nDimensions: Int>() -> InlineArray<nDimensions, UInt64>
    
    /// Dispatch preparation through the underlying reader without exposing its backend type.
    func readPreparedErased<let nDimensions: Int>(
        offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>
    ) async throws -> any OmFilePreparedReadProtocol<OmType, InlineArray<nDimensions, UInt64>>

    func willNeed<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws
    func willNeed<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws
    
    func read() async throws -> [OmType]
    func read<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws -> [OmType]
    func read<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> [OmType]
    func read<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, range: InlineArray<nDimensions, Range<UInt64>>, intoCubeOffset: InlineArray<nDimensions, UInt64>?, intoCubeDimension: InlineArray<nDimensions, UInt64>?) async throws
    //func read(into: UnsafeMutablePointer<OmType>, offset: UnsafePointer<UInt64>, count: UnsafePointer<UInt64>, intoCubeOffset: UnsafePointer<UInt64>, intoCubeDimension: UnsafePointer<UInt64>, nDimensions: Int) async throws
    
    func readConcurrent<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws -> [OmType]
    func readConcurrent<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> [OmType]
    func readConcurrent<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, range: InlineArray<nDimensions, Range<UInt64>>, intoCubeOffset: InlineArray<nDimensions, UInt64>?, intoCubeDimension: InlineArray<nDimensions, UInt64>?) async throws
    //func readConcurrent(into: UnsafeMutablePointer<OmType>, offset: UnsafePointer<UInt64>, count: UnsafePointer<UInt64>, intoCubeOffset: UnsafePointer<UInt64>, intoCubeDimension: UnsafePointer<UInt64>, nDimensions: Int) async throws
}

extension OmFileReaderArrayProtocol {
    public func readPrepared<let nDimensions: Int>(
        offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>
    ) async throws -> any OmFilePreparedReadProtocol<OmType, InlineArray<nDimensions, UInt64>> {
        try await readPreparedErased(offset: offset, count: count)
    }

    public func readPrepared<let nDimensions: Int>(
        range: InlineArray<nDimensions, Range<UInt64>>
    ) async throws -> any OmFilePreparedReadProtocol<OmType, InlineArray<nDimensions, UInt64>> {
        let offset: InlineArray<nDimensions, UInt64> = .init { range[$0].lowerBound }
        let count: InlineArray<nDimensions, UInt64> = .init { range[$0].upperBound - range[$0].lowerBound }
        return try await readPreparedErased(offset: offset, count: count)
    }
}

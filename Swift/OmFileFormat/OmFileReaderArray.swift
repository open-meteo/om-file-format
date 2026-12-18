import Foundation
import OmFileFormatC

/// Represents a variable that is an array of a given type.
/// The previous function `asArray(of: T)` instantiates this struct and ensures it is the correct type (e.g. a float array)
public struct OmFileReaderArray<Backend: OmFileReaderBackend, OmType: OmFileArrayDataTypeProtocol>: OmFileReaderArrayProtocol {
    /// Points to the underlying memory. Needs to remain in scope to keep memory accessible
    public let fn: Backend

    let variable: Backend.DataType

    let io_size_max: UInt64

    let io_size_merge: UInt64

    init(fn: Backend, variable: Backend.DataType, io_size_max: UInt64, io_size_merge: UInt64) {
        self.fn = fn
        self.variable = variable
        self.io_size_max = io_size_max
        self.io_size_merge = io_size_merge
        prefetchLookupTable()
    }

    /// Start loading the LUT at construction without touching compressed data.
    private func prefetchLookupTable() {
        guard let mmap = fn as? MmapFile else { return }
        variable.withUnsafeBytes { bytes in
            let metadata = om_variable_init(bytes.baseAddress)
            var offset: UInt64 = 0
            var size: UInt64 = 0
            var dataOffset: UInt64 = 0
            var entries: UInt64 = 0
            guard om_variable_chunk_index_read(metadata, &offset, &size, &dataOffset, &entries) == ERROR_OK,
                  offset <= UInt64(mmap.count), size <= UInt64(mmap.count) - offset else { return }
            mmap.adviseData(offset: Int(offset), count: Int(size), advice: .willneed)
        }
    }

    public var compression: OmCompressionType {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            return OmCompressionType(rawValue: UInt8(om_variable_get_compression(variable).rawValue))!
        })
    }

    public var scaleFactor: Float {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            return om_variable_get_scale_factor(variable)
        })
    }

    public var addOffset: Float {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            return om_variable_get_add_offset(variable)
        })
    }

    /// Zero copy access to dimensions
    public func withDimensions<R>(_ body: (_: UnsafeBufferPointer<UInt64>) -> R) -> R {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            let count = om_variable_get_dimensions_count(variable)
            let dimensions = om_variable_get_dimensions(variable)
            return body(UnsafeBufferPointer<UInt64>(start: dimensions, count: Int(count)))
        })
    }

    /// Zero copy access to chunk dimensions
    public func withChunkDimensions<R>(_ body: (_: UnsafeBufferPointer<UInt64>) -> R) -> R {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            let count = om_variable_get_dimensions_count(variable)
            let dimensions = om_variable_get_chunks(variable)
            return body(UnsafeBufferPointer<UInt64>(start: dimensions, count: Int(count)))
        })
    }
    
    /// Get number of dimensions
    public func getDimensionsCount() -> UInt64 {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            return om_variable_get_dimensions_count(variable)
        })
    }
    
    /// Get dimensions as InlineArray
    public func getDimensionsInline<let nDimensions: Int>() -> InlineArray<nDimensions, UInt64> {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            let count = om_variable_get_dimensions_count(variable)
            precondition(count == nDimensions)
            let dimensions = om_variable_get_dimensions(variable)
            let d = UnsafeBufferPointer<UInt64>(start: dimensions, count: Int(count))
            return .init({ d[$0] })
        })
    }
    
    /// Get chunk dimensions as InlineArray
    public func getChunkDimensionsInline<let nDimensions: Int>() -> InlineArray<nDimensions, UInt64> {
        return variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            let count = om_variable_get_dimensions_count(variable)
            precondition(count == nDimensions)
            let dimensions = om_variable_get_chunks(variable)
            let d = UnsafeBufferPointer<UInt64>(start: dimensions, count: Int(count))
            return .init({ d[$0] })
        })
    }

    public func getDimensions() -> [UInt64] {
        return withDimensions(Array.init)
    }

    public func getChunkDimensions() -> [UInt64] {
        return withChunkDimensions(Array.init)
    }

    /// Read variable as float array
    public func read<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws -> [OmType] {
        let n = (0..<nDimensions).reduce(1, {$0 * count[$1]})
        let intoCubeOffset = InlineArray<nDimensions, UInt64>(repeating: 0)
        var out = [OmType].init(unsafeUninitializedCapacity: Int(n)) {
            $1 += Int(n)
        }
        try await read(
            into: &out,
            offset: offset,
            count: count,
            intoCubeOffset: intoCubeOffset,
            intoCubeDimension: count
        )
        return out
    }

    /// Read variable as float array
    public func read<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> [OmType] {
        let outDims: InlineArray<nDimensions, UInt64> = .init({UInt64(range[$0].count)})
        let n = (0..<nDimensions).reduce(1, {$0 * outDims[$1]})
        var out = [OmType].init(unsafeUninitializedCapacity: Int(n)) {
            $1 += Int(n)
        }
        try await read(
            into: &out,
            range: range
        )
        return out
    }
    
    /// Prefetch data
    public func willNeed<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws {
        //let range = range ?? self.getDimensions().map({ 0..<$0 })
        let offset: InlineArray<nDimensions, UInt64> = .init({range[$0].lowerBound})
        let count: InlineArray<nDimensions, UInt64> = .init({UInt64(range[$0].count)})
        try await self.willNeed(offset: offset, count: count)
    }
    
    /// Read a variable as an array of dynamic type.
    public func read<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, range: InlineArray<nDimensions, Range<UInt64>>, intoCubeOffset: InlineArray<nDimensions, UInt64>? = nil, intoCubeDimension: InlineArray<nDimensions, UInt64>? = nil) async throws {
        let offset: InlineArray<nDimensions, UInt64> = .init({range[$0].lowerBound})
        let count: InlineArray<nDimensions, UInt64> = .init({UInt64(range[$0].count)})
        let intoCubeOffset = intoCubeOffset ?? .init(repeating: 0)
        let intoCubeDimension = intoCubeDimension ?? .init({UInt64(range[$0].count)})
        assert(intoCubeOffset.count == nDimensions)
        assert(intoCubeDimension.count == nDimensions)
        assert(offset.count == nDimensions)
        assert(count.count == nDimensions)
        try await self.read(into: into, offset: offset, count: count, intoCubeOffset: intoCubeOffset, intoCubeDimension: intoCubeDimension)
    }

    /// Read data by offset and count
    public func read<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>, intoCubeOffset: InlineArray<nDimensions, UInt64>, intoCubeDimension: InlineArray<nDimensions, UInt64>) async throws {
        // The decoder keeps these pointers until decoding finished. These implicit pointers remain valid for the entire awaited call.
        var offset = offset
        var count = count
        var intoCubeOffset = intoCubeOffset
        var intoCubeDimension = intoCubeDimension
        try await read(into: into, offset: &offset, count: &count, intoCubeOffset: &intoCubeOffset, intoCubeDimension: &intoCubeDimension, nDimensions: nDimensions)
    }
    
    /// Read data by offset and count. All pointers must stay valid until this function returns
    func read(into: UnsafeMutablePointer<OmType>, offset: UnsafeRawPointer, count: UnsafeRawPointer, intoCubeOffset: UnsafeRawPointer, intoCubeDimension: UnsafeRawPointer, nDimensions: Int) async throws {
        var decoder = try makeDecoder(offset: offset, count: count, intoCubeOffset: intoCubeOffset, intoCubeDimension: intoCubeDimension, nDimensions: nDimensions)
        try await fn.decode(decoder: &decoder, into: into)
    }

    /// The decoder keeps the four pointers and reads them during decoding. Callers must keep them valid across the async decode, which a `withUnsafeBytes(of:)` scope does not
    func makeDecoder(offset: UnsafeRawPointer, count: UnsafeRawPointer, intoCubeOffset: UnsafeRawPointer?, intoCubeDimension: UnsafeRawPointer?, nDimensions: Int) throws -> OmDecoder_t {
        return try variable.withUnsafeBytes({
            let variable = om_variable_init($0.baseAddress)
            var decoder = OmDecoder_t()
            let error = om_decoder_init(
                &decoder,
                variable,
                UInt64(nDimensions),
                offset.assumingMemoryBound(to: UInt64.self),
                count.assumingMemoryBound(to: UInt64.self),
                intoCubeOffset?.assumingMemoryBound(to: UInt64.self),
                intoCubeDimension?.assumingMemoryBound(to: UInt64.self),
                io_size_merge,
                io_size_max
            )
            guard error == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
            }
            // TODO: Technically memory from `variable` is escaping through decoder. Consider copy all dimension information into decoder
            return decoder
        })
    }
    
    public func read() async throws -> [OmType] {
        let dimensions = getDimensions()
        let offset = [UInt64](repeating: 0, count: dimensions.count)
        let n = dimensions.reduce(1, *)
        var out = [OmType].init(unsafeUninitializedCapacity: Int(n)) {
            $1 += Int(n)
        }
        try await self.read(into: &out, offset: offset, count: dimensions, intoCubeOffset: offset, intoCubeDimension: dimensions, nDimensions: dimensions.count)
        return out
    }

    /// Prefetch data
    public func willNeed<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws {
        // These implicit pointers remain valid for the entire awaited call.
        var offset = offset
        var count = count
        try await willNeed(offset: &offset, count: &count, nDimensions: nDimensions)
    }

    private func willNeed(offset: UnsafeRawPointer, count: UnsafeRawPointer, nDimensions: Int) async throws {
        var decoder = try makeDecoder(offset: offset, count: count, intoCubeOffset: nil, intoCubeDimension: nil, nDimensions: nDimensions)
        try await fn.decodePrefetch(decoder: &decoder)
    }

    /// Shapes and array offsets in the same order as chunkIndex().
    /// Uses metadata already loaded by the reader; performs no backend reads.
    public func chunkLayout() throws -> OmFileChunkLayout {
        try OmFileChunkLayout(dimensions: getDimensions(), chunkDimensions: getChunkDimensions())
    }

    /// Absolute file byte ranges of every compressed chunk, in chunk order, for both lookup table layouts.
    /// A NaN chunk has an empty range. Reads the entire lookup table in one request, ignoring IO limits.
    /// Together with `fn` and `OmFileWriterArray.writeCompressedChunk` this copies chunks without decoding them.
    public func chunkIndex() async throws -> OmFileChunkIndex {
        var offset: UInt64 = 0
        var size: UInt64 = 0
        var dataOffset: UInt64 = 0
        var entryCount: UInt64 = 0
        let error = variable.withUnsafeBytes {
            om_variable_chunk_index_read(om_variable_init($0.baseAddress), &offset, &size, &dataOffset, &entryCount)
        }
        guard error == ERROR_OK else {
            throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
        }
        guard let readOffset = Int(exactly: offset), let readSize = Int(exactly: size),
              readOffset <= fn.count, readSize <= fn.count - readOffset,
              entryCount <= UInt64(Int.max / MemoryLayout<UInt64>.stride) else {
            throw OmFileFormatSwiftError.omDecoder(error: "Lookup table is out of bounds")
        }
        let data = try await fn.getDataChecked(offset: readOffset, count: readSize)
        let lut = try [UInt64](unsafeUninitializedCapacity: Int(entryCount)) { buffer, initializedCount in
            let decodeError = variable.withUnsafeBytes { metadata in
                data.withUnsafeBytes {
                    om_variable_decode_chunk_index(om_variable_init(metadata.baseAddress), $0.baseAddress, UInt64($0.count), buffer.baseAddress, entryCount)
                }
            }
            guard decodeError == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(decodeError)))
            }
            initializedCount = buffer.count
        }
        guard let last = lut.last, last <= UInt64(fn.count), dataOffset <= UInt64(fn.count) - last else {
            throw OmFileFormatSwiftError.omDecoder(error: "Chunk data is out of bounds")
        }
        return OmFileChunkIndex(lut: lut, dataOffset: dataOffset)
    }

    /// Read variable as float array
    public func readConcurrent<let nDimensions: Int>(offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>) async throws -> [OmType] {
        let n = (0..<nDimensions).reduce(1, {$0 * count[$1]})
        var out = [OmType].init(unsafeUninitializedCapacity: Int(n)) {
            $1 += Int(n)
        }
        try await readConcurrent(
            into: &out,
            offset: offset,
            count: count,
            intoCubeOffset: .init(repeating: 0),
            intoCubeDimension: count
        )
        return out
    }

    /// Read variable as float array
    public func readConcurrent<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> [OmType] {
        let outDims: InlineArray<nDimensions, UInt64> = .init({UInt64(range[$0].count)})
        let n = (0..<nDimensions).reduce(1, {$0 * outDims[$1]})
        var out = [OmType].init(unsafeUninitializedCapacity: Int(n)) {
            $1 += Int(n)
        }
        try await readConcurrent(
            into: &out,
            range: range
        )
        return out
    }

    /// Read a variable as an array of dynamic type.
    public func readConcurrent<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, range: InlineArray<nDimensions, Range<UInt64>>, intoCubeOffset: InlineArray<nDimensions, UInt64>? = nil, intoCubeDimension: InlineArray<nDimensions, UInt64>? = nil) async throws {
        let nDimensions = range.count
        let offset: InlineArray<nDimensions, UInt64> = .init({range[$0].lowerBound})
        let count: InlineArray<nDimensions, UInt64> = .init({UInt64(range[$0].count)})
        let intoCubeOffset = intoCubeOffset ?? .init(repeating: 0)
        let intoCubeDimension = intoCubeDimension ?? .init({UInt64(range[$0].count)})
        assert(intoCubeOffset.count == nDimensions)
        assert(intoCubeDimension.count == nDimensions)
        assert(offset.count == nDimensions)
        try await self.readConcurrent(into: into, offset: offset, count: count, intoCubeOffset: intoCubeOffset, intoCubeDimension: intoCubeDimension)
    }

    /// Read data by offset and count
    public func readConcurrent<let nDimensions: Int>(into: UnsafeMutablePointer<OmType>, offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>, intoCubeOffset: InlineArray<nDimensions, UInt64>, intoCubeDimension: InlineArray<nDimensions, UInt64>) async throws {
        // These implicit pointers remain valid for the entire awaited call.
        var offset = offset
        var count = count
        var intoCubeOffset = intoCubeOffset
        var intoCubeDimension = intoCubeDimension
        try await readConcurrent(into: into, offset: &offset, count: &count, intoCubeOffset: &intoCubeOffset, intoCubeDimension: &intoCubeDimension, nDimensions: nDimensions)
    }

    private func readConcurrent(into: UnsafeMutablePointer<OmType>, offset: UnsafeRawPointer, count: UnsafeRawPointer, intoCubeOffset: UnsafeRawPointer, intoCubeDimension: UnsafeRawPointer, nDimensions: Int) async throws {
        var decoder = try makeDecoder(offset: offset, count: count, intoCubeOffset: intoCubeOffset, intoCubeDimension: intoCubeDimension, nDimensions: nDimensions)
        try await fn.decodeConcurrent(decoder: &decoder, into: into)
    }
}

extension OmFileReaderBackend {
    /// Read and decode
    func decode(decoder: UnsafePointer<OmDecoder_t>, into: UnsafeMutableRawPointer) async throws {
        var indexRead = OmDecoder_indexRead_t()
        om_decoder_init_index_read(decoder, &indexRead)

        /// The size to decode a single chunk
        let bufferSize = om_decoder_read_buffer_size(decoder)

        /// Loop over index blocks and read index data
        while om_decoder_next_index_read(decoder, &indexRead) {
            var indexRead = indexRead
            //print("Read index \(indexRead)")
            let indexData = try await self.getDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count))
            //try await self.withDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count)) { indexData in
            var dataRead = OmDecoder_dataRead_t()
            om_decoder_init_data_read(&dataRead, &indexRead)
            var error: OmError_t = ERROR_OK
            /// Loop over data blocks and read compressed data chunks
            while indexData.withUnsafeBytes({ om_decoder_next_data_read(decoder, &dataRead, $0.baseAddress, UInt64(indexRead.count), &error) }) {
                //print("Read data \(dataRead) for chunk index \(dataRead.chunkIndex)")
                let chunkIndex = dataRead.chunkIndex
                let dataReadCount = dataRead.count
                try await self.withDataChecked(offset: Int(dataRead.offset), count: Int(dataReadCount)) { dataDataBuffer in
                    try withUnsafeTemporaryAllocation(byteCount: Int(bufferSize), alignment: 1) { buffer in
                        var error: OmError_t = ERROR_OK
                        guard om_decoder_decode_chunks(decoder, chunkIndex, dataDataBuffer.baseAddress, dataReadCount, into, buffer.baseAddress, &error) else {
                            throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
                        }
                    }
                }
            }
            guard error == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
            }
            
        }
    }

    /// Read and decode using multiple threads
    /// Note: This function uses more memory
    /// Decodes chunks concurrently (limited by io sizes). Only `om_decoder_decode_chunks` is called concurrently
    func decodeConcurrent(decoder: UnsafePointer<OmDecoder_t>, into: UnsafeMutableRawPointer) async throws {
        var indexRead = OmDecoder_indexRead_t()
        om_decoder_init_index_read(decoder, &indexRead)

        try await withThrowingTaskGroup(of: Void.self) { group in
            /// The size to decode a single chunk
            let bufferSize = om_decoder_read_buffer_size(decoder)

            /// Loop over index blocks and read index data
            while om_decoder_next_index_read(decoder, &indexRead) {
                //print("Read index \(indexRead)")
                let indexData = try await self.getDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count))
                //try await self.withDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count)) { indexData in
                var dataRead = OmDecoder_dataRead_t()
                om_decoder_init_data_read(&dataRead, &indexRead)
                
                var error: OmError_t = ERROR_OK
                /// Loop over data blocks and read compressed data chunks
                while indexData.withUnsafeBytes({ om_decoder_next_data_read(decoder, &dataRead, $0.baseAddress, UInt64(indexRead.count), &error) }) {
                    //print("ENQUEUE chunk index \(dataRead.chunkIndex)")
                    let dataReadOffset = dataRead.offset
                    let dataReadCount = dataRead.count
                    let chunkIndex = dataRead.chunkIndex
                    group.addTask {
                        //print("Read data chunk index \(chunkIndex), count=\(dataReadCount)")
                        // print(dataReadOffset, dataReadCount)
                        try await self.withDataChecked(offset: Int(dataReadOffset), count: Int(dataReadCount)) { dataData in
                            try withUnsafeTemporaryAllocation(byteCount: Int(bufferSize), alignment: 8) { buffer in
                                var error: OmError_t = ERROR_OK
                                guard om_decoder_decode_chunks(decoder, chunkIndex, dataData.baseAddress, dataReadCount, into, buffer.baseAddress, &error) else {
                                    throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
                                }
                            }
                        }
                    }
                }
                guard error == ERROR_OK else {
                    throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
                }
            }
            try await group.waitForAll()
        }
    }

    /// Prefetch each contiguous run of data blocks, including runs spanning LUT reads.
    func decodePrefetch(decoder: UnsafePointer<OmDecoder_t>) async throws {
        var pending: Range<Int>?
        var indexRead = OmDecoder_indexRead_t()
        om_decoder_init_index_read(decoder, &indexRead)
        while om_decoder_next_index_read(decoder, &indexRead) {
            let indexData = try await getDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count))
            var dataRead = OmDecoder_dataRead_t()
            om_decoder_init_data_read(&dataRead, &indexRead)
            var error: OmError_t = ERROR_OK
            while indexData.withUnsafeBytes({ om_decoder_next_data_read(decoder, &dataRead, $0.baseAddress, UInt64($0.count), &error) }) {
                guard dataRead.count > 0 else { continue }
                guard let offset = Int(exactly: dataRead.offset), let size = Int(exactly: dataRead.count),
                      offset <= count, size <= count - offset else {
                    throw OmFileFormatSwiftError.omDecoder(error: "Chunk data is out of bounds")
                }
                if let range = pending, range.upperBound != offset {
                    try await prefetchData(offset: range.lowerBound, count: range.count)
                    pending = nil
                }
                pending = (pending?.lowerBound ?? offset)..<(offset + size)
            }
            guard error == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
            }
        }
        if let pending {
            try await prefetchData(offset: pending.lowerBound, count: pending.count)
        }
    }
}

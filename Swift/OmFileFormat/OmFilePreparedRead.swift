import OmFileFormatC

/// Blocks always cover at least one chunk, even when their byte count is zero.
struct ReadBlock: Sendable {
    let offset: Int
    let chunkStart: UInt64
    let byteCount: UInt32
    let chunkCount: UInt32

    init(offset: Int, count: UInt64, chunkIndex: OmRange_t) throws {
        guard let bytes = UInt32(exactly: count),
              chunkIndex.upperBound > chunkIndex.lowerBound,
              let chunks = UInt32(exactly: chunkIndex.upperBound - chunkIndex.lowerBound) else {
            throw OmFileFormatSwiftError.omDecoder(error: "Invalid prepared block size or chunk range")
        }
        self.offset = offset
        chunkStart = chunkIndex.lowerBound
        byteCount = bytes
        chunkCount = chunks
    }

    var chunkIndex: OmRange_t {
        OmRange_t(lowerBound: chunkStart, upperBound: chunkStart + UInt64(chunkCount))
    }

    // Merging can turn many overlapping chunks into one read. Limit the initial
    // reservation to 32 descriptors (768 bytes), then let the array grow.
    static func initialCapacity(for decoder: OmDecoder_t) -> Int {
        let limit: UInt64 = 32
        var capacity: UInt64 = 1
        for i in 0..<Int(decoder.dimensions_count) {
            let length = decoder.read_count[i]
            guard length > 0 else { return 0 }
            let start = decoder.read_offset[i]
            let chunk = decoder.chunks[i]
            let last = start + (length - 1)
            let overlap = last / chunk - start / chunk + 1
            capacity = min(limit, capacity * min(limit, overlap))
        }
        return Int(capacity)
    }
}

extension OmFileReaderArray {
    /// A reusable slice of an unchanged file. Stores one descriptor per planned
    /// data read, including empty chunks, but no pointers or compressed bytes.
    public struct PreparedRead<let nDimensions: Int>: OmFilePreparedReadProtocol {
        fileprivate let fn: Backend
        fileprivate let decoder: OmDecoder_t
        /// Dimensions of the full source array.
        public let dimensions: InlineArray<nDimensions, UInt64>
        /// Chunk dimensions of the source array.
        public let chunks: InlineArray<nDimensions, UInt64>
        fileprivate let offset: InlineArray<nDimensions, UInt64>
        fileprivate let count: InlineArray<nDimensions, UInt64>
        fileprivate let blocks: [ReadBlock]

        /// Read and decompress the prefetched ranges without accessing the LUT.
        public func read() async throws -> [OmType] {
            var n = 1
            for i in 0..<nDimensions {
                guard let length = Int(exactly: count[i]), length == 0 || n <= Int.max / length else {
                    throw OmFileFormatSwiftError.omDecoder(error: "Read size overflow")
                }
                n *= length
            }
            var out = [OmType](unsafeUninitializedCapacity: n) { $1 = n }
            try await read(into: &out)
            return out
        }

        /// The caller must provide space for the entire destination cube.
        public func read(
            into: UnsafeMutablePointer<OmType>,
            intoCubeOffset: InlineArray<nDimensions, UInt64>? = nil,
            intoCubeDimension: InlineArray<nDimensions, UInt64>? = nil
        ) async throws {
            var cubeOffset = intoCubeOffset ?? .init(repeating: 0)
            var cubeDimension = intoCubeDimension ?? count
            // Preparation validated the default destination only.
            if intoCubeOffset != nil || intoCubeDimension != nil {
                var capacity = UInt64(Int.max / MemoryLayout<OmType>.stride)
                for i in 0..<nDimensions {
                    let length = cubeDimension[i]
                    guard cubeOffset[i] <= length, count[i] <= length - cubeOffset[i],
                          length <= capacity else {
                        throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(ERROR_INVALID_CUBE_OFFSET)))
                    }
                    if length > 0 { capacity /= length }
                }
            }

            // Each invocation owns its pointers, including across backend suspensions.
            var dimensions = self.dimensions
            var chunks = self.chunks
            var offset = self.offset
            var count = self.count
            try await decode(
                into: into, dimensions: &dimensions, chunks: &chunks, offset: &offset, count: &count,
                cubeOffset: &cubeOffset, cubeDimension: &cubeDimension
            )
        }

        private func decode(
            into: UnsafeMutableRawPointer, dimensions: UnsafeRawPointer, chunks: UnsafeRawPointer,
            offset: UnsafeRawPointer, count: UnsafeRawPointer,
            cubeOffset: UnsafeRawPointer, cubeDimension: UnsafeRawPointer
        ) async throws {
            var decoder = self.decoder
            decoder.dimensions = dimensions.assumingMemoryBound(to: UInt64.self)
            decoder.chunks = chunks.assumingMemoryBound(to: UInt64.self)
            decoder.read_offset = offset.assumingMemoryBound(to: UInt64.self)
            decoder.read_count = count.assumingMemoryBound(to: UInt64.self)
            decoder.cube_offset = cubeOffset.assumingMemoryBound(to: UInt64.self)
            decoder.cube_dimensions = cubeDimension.assumingMemoryBound(to: UInt64.self)
            try await decodeBlocks(decoder: &decoder, into: into)
        }

        private func decodeBlocks(decoder: UnsafePointer<OmDecoder_t>, into: UnsafeMutableRawPointer) async throws {
            let bufferSize = Int(om_decoder_read_buffer_size(decoder))
            for block in blocks {
                try await fn.withDataChecked(offset: block.offset, count: Int(block.byteCount)) { data in
                    try withUnsafeTemporaryAllocation(byteCount: bufferSize, alignment: 8) { buffer in
                        var error = ERROR_OK
                        guard om_decoder_decode_chunks(
                            decoder, block.chunkIndex, data.baseAddress, UInt64(block.byteCount),
                            into, buffer.baseAddress, &error
                        ) else {
                            throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
                        }
                    }
                }
            }
        }
    }

    public func readPreparedErased<let nDimensions: Int>(
        offset: InlineArray<nDimensions, UInt64>, count: InlineArray<nDimensions, UInt64>
    ) async throws -> any OmFilePreparedReadProtocol<OmType, InlineArray<nDimensions, UInt64>> {
        try await readPrepared(offset: offset, count: count)
    }

    /// Resolve the LUT once and prefetch the data before returning the plan.
    public func readPrepared<let nDimensions: Int>(
        offset: InlineArray<nDimensions, UInt64>,
        count: InlineArray<nDimensions, UInt64>
    ) async throws -> PreparedRead<nDimensions> {
        try await withDecoder(offset: offset, count: count) { decoder in
            let blocks = try await prefetchBlocks(decoder: decoder)
            // Only retain scalar decoder state. All six pointers borrow storage from withDecoder.
            var saved = decoder.pointee
            saved.dimensions = nil
            saved.chunks = nil
            saved.read_offset = nil
            saved.read_count = nil
            saved.cube_offset = nil
            saved.cube_dimensions = nil
            return PreparedRead(
                fn: fn, decoder: saved,
                dimensions: .init { decoder.pointee.dimensions[$0] },
                chunks: .init { decoder.pointee.chunks[$0] },
                offset: offset, count: count, blocks: blocks
            )
        }
    }

    public func readPrepared<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> PreparedRead<nDimensions> {
        let offset: InlineArray<nDimensions, UInt64> = .init { range[$0].lowerBound }
        let count: InlineArray<nDimensions, UInt64> = .init { range[$0].upperBound - range[$0].lowerBound }
        return try await readPrepared(offset: offset, count: count)
    }

    private func prefetchBlocks(decoder: UnsafePointer<OmDecoder_t>) async throws -> [ReadBlock] {
        var blocks = [ReadBlock]()
        blocks.reserveCapacity(ReadBlock.initialCapacity(for: decoder.pointee))
        var indexRead = OmDecoder_indexRead_t()
        om_decoder_init_index_read(decoder, &indexRead)
        while om_decoder_next_index_read(decoder, &indexRead) {
            let indexData = try await fn.getDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count))
            var dataRead = OmDecoder_dataRead_t()
            om_decoder_init_data_read(&dataRead, &indexRead)
            var error: OmError_t = ERROR_OK
            while indexData.withUnsafeBytes({ om_decoder_next_data_read(decoder, &dataRead, $0.baseAddress, UInt64($0.count), &error) }) {
                guard let offset = Int(exactly: dataRead.offset), let size = Int(exactly: dataRead.count),
                      offset <= fn.count, size <= fn.count - offset else {
                    throw OmFileFormatSwiftError.omDecoder(error: "Chunk data is out of bounds")
                }
                // Empty blocks still need to fill the destination with NaNs.
                blocks.append(try ReadBlock(offset: offset, count: dataRead.count, chunkIndex: dataRead.chunkIndex))
                if size > 0 {
                    try await fn.prefetchData(offset: offset, count: size)
                }
            }
            guard error == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
            }
        }
        return blocks
    }
}

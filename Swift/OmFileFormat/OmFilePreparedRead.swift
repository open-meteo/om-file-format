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
    public struct PreparedRead<let nDimensions: Int>: Sendable {
        fileprivate let reader: OmFileReaderArray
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
            var offset = self.offset
            var count = self.count
            var cubeOffset = intoCubeOffset ?? .init(repeating: 0)
            var cubeDimension = intoCubeDimension ?? count
            // Keep the four dimension buffers alive for the entire async decode.
            try await decode(
                into: into, offset: &offset, count: &count,
                cubeOffset: &cubeOffset, cubeDimension: &cubeDimension
            )
        }

        private func decode(
            into: UnsafeMutableRawPointer, offset: UnsafeRawPointer, count: UnsafeRawPointer,
            cubeOffset: UnsafeRawPointer, cubeDimension: UnsafeRawPointer
        ) async throws {
            var decoder = try reader.makeDecoder(
                offset: offset, count: count, intoCubeOffset: cubeOffset,
                intoCubeDimension: cubeDimension, nDimensions: nDimensions
            )
            try await decodeBlocks(decoder: &decoder, into: into)
        }

        private func decodeBlocks(decoder: UnsafePointer<OmDecoder_t>, into: UnsafeMutableRawPointer) async throws {
            let bufferSize = Int(om_decoder_read_buffer_size(decoder))
            for block in blocks {
                try await reader.fn.withDataChecked(offset: block.offset, count: Int(block.byteCount)) { data in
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

    /// Resolve the LUT once and prefetch the data before returning the plan.
    public func readPrepared<let nDimensions: Int>(
        offset: InlineArray<nDimensions, UInt64>,
        count: InlineArray<nDimensions, UInt64>
    ) async throws -> PreparedRead<nDimensions> {
        var offset = offset
        var count = count
        let blocks = try await prefetchBlocks(offset: &offset, count: &count, nDimensions: nDimensions)
        return PreparedRead(reader: self, offset: offset, count: count, blocks: blocks)
    }

    public func readPrepared<let nDimensions: Int>(range: InlineArray<nDimensions, Range<UInt64>>) async throws -> PreparedRead<nDimensions> {
        let offset: InlineArray<nDimensions, UInt64> = .init { range[$0].lowerBound }
        let count: InlineArray<nDimensions, UInt64> = .init { range[$0].upperBound - range[$0].lowerBound }
        return try await readPrepared(offset: offset, count: count)
    }

    private func prefetchBlocks(offset: UnsafeRawPointer, count: UnsafeRawPointer, nDimensions: Int) async throws -> [ReadBlock] {
        var decoder = try makeDecoder(
            offset: offset, count: count, intoCubeOffset: nil,
            intoCubeDimension: nil, nDimensions: nDimensions
        )
        var blocks = [ReadBlock]()
        blocks.reserveCapacity(ReadBlock.initialCapacity(for: decoder))
        var pending: Range<Int>?
        var indexRead = OmDecoder_indexRead_t()
        om_decoder_init_index_read(&decoder, &indexRead)
        while om_decoder_next_index_read(&decoder, &indexRead) {
            let indexData = try await fn.getDataChecked(offset: Int(indexRead.offset), count: Int(indexRead.count))
            var dataRead = OmDecoder_dataRead_t()
            om_decoder_init_data_read(&dataRead, &indexRead)
            var error: OmError_t = ERROR_OK
            while indexData.withUnsafeBytes({ om_decoder_next_data_read(&decoder, &dataRead, $0.baseAddress, UInt64($0.count), &error) }) {
                guard let offset = Int(exactly: dataRead.offset), let size = Int(exactly: dataRead.count),
                      offset <= fn.count, size <= fn.count - offset else {
                    throw OmFileFormatSwiftError.omDecoder(error: "Chunk data is out of bounds")
                }
                // Empty blocks still need to fill the destination with NaNs.
                blocks.append(try ReadBlock(offset: offset, count: dataRead.count, chunkIndex: dataRead.chunkIndex))
                guard size > 0 else { continue }

                // Merge adjacent prefetches across LUT reads, keeping decode blocks separate.
                if let range = pending, range.upperBound != offset {
                    try await fn.prefetchData(offset: range.lowerBound, count: range.count)
                    pending = nil
                }
                pending = (pending?.lowerBound ?? offset)..<(offset + size)
            }
            guard error == ERROR_OK else {
                throw OmFileFormatSwiftError.omDecoder(error: String(cString: om_error_string(error)))
            }
        }
        if let pending {
            try await fn.prefetchData(offset: pending.lowerBound, count: pending.count)
        }
        return blocks
    }
}

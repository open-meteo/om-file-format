import Testing
import Foundation
@testable import OmFileFormat
import OmFileFormatC

@Suite struct OmFileFormatTests {
    @Test func headerAndTrailer() {
        #expect(om_header_size() == 40)
        #expect(om_trailer_size() == 24)
        #expect(om_header_write_size() == 3)

        #expect(om_header_type([UInt8(79), 77, 3]) == OM_HEADER_READ_TRAILER)
        #expect(om_header_type([UInt8(79), 77, 1]) == OM_HEADER_LEGACY)
        #expect(om_header_type([UInt8(79), 77, 2]) == OM_HEADER_LEGACY)
        #expect(om_header_type([UInt8(77), 77, 3]) == OM_HEADER_INVALID)

        var size: UInt64 = 0
        var offset: UInt64 = 0
        #expect(om_trailer_read([UInt8(79), 77, 3, 0, 0, 0, 0, 0, 88, 0, 0, 0, 0, 0, 0, 0, 124, 0, 0, 0, 0, 0, 0, 0], &offset, &size))
        #expect(size == 124)
        #expect(offset == 88)

        #expect(!om_trailer_read([UInt8(77), 77, 3, 0, 0, 0, 0, 0, 88, 0, 0, 0, 0, 0, 0, 0, 124, 0, 0, 0, 0, 0, 0, 0], &offset, &size))

        var header = [UInt8](repeating: 255, count: om_header_write_size())
        om_header_write(&header)
        #expect(om_header_type(header) == OM_HEADER_READ_TRAILER)
        #expect(header == [79, 77, 3])

        var trailer = [UInt8](repeating: 255, count: om_trailer_size())
        om_trailer_write(&trailer, 634764573452346, 45673452346)
        #expect(om_trailer_read(trailer, &offset, &size))
        #expect(size == 45673452346)
        #expect(offset == 634764573452346)
        #expect(trailer == [79, 77, 3, 0, 0, 0, 0, 0, 58, 168, 234, 164, 80, 65, 2, 0, 58, 147, 89, 162, 10, 0, 0, 0])
    }

    @Test func variable() {
        var name: String = "name"
        name.withUTF8({ name in
            let sizeScalar = om_variable_write_scalar_size(UInt16(name.count), 0, DATA_TYPE_INT8, 0)
            #expect(sizeScalar == 13)

            var data = [UInt8](repeating: 255, count: sizeScalar)
            var value = UInt8(177)
            om_variable_write_scalar(&data, UInt16(name.count), 0, nil, nil, name.baseAddress, DATA_TYPE_INT8, &value, 0)
            #expect(data == [1, 4, 4, 0, 0, 0, 0, 0, 177, 110, 97, 109, 101])

            let omvariable = om_variable_init(data)
            #expect(om_variable_get_type(omvariable) == DATA_TYPE_INT8)
            #expect(om_variable_get_children_count(omvariable) == 0)
            var ptr = UnsafeMutableRawPointer(bitPattern: 0)
            var size: UInt64 = 0
            #expect(om_variable_get_scalar(omvariable, &ptr, &size) == ERROR_OK)
            #expect(ptr?.assumingMemoryBound(to: UInt8.self).pointee == 177)
        })
    }

    @Test func variableString() {
        var name: String = "name"
        let value: String = "Hello, World!"
        name.withUTF8({ name in
            let sizeScalar = om_variable_write_scalar_size(UInt16(name.count), 0, DATA_TYPE_STRING, UInt64(value.utf8.count))
            #expect(sizeScalar == 33)

            var data = [UInt8](repeating: 255, count: sizeScalar)

            value.withOmBytes {
                om_variable_write_scalar(&data, UInt16(name.count), 0, nil, nil, name.baseAddress, DATA_TYPE_STRING, $0.baseAddress, $0.count)
            }

            #expect(data == [
                11, // OmDataType_t: 11 = DATA_TYPE_STRING
                4, // OmCompression_t: 4 = COMPRESSION_NONE
                4, 0, // Size of name
                0, 0, 0, 0, // Children count
                13, 0, 0, 0, 0, 0, 0, 0, // stringSize
                72, 101, 108, 108, 111, 44, 32, 87, 111, 114, 108, 100, 33, // "Hello, World!"
                110, 97, 109, 101 // "name"
            ])

            let omvariable = om_variable_init(data)
            #expect(om_variable_get_type(omvariable) == DATA_TYPE_STRING)
            #expect(om_variable_get_children_count(omvariable) == 0)
            var ptr = UnsafeMutableRawPointer(bitPattern: 0)
            var size: UInt64 = 0
            #expect(om_variable_get_scalar(omvariable, &ptr, &size) == ERROR_OK)

            let buffer = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr!), count: Int(size), deallocator: .none)
            let outString = String(data: buffer, encoding: .utf8)
            #expect(outString == "Hello, World!")
        })
    }

    @Test func variableNone() {
        var name = "name"
        name.withUTF8({ name in
            let sizeScalar = om_variable_write_scalar_size(UInt16(name.count), 0, DATA_TYPE_NONE, 0)
            #expect(sizeScalar == 12) // 8 (header) + 4 (name length) + 0 (no value)

            var data = [UInt8](repeating: 255, count: sizeScalar)
            // No value parameter needed for DATA_TYPE_NONE
            om_variable_write_scalar(&data, UInt16(name.count), 0, nil, nil, name.baseAddress, DATA_TYPE_NONE, nil, 0)
            #expect(data == [0, 4, 4, 0, 0, 0, 0, 0, 110, 97, 109, 101])

            let omvariable = om_variable_init(data)
            #expect(om_variable_get_type(omvariable) == DATA_TYPE_NONE)
            #expect(om_variable_get_children_count(omvariable) == 0)

            // For DATA_TYPE_NONE, attempting to get scalar value should return ERROR_INVALID_DATA_TYPE
            var ptr = UnsafeMutableRawPointer(bitPattern: 0)
            var size: UInt64 = 0
            #expect(om_variable_get_scalar(omvariable, &ptr, &size) == ERROR_INVALID_DATA_TYPE)
        })
    }

    @Test func testReadNoneVariable() async throws {
        let inMemoryBackend = DataAsClass(data: Data())
        let fileWriter = OmFileWriter(fn: inMemoryBackend, initialCapacity: 8)

        // Write a regular variable
        let intVar = try fileWriter.write(value: Int32(42), name: "attribute", children: [])

        // Write a None type to indicate some type of group
        let groupVar = try fileWriter.writeNone(name: "group", children: [intVar])

        try fileWriter.writeTrailer(rootVariable: groupVar)

        // Read the file
        let read = try await OmFileReader(fn: inMemoryBackend)

        // Verify the group variable
        #expect(read.getName() == "group")
        #expect(read.dataType == .none)

        // Get the child variable, which is an attribute
        let child = try await read.getChild(0)!
        #expect(child.getName() == "attribute")
        #expect(child.dataType == .int32)
        #expect(child.readScalar() == Int32(42))
    }

    @Test func countNaNChunksC() {
        let dimensions: [UInt64] = [3, 5]
        let chunks: [UInt64] = [1, 2]
        dimensions.withUnsafeBufferPointer { dimensions in
            chunks.withUnsafeBufferPointer { chunks in
                var encoder = OmEncoder_t()
                #expect(om_encoder_init(&encoder, 1, 0, COMPRESSION_PFOR_DELTA2D,
                                        DATA_TYPE_FLOAT_ARRAY, dimensions.baseAddress, chunks.baseAddress, 2) == ERROR_OK)
                var count: UInt64 = 99
                // A region ending in a partial edge chunk, starting midway through a row.
                #expect(om_encoder_count_nan_chunks(&encoder, [1, 3], 2, 4, &count) == ERROR_OK)
                #expect(count == 2)
                // Errors must leave the caller's result unchanged.
                #expect(om_encoder_count_nan_chunks(&encoder, [2, 2], 2, 0, &count) == ERROR_INVALID_CHUNK_DIMENSIONS)
                #expect(om_encoder_count_nan_chunks(&encoder, [1, 2], 2, 9, &count) == ERROR_INVALID_CHUNK_DIMENSIONS)
                #expect(om_encoder_count_nan_chunks(&encoder, [1, 2], 2, UInt64.max, &count) == ERROR_INVALID_CHUNK_DIMENSIONS)
                #expect(om_encoder_count_nan_chunks(&encoder, [1], 1, 0, &count) == ERROR_INVALID_DIMENSIONS)
                #expect(count == 2)
                encoder.data_type = UInt8(DATA_TYPE_INT32_ARRAY.rawValue)
                #expect(om_encoder_count_nan_chunks(&encoder, [1, 5], 2, 0, &count) == ERROR_INVALID_DATA_TYPE)
                #expect(count == 2)
            }
        }
    }

    @Test func writeNaN() async throws {
        let backend = DataAsClass(data: Data())
        let fileWriter = OmFileWriter(fn: backend, initialCapacity: 8)
        let writer = try fileWriter.prepareArray(
            type: Float.self, dimensions: [3, 5], chunkDimensions: [1, 2],
            compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0
        )
        #expect(throws: OmFileFormatSwiftError.self) { try writer.writeNaN(arrayDimensions: [1]) }
        #expect(throws: OmFileFormatSwiftError.self) { try writer.writeNaN(arrayDimensions: [1, 0]) }
        #expect(throws: OmFileFormatSwiftError.self) { try writer.writeNaN(arrayDimensions: [1, 3]) }
        #expect(throws: OmFileFormatSwiftError.self) { try writer.writeNaN(arrayDimensions: [2, 2]) }
        let bytesBefore = writer.buffer.totalBytesWritten
        try writer.writeNaN(arrayDimensions: [1, 5])
        #expect(writer.buffer.totalBytesWritten == bytesBefore)
        try writer.writeData(array: [1, 2], arrayDimensions: [1, 2])
        try writer.writeNaN(arrayDimensions: [1, 3])
        try writer.writeData(array: [3, 4, 5, 6, 7], arrayDimensions: [1, 5])
        #expect(throws: OmFileFormatSwiftError.self) { try writer.writeNaN(arrayDimensions: [1, 2]) }
        let metadata = try writer.finalise()
        let variable = try fileWriter.write(array: metadata, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)
        let reader = try await OmFileReader(fn: backend).asArray(of: Float.self)!
        let result = try await reader.read()
        #expect(result[0..<5].allSatisfy { $0.isNaN })
        #expect(Array(result[5..<7]) == [1, 2])
        #expect(result[7..<10].allSatisfy { $0.isNaN })
        #expect(Array(result[10..<15]) == [3, 4, 5, 6, 7])
    }

    @Test func allNaNChunks() async throws {
        for compression in [OmCompressionType.pfor_delta2d_int16, .pfor_delta2d_int16_logarithmic, .pfor_delta2d, .fpx_xor2d] {
            try await checkNaNChunks(type: Float.self, compression: compression)
        }
        for compression in [OmCompressionType.pfor_delta2d, .fpx_xor2d] {
            try await checkNaNChunks(type: Double.self, compression: compression)
        }
    }

    private func checkNaNChunks<T: OmFileArrayDataTypeProtocol & BinaryFloatingPoint>(
        type: T.Type, compression: OmCompressionType
    ) async throws {
        // Includes consecutive empty chunks, mixed chunks, and a partial edge
        // chunk, crossing the 64-entry LUT block boundary.
        for allEmpty in [false, true] {
            let data: [T] = (0..<135).map { i in
                allEmpty || i / 2 % 4 < 2 ? T.nan : T(9)
            }
            let backend = DataAsClass(data: Data())
            let fileWriter = OmFileWriter(fn: backend, initialCapacity: 8)
            let writer = try fileWriter.prepareArray(
                type: T.self, dimensions: [3, 45], chunkDimensions: [1, 2],
                compression: compression, scale_factor: 10, add_offset: 0
            )
            if allEmpty {
                try writer.writeNaN(arrayDimensions: [3, 45])
            } else {
                try writer.writeData(array: data)
            }
            let metadata = try writer.finalise()
            if allEmpty {
                #expect(metadata.lutOffset == UInt64(om_header_write_size()))
            }
            let variable = try fileWriter.write(array: metadata, name: "data", children: [])
            try fileWriter.writeTrailer(rootVariable: variable)
            // Reject zero-byte backend requests, as HTTP Range readers do.
            let reader = try await OmFileReader(fn: SuspendingBackend(data: backend.data)).asArray(of: T.self)!
            try await reader.willNeed(range: [0..<3, 0..<45])
            let decoded = try await reader.read()
            #expect(zip(decoded, data).allSatisfy { $0.isNaN ? $1.isNaN : $0 == $1 })
            let concurrent = try await reader.readConcurrent(range: [0..<3, 0..<45])
            #expect(zip(concurrent, data).allSatisfy { $0.isNaN ? $1.isNaN : $0 == $1 })
            let subset = try await reader.read(range: [0..<3, 1..<4])
            let expected = (0..<3).flatMap { Array(data[($0 * 45 + 1)..<($0 * 45 + 4)]) }
            #expect(zip(subset, expected).allSatisfy { $0.isNaN ? $1.isNaN : $0 == $1 })
        }
    }

    @Test func inMemory() async throws {
        let inMemoryBackend = DataAsClass(data: Data())
        let fileWriter = OmFileWriter(fn: inMemoryBackend, initialCapacity: 8)

        let data: [Float] = [0.0, 5.0, 2.0, 3.0, 2.0, 5.0, 6.0, 2.0, 8.0, 3.0, 10.0, 14.0, 12.0, 15.0, 14.0, 15.0, 66.0, 17.0, 12.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0]

        let writer = try fileWriter.prepareArray(
            type: Float.self,
            dimensions: [1,UInt64(data.count)],
            chunkDimensions: [1,10],
            compression: .pfor_delta2d_int16,
            scale_factor: 1,
            add_offset: 0
        )

        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        #expect(inMemoryBackend.count == 136)
        let read = try await OmFileReader(fn: inMemoryBackend).asArray(of: Float.self)!
        let a = try await read.read(range: [0..<1, 0..<UInt64(data.count)])
        #expect(a == data)
    }

    /// Make sure the last chunk has the correct number of chunks
    /*@Test func writeMoreDataThenExpected() throws {
        let file = "writeMoreDataThenExpected.om"
        try FileManager.default.removeItemIfExists(at: file)
        #expect(throws: (any Error).self) { try OmFileWriter(dim0: 5, dim1: 5, chunk0: 2, chunk1: 2).write(file: file, compressionType: .pfor_delta2d_int16, scalefactor: 1, overwrite: false, supplyChunk: { dim0pos in
            if dim0pos == 0 {
                return ArraySlice((0..<10).map({ Float($0) }))
            }
            if dim0pos == 2 {
                return ArraySlice((10..<20).map({ Float($0) }))
            }
            if dim0pos == 4 {
                // Here it is now 30 instead of 25
                return ArraySlice((20..<30).map({ Float($0) }))
            }
            fatalError("Not expected")
        }) }
        try FileManager.default.removeItem(atPath: "\(file)~")
    }*/

    @Test func writeLarge() async throws {
        let file = "writeLarge.om"
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }

        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)
        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: [100,100,10], chunkDimensions: [2,2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        let data = (0..<100000).map({Float($0 % 10000)})
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let read = try await OmFileReader(fn: readFn).asArray(of: Float.self)!

        let a1 = try await read.read(range: [50..<51, 20..<21, 1..<2])
        #expect(a1 == [201.0])

        let a = try await read.readConcurrent(range: [0..<100, 0..<100, 0..<10])
        #expect(a == data)

        #expect(readFn.count == 154176)
        //let hex = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: readFn.getData(offset: 0, count: readFn.count)), count: readFn.count, deallocator: .none)
        //XCTAssertEqual(hex, "awfawf")
    }

    @Test func writeLargeAsync() async throws {
        let file = "writeLargeAsync.om"
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }

        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)
        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: [100,100,10], chunkDimensions: [2,2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        let data = (0..<100000).map({Float($0 % 10000)})
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        /// Note: The mmap and file backends do not use asynchronous IO
        let read = try await OmFileReader(file: file).asArray(of: Float.self)!
        // let read = try await OmFileReader(mmapFile: file).asArray(of: Float.self)!

        let a1 = try await read.read(range: [50..<51, 20..<21, 1..<2])
        #expect(a1 == [201.0])

        let a = try await read.readConcurrent(range: [0..<100, 0..<100, 0..<10])
        #expect(a == data)

        #expect(read.fn.count == 154176)
        //let hex = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: readFn.getData(offset: 0, count: readFn.count)), count: readFn.count, deallocator: .none)
        //XCTAssertEqual(hex, "awfawf")
    }

    @Test func writeChunks() async throws {
        let file = "writeChunks.om"
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: [5,5], chunkDimensions: [2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        // Directly feed individual chunks
        try writer.writeData(array: [0.0, 1.0, 5.0, 6.0], arrayDimensions: [2,2])
        try writer.writeData(array: [2.0, 3.0, 7.0, 8.0], arrayDimensions: [2,2])
        try writer.writeData(array: [4.0, 9.0], arrayDimensions: [2,1])
        try writer.writeData(array: [10.0, 11.0, 15.0, 16.0], arrayDimensions: [2,2])
        try writer.writeData(array: [12.0, 13.0, 17.0, 18.0], arrayDimensions: [2,2])
        try writer.writeData(array: [14.0, 19.0], arrayDimensions: [2,1])
        try writer.writeData(array: [20.0, 21.0], arrayDimensions: [1,2])
        try writer.writeData(array: [22.0, 23.0], arrayDimensions: [1,2])
        try writer.writeData(array: [24.0], arrayDimensions: [1,1])
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let read = try await OmFileReader(fn: readFn).asArray(of: Float.self)!

        let a = try await read.read(range: [0..<5, 0..<5])
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        #expect(readFn.count == 144)
        //let bytes = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: readFn.getData(offset: 0, count: readFn.count)), count: readFn.count, deallocator: .none).map{UInt8($0)}
        // difference on x86 and ARM cause by the underlying compression
        //XCTAssertTrue(bytes == [79, 77, 3, 0, 4, 130, 0, 2, 3, 34, 0, 4, 194, 2, 10, 4, 178, 0, 12, 4, 242, 0, 14, 197, 17, 20, 194, 2, 22, 194, 2, 24, 3, 3, 228, 200, 109, 1, 0, 0, 20, 0, 4, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 100, 97, 116, 97, 0, 0, 0, 0, 79, 77, 3, 0, 0, 0, 0, 0, 40, 0, 0, 0, 0, 0, 0, 0, 76, 0, 0, 0, 0, 0, 0, 0] || bytes == [79, 77, 3, 0, 4, 130, 64, 2, 3, 34, 16, 4, 194, 2, 10, 4, 178, 64, 12, 4, 242, 64, 14, 197, 17, 20, 194, 2, 22, 194, 2, 24, 3, 3, 228, 200, 109, 1, 0, 0, 20, 0, 4, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 100, 97, 116, 97, 0, 0, 0, 0, 79, 77, 3, 0, 0, 0, 0, 0, 40, 0, 0, 0, 0, 0, 0, 0, 76, 0, 0, 0, 0, 0, 0, 0])
    }

    /// The decoder keeps pointers to the read offset, count and target cube. They must stay valid while a backend suspends between reads.
    /// Without the fix, reads failed in release builds of a package using this one, but not in this package's own builds
    @Test func readWithSuspendingBackend() async throws {
        let data = (0..<20 * 30 * 8).map { Float($0 % 1000) / 20 }
        let file = "readWithSuspendingBackend.om"
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 1024)
        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: [20, 30, 8], chunkDimensions: [1, 7, 8], compression: .pfor_delta2d_int16, scale_factor: 20, add_offset: 0)
        try writer.writeData(array: data)
        let variable = try fileWriter.write(array: try writer.finalise(), name: "", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)
        try fn.close()

        let expected = (5..<11).flatMap { y in (10..<20).flatMap { x in (0..<8).map { data[(y * 30 + x) * 8 + $0] } } }
        let read = try await OmFileReader(fn: SuspendingBackend(data: try #require(FileManager.default.contents(atPath: file)))).asArray(of: Float.self, io_size_max: 512, io_size_merge: 64)!
        #expect(try await read.read() == data)
        try await read.willNeed(range: [5..<11, 10..<20, 0..<8])
        let prepared = try await read.readPrepared(range: [5..<11, 10..<20, 0..<8])
        for _ in 0..<5 {
            #expect(try await prepared.read() == expected)
            #expect(try await read.read(range: [5..<11, 10..<20, 0..<8]) == expected)
            #expect(try await read.readConcurrent(range: [5..<11, 10..<20, 0..<8]) == expected)
            let into = UnsafeMutableBufferPointer<Float>.allocate(capacity: expected.count)
            defer { into.deallocate() }
            into.initialize(repeating: .nan)
            try await read.read(into: into.baseAddress!, range: [5..<11, 10..<20, 0..<8], intoCubeOffset: [0, 0, 0], intoCubeDimension: [6, 10, 8])
            #expect(Array(into) == expected)
            into.initialize(repeating: .nan)
            try await read.readConcurrent(into: into.baseAddress!, range: [5..<11, 10..<20, 0..<8], intoCubeOffset: [0, 0, 0], intoCubeDimension: [6, 10, 8])
            #expect(Array(into) == expected)
        }
    }

    @Test func offsetWrite() async throws {
        let file = "offsetWrite.om"
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: [5,5], chunkDimensions: [2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        /// Deliberately add NaN on all positions that should not be written to the file. Only the inner 5x5 array is written
        let data = [.nan, .nan, .nan, .nan, .nan, .nan, .nan, .nan, Float(0.0), 1.0, 2.0, 3.0, 4.0, .nan, .nan, 5.0, 6.0, 7.0, 8.0, 9.0, .nan, .nan, 10.0, 11.0, 12.0, 13.0, 14.0, .nan, .nan, 15.0, 16.0, 17.0, 18.0, 19.0, .nan, .nan, 20.0, 21.0, 22.0, 23.0, 24.0, .nan, .nan, .nan, .nan, .nan, .nan, .nan, .nan]
        try writer.writeData(array: data, arrayDimensions: [7,7], arrayOffset: [1, 1], arrayCount: [5, 5])

        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let readFile = try await OmFileReader(fn: readFn)
        let read = readFile.asArray(of: Float.self)!
        #expect(readFile.dataType == .float_array)
        #expect(read.compression == .pfor_delta2d_int16)
        #expect(read.scaleFactor == 1)
        #expect(read.addOffset == 0)
        #expect(read.getDimensionsCount() == 2)
        let dimensions: InlineArray<2, UInt64> = read.getDimensionsInline()
        #expect(dimensions[0] == 5)
        #expect(dimensions[1] == 5)
        let chunks: InlineArray<2, UInt64> = read.getChunkDimensionsInline()
        #expect(chunks[0] == 2)
        #expect(chunks[1] == 2)

        let a = try await read.read(range: [0..<5, 0..<5])
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])
    }

    @Test func write3D() async throws {
        let file = "write3D.om"

        let dims = [UInt64(3),3,3]
        let data = [Float(0.0), 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0, 25.0, 26.0]

        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: dims, chunkDimensions: [2,2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()

        let int32Attribute = try fileWriter.write(value: Int32(12323154), name: "int32", children: [])
        let doubleAttribute = try fileWriter.write(value: Double(12323154), name: "double", children: [])
        let stringAttribute = try fileWriter.write(value: String("my_attribute"), name: "string", children: [])
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [int32Attribute, doubleAttribute, stringAttribute])

        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let readFile = try await OmFileReader(fn: readFn)
        let read = readFile.asArray(of: Float.self)!

        #expect(readFile.numberOfChildren == 3)
        let child = try await readFile.getChild(0)!
        #expect(child.readScalar() == Int32(12323154))
        #expect(child.getName() == "int32")
        let child2 = try await readFile.getChild(1)!
        #expect(child2.readScalar() == Double(12323154))
        #expect(child2.getName() == "double")
        let child3 = try await readFile.getChild(2)!
        let targetString: String = "my_attribute"
        #expect(child3.readScalar() == targetString)
        #expect(child3.getName() == "string")
        try await #expect(readFile.getChild(3) == nil)

        let a = try await read.read(range: [0..<3, 0..<3, 0..<3])
        #expect(a == data)

        // single index
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                for z in 0..<dims[2] {
                    await #expect(try read.read(range: [x..<x+1, y..<y+1, z..<z+1]) == [Float(x*3*3 + y*3 + z)])
                }
            }
        }

        // Ensure written bytes are correct
        #expect(readFn.count == 296)
        let bytes = try readFn.getData(offset: 0, count: readFn.count).map{UInt8($0)}
        #expect(bytes[0..<3] == [79, 77, 3])
        #expect(bytes[3..<8] == [0, 3, 34, 140, 2]) // chunk
        #expect(bytes[8..<12] == [2, 3, 114, 1] || bytes[8..<12] == [2, 3, 114, 141]) // difference on x86 and ARM cause by the underlying compression
        #expect(bytes[12..<16] == [6, 3, 34, 0] || bytes[12..<16] == [6, 3, 34, 140]) // chunk
        #expect(bytes[16..<19] == [8, 194, 2]) // chunk
        #expect(bytes[19..<23] == [18, 5, 226, 3]) // chunk
        #expect(bytes[23..<26] == [20, 198, 33]) // chunk
        #expect(bytes[26..<29] == [24, 194, 2]) // chunk
        #expect(bytes[29..<30] == [26]) // chunk // chunk
        #expect(bytes[30..<35] == [3, 3, 37, 199, 45]) // lut
        #expect(bytes[35..<40] == [0, 0, 0, 0, 0]) // zero padding
        #expect(bytes[40..<40+17] == [5, 4, 5, 0, 0, 0, 0, 0, 82, 9, 188, 0, 105, 110, 116, 51, 50]) // scalar int32
        #expect(bytes[65..<65+22] == [4, 6, 0, 0, 0, 0, 0, 0, 0, 0, 64, 42, 129, 103, 65, 100, 111, 117, 98, 108, 101, 0]) // scalar double
        #expect(bytes[88..<88+34] == [11, 4, 6, 0, 0, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 109, 121, 95, 97, 116, 116, 114, 105, 98, 117, 116, 101, 115, 116, 114, 105, 110, 103]) // scalar string
        #expect(bytes[128..<128+140] == [20, 0, 4, 0, 3, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0, 0, 0, 17, 0, 0, 0, 0, 0, 0, 0, 22, 0, 0, 0, 0, 0, 0, 0, 34, 0, 0, 0, 0, 0, 0, 0, 40, 0, 0, 0, 0, 0, 0, 0, 64, 0, 0, 0, 0, 0, 0, 0, 88, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 100, 97, 116, 97]) // array meta
        #expect(bytes[272..<296] == [79, 77, 3, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0, 0, 0, 0, 140, 0, 0, 0, 0, 0, 0, 0]) // trailer

        // Test interpolation
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.5, dim0Y: 0, dim0YFraction: 0.5, dim0Nx: 3, dim1: 0..<3) == [6.0, 7.0, 8.0])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 3, dim1: 0..<3) == [2.1, 3.1000001, 4.1])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.9, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 3, dim1: 0..<3) == [4.5, 5.5, 6.5])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 3, dim1: 0..<3) == [8.4, 9.4, 10.400001])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.8, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 3, dim1: 0..<3) == [10.5, 11.5, 12.5])
    }

    @Test func writev3() async throws {
        let file = "writev3.om"
        let dims = [UInt64(5),5]
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: dims, chunkDimensions: [2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        let data = [Float(0.0), 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0]
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let read = try await OmFileReader(fn: readFn).asArray(of: Float.self)!


        let a = try await read.read(range: [0..<5, 0..<5])
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        // single index
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                await #expect(try read.read(range: [x..<x+1, y..<y+1]) == [Float(x*5 + y)])
            }
        }

        // Read into an existing array with an offset
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                var r = [Float](repeating: .nan, count: 9)
                try await read.read(into: &r, range: [x..<x+1, y..<y+1], intoCubeOffset: [1,1], intoCubeDimension: [3,3])
                #expect(r.testSimilar([Float.nan, .nan, .nan, .nan, Float(x*5 + y), .nan, .nan, .nan, .nan]))
            }
        }

        // 2x in fast dim
        for x in 0..<dims[0] {
            for y in 0..<dims[1]-1 {
                await #expect(try read.read(range: [x..<x+1, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1)])
            }
        }

        // 2x in slow dim
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1] {
                await #expect(try read.read(range: [x..<x+2, y..<y+1]) == [Float(x*5 + y), Float((x+1)*5 + y)])
            }
        }

        // 2x2
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1]-1 {
                await #expect(try read.read(range: [x..<x+2, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1), Float((x+1)*5 + y), Float((x+1)*5 + y + 1)])
            }
        }
        // 3x3
        for x in 0..<dims[0]-2 {
            for y in 0..<dims[1]-2 {
                await #expect(try read.read(range: [x..<x+3, y..<y+3]) == [Float(x*5 + y), Float(x*5 + y + 1), Float(x*5 + y + 2), Float((x+1)*5 + y), Float((x+1)*5 + y + 1),  Float((x+1)*5 + y + 2), Float((x+2)*5 + y), Float((x+2)*5 + y + 1),  Float((x+2)*5 + y + 2)])
            }
        }

        // 1x5
        for x in 0..<dims[1] {
            await #expect(try read.read(range: [x..<x+1, 0..<5]) == [Float(x*5), Float(x*5+1), Float(x*5+2), Float(x*5+3), Float(x*5+4)])
        }

        // 5x1
        for x in 0..<dims[0] {
            await #expect(try read.read(range: [0..<5, x..<x+1]) == [Float(x), Float(x+5), Float(x+10), Float(x+15), Float(x+20)])
        }

        #expect(readFn.count == 144)
        let bytes = try readFn.getData(offset: 0, count: readFn.count).map{UInt8($0)}
        #expect(bytes == [79, 77, 3, 0, 4, 130, 0, 2, 3, 34, 0, 4, 194, 2, 10, 4, 178, 0, 12, 4, 242, 0, 14, 197, 17, 20, 194, 2, 22, 194, 2, 24, 3, 3, 228, 200, 109, 1, 0, 0, 20, 0, 4, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 100, 97, 116, 97, 0, 0, 0, 0, 79, 77, 3, 0, 0, 0, 0, 0, 40, 0, 0, 0, 0, 0, 0, 0, 76, 0, 0, 0, 0, 0, 0, 0])

        // test interpolation
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.5, dim0Y: 0, dim0YFraction: 0.5, dim0Nx: 2, dim1: 0..<5) == [7.5, 8.5, 9.5, 10.5, 11.5])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 2, dim1: 0..<5) == [2.5, 3.4999998, 4.5, 5.5, 6.5])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.9, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 2, dim1: 0..<5) == [6.5, 7.5, 8.5, 9.5, 10.5])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 2, dim1: 0..<5) == [9.5, 10.499999, 11.499999, 12.5, 13.499999])
        await #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.8, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 2, dim1: 0..<5) == [12.999999, 14.0, 15.0, 16.0, 17.0])
    }

    @Test func writev3MaxIOLimit() async throws {
        let file = "writev3MaxIOLimit.om"
        let dims = [UInt64(5),5]
        let fn = try FileHandle.createNewFile(file: file, overwrite: true)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

        let writer = try fileWriter.prepareArray(type: Float.self, dimensions: dims, chunkDimensions: [2,2], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)

        let data = [Float(0.0), 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0]
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
        let read = try await OmFileReader(fn: readFn).asArray(of: Float.self, io_size_max: 0, io_size_merge: 0)!


        let a = try await read.read(range: [0..<5, 0..<5])
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        // single index
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                await #expect(try read.read(range: [x..<x+1, y..<y+1]) == [Float(x*5 + y)])
            }
        }

        // Read into an existing array with an offset
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                var r = [Float](repeating: .nan, count: 9)
                try await read.read(into: &r, range: [x..<x+1, y..<y+1], intoCubeOffset: [1,1], intoCubeDimension: [3,3])
                #expect(r.testSimilar([Float.nan, .nan, .nan, .nan, Float(x*5 + y), .nan, .nan, .nan, .nan]))
            }
        }

        // 2x in fast dim
        for x in 0..<dims[0] {
            for y in 0..<dims[1]-1 {
                await #expect(try read.read(range: [x..<x+1, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1)])
            }
        }

        // 2x in slow dim
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1] {
                await #expect(try read.read(range: [x..<x+2, y..<y+1]) == [Float(x*5 + y), Float((x+1)*5 + y)])
            }
        }

        // 2x2
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1]-1 {
                await #expect(try read.read(range: [x..<x+2, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1), Float((x+1)*5 + y), Float((x+1)*5 + y + 1)])
            }
        }
        // 3x3
        for x in 0..<dims[0]-2 {
            for y in 0..<dims[1]-2 {
                await #expect(try read.read(range: [x..<x+3, y..<y+3]) == [Float(x*5 + y), Float(x*5 + y + 1), Float(x*5 + y + 2), Float((x+1)*5 + y), Float((x+1)*5 + y + 1),  Float((x+1)*5 + y + 2), Float((x+2)*5 + y), Float((x+2)*5 + y + 1),  Float((x+2)*5 + y + 2)])
            }
        }

        // 1x5
        for x in 0..<dims[1] {
            await #expect(try read.read(range: [x..<x+1, 0..<5]) == [Float(x*5), Float(x*5+1), Float(x*5+2), Float(x*5+3), Float(x*5+4)])
        }

        // 5x1
        for x in 0..<dims[0] {
            await #expect(try read.read(range: [0..<5, x..<x+1]) == [Float(x), Float(x+5), Float(x+10), Float(x+15), Float(x+20)])
        }
    }

    /*@Test func oldWriterNewReader() throws {
        let file = "oldWriterNewReader.om"
        try FileManager.default.removeItemIfExists(at: file)

        let fn = try OmFileWriter(dim0: 5, dim1: 5, chunk0: 2, chunk1: 2).write(file: file, compressionType: .pfor_delta2d_int16, scalefactor: 1, overwrite: false, supplyChunk: { dim0pos in

            if dim0pos == 0 {
                return ArraySlice((0..<10).map({ Float($0) }))
            }
            if dim0pos == 2 {
                return ArraySlice((10..<20).map({ Float($0) }))
            }
            if dim0pos == 4 {
                return ArraySlice((20..<25).map({ Float($0) }))
            }
            fatalError("Not expected")
        })

        let io_size_max: UInt64 = 1000000
        let io_size_merge: UInt64 = 100000

        let read = try OmFileReader(fn: try MmapFile(fn: fn)).asArray(of: Float.self, io_size_max: io_size_max, io_size_merge: io_size_merge)!
        let dims = read.getDimensions()
        let a = try read.read(range: [0..<5, 0..<5])
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        // single index
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                #expect(try read.read(range: [x..<x+1, y..<y+1]) == [Float(x*5 + y)])
            }
        }

        // Read into an existing array with an offset
        for x in 0..<dims[0] {
            for y in 0..<dims[1] {
                var r = [Float](repeating: .nan, count: 9)
                try r.withUnsafeMutableBufferPointer({
                    try read.read(into: $0.baseAddress!, range: [x..<x+1, y..<y+1], intoCubeOffset: [1,1], intoCubeDimension: [3,3])
                })
                #expect(r.testSimilar([Float.nan, .nan, .nan, .nan, Float(x*5 + y), .nan, .nan, .nan, .nan]))
            }
        }

        // 2x in fast dim
        for x in 0..<dims[0] {
            for y in 0..<dims[1]-1 {
                #expect(try read.read(range: [x..<x+1, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1)])
            }
        }

        // 2x in slow dim
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1] {
                #expect(try read.read(range: [x..<x+2, y..<y+1]) == [Float(x*5 + y), Float((x+1)*5 + y)])
            }
        }

        // 2x2
        for x in 0..<dims[0]-1 {
            for y in 0..<dims[1]-1 {
                #expect(try read.read(range: [x..<x+2, y..<y+2]) == [Float(x*5 + y), Float(x*5 + y + 1), Float((x+1)*5 + y), Float((x+1)*5 + y + 1)])
            }
        }
        // 3x3
        for x in 0..<dims[0]-2 {
            for y in 0..<dims[1]-2 {
                #expect(try read.read(range: [x..<x+3, y..<y+3]) == [Float(x*5 + y), Float(x*5 + y + 1), Float(x*5 + y + 2), Float((x+1)*5 + y), Float((x+1)*5 + y + 1),  Float((x+1)*5 + y + 2), Float((x+2)*5 + y), Float((x+2)*5 + y + 1),  Float((x+2)*5 + y + 2)])
            }
        }

        // 1x5
        for x in 0..<dims[1] {
            #expect(try read.read(range: [x..<x+1, 0..<5]) == [Float(x*5), Float(x*5+1), Float(x*5+2), Float(x*5+3), Float(x*5+4)])
        }

        // 5x1
        for x in 0..<dims[0] {
            #expect(try read.read(range: [0..<5, x..<x+1]) == [Float(x), Float(x+5), Float(x+10), Float(x+15), Float(x+20)])
        }
        try FileManager.default.removeItem(atPath: file)
    }*/


    /*@Test func write() throws {
        let file = "write.om"
        try FileManager.default.removeItemIfExists(at: file)

        try OmFileWriter(dim0: 5, dim1: 5, chunk0: 2, chunk1: 2).write(file: file, compressionType: .pfor_delta2d_int16, scalefactor: 1, overwrite: false, supplyChunk: { dim0pos in

            if dim0pos == 0 {
                return ArraySlice((0..<10).map({ Float($0) }))
            }
            if dim0pos == 2 {
                return ArraySlice((10..<20).map({ Float($0) }))
            }
            if dim0pos == 4 {
                return ArraySlice((20..<25).map({ Float($0) }))
            }
            fatalError("Not expected")
        })

        let read = try OmFileReader(file: file)
        let a = try read.read(dim0Slow: 0..<5, dim1: 0..<5)
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        // single index
        for x in 0..<read.dim0 {
            for y in 0..<read.dim1 {
                #expect(try read.read(dim0Slow: x..<x+1, dim1: y..<y+1) == [Float(x*5 + y)])
            }
        }

        // 2x in fast dim
        for x in 0..<read.dim0 {
            for y in 0..<read.dim1-1 {
                #expect(try read.read(dim0Slow: x..<x+1, dim1: y..<y+2) == [Float(x*5 + y), Float(x*5 + y + 1)])
            }
        }

        // 2x in slow dim
        for x in 0..<read.dim0-1 {
            for y in 0..<read.dim1 {
                #expect(try read.read(dim0Slow: x..<x+2, dim1: y..<y+1) == [Float(x*5 + y), Float((x+1)*5 + y)])
            }
        }

        // 2x2
        for x in 0..<read.dim0-1 {
            for y in 0..<read.dim1-1 {
                #expect(try read.read(dim0Slow: x..<x+2, dim1: y..<y+2) == [Float(x*5 + y), Float(x*5 + y + 1), Float((x+1)*5 + y), Float((x+1)*5 + y + 1)])
            }
        }
        // 3x3
        for x in 0..<read.dim0-2 {
            for y in 0..<read.dim1-2 {
                #expect(try read.read(dim0Slow: x..<x+3, dim1: y..<y+3) == [Float(x*5 + y), Float(x*5 + y + 1), Float(x*5 + y + 2), Float((x+1)*5 + y), Float((x+1)*5 + y + 1),  Float((x+1)*5 + y + 2), Float((x+2)*5 + y), Float((x+2)*5 + y + 1),  Float((x+2)*5 + y + 2)])
            }
        }

        // 1x5
        for x in 0..<read.dim1 {
            #expect(try read.read(dim0Slow: x..<x+1, dim1: 0..<5) == [Float(x*5), Float(x*5+1), Float(x*5+2), Float(x*5+3), Float(x*5+4)])
        }

        // 5x1
        for x in 0..<read.dim0 {
            #expect(try read.read(dim0Slow: 0..<5, dim1: x..<x+1) == [Float(x), Float(x+5), Float(x+10), Float(x+15), Float(x+20)])
        }

        // test interpolation
        #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.5, dim0Y: 0, dim0YFraction: 0.5, dim0Nx: 2, dim1: 0..<5) == [7.5, 8.5, 9.5, 10.5, 11.5])
        #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 2, dim1: 0..<5) == [2.5, 3.4999998, 4.5, 5.5, 6.5])
        #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.9, dim0Y: 0, dim0YFraction: 0.2, dim0Nx: 2, dim1: 0..<5) == [6.5, 7.5, 8.5, 9.5, 10.5])
        #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.1, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 2, dim1: 0..<5) == [9.5, 10.499999, 11.499999, 12.5, 13.499999])
        #expect(try read.readInterpolated(dim0X: 0, dim0XFraction: 0.8, dim0Y: 0, dim0YFraction: 0.9, dim0Nx: 2, dim1: 0..<5) == [12.999999, 14.0, 15.0, 16.0, 17.0])
        try FileManager.default.removeItem(atPath: file)
    }*/

    /*@Test func naN() throws {
        let file = "naN.om"
        try FileManager.default.removeItemIfExists(at: file)

        let data = (0..<(5*5)).map({ val in Float.nan })
        try OmFileWriter(dim0: 5, dim1: 5, chunk0: 5, chunk1: 5).write(file: file, compressionType: .pfor_delta2d_int16, scalefactor: 1, all: data)

        let read = try OmFileReader(file: file)
        let data2 = try read.read(dim0Slow: nil, dim1: nil)
        print(data2)
        #expect(try read.read(dim0Slow: 1..<2, dim1: 1..<2)[0].isNaN)
        try FileManager.default.removeItem(atPath: file)
    }*/

    /*@Test func writeFpx() throws {
        let file = "writeFpx.om"
        try FileManager.default.removeItemIfExists(at: file)

        try OmFileWriter(dim0: 5, dim1: 5, chunk0: 2, chunk1: 2).write(file: file, compressionType: .fpx_xor2d, scalefactor: 1, overwrite: false, supplyChunk: { dim0pos in

            if dim0pos == 0 {
                return ArraySlice((0..<10).map({ Float($0) }))
            }
            if dim0pos == 2 {
                return ArraySlice((10..<20).map({ Float($0) }))
            }
            if dim0pos == 4 {
                return ArraySlice((20..<25).map({ Float($0) }))
            }
            fatalError("Not expected")
        })

        let read = try OmFileReader(file: file)
        let a = try read.read(dim0Slow: 0..<5, dim1: 0..<5)
        #expect(a == [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0])

        // single index
        for x in 0..<read.dim0 {
            for y in 0..<read.dim1 {
                #expect(try read.read(dim0Slow: x..<x+1, dim1: y..<y+1) == [Float(x*5 + y)])
            }
        }

        // 2x in fast dim
        for x in 0..<read.dim0 {
            for y in 0..<read.dim1-1 {
                #expect(try read.read(dim0Slow: x..<x+1, dim1: y..<y+2) == [Float(x*5 + y), Float(x*5 + y + 1)])
            }
        }

        // 2x in slow dim
        for x in 0..<read.dim0-1 {
            for y in 0..<read.dim1 {
                #expect(try read.read(dim0Slow: x..<x+2, dim1: y..<y+1) == [Float(x*5 + y), Float((x+1)*5 + y)])
            }
        }

        // 2x2
        for x in 0..<read.dim0-1 {
            for y in 0..<read.dim1-1 {
                #expect(try read.read(dim0Slow: x..<x+2, dim1: y..<y+2) == [Float(x*5 + y), Float(x*5 + y + 1), Float((x+1)*5 + y), Float((x+1)*5 + y + 1)])
            }
        }
        // 3x3
        for x in 0..<read.dim0-2 {
            for y in 0..<read.dim1-2 {
                #expect(try read.read(dim0Slow: x..<x+3, dim1: y..<y+3) == [Float(x*5 + y), Float(x*5 + y + 1), Float(x*5 + y + 2), Float((x+1)*5 + y), Float((x+1)*5 + y + 1),  Float((x+1)*5 + y + 2), Float((x+2)*5 + y), Float((x+2)*5 + y + 1),  Float((x+2)*5 + y + 2)])
            }
        }

        // 1x5
        for x in 0..<read.dim1 {
            #expect(try read.read(dim0Slow: x..<x+1, dim1: 0..<5) == [Float(x*5), Float(x*5+1), Float(x*5+2), Float(x*5+3), Float(x*5+4)])
        }

        // 5x1
        for x in 0..<read.dim0 {
            #expect(try read.read(dim0Slow: 0..<5, dim1: x..<x+1) == [Float(x), Float(x+5), Float(x+10), Float(x+15), Float(x+20)])
        }
        try FileManager.default.removeItem(atPath: file)
    }*/

    /*@Test func naNfpx() throws {
        let file = "naNfpx.om"
        try FileManager.default.removeItemIfExists(at: file)

        let data = (0..<(5*5)).map({ val in Float.nan })
        try OmFileWriter(dim0: 5, dim1: 5, chunk0: 5, chunk1: 5).write(file: file, compressionType: .fpx_xor2d, scalefactor: 1, all: data)

        let read = try OmFileReader(file: file)
        let data2 = try read.read(dim0Slow: nil, dim1: nil)
        print(data2)
        #expect(try read.read(dim0Slow: 1..<2, dim1: 1..<2)[0].isNaN)
        try FileManager.default.removeItem(atPath: file)
    }*/

    @Test func readWriteRoundTripArrayTypes() async throws {

        struct TestCase<T: OmFileArrayDataTypeProtocol & Equatable> {
            let dimensions: [UInt64] = [5, 5]
            let chunkDimensions: [UInt64] = [2, 2]
            let generateValue: () -> T

            func test() async throws {
                let file = "test_file_\(T.self).om"
                do {
                    // Write file
                    let fn = try FileHandle.createNewFile(file: file, overwrite: true)
                    defer { try? FileManager.default.removeItem(atPath: file) }
                    let fileWriter = OmFileWriter(fn: fn, initialCapacity: 8)

                    let count = Int(dimensions.reduce(1, *))
                    let values = (0..<count).map { _ in generateValue() }
                    let writer = try fileWriter.prepareArray(
                        type: T.self,
                        dimensions: dimensions,
                        chunkDimensions: chunkDimensions,
                        compression: .pfor_delta2d,
                        scale_factor: 10000,
                        add_offset: 1000
                    )
                    try writer.writeData(array: values)
                    let variableMeta = try writer.finalise()

                    let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
                    try fileWriter.writeTrailer(rootVariable: variable)

                    // Read and verify
                    let readFn = try MmapFile(fn: FileHandle.openFileReading(file: file))
                    let readFile = try await OmFileReader(fn: readFn)

                    let array = readFile.asArray(of: T.self)!
                    #expect(array.getDimensions()[0] == dimensions[0])
                    #expect(array.getDimensions()[1] == dimensions[1])

                    let readValues = try await array.read(range: [0..<dimensions[0], 0..<dimensions[1]])
                    if T.self == Float.self {
                        #expect((values as! [Float]).testSimilar(readValues as! [Float]))
                    } else if T.self == Double.self {
                        #expect((values as! [Double]).testSimilar(readValues as! [Double]))
                    } else {
                        #expect(values == readValues)
                    }

                } catch {
                    Issue.record("Error testing \(T.self): \(error)")
                }
            }
        }

        try await TestCase<Float>.init() { Float.random(in: 0..<1) * 10000 }.test()
        try await TestCase<Double>.init() { Double.random(in: 0..<1) * 10000 }.test()
        try await TestCase<Int8>.init() { Int8.random(in: Int8.min..<Int8.max) }.test()
        try await TestCase<Int16>.init() { Int16.random(in: Int16.min..<Int16.max) }.test()
        try await TestCase<Int32>.init() { Int32.random(in: Int32.min..<Int32.max) }.test()
        try await TestCase<Int>.init() { Int.random(in: Int.min..<Int.max) }.test()
        try await TestCase<UInt8>.init() { UInt8.random(in: 0..<UInt8.max) }.test()
        try await TestCase<UInt16>.init() { UInt16.random(in: 0..<UInt16.max) }.test()
        try await TestCase<UInt32>.init() { UInt32.random(in: 0..<UInt32.max) }.test()
        try await TestCase<UInt>.init() { UInt.random(in: 0..<UInt.max) }.test()
    }


    @Test func copyLog10Roundtrip() {
        let ints: [Int16] = [100, 200, 300, 400, 500]
        var floats = [Float](repeating: 0, count: ints.count)
        var intsRoundtrip = [Int16](repeating: 0, count: ints.count)

        ints.withUnsafeBufferPointer { srcPtr in
            floats.withUnsafeMutableBufferPointer { dstPtr in
                om_common_copy_int16_to_float_log10(UInt64(ints.count), 1000.0, srcPtr.baseAddress, dstPtr.baseAddress)
            }
        }

        floats.withUnsafeBufferPointer { srcPtr in
            intsRoundtrip.withUnsafeMutableBufferPointer { dstPtr in
                om_common_copy_float_to_int16_log10(UInt64(floats.count), 1000.0, srcPtr.baseAddress, dstPtr.baseAddress)
            }
        }

        #expect(ints == intsRoundtrip)
    }

    @Test func testWriteArrayWithEmptyDimensions() async throws {
        let inMemoryBackend = DataAsClass(data: Data())
        let fileWriter = OmFileWriter(fn: inMemoryBackend, initialCapacity: 8)

        #expect(throws: OmFileFormatSwiftError.self) {
            _ = try fileWriter.prepareArray(
                type: Float.self,
                dimensions: [],  // empty dimensions on purpose
                chunkDimensions: [],  // empty dimensions on purpose
                compression: .pfor_delta2d_int16,
                scale_factor: 1,
                add_offset: 0
            )
        }
    }

    enum CorruptSection { case lookupTable, chunk }

    @Test(arguments: [CorruptSection.lookupTable, .chunk])
    func corruptArrayReadPreservesDestination(_ section: CorruptSection) async throws {
        let backend = DataAsClass(data: Data())
        let file = OmFileWriter(fn: backend, initialCapacity: 8)
        let writer = try file.prepareArray(
            type: Float.self, dimensions: [3], chunkDimensions: [3],
            compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0
        )
        try writer.writeData(array: [0, 1, 2])
        let array = try writer.finalise()
        let root = try file.write(array: array, name: "data", children: [])
        try file.writeTrailer(rootVariable: root)

        let reader = try await OmFileReader(fn: backend)
        let values = try #require(reader.asArray(of: Float.self))
        let chunks = try await values.chunkIndex()
        // Replace the seed and block header with an invalid width.
        switch section {
        case .lookupTable:
            let start = Int(array.lutOffset)
            backend.data[start..<start + 3] = Data([0, 0x80, 65])
        case .chunk:
            let start = Int(chunks[0].lowerBound)
            backend.data[start..<start + 2] = Data([0, 17])
        }

        var output: [Float] = [42, 42, 42]
        do {
            try await values.read(into: &output, range: [0..<3])
            Issue.record("Expected a decoder error")
        } catch OmFileFormatSwiftError.omDecoder(let message) {
            #expect(message == String(cString: om_error_string(ERROR_DEFLATED_SIZE_MISMATCH)))
        }
        #expect(output == [42, 42, 42])
    }

    @Test func testArrayWithCorruptedDimensionCount() async throws {
        let inMemoryBackend = DataAsClass(data: Data())
        let fileWriter = OmFileWriter(fn: inMemoryBackend, initialCapacity: 8)

        // Write a normal file first
        let data: [Float] = [0.0, 1.0, 2.0, 3.0]
        let writer = try fileWriter.prepareArray(
            type: Float.self,
            dimensions: [2, 2],
            chunkDimensions: [1, 1],
            compression: .pfor_delta2d_int16,
            scale_factor: 1,
            add_offset: 0
        )
        try writer.writeData(array: data)
        let variableMeta = try writer.finalise()
        let variable = try fileWriter.write(array: variableMeta, name: "data", children: [])
        try fileWriter.writeTrailer(rootVariable: variable)

        // The OmVariableArrayV3_t.dimension_count is at byte offset 24 within the struct
        let varOffset = Int(variable.offset)
        let corrupted_dimension_count: UInt64 = 20
        // Convert the corrupted value to little-endian bytes
        let corruptedBytes: [UInt8] = withUnsafeBytes(of: corrupted_dimension_count.littleEndian) { Array($0) }
        // Write the 8 bytes into the backend at offsets varOffset + 24 .. varOffset + 31
        for i in 0..<corruptedBytes.count {
            inMemoryBackend.data[varOffset + 24 + i] = corruptedBytes[i]
        }

        await #expect(throws: OmFileFormatSwiftError.self) {
            let reader = try await OmFileReader(fn: inMemoryBackend)
            let read = reader.asArray(of: Float.self)!
            let _ = try await read.read(range: [0..<2, 0..<2])
        }
    }

    /// On linux this uses `O_TMPFILE` and atomic move operations. On other platforms uses `~` at the end of file names.
    @Test func testCreateFileTemporary() throws {
        let file = "temporary.txt"
        let fn = try FileHandle.createNewFile(file: file, overwrite: true, temporary: true)
        try fn.write(contentsOf: "Test".data(using: .utf8)!)
        #expect(FileManager.default.fileExists(atPath: file) == false)
        try fn.linkTemporary(file: file)
        defer {
            try! FileManager.default.removeItem(atPath: file)
        }
        #expect(FileManager.default.fileExists(atPath: file))
        // Check contents
        let content = try String(contentsOfFile: file, encoding: .utf8)
        #expect(content == "Test")
    }
}

extension Array where Element == Float {
    func testSimilar(_ b: [Element], accuracy: Element = 0.001) -> Bool {
        return testSimilarFloating(b, accuracy: accuracy)
    }
}

extension Array where Element == Double {
    func testSimilar(_ b: [Element], accuracy: Element = 0.001) -> Bool {
        return testSimilarFloating(b, accuracy: accuracy)
    }
}

extension Array where Element: FloatingPoint {
    func testSimilarFloating(_ b: [Element], accuracy: Element) -> Bool {
        let a = self
        guard a.count == b.count else {
            Issue.record("Array length different")
            return false
        }
        for (a1,b1) in zip(a,b) {
            if a1.isNaN && b1.isNaN {
                continue
            }
            if a1.isNaN || b1.isNaN || abs(a1 - b1) > accuracy {
                return false
            }
        }
        return true
    }
}

/// In-memory backend that suspends before every read, like a network backend
final class SuspendingBackend: OmFileReaderBackend {
    let data: Data

    init(data: Data) {
        self.data = data
    }

    var count: Int {
        data.count
    }

    func prefetchData(offset: Int, count: Int) async throws {
        guard count > 0 else {
            throw OmFileFormatSwiftError.omDecoder(error: "Empty backend prefetch")
        }
    }

    func getData(offset: Int, count: Int) async throws -> Bytes {
        guard count > 0 else {
            throw OmFileFormatSwiftError.omDecoder(error: "Empty backend read")
        }
        try await Task.sleep(nanoseconds: 100_000)
        return Bytes(data: data[offset..<offset + count])
    }

    func withData<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) async throws -> T {
        try await getData(offset: offset, count: count).withUnsafeBytes(fn)
    }
}

/// Retain the bytes, but only expose their address for the duration of the callback.
struct Bytes: ContiguousBytes, Sendable {
    let data: Data

    @inline(never) func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try withUnsafeTemporaryAllocation(byteCount: data.count, alignment: 8) { buffer in
            data.copyBytes(to: buffer)
            return try body(UnsafeRawBufferPointer(buffer))
        }
    }
}

#![allow(non_upper_case_globals)]
#![allow(non_camel_case_types)]
#![allow(non_snake_case)]
include!(concat!(env!("OUT_DIR"), "/bindings.rs"));

#[cfg(test)]
mod tests {
    #[test]
    fn test_round_trip_p4n() {
        const n: usize = 3;
        let mut nums = vec![33_u16, 44, 77];
        let mut compressed = vec![0_u8; 1000];
        // TODO: p4bound buffer sizes!
        let mut recovered = vec![0_u16; n + 200];
        unsafe {
            crate::p4nzenc128v16(nums.as_mut_ptr(), 3, compressed.as_mut_ptr());
            crate::p4nzdec128v16(compressed.as_mut_ptr(), n, recovered.as_mut_ptr());
        }
        assert_eq!(recovered[..n], nums[..n]);
    }

    // Expected headers and bytes are from the general encoder before specialization.
    #[test]
    fn full_u16_block_headers() {
        let mut sparse = [0_u16; 128];
        sparse[0] = 1;
        sparse[63] = 127;
        sparse[64] = 128;
        sparse[127] = u16::MAX;
        let mut bitmap = [0_u16; 128];
        bitmap[..12].fill(u16::MAX);
        for (mut input, width, mode) in [
            ([0; 128], 0, 0),
            ([0x1234; 128], 13, 18),
            (std::array::from_fn(|i| (i % 8) as u16), 3, 0),
            (sparse, 0, 17),
            (bitmap, 0, 16),
        ] {
            let mut extra = u32::MAX;
            let bits = unsafe { crate::_p4bits16(input.as_mut_ptr(), 128, &mut extra) };
            assert_eq!((bits, extra), (width, mode));
        }
    }

    #[test]
    fn full_u16_block_bytes() {
        // Allow space for an uncompressed block, a seed, headers and padding.
        let mut output = [0_u8; 512];
        let mut last = [0_u16; 128];
        last[127] = u16::MAX;
        let n = unsafe { crate::p4nenc16(last.as_mut_ptr(), last.len(), output.as_mut_ptr()) };
        assert_eq!(&output[..n], &[0x40, 1, 0xff, 0xff, 0xff, 0x7f]);

        let mut bitmap = [0_u16; 128];
        bitmap[..12].fill(u16::MAX);
        let n = unsafe { crate::p4nenc16(bitmap.as_mut_ptr(), bitmap.len(), output.as_mut_ptr()) };
        let mut expected = [0_u8; 42];
        expected[..4].copy_from_slice(&[0x80, 0x10, 0xff, 0x0f]);
        expected[18..].fill(0xff);
        assert_eq!(&output[..n], &expected);

        // A seed followed by a full block of deltas, including a wrap from 65535 to 0.
        let mut words: [u16; 129] = std::array::from_fn(|i| u16::MAX.wrapping_add((i / 2) as u16));
        let n = unsafe { crate::p4nzenc128v16(words.as_mut_ptr(), words.len(), output.as_mut_ptr()) };
        let mut expected = vec![0xc0, 0xff, 0xff, 0x02];
        expected.extend([0, 0, 0xaa, 0xaa].repeat(8));
        assert_eq!(&output[..n], expected);
    }

    #[test]
    fn test_round_trip_fp32() {
        const n: usize = 3;
        let mut nums = vec![33_u32, 44, 77];
        let mut compressed = vec![0_u8; 1000];
        let mut recovered = vec![0_u32; n];
        unsafe {
            let compressed_size = crate::fpxenc32(nums.as_mut_ptr(), 3, compressed.as_mut_ptr(), 0);
            let decompressed_size =
                crate::fpxdec32(compressed.as_mut_ptr(), n, recovered.as_mut_ptr(), 0);
            assert_eq!(compressed_size, decompressed_size);
        }
        assert_eq!(recovered, nums);
    }

    #[test]
    fn test_round_trip_fp32_with_very_short_length() {
        let data: Vec<f32> = vec![10.0, 22.0, 23.0, 24.0];
        let length = 1; //data.len();

        // create buffers for compression and decompression!
        let mut compressed = vec![0; 1000];
        let mut decompressed = vec![0.0; length];

        // compress data
        let compressed_size = unsafe {
            crate::fpxenc32(
                data.as_ptr() as *mut u32,
                length,
                compressed.as_mut_ptr(),
                0,
            )
        };
        if compressed_size >= compressed.len() {
            panic!("Compress Buffer too small");
        }

        // decompress data
        let decompressed_size = unsafe {
            crate::fpxdec32(
                compressed.as_mut_ptr(),
                length,
                decompressed.as_mut_ptr() as *mut u32,
                0,
            )
        };

        // this should be equal (we check it in the reader)
        // here we have a problem if length is only 1 and the exponent of the
        // float is greater than 0 (e.g. the value is greater than 10)
        // NOTE: This fails with 4 != 5 in the original turbo-pfor library
        assert_eq!(decompressed_size, compressed_size);
        assert_eq!(data[..length], decompressed[..length]);
    }

    #[test]
    fn test_delta2d_decode() {
        let mut buffer: Vec<i16> = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
        unsafe { crate::delta2d_decode16(2, 5, buffer.as_mut_ptr()) };
        assert_eq!(buffer, vec![1, 2, 3, 4, 5, 7, 9, 11, 13, 15]);
    }

    #[test]
    fn test_delta2d_encode() {
        let mut buffer: Vec<i16> = vec![1, 2, 3, 4, 5, 7, 9, 11, 13, 15];
        unsafe { crate::delta2d_encode16(2, 5, buffer.as_mut_ptr()) };
        assert_eq!(buffer, vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

        // Dimensions count i16 elements, not bytes: this buffer is 2 × 2.
        let mut buffer: Vec<i16> = vec![2, 3, 7, 8];
        unsafe { crate::delta2d_encode16(2, 2, buffer.as_mut_ptr()) }
        assert_eq!(&buffer, &[2, 3, 5, 5])
    }

    #[test]
    fn test_delta2d_decode_xor() {
        let mut buffer: Vec<f32> = vec![1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0];
        unsafe { crate::delta2d_decode_xor(2, 5, buffer.as_mut_ptr()) };
        let expected: Vec<f32> = vec![
            1.0,
            2.0,
            3.0,
            4.0,
            5.0,
            2.5521178e38,
            2.0571151e-38,
            3.526483e-38,
            5.2897246e-38,
            4.7019774e-38,
        ];
        assert_eq!(buffer, expected);
    }

    #[test]
    fn test_delta2d_encode_xor() {
        let mut buffer: Vec<f32> = vec![1.0, 2.0, 3.0, 4.0, 5.0, 7.0, 5.0, 11.0, 12.0, 15.0];
        unsafe { crate::delta2d_encode_xor(2, 5, buffer.as_mut_ptr()) };
        let expected: Vec<f32> = vec![
            1.0,
            2.0,
            3.0,
            4.0,
            5.0,
            2.9774707e38,
            1.469368e-38,
            4.4081038e-38,
            7.052966e-38,
            7.6407133e-38,
        ];
        assert_eq!(buffer, expected);
    }

    #[test]
    fn test_delta2d_xor_roundtrip() {
        let mut buffer: Vec<f32> = vec![1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0];
        unsafe {
            crate::delta2d_encode_xor(2, 5, buffer.as_mut_ptr());
            crate::delta2d_decode_xor(2, 5, buffer.as_mut_ptr());
        }
        let expected: Vec<f32> = vec![1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0];
        assert_eq!(buffer, expected);
    }

    #[test]
    fn test_delta2d_roundtrip() {
        let mut buffer: Vec<i16> = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
        unsafe {
            crate::delta2d_encode16(2, 5, buffer.as_mut_ptr());
            crate::delta2d_decode16(2, 5, buffer.as_mut_ptr());
        }
        let expected: Vec<i16> = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
        assert_eq!(buffer, expected);
    }
}

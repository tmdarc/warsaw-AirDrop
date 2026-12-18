// SPDX-License-Identifier: GPL-2.0-only
// Fetch the Samsung Galaxy S24 Ultra WLAN firmware (amss20.bin) from Samsung's
// official FUS server, on-device. Ported from annibale-AirDrop firmware/get_amss20.py
// (which is adapted from AdenXie/pandora-airdrop).
//
// Only a few MB are downloaded: the embedded recipe records where the file's
// bytes sit inside the encrypted firmware package, so the fetcher asks the
// server for just that byte range and rebuilds the image locally. The recipe
// holds offsets only; no Samsung data is shipped with it.
//
// HTTPS is delegated to the system curl (/system/bin/curl); raw inflate uses
// the system zlib; AES-128-ECB, LZ4 block decoding, sparse/EROFS reassembly and
// SHA-256 are implemented here. No external crates.

use std::env;
use std::ffi::c_void;
use std::fs;
use std::io::Write;
use std::os::raw::{c_char, c_int};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::thread::sleep;
use std::time::Duration;

const AUTH_KEY: [u8; 16] = [
    0x42, 0x2e, 0x73, 0x73, 0x36, 0x17, 0xae, 0x2b, 0x19, 0x89, 0x40, 0xfd, 0x4e, 0x32, 0xb0, 0xa5,
];
const FUS_URL: &str = "https://neofussvr.sslcs.cdngc.net/";
const CLOUD_URL: &str = "https://cloud-neofussvr.samsungmobile.com/NF_SmartDownloadBinaryForMass.do?file=";
const UA: &str = "SMART 2.0";
const RECIPE_JSON: &str = include_str!("recipe.json");
const EXPECTED_SHA: &str = "37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f";

type R<T> = Result<T, String>;

// ---------------------------------------------------------------- SHA-256

fn sha256(data: &[u8]) -> [u8; 32] {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    let mut msg = data.to_vec();
    let bit_len = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_be_bytes());
    for chunk in msg.chunks_exact(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([chunk[4 * i], chunk[4 * i + 1], chunk[4 * i + 2], chunk[4 * i + 3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
        }
        let (mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh) =
            (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7]);
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(ch).wrapping_add(K[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(t1);
            d = c;
            c = b;
            b = a;
            a = t1.wrapping_add(t2);
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hh);
    }
    let mut out = [0u8; 32];
    for i in 0..8 {
        out[4 * i..4 * i + 4].copy_from_slice(&h[i].to_be_bytes());
    }
    out
}

fn md5(data: &[u8]) -> [u8; 16] {
    const S: [u32; 64] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9,
        14, 20, 5, 9, 14, 20, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10, 15,
        21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];
    const K: [u32; 64] = [
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
        0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
        0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
        0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
        0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
        0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
    ];
    let mut msg = data.to_vec();
    let bit_len = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_le_bytes());
    let (mut a0, mut b0, mut c0, mut d0): (u32, u32, u32, u32) =
        (0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476);
    for chunk in msg.chunks_exact(64) {
        let mut m = [0u32; 16];
        for i in 0..16 {
            m[i] = u32::from_le_bytes([chunk[4 * i], chunk[4 * i + 1], chunk[4 * i + 2], chunk[4 * i + 3]]);
        }
        let (mut a, mut b, mut c, mut d) = (a0, b0, c0, d0);
        for i in 0..64 {
            let (f, g) = match i {
                0..=15 => ((b & c) | ((!b) & d), i),
                16..=31 => ((d & b) | ((!d) & c), (5 * i + 1) % 16),
                32..=47 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | (!d)), (7 * i) % 16),
            };
            let f = f.wrapping_add(a).wrapping_add(K[i]).wrapping_add(m[g]);
            a = d;
            d = c;
            c = b;
            b = b.wrapping_add(f.rotate_left(S[i]));
        }
        a0 = a0.wrapping_add(a);
        b0 = b0.wrapping_add(b);
        c0 = c0.wrapping_add(c);
        d0 = d0.wrapping_add(d);
    }
    let mut out = [0u8; 16];
    out[0..4].copy_from_slice(&a0.to_le_bytes());
    out[4..8].copy_from_slice(&b0.to_le_bytes());
    out[8..12].copy_from_slice(&c0.to_le_bytes());
    out[12..16].copy_from_slice(&d0.to_le_bytes());
    out
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{:02x}", b)).collect()
}

fn unhex(s: &str) -> R<Vec<u8>> {
    if s.len() % 2 != 0 {
        return Err("bad hex".into());
    }
    (0..s.len() / 2)
        .map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).map_err(|_| "bad hex".to_string()))
        .collect()
}

// ---------------------------------------------------------------- AES-128

fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut o = 0u8;
    while b != 0 {
        if b & 1 != 0 {
            o ^= a;
        }
        a = if a & 0x80 != 0 { (a << 1) ^ 0x1b } else { a << 1 };
        b >>= 1;
    }
    o
}

struct AesTables {
    sbox: [u8; 256],
    inv: [u8; 256],
}

fn aes_tables() -> AesTables {
    let mut sbox = [0u8; 256];
    let mut p: u8 = 1;
    let mut q: u8 = 1;
    loop {
        p = p ^ ((p << 1) & 0xff) ^ (if p & 0x80 != 0 { 0x1b } else { 0 });
        q ^= (q << 1) & 0xff;
        q ^= (q << 2) & 0xff;
        q ^= (q << 4) & 0xff;
        if q & 0x80 != 0 {
            q ^= 0x09;
        }
        let rot = |v: u8, s: u32| -> u8 {
            let v = v as u16;
            (((v << s) | (v >> (8 - s))) & 0xff) as u8
        };
        sbox[p as usize] = q ^ rot(q, 1) ^ rot(q, 2) ^ rot(q, 3) ^ rot(q, 4) ^ 0x63;
        if p == 1 {
            break;
        }
    }
    sbox[0] = 0x63;
    let mut inv = [0u8; 256];
    for (i, v) in sbox.iter().enumerate() {
        inv[*v as usize] = i as u8;
    }
    AesTables { sbox, inv }
}

struct Aes128 {
    rk: [[u8; 16]; 11],
    t: AesTables,
}

impl Aes128 {
    fn new(key: &[u8; 16]) -> Self {
        let t = aes_tables();
        let mut w = [[0u8; 4]; 44];
        for i in 0..4 {
            w[i].copy_from_slice(&key[4 * i..4 * i + 4]);
        }
        let mut rcon: u8 = 1;
        for i in 4..44 {
            let mut tmp = w[i - 1];
            if i % 4 == 0 {
                tmp = [tmp[1], tmp[2], tmp[3], tmp[0]];
                for b in tmp.iter_mut() {
                    *b = t.sbox[*b as usize];
                }
                tmp[0] ^= rcon;
                rcon = if rcon & 0x80 != 0 { (rcon << 1) ^ 0x1b } else { rcon << 1 };
            }
            for j in 0..4 {
                w[i][j] = w[i - 4][j] ^ tmp[j];
            }
        }
        let mut rk = [[0u8; 16]; 11];
        for r in 0..11 {
            for c in 0..4 {
                rk[r][4 * c..4 * c + 4].copy_from_slice(&w[4 * r + c]);
            }
        }
        Aes128 { rk, t }
    }

    fn add_rk(state: &mut [u8; 16], rk: &[u8; 16]) {
        for i in 0..16 {
            state[i] ^= rk[i];
        }
    }

    fn encrypt_block(&self, inp: &[u8; 16]) -> [u8; 16] {
        // state is column-major: state[r + 4c] = in[r + 4c]
        let mut s = *inp;
        Self::add_rk(&mut s, &self.rk[0]);
        for r in 1..11 {
            for b in s.iter_mut() {
                *b = self.t.sbox[*b as usize];
            }
            // shift rows: row r rotated left by r
            let mut t = [0u8; 16];
            for c in 0..4 {
                for row in 0..4 {
                    t[row + 4 * c] = s[row + 4 * ((c + row) % 4)];
                }
            }
            s = t;
            if r < 10 {
                let mut m = [0u8; 16];
                for c in 0..4 {
                    let a0 = s[4 * c];
                    let a1 = s[4 * c + 1];
                    let a2 = s[4 * c + 2];
                    let a3 = s[4 * c + 3];
                    m[4 * c] = gf_mul(a0, 2) ^ gf_mul(a1, 3) ^ a2 ^ a3;
                    m[4 * c + 1] = a0 ^ gf_mul(a1, 2) ^ gf_mul(a2, 3) ^ a3;
                    m[4 * c + 2] = a0 ^ a1 ^ gf_mul(a2, 2) ^ gf_mul(a3, 3);
                    m[4 * c + 3] = gf_mul(a0, 3) ^ a1 ^ a2 ^ gf_mul(a3, 2);
                }
                s = m;
            }
            Self::add_rk(&mut s, &self.rk[r]);
        }
        s
    }

    fn decrypt_block(&self, inp: &[u8; 16]) -> [u8; 16] {
        let mut s = *inp;
        Self::add_rk(&mut s, &self.rk[10]);
        for r in (1..10).rev() {
            // inverse shift rows: row r rotated right by r
            let mut t = [0u8; 16];
            for c in 0..4 {
                for row in 0..4 {
                    t[row + 4 * c] = s[row + 4 * ((c + 4 - row) % 4)];
                }
            }
            s = t;
            for b in s.iter_mut() {
                *b = self.t.inv[*b as usize];
            }
            Self::add_rk(&mut s, &self.rk[r]);
            let mut m = [0u8; 16];
            for c in 0..4 {
                let a0 = s[4 * c];
                let a1 = s[4 * c + 1];
                let a2 = s[4 * c + 2];
                let a3 = s[4 * c + 3];
                m[4 * c] = gf_mul(a0, 14) ^ gf_mul(a1, 11) ^ gf_mul(a2, 13) ^ gf_mul(a3, 9);
                m[4 * c + 1] = gf_mul(a0, 9) ^ gf_mul(a1, 14) ^ gf_mul(a2, 11) ^ gf_mul(a3, 13);
                m[4 * c + 2] = gf_mul(a0, 13) ^ gf_mul(a1, 9) ^ gf_mul(a2, 14) ^ gf_mul(a3, 11);
                m[4 * c + 3] = gf_mul(a0, 11) ^ gf_mul(a1, 13) ^ gf_mul(a2, 9) ^ gf_mul(a3, 14);
            }
            s = m;
        }
        let mut t = [0u8; 16];
        for c in 0..4 {
            for row in 0..4 {
                t[row + 4 * c] = s[row + 4 * ((c + 4 - row) % 4)];
            }
        }
        s = t;
        for b in s.iter_mut() {
            *b = self.t.inv[*b as usize];
        }
        Self::add_rk(&mut s, &self.rk[0]);
        s
    }

    fn decrypt(&self, data: &mut [u8]) {
        for chunk in data.chunks_exact_mut(16) {
            let mut blk = [0u8; 16];
            blk.copy_from_slice(chunk);
            let out = self.decrypt_block(&blk);
            chunk.copy_from_slice(&out);
        }
    }
}

// ---------------------------------------------------------------- LZ4 block decoder

fn lz4_block(src: &[u8], dst: &mut Vec<u8>) -> R<()> {
    let mut i = 0usize;
    let n = src.len();
    while i < n {
        let t = src[i];
        i += 1;
        let mut ln = (t >> 4) as usize;
        if ln == 15 {
            loop {
                if i >= n {
                    return Err("LZ4 length overrun".into());
                }
                let b = src[i];
                i += 1;
                ln += b as usize;
                if b != 255 {
                    break;
                }
            }
        }
        if ln > 0 {
            if i + ln > n {
                return Err("LZ4 literals overrun".into());
            }
            dst.extend_from_slice(&src[i..i + ln]);
            i += ln;
        }
        if i >= n {
            break;
        }
        if i + 2 > n {
            return Err("LZ4 offset overrun".into());
        }
        let off = src[i] as usize | ((src[i + 1] as usize) << 8);
        i += 2;
        let mut ml = (t & 15) as usize;
        if ml == 15 {
            loop {
                if i >= n {
                    return Err("LZ4 match length overrun".into());
                }
                let b = src[i];
                i += 1;
                ml += b as usize;
                if b != 255 {
                    break;
                }
            }
        }
        ml += 4;
        if off == 0 || off > dst.len() {
            return Err("bad LZ4 offset".into());
        }
        let st = dst.len() - off;
        if off >= ml {
            dst.extend_from_within(st..st + ml);
        } else {
            let pat = dst[st..].to_vec();
            for k in 0..ml {
                dst.push(pat[k % off]);
            }
        }
    }
    Ok(())
}

// ---------------------------------------------------------------- raw inflate (system zlib)

#[repr(C)]
struct ZStream {
    next_in: *const u8,
    avail_in: u32,
    total_in: usize,
    next_out: *mut u8,
    avail_out: u32,
    total_out: usize,
    msg: *const c_char,
    state: *mut c_void,
    zalloc: *mut c_void,
    zfree: *mut c_void,
    opaque: *mut c_void,
    data_type: c_int,
    adler: usize,
    reserved: usize,
}

#[link(name = "z")]
extern "C" {
    fn zlibVersion() -> *const c_char;
    fn inflateInit2_(strm: *mut ZStream, window_bits: c_int, version: *const c_char, stream_size: c_int) -> c_int;
    fn inflateSetDictionary(strm: *mut ZStream, dictionary: *const u8, dict_length: u32) -> c_int;
    fn inflate(strm: *mut ZStream, flush: c_int) -> c_int;
    fn inflateEnd(strm: *mut ZStream) -> c_int;
}

fn inflate_raw_with_zero_dict(raw: &[u8]) -> R<Vec<u8>> {
    let mut strm: ZStream = unsafe { std::mem::zeroed() };
    let rc = unsafe {
        inflateInit2_(
            &mut strm,
            -15,
            zlibVersion(),
            std::mem::size_of::<ZStream>() as c_int,
        )
    };
    if rc != 0 {
        return Err(format!("inflateInit2 failed rc={}", rc));
    }
    let zeros = vec![0u8; 32768];
    let rc = unsafe { inflateSetDictionary(&mut strm, zeros.as_ptr(), zeros.len() as u32) };
    if rc != 0 {
        unsafe { inflateEnd(&mut strm) };
        return Err(format!("inflateSetDictionary failed rc={}", rc));
    }
    let mut out: Vec<u8> = Vec::with_capacity(raw.len() * 8 + 65536);
    let mut buf = vec![0u8; 1 << 20];
    strm.next_in = raw.as_ptr();
    strm.avail_in = raw.len() as u32;
    let mut done = false;
    while !done {
        strm.next_out = buf.as_mut_ptr();
        strm.avail_out = buf.len() as u32;
        let rc = unsafe { inflate(&mut strm, 0) };
        let produced = buf.len() - strm.avail_out as usize;
        out.extend_from_slice(&buf[..produced]);
        match rc {
            0 => {
                if strm.avail_in == 0 && produced == 0 {
                    // The fetched range ends before the deflate stream's final
                    // block; like Python's decompressobj, keep what we have.
                    done = true;
                }
            }
            1 => done = true,
            -5 => {
                // Z_BUF_ERROR: no more progress possible (input range is a
                // prefix of the stream by design).
                done = true;
            }
            _ => {
                unsafe { inflateEnd(&mut strm) };
                return Err(format!("inflate failed rc={}", rc));
            }
        }
    }
    unsafe { inflateEnd(&mut strm) };
    Ok(out)
}

fn deflate_prefix(k: u32) -> (Vec<u8>, usize) {
    for lit in 0..8usize {
        for a in 0..8usize {
            if (10 * a + 19 * lit) % 8 == k as usize && (a > 0 || lit > 0) {
                let mut bits: Vec<u8> = Vec::new();
                for i in 0..(a + lit) {
                    bits.extend_from_slice(&[0, 1, 0]); // BFINAL=0, BTYPE=01 (fixed)
                    if i >= a {
                        for j in 0..9 {
                            bits.push(((0b110010000u32 >> (8 - j)) & 1) as u8);
                        }
                    }
                    bits.extend_from_slice(&[0; 7]); // end of block
                }
                return (bits, lit);
            }
        }
    }
    unreachable!()
}

fn inflate_from(raw: &[u8], k: u32) -> R<Vec<u8>> {
    let (data, lit) = if k > 0 {
        let (bits, lit) = deflate_prefix(k);
        let j = bits.len() / 8;
        let mut pre = Vec::with_capacity(j + 1 + raw.len());
        for i in 0..j {
            let mut byte = 0u8;
            for t in 0..8 {
                byte |= bits[8 * i + t] << t;
            }
            pre.push(byte);
        }
        let mut last = 0u8;
        for t in 0..(k as usize) {
            last |= bits[8 * j + t] << t;
        }
        if raw.is_empty() {
            return Err("empty deflate payload".into());
        }
        pre.push(last | (raw[0] & (0xffu16 << k) as u8));
        pre.extend_from_slice(&raw[1..]);
        (pre, lit)
    } else {
        (raw.to_vec(), 0)
    };
    let out = inflate_raw_with_zero_dict(&data)?;
    if out.len() < lit {
        return Err("deflate output shorter than skip".into());
    }
    Ok(out[lit..].to_vec())
}

// ---------------------------------------------------------------- minimal JSON

#[derive(Debug, Clone)]
enum J {
    Null,
    Bool(bool),
    Num(i64),
    Str(String),
    Arr(Vec<J>),
    Obj(Vec<(String, J)>),
}

impl J {
    fn get(&self, k: &str) -> Option<&J> {
        if let J::Obj(v) = self {
            v.iter().find(|(a, _)| a == k).map(|(_, b)| b)
        } else {
            None
        }
    }
    fn i64(&self) -> i64 {
        if let J::Num(n) = self {
            *n
        } else {
            0
        }
    }
    fn u64(&self) -> u64 {
        self.i64() as u64
    }
    fn usize(&self) -> usize {
        self.i64() as usize
    }
    fn bool(&self) -> bool {
        if let J::Bool(b) = self {
            *b
        } else {
            false
        }
    }
    fn str(&self) -> &str {
        if let J::Str(s) = self {
            s
        } else {
            ""
        }
    }
    fn arr(&self) -> &[J] {
        if let J::Arr(a) = self {
            a
        } else {
            &[]
        }
    }
}

struct JsonParser<'a> {
    s: &'a [u8],
    i: usize,
}

impl<'a> JsonParser<'a> {
    fn ws(&mut self) {
        while self.i < self.s.len() && (self.s[self.i] as char).is_whitespace() {
            self.i += 1;
        }
    }
    fn value(&mut self) -> R<J> {
        self.ws();
        if self.i >= self.s.len() {
            return Err("unexpected end of JSON".into());
        }
        match self.s[self.i] {
            b'{' => {
                self.i += 1;
                let mut v = Vec::new();
                self.ws();
                if self.i < self.s.len() && self.s[self.i] == b'}' {
                    self.i += 1;
                    return Ok(J::Obj(v));
                }
                loop {
                    self.ws();
                    let k = self.string()?;
                    self.ws();
                    if self.i >= self.s.len() || self.s[self.i] != b':' {
                        return Err("expected ':' in JSON".into());
                    }
                    self.i += 1;
                    let val = self.value()?;
                    v.push((k, val));
                    self.ws();
                    if self.i < self.s.len() && self.s[self.i] == b',' {
                        self.i += 1;
                        continue;
                    }
                    if self.i < self.s.len() && self.s[self.i] == b'}' {
                        self.i += 1;
                        return Ok(J::Obj(v));
                    }
                    return Err("expected ',' or '}' in JSON".into());
                }
            }
            b'[' => {
                self.i += 1;
                let mut v = Vec::new();
                self.ws();
                if self.i < self.s.len() && self.s[self.i] == b']' {
                    self.i += 1;
                    return Ok(J::Arr(v));
                }
                loop {
                    let val = self.value()?;
                    v.push(val);
                    self.ws();
                    if self.i < self.s.len() && self.s[self.i] == b',' {
                        self.i += 1;
                        continue;
                    }
                    if self.i < self.s.len() && self.s[self.i] == b']' {
                        self.i += 1;
                        return Ok(J::Arr(v));
                    }
                    return Err("expected ',' or ']' in JSON".into());
                }
            }
            b'"' => Ok(J::Str(self.string()?)),
            b't' => {
                self.i += 4;
                Ok(J::Bool(true))
            }
            b'f' => {
                self.i += 5;
                Ok(J::Bool(false))
            }
            b'n' => {
                self.i += 4;
                Ok(J::Null)
            }
            _ => {
                let st = self.i;
                if self.s[self.i] == b'-' {
                    self.i += 1;
                }
                while self.i < self.s.len() && (self.s[self.i].is_ascii_digit() || self.s[self.i] == b'.' || self.s[self.i] == b'e' || self.s[self.i] == b'E' || self.s[self.i] == b'+' || self.s[self.i] == b'-') {
                    self.i += 1;
                }
                let txt = std::str::from_utf8(&self.s[st..self.i]).map_err(|_| "bad number")?;
                let n = if let Ok(n) = txt.parse::<i64>() {
                    n
                } else {
                    txt.parse::<f64>().map_err(|_| "bad number")? as i64
                };
                Ok(J::Num(n))
            }
        }
    }
    fn string(&mut self) -> R<String> {
        self.ws();
        if self.i >= self.s.len() || self.s[self.i] != b'"' {
            return Err("expected string".into());
        }
        self.i += 1;
        let mut out = String::new();
        while self.i < self.s.len() {
            let c = self.s[self.i];
            self.i += 1;
            match c {
                b'"' => return Ok(out),
                b'\\' => {
                    if self.i >= self.s.len() {
                        return Err("bad escape".into());
                    }
                    let e = self.s[self.i];
                    self.i += 1;
                    match e {
                        b'"' => out.push('"'),
                        b'\\' => out.push('\\'),
                        b'/' => out.push('/'),
                        b'n' => out.push('\n'),
                        b't' => out.push('\t'),
                        b'r' => out.push('\r'),
                        b'b' => out.push('\u{8}'),
                        b'f' => out.push('\u{c}'),
                        b'u' => {
                            let h = std::str::from_utf8(&self.s[self.i..self.i + 4]).map_err(|_| "bad \\u")?;
                            self.i += 4;
                            let cp = u32::from_str_radix(h, 16).map_err(|_| "bad \\u")?;
                            out.push(char::from_u32(cp).unwrap_or('?'));
                        }
                        _ => out.push(e as char),
                    }
                }
                _ => out.push(c as char),
            }
        }
        Err("unterminated string".into())
    }
}

// ---------------------------------------------------------------- Samsung FUS client (via curl)

fn curl_bin() -> String {
    if Path::new("/system/bin/curl").exists() {
        "/system/bin/curl".to_string()
    } else {
        "curl".to_string()
    }
}

fn logic_check(inp: &str, nonce: &str) -> String {
    nonce
        .chars()
        .map(|c| {
            let idx = (c as u32 & 15) as usize;
            if idx < inp.len() {
                inp.as_bytes()[idx] as char
            } else {
                '.'
            }
        })
        .collect()
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn xml_unescape(s: &str) -> String {
    s.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'")
}

fn xml_kv(x: &str) -> Vec<(String, String)> {
    let mut res = Vec::new();
    let mut pos = 0usize;
    while let Some(idx) = x[pos..].find("<Data>") {
        let abs = pos + idx;
        if let Some(open) = x[..abs].rfind('<') {
            let head = &x[open + 1..];
            let name: String = head
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
                .collect();
            if !name.is_empty() && !name.starts_with("Data") {
                if let Some(end) = x[abs + 6..].find("</Data>") {
                    let val = &x[abs + 6..abs + 6 + end];
                    res.push((name, xml_unescape(val.trim())));
                    pos = abs + 6 + end + 7;
                    continue;
                }
            }
        }
        pos = abs + 6;
    }
    // also pick up plain <Tag>text</Tag> for Status-like fields
    for tag in ["Status"] {
        if !res.iter().any(|(k, _)| k == tag) {
            let open = format!("<{}>", tag);
            let close = format!("</{}>", tag);
            if let Some(a) = x.find(&open) {
                if let Some(b) = x[a + open.len()..].find(&close) {
                    let val = &x[a + open.len()..a + open.len() + b];
                    if !val.trim().is_empty() && !val.contains('<') {
                        res.push((tag.to_string(), xml_unescape(val.trim())));
                    }
                }
            }
        }
    }
    res
}

fn kv_get(kv: &[(String, String)], k: &str) -> Option<String> {
    kv.iter().find(|(a, _)| a == k).map(|(_, b)| b.clone())
}

struct Fus {
    work: PathBuf,
    nonce: String,
    sig: String,
    auth: Aes128,
    quiet: bool,
}

impl Fus {
    fn new(work: &Path, quiet: bool) -> Self {
        Fus {
            work: work.to_path_buf(),
            nonce: String::new(),
            sig: String::new(),
            auth: Aes128::new(&AUTH_KEY),
            quiet,
        }
    }

    fn authz(&self) -> String {
        format!(
            "FUS nonce=\"{}\", signature=\"{}\", nc=\"\", type=\"\", realm=\"\", newauth=\"1\"",
            self.nonce, self.sig
        )
    }

    fn update_nonce(&mut self, nonce: &str) {
        let n = nonce.trim();
        if n.is_empty() {
            return;
        }
        // sign first 16 bytes of the nonce padded with '0'
        let mut blk = [b'0'; 16];
        for (i, b) in n.as_bytes().iter().enumerate().take(16) {
            blk[i] = *b;
        }
        let sig = self.auth.encrypt_block(&blk);
        self.nonce = n.to_string();
        self.sig = hex(&sig);
    }

    fn post(&mut self, path: &str, body: Option<&str>) -> R<String> {
        let jar = self.work.join("cookies.txt");
        let hdr = self.work.join("hdr.txt");
        let out = self.work.join("body.txt");
        let req = self.work.join("req.xml");
        let mut args: Vec<String> = vec![
            "-sS".into(),
            "--max-time".into(),
            "60".into(),
            "-b".into(),
            jar.to_string_lossy().into_owned(),
            "-c".into(),
            jar.to_string_lossy().into_owned(),
            "-D".into(),
            hdr.to_string_lossy().into_owned(),
            "-o".into(),
            out.to_string_lossy().into_owned(),
            "-w".into(),
            "%{http_code}".into(),
            "-H".into(),
            format!("Authorization: {}", self.authz()),
            "-H".into(),
            format!("User-Agent: {}", UA),
            "-H".into(),
            "Accept: application/xml".into(),
        ];
        if let Some(b) = body {
            fs::write(&req, b).map_err(|e| format!("write request: {}", e))?;
            args.push("-H".into());
            args.push("Content-Type: application/xml".into());
            args.push("--data-binary".into());
            args.push(format!("@{}", req.to_string_lossy()));
        } else {
            args.push("-H".into());
            args.push("Content-Length: 0".into());
            args.push("-X".into());
            args.push("POST".into());
        }
        args.push(format!("{}{}", FUS_URL, path));
        let output = Command::new(curl_bin())
            .args(&args)
            .output()
            .map_err(|e| format!("无法执行 curl: {}", e))?;
        if !output.status.success() {
            let err = String::from_utf8_lossy(&output.stderr);
            return Err(format!("网络请求失败（{}）: {}", path, err.trim()));
        }
        let code = String::from_utf8_lossy(&output.stdout).trim().to_string();
        if code != "200" {
            return Err(format!("三星服务器返回 HTTP {}（{}）", code, path));
        }
        // NONCE header (last one wins)
        if let Ok(h) = fs::read_to_string(&hdr) {
            let mut found: Option<String> = None;
            for line in h.lines() {
                let line = line.trim_end_matches('\r');
                if let Some((k, v)) = line.split_once(':') {
                    if k.eq_ignore_ascii_case("nonce") {
                        found = Some(v.trim().to_string());
                    }
                }
            }
            if let Some(n) = found {
                self.update_nonce(&n);
            }
        }
        fs::read_to_string(&out).map_err(|e| format!("read response: {}", e))
    }

    fn open_binary(&mut self, fw: &str, model: &str, region: &str) -> R<(String, u64, [u8; 16])> {
        let lc = logic_check(fw, &self.nonce);
        let inform = format!(
            "<FUSMsg><FUSHdr><ProtoVer>1.0</ProtoVer><SessionID>0</SessionID><MsgID>1</MsgID></FUSHdr><FUSBody><Put><CmdID>1</CmdID><ACCESS_MODE><Data>1</Data></ACCESS_MODE><BINARY_NATURE><Data>1</Data></BINARY_NATURE><REQUEST_TYPE><Data>2</Data></REQUEST_TYPE><LOGIC_CHECK><Data>{lc}</Data></LOGIC_CHECK><BINARY_SW_VERSION><Data>{fw}</Data></BINARY_SW_VERSION><BINARY_LOCAL_CODE><Data>{region}</Data></BINARY_LOCAL_CODE><BINARY_MODEL_NAME><Data>{model}</Data></BINARY_MODEL_NAME></Put><Get><CmdID>2</CmdID><BINARY_SW_VERSION /></Get></FUSBody></FUSMsg>",
            lc = xml_escape(&lc),
            fw = xml_escape(fw),
            region = xml_escape(region),
            model = xml_escape(model),
        );
        let x = self.post("NF_SmartDownloadBinaryInform.do", Some(&inform))?;
        let kv = xml_kv(&x);
        let name = kv_get(&kv, "BINARY_NAME").unwrap_or_default();
        if name.is_empty() {
            let st = kv_get(&kv, "Status").unwrap_or_else(|| "unknown".into());
            return Err(format!(
                "三星服务器已不提供 {} {} {}（状态 {}）。需要新版本的位置文件。",
                model,
                region,
                fw.split('/').next().unwrap_or(""),
                st
            ));
        }
        let model_type = kv_get(&kv, "DEVICE_MODEL_TYPE").unwrap_or_default();
        let lc_name = logic_check(name.get(name.len().saturating_sub(25)..name.len().saturating_sub(9)).unwrap_or(""), &self.nonce);
        let init = format!(
            "<FUSMsg><FUSHdr><ProtoVer>1.0</ProtoVer><SessionID>0</SessionID><MsgID>1</MsgID></FUSHdr><FUSBody><Put><BINARY_NAME><Data>{name}</Data></BINARY_NAME><BINARY_SW_VERSION><Data>{fw}</Data></BINARY_SW_VERSION><DEVICE_LOCAL_CODE><Data>{region}</Data></DEVICE_LOCAL_CODE><DEVICE_MODEL_TYPE><Data>{mt}</Data></DEVICE_MODEL_TYPE><LOGIC_CHECK><Data>{lc}</Data></LOGIC_CHECK></Put></FUSBody></FUSMsg>",
            name = xml_escape(&name),
            fw = xml_escape(fw),
            region = xml_escape(region),
            mt = xml_escape(&model_type),
            lc = xml_escape(&lc_name),
        );
        self.post("NF_SmartDownloadBinaryInitForMass.do", Some(&init))?;
        let factory = kv_get(&kv, "LOGIC_VALUE_FACTORY").unwrap_or_default();
        let digest = md5(logic_check(fw, &factory).as_bytes());
        let key = digest;
        let path = format!(
            "{}{}",
            kv_get(&kv, "MODEL_PATH").unwrap_or_default(),
            name
        );
        let size: u64 = kv_get(&kv, "BINARY_BYTE_SIZE")
            .unwrap_or_default()
            .parse()
            .map_err(|_| "bad BINARY_BYTE_SIZE from server".to_string())?;
        Ok((path, size, key))
    }

    fn get_range(&mut self, path: &str, a: u64, b: u64, dest: &Path) -> R<()> {
        let jar = self.work.join("cookies.txt");
        let hdr = self.work.join("hdr.txt");
        let want = b - a + 1;
        let mut last_err = String::new();
        for attempt in 0..5u32 {
            let args: Vec<String> = vec![
                "-sS".into(),
                "--max-time".into(),
                "300".into(),
                "-b".into(),
                jar.to_string_lossy().into_owned(),
                "-c".into(),
                jar.to_string_lossy().into_owned(),
                "-D".into(),
                hdr.to_string_lossy().into_owned(),
                "-o".into(),
                dest.to_string_lossy().into_owned(),
                "-w".into(),
                "%{http_code}".into(),
                "-H".into(),
                format!("Authorization: {}", self.authz()),
                "-H".into(),
                format!("User-Agent: {}", UA),
                "-H".into(),
                format!("Range: bytes={}-{}", a, b),
                format!("{}{}", CLOUD_URL, path),
            ];
            match Command::new(curl_bin()).args(&args).output() {
                Ok(output) if output.status.success() => {
                    let code = String::from_utf8_lossy(&output.stdout).trim().to_string();
                    if code != "206" {
                        return Err(format!("服务器不支持分段下载（HTTP {}）", code));
                    }
                    if let Ok(md) = fs::metadata(dest) {
                        if md.len() == want {
                            return Ok(());
                        }
                        last_err = format!("下载不完整（{}/{} 字节）", md.len(), want);
                    }
                }
                Ok(output) => {
                    last_err = format!("下载失败：{}", String::from_utf8_lossy(&output.stderr).trim());
                }
                Err(e) => last_err = format!("无法执行 curl: {}", e),
            }
            if !self.quiet {
                eprintln!("- 重试下载（{}/5）：{}", attempt + 1, last_err);
            }
            sleep(Duration::from_secs(2 + attempt as u64 * 3));
        }
        Err(format!("下载失败：{}", last_err))
    }
}

// ---------------------------------------------------------------- recipe executor

fn fetch_firmware(recipe: &J, work: &Path, quiet: bool) -> R<Vec<u8>> {
    let fw = recipe.get("fw").map(|v| v.str()).unwrap_or("");
    let model = recipe.get("model").map(|v| v.str()).unwrap_or("");
    let region = recipe.get("region").map(|v| v.str()).unwrap_or("");
    let d = recipe.get("deflate").ok_or("recipe: deflate")?;
    let l4 = recipe.get("lz4").ok_or("recipe: lz4")?;
    let bit = d.get("bit").map(|v| v.u64()).unwrap_or(0);
    let d_out = d.get("out").map(|v| v.u64()).unwrap_or(0);
    let fetch_end = d.get("fetch_end").map(|v| v.u64()).unwrap_or(0);

    if !quiet {
        println!(
            "- 连接三星官方服务器（FUS）: {} {} {}",
            model,
            region,
            fw.split('/').next().unwrap_or("")
        );
    }
    fs::create_dir_all(work).map_err(|e| format!("无法创建临时目录 {}: {}", work.display(), e))?;
    let mut fus = Fus::new(work, quiet);
    fus.post("NF_SmartDownloadGenerateNonce.do", None)?;
    let (path, size, key) = fus.open_binary(fw, model, region)?;
    let pkg_size = recipe.get("package_size").map(|v| v.u64()).unwrap_or(0);
    if size != pkg_size {
        return Err(format!(
            "固件包大小与位置文件不符（{} != {}），可能是不同的打包版本",
            size, pkg_size
        ));
    }
    let a = (bit / 8) / 16 * 16;
    let b = (fetch_end + 15) / 16 * 16;
    if !quiet {
        println!(
            "- 下载加密包中的 {:.1} MB（整包 {:.1} GB）...",
            (b - a) as f64 / 1048576.0,
            size as f64 / 1073741824.0
        );
    }
    let enc_path = work.join("enc.bin");
    fus.get_range(&path, a, b - 1, &enc_path)?;
    let mut enc = fs::read(&enc_path).map_err(|e| format!("read encrypted range: {}", e))?;
    if enc.len() % 16 != 0 {
        return Err("encrypted range is not block aligned".into());
    }
    if !quiet {
        println!("  解密中...");
    }
    Aes128::new(&key).decrypt(&mut enc);
    let start = (bit / 8 - a) as usize;
    let end = (fetch_end - bit / 8) as usize;
    if start > enc.len() || end > enc.len() - start {
        return Err("位置文件与数据不符（range）".into());
    }
    let raw = &enc[start..start + end];
    let ap = inflate_from(raw, (bit % 8) as u32)?;
    let l4_start = l4.get("start").map(|v| v.u64()).unwrap_or(0);
    let l4_out = l4.get("out").map(|v| v.u64()).unwrap_or(0);
    let l4_span = l4.get("span").map(|v| v.u64()).unwrap_or(0);
    let l4_blocks = l4.get("blocks").map(|v| v.u64()).unwrap_or(0) as usize;
    let linked = l4.get("linked").map(|v| v.bool()).unwrap_or(false);
    let block_checksum = l4.get("block_checksum").map(|v| v.bool()).unwrap_or(false);
    let need = (l4_start - d_out + l4_span) as usize;
    if ap.len() < need {
        return Err(format!("deflate 解出的数据不够（{} < {}）", ap.len(), need));
    }
    let mut p = (l4_start - d_out) as usize;
    let mut buf: Vec<u8> = if linked { vec![0u8; 65536] } else { Vec::new() };
    let base: i64 = l4_out as i64 - buf.len() as i64;
    for _ in 0..l4_blocks {
        if p + 4 > ap.len() {
            return Err("位置文件与数据不符（LZ4 块头）".into());
        }
        let w = u32::from_le_bytes([ap[p], ap[p + 1], ap[p + 2], ap[p + 3]]);
        p += 4;
        let bl = (w & 0x7fff_ffff) as usize;
        if p + bl > ap.len() {
            return Err("位置文件与数据不符（LZ4 块）".into());
        }
        let blk = &ap[p..p + bl];
        p += bl + if block_checksum { 4 } else { 0 };
        if w & 0x8000_0000 != 0 {
            buf.extend_from_slice(blk);
        } else if linked {
            lz4_block(blk, &mut buf)?;
        } else {
            let mut tmp = Vec::new();
            lz4_block(blk, &mut tmp)?;
            buf.extend_from_slice(&tmp);
        }
    }
    let vw = recipe.get("vendor_window").ok_or("recipe: vendor_window")?.arr();
    if vw.len() != 2 {
        return Err("recipe: vendor_window".into());
    }
    let v0 = vw[0].u64();
    let vlen = vw[1].usize();
    let mut vend = vec![0u8; vlen];
    for entry in recipe.get("raw").ok_or("recipe: raw")?.arr() {
        let a = entry.arr();
        if a.len() != 3 {
            return Err("recipe: raw entry".into());
        }
        let src_off = a[0].i64();
        let ln = a[1].i64();
        let voff = a[2].u64();
        let q = src_off - base;
        if q < 0 || q + ln > buf.len() as i64 {
            return Err(format!(
                "位置文件与数据不符（LZ4 输出 {} + {}，缓冲区 {}）",
                src_off,
                ln,
                buf.len()
            ));
        }
        let q = q as usize;
        let ln = ln as usize;
        let voff = voff - v0;
        if voff as usize + ln > vend.len() {
            return Err("位置文件与数据不符（vendor 窗口）".into());
        }
        vend[voff as usize..voff as usize + ln].copy_from_slice(&buf[q..q + ln]);
    }
    if let Some(fill) = recipe.get("fill") {
        for entry in fill.arr() {
            let a = entry.arr();
            if a.len() != 3 {
                return Err("recipe: fill entry".into());
            }
            let voff = a[0].u64() - v0;
            let ln = a[1].usize();
            let pat = unhex(a[2].str())?;
            if pat.is_empty() || voff as usize + ln > vend.len() {
                return Err("recipe: fill entry out of range".into());
            }
            for i in 0..ln {
                vend[voff as usize + i] = pat[i % pat.len()];
            }
        }
    }
    let vendor = |o: u64, n: usize| -> R<&[u8]> {
        if o < v0 || (o - v0) as usize + n > vend.len() {
            return Err(format!("位置文件与数据不符（vendor {} + {}）", o, n));
        }
        Ok(&vend[(o - v0) as usize..(o - v0) as usize + n])
    };
    let file_size = recipe.get("file_size").map(|v| v.usize()).unwrap_or(0);
    let mut f = vec![0u8; file_size];
    for e in recipe.get("extents").ok_or("recipe: extents")?.arr() {
        let logical = e.get("logical").map(|v| v.usize()).unwrap_or(0);
        let llen = e.get("llen").map(|v| v.usize()).unwrap_or(0);
        let phys = e.get("phys").map(|v| v.u64()).unwrap_or(0);
        let plen = e.get("plen").map(|v| v.usize()).unwrap_or(0);
        let z = e.get("z").map(|v| v.bool()).unwrap_or(false);
        let skip = e.get("skip").map(|v| v.usize()).unwrap_or(0);
        let blob = vendor(phys, plen)?;
        let data: Vec<u8>;
        let data_ref: &[u8] = if z {
            let stripped = match blob.iter().position(|&x| x != 0) {
                Some(pos) => &blob[pos..],
                None => &blob[0..0],
            };
            let mut dec = Vec::new();
            lz4_block(stripped, &mut dec)?;
            if skip + llen > dec.len() {
                return Err(format!("位置文件与数据不符（extent 解压 {} + {} > {}）", skip, llen, dec.len()));
            }
            data = dec[skip..skip + llen].to_vec();
            &data
        } else {
            if llen > blob.len() {
                return Err("位置文件与数据不符（extent 长度）".into());
            }
            &blob[..llen]
        };
        if logical + data_ref.len() > f.len() {
            return Err("位置文件与数据不符（extent 越界）".into());
        }
        f[logical..logical + data_ref.len()].copy_from_slice(data_ref);
    }
    let h = hex(&sha256(&f));
    let want = recipe.get("sha256").map(|v| v.str()).unwrap_or("");
    if h != want {
        return Err(format!("校验失败：SHA-256 {}，应为 {}", h, want));
    }
    if h != EXPECTED_SHA {
        return Err(format!("校验失败：SHA-256 {} 与内置固件版本不符", h));
    }
    Ok(f)
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut out: PathBuf = PathBuf::from("/sdcard/Download/s24u-amss20.bin");
    let mut work = PathBuf::from("/data/local/tmp/warsaw-fwfetch");
    let mut quiet = false;
    let mut i = 1usize;
    while i < args.len() {
        match args[i].as_str() {
            "-o" | "--out" => {
                i += 1;
                if i >= args.len() {
                    eprintln!("! -o 需要参数");
                    std::process::exit(2);
                }
                out = PathBuf::from(&args[i]);
            }
            "--work-dir" => {
                i += 1;
                if i >= args.len() {
                    eprintln!("! --work-dir 需要参数");
                    std::process::exit(2);
                }
                work = PathBuf::from(&args[i]);
            }
            "-q" | "--quiet" => quiet = true,
            "-h" | "--help" => {
                println!("用法: fwfetch [-o 输出文件] [--work-dir 临时目录] [-q]");
                println!("从三星官方 FUS 获取 S24 Ultra amss20.bin（只下载几 MB 并校验 SHA-256）");
                println!("默认输出: /sdcard/Download/s24u-amss20.bin");
                return;
            }
            other => {
                eprintln!("! 未知参数: {}", other);
                std::process::exit(2);
            }
        }
        i += 1;
    }
    if out.is_dir() {
        out = out.join("s24u-amss20.bin");
    }
    if out.exists() {
        if let Ok(existing) = fs::read(&out) {
            if hex(&sha256(&existing)) == EXPECTED_SHA {
                if !quiet {
                    println!("- 已有校验通过的 {}，跳过下载", out.display());
                }
                return;
            }
        }
    }
    let recipe: J = match (JsonParser { s: RECIPE_JSON.as_bytes(), i: 0 }).value() {
        Ok(j) => j,
        Err(e) => {
            eprintln!("! 位置文件损坏：{}", e);
            std::process::exit(1);
        }
    };
    if recipe.get("sha256").map(|v| v.str()).unwrap_or("") != EXPECTED_SHA
        || recipe.get("model").map(|v| v.str()).unwrap_or("") != "SM-S928B"
        || recipe.get("region").map(|v| v.str()).unwrap_or("") != "FWD"
        || recipe.get("fw").map(|v| v.str()).unwrap_or("")
            != "S928BXXU6EZIF/S928BOXM6EZIF/S928BXXU6EZIF/S928BXXU6EZIF"
    {
        eprintln!("! 位置文件不属于当前固件版本");
        std::process::exit(1);
    }
    let fw = match fetch_firmware(&recipe, &work, quiet) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("! {}", e);
            std::process::exit(1);
        }
    };
    if let Some(parent) = out.parent() {
        if let Err(e) = fs::create_dir_all(parent) {
            eprintln!("! 无法创建输出目录 {}: {}", parent.display(), e);
            std::process::exit(1);
        }
    }
    let pending = out.with_file_name(format!(
        "{}.pending",
        out.file_name().unwrap_or_default().to_string_lossy()
    ));
    let write = || -> R<()> {
        let mut fh = fs::File::create(&pending).map_err(|e| format!("创建 {}: {}", pending.display(), e))?;
        fh.write_all(&fw).map_err(|e| format!("写入失败: {}", e))?;
        fh.sync_all().map_err(|e| format!("sync 失败: {}", e))?;
        drop(fh);
        fs::rename(&pending, &out).map_err(|e| format!("重命名失败: {}", e))?;
        Ok(())
    };
    if let Err(e) = write() {
        let _ = fs::remove_file(&pending);
        eprintln!("! {}", e);
        std::process::exit(1);
    }
    if !quiet {
        println!(
            "- 已保存 {}（{} 字节，SHA-256 {}…）",
            out.display(),
            fw.len(),
            &EXPECTED_SHA[..16]
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn aes_fips197() {
        let key: [u8; 16] = [0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0a,0x0b,0x0c,0x0d,0x0e,0x0f];
        let pt: [u8; 16] = [0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff];
        let ct: [u8; 16] = [0x69,0xc4,0xe0,0xd8,0x6a,0x7b,0x04,0x30,0xd8,0xcd,0xb7,0x80,0x70,0xb4,0xc5,0x5a];
        let a = Aes128::new(&key);
        assert_eq!(a.encrypt_block(&pt), ct);
        assert_eq!(a.decrypt_block(&ct), pt);
        assert_eq!(hex(&md5(b"")), "d41d8cd98f00b204e9800998ecf8427e");
        assert_eq!(hex(&md5(b"abc")), "900150983cd24fb0d6963f7d28e17f72");
        assert_eq!(hex(&sha256(b"abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    }
}

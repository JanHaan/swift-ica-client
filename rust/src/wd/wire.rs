//! PDRFRAME, PDCRYPT1 and uncompressed V3. Basic is obfuscation only.
use super::{word, Action, Result};
use std::io::Read;

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Initial,
    Keyed,
    Off,
    Permanent,
}
pub(super) struct Wire {
    key: u8,
    rx: u8,
    tx: u8,
    mode: Mode,
    pub seed: u8,
    pub v3: bool,
    pending: [Vec<u8>; 3],
}
fn frame(data: &[u8]) -> Action {
    let mut b = (data.len() as u16).to_le_bytes().to_vec();
    b.extend(data);
    Action::Send(b)
}
impl Wire {
    pub fn new() -> Result<Self> {
        let mut bytes = [0; 2];
        // Match Swift's independent 1...255 key and UI seed.
        let mut random =
            std::fs::File::open("/dev/urandom").map_err(|_| "WD randomness unavailable")?;
        for byte in &mut bytes {
            while *byte == 0 {
                random
                    .read_exact(std::slice::from_mut(byte))
                    .map_err(|_| "WD randomness unavailable")?;
            }
        }
        let [key, seed] = bytes;
        Ok(Self {
            key,
            seed,
            rx: key | 67,
            tx: key | 67,
            mode: Mode::Initial,
            v3: false,
            pending: Default::default(),
        })
    }
    fn encrypt(&mut self, bytes: &mut [u8]) {
        for b in bytes {
            *b ^= self.tx ^ self.key;
            self.tx = *b
        }
    }
    fn decrypt(&mut self, bytes: &mut [u8]) {
        for b in bytes {
            let c = *b;
            *b ^= self.rx ^ self.key;
            self.rx = c
        }
    }
    pub fn unwrap(&mut self, bytes: &[u8], out: &mut Vec<Action>) -> Result<Option<Vec<u8>>> {
        let mut body = bytes.to_vec();
        match self.mode {
            Mode::Permanent => self.decrypt(&mut body),
            Mode::Off => {}
            mode => {
                if body.is_empty() {
                    return Err("missing crypt header");
                }
                let header = body.remove(0);
                match header {
                    0 => {}
                    1 if mode == Mode::Keyed => self.decrypt(&mut body),
                    2 if mode == Mode::Initial => {
                        self.mode = Mode::Keyed;
                        out.push(frame(&[4, 0, self.key]));
                        return Ok(None);
                    }
                    6 | 7 if mode == Mode::Keyed => {
                        self.decrypt(&mut body);
                        if !body.ends_with(if header == 7 {
                            b"PermCrypt"
                        } else {
                            b"OffCrypt "
                        }) {
                            return Err("bad Basic challenge");
                        }
                        self.encrypt(&mut body);
                        self.mode = if header == 7 {
                            Mode::Permanent
                        } else {
                            Mode::Off
                        };
                        body.insert(0, header);
                        out.push(frame(&body));
                        return Ok(None);
                    }
                    1 => return Err("Basic data before key request"),
                    2 => return Err("duplicate Basic key request"),
                    6 | 7 => return Err("Basic challenge before key request"),
                    _ => return Err("unknown Basic header"),
                }
            }
        }
        Ok(Some(body))
    }

    pub fn send(&mut self, packet: &[u8], out: &mut Vec<Action>) -> Result<()> {
        // TD advertises 1460. Reserve space for transport, crypt and V3.
        let mut chunks = packet.chunks(1400).peekable();
        while let Some(chunk) = chunks.next() {
            if out.len() >= 4096 {
                return Err("WD output limit");
            }
            let mut data = chunk.to_vec();
            if self.v3 {
                let n = chunk.len() * 2;
                if n > 127 {
                    data.extend([(n >> 7) as u8, n as u8 | 128]);
                } else {
                    data.push(n as u8);
                }
                data.push(if chunks.peek().is_none() { 0xfe } else { 0xfc });
            }
            match self.mode {
                Mode::Initial => data.insert(0, 0),
                Mode::Keyed => {
                    self.encrypt(&mut data);
                    data.insert(0, 1)
                }
                Mode::Permanent => self.encrypt(&mut data),
                Mode::Off => {}
            }
            out.push(frame(&data));
        }
        Ok(())
    }

    // Descriptors run backwards from the end, data forwards from the start.
    pub fn expand(
        &mut self,
        mut bytes: &[u8],
        stream: &mut Vec<u8>,
        opcode: &mut Option<u8>,
    ) -> Result<()> {
        fn pop<'a>(bytes: &mut &'a [u8]) -> Result<u8> {
            let (&b, rest) = bytes.split_last().ok_or("short V3 trailer")?;
            *bytes = rest;
            Ok(b)
        }
        while bytes.len() >= 3 {
            let control = pop(&mut bytes)?;
            if control == 0xf8 {
                let n = pop(&mut bytes)? as usize;
                let command = pop(&mut bytes)?;
                // Like WDV3Expander, skip bounded extensions with no coder active.
                // Keep minimum argument counts for DEFINE and ASSIGN.
                if bytes.len() < n || matches!((command, n), (0, 0) | (1, 0..=1)) {
                    *opcode = Some(command);
                    return Err("short V3 command arguments");
                }
                bytes = &bytes[..bytes.len() - n];
                continue;
            }
            if control & 1 != 0 {
                return Err("V3 compression not negotiated");
            }
            let mut value = 0usize;
            for shift in [0, 7, 14] {
                let b = pop(&mut bytes)?;
                value |= ((b & 127) as usize) << shift;
                if b < 128 {
                    break;
                }
                if shift == 14 {
                    return Err("invalid V3 length");
                }
            }
            if value & 1 != 0 {
                return Err("unexpected V3 recompression");
            }
            let (part, rest) = bytes
                .split_at_checked(value >> 1)
                .ok_or("V3 segment overrun")?;
            bytes = rest;
            let index = match control >> 2 {
                63 => 0,
                9 => 1,
                61 => 2,
                _ => return Err("unbound V3 channel"),
            };
            let pending = &mut self.pending[index];
            if pending.len() + part.len() > 65534 {
                return Err("V3 write too large");
            }
            pending.extend(part);
            if control & 2 != 0 {
                if index != 0 {
                    stream.push(0x31);
                    stream.extend(((pending.len() + 1) as u16).to_le_bytes());
                    stream.push(9);
                }
                stream.append(pending);
            }
        }
        Ok(())
    }
}

// Return (header size, body size) once the header has arrived. NOP always
// consumes one extra byte. VW1 has a channel byte and a single data byte.
pub(super) fn header(b: &[u8]) -> Result<Option<(usize, usize)>> {
    let Some(&t) = b.first() else { return Ok(None) };
    let pair = match t {
        0 | 2 | 0x16 | 0x18 | 0x31 | 0x3a | 0x3b | 0x41 | 0x43 | 0x44 => {
            if b.len() < 3 {
                return Ok(None);
            }
            (3, word(&b[1..]))
        }
        5 | 0x15 | 0x17 | 0x30 | 0x33 | 0x34 | 0x3f => {
            if b.len() < 2 {
                return Ok(None);
            }
            (2, b[1] as usize)
        }
        8 | 0x27..=0x2a => (1, 0),
        0x10 | 0x14 | 0x1d | 0x1f..=0x22 | 0x2b..=0x2e | 0x35 | 0x37 => (1, 1),
        0x1e | 0x2f | 0x38 => (1, 2),
        0x12 | 0x36 => (1, 3),
        0x1b | 0x1c => (1, 4),
        0x19 => (1, 5),
        0x1a => (1, 6),
        0x23..=0x26 => (1, 7),
        _ => return Err("unsupported WD packet"),
    };
    Ok(Some(pair))
}

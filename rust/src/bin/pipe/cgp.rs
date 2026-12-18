//! Direct CGP, one default channel. No reconnect ticket retention or replay.
use std::io::{self, ErrorKind::InvalidData, Write};

const SIGNATURE: &[u8] = b"\x1aCGP/01";
const SERVICE: &[u8] = b"Citrix.TcpProxyService";

fn packet(command: u8, body: &[u8]) -> Vec<u8> {
    let n = body.len() + 1;
    assert!(n <= 0x7fff);
    let mut p = if n < 128 {
        vec![n as u8]
    } else {
        vec![n as u8 | 128, (n >> 7) as u8]
    };
    p.push(command);
    p.extend(body);
    p
}

pub fn bind() -> Vec<u8> {
    // Same four initial capabilities and order as CGPSession.bindRequestWithoutTicket.
    let mut body = vec![0, 0, 0, 4];
    let mut cap = |id, bytes: &[u8]| {
        body.extend([6 + bytes.len() as u8, 0, 0, id, 0, 0, 0]);
        body.extend(bytes);
    };
    cap(5, &[1, 1, 1, 2, 5, 0, 1, 2, 5, 0, 0, 0, 0, 0, 0, 2, 0, 0]);
    cap(9, &[1, 180, 0, 1, 0, 25, 0, 10, 0]);
    cap(7, &[184, 11, 0, 0, 184, 11, 0, 0]);
    let mut services = vec![1, 28, 1, 0, 1, 0, 0, 22];
    services.extend(SERVICE);
    cap(1, &services);
    [SIGNATURE, &packet(1, &body)].concat()
}

fn take<'a>(p: &mut &'a [u8], n: usize) -> io::Result<&'a [u8]> {
    let (a, b) = p.split_at_checked(n).ok_or(InvalidData)?;
    *p = b;
    Ok(a)
}
fn byte(p: &mut &[u8]) -> io::Result<u8> {
    Ok(take(p, 1)?[0])
}
fn number(p: &mut &[u8]) -> io::Result<usize> {
    let n = byte(p)? as usize;
    Ok(if n < 128 {
        n
    } else {
        (n & 127) + (byte(p)? as usize) * 128
    })
}
fn blob<'a>(p: &mut &'a [u8]) -> io::Result<&'a [u8]> {
    let n = number(p)?;
    take(p, n)
}
fn open(mut p: &[u8]) -> io::Result<Vec<u8>> {
    take(&mut p, 3)?;
    let mut service = [1, 0];
    for _ in 0..number(&mut p)? {
        let mut cap = blob(&mut p)?;
        if take(&mut cap, 6)?[..4] != [0, 0, 1, 0] {
            continue;
        }
        let mut found = false;
        for _ in 0..number(&mut cap)? {
            let mut entry = blob(&mut cap)?;
            let id = take(&mut entry, 5)?;
            if blob(&mut entry)? == SERVICE {
                service.copy_from_slice(&id[..2]);
                found = true;
            }
        }
        if !found {
            return Err(InvalidData.into());
        }
    }
    let mut body = vec![8, 1, service[0], service[1], 0, 0, 2, 0, 0, 18, 1, 14];
    body.extend(b"127.0.0.1:1494");
    body.extend([3, 0]);
    Ok(packet(6, &body))
}
#[derive(Default, PartialEq)]
enum Stage {
    #[default]
    Signature,
    Bind,
    Open,
    Connected,
}
#[derive(Default)]
pub struct Channel {
    pending: Vec<u8>,
    stage: Stage,
    ack: u8,
    peer_close: Option<u8>,
    pub(super) opcode: Option<u8>,
}
impl Channel {
    pub(super) fn stage(&self) -> &'static str {
        match self.stage {
            Stage::Signature => "cgp-signature",
            Stage::Bind => "cgp-bind",
            Stage::Open => "cgp-open",
            Stage::Connected => "cgp",
        }
    }
    pub fn finishing(&self) -> bool {
        self.peer_close.is_some()
    }

    // Match ICASession: acknowledge a server finish and close our side,
    // preserving the requested close type, but not the peer's reason.
    pub fn finish(&self, out: &mut impl Write) -> io::Result<()> {
        if let Some(kind) = self.peer_close {
            out.write_all(&[4, 4, 0, kind, 0])?;
        }
        out.write_all(&[4, 3, 0, self.peer_close.unwrap_or(0), 0])
    }
    pub fn connected(&self) -> bool {
        self.stage == Stage::Connected
    }
    pub fn send(&self, out: &mut impl Write, data: &[u8]) -> io::Result<()> {
        for block in data.chunks(16384) {
            out.write_all(&packet(10, block))?
        }
        Ok(())
    }
    pub fn keepalive(&mut self, out: &mut impl Write) -> io::Result<()> {
        if self.ack == 0 {
            out.write_all(&[3, 5, 8, 0])
        } else {
            out.write_all(&[4, 5, 8, 2, std::mem::take(&mut self.ack)])
        }
    }
    // Caller supplies bounded socket reads. Retain at most one incomplete packet.
    pub fn feed(&mut self, chunk: &[u8], out: &mut impl Write) -> io::Result<Vec<u8>> {
        self.opcode = None;
        self.pending.extend(chunk);
        let mut rest = self.pending.as_slice();
        let mut data = Vec::new();
        if self.stage == Stage::Signature {
            if rest.len() < 7 {
                return Ok(data);
            }
            if take(&mut rest, 7)? != SIGNATURE {
                return Err(InvalidData.into());
            }
            self.stage = Stage::Bind;
        }
        while !rest.is_empty() {
            let mut next = rest;
            let Ok(mut p) = blob(&mut next) else { break };
            rest = next;
            self.opcode = None;
            let cmd = byte(&mut p)?;
            self.opcode = Some(cmd);
            // CGPSession accepts short keepalives. A bare reliability flag
            // has no sequence or delta to apply. Never skip a data header.
            if cmd == 5 && p == [8] && self.stage == Stage::Connected {
                continue;
            }
            if cmd == 2 && self.stage == Stage::Bind {
                out.write_all(&open(p)?)?;
                self.stage = Stage::Open;
                continue;
            }
            if (3..=9).contains(&cmd) && !p.is_empty() {
                let flags = number(&mut p)?;
                let mut header = if flags & 1 != 0 { blob(&mut p)? } else { p };
                for bit in [2, 4, 8] {
                    if flags & bit != 0 {
                        let f = byte(&mut header)?;
                        if f & 2 != 0 {
                            number(&mut header)?;
                        }
                        self.ack += f & 1;
                    }
                }
                if flags & 1 == 0 {
                    p = header
                }
            }
            match cmd {
                7 if self.stage == Stage::Open
                    && number(&mut p)? == 0
                    && take(&mut p, 2)? == [0, 0] =>
                {
                    self.stage = Stage::Connected
                }
                10 | 11 if self.stage == Stage::Connected => {
                    if cmd == 11 {
                        number(&mut p)?;
                    }
                    self.ack += 1;
                    data.extend(p)
                }
                5 => (),
                3 if self.stage == Stage::Connected => {
                    // Defer both finish writes until WD has consumed preceding
                    // data and emitted its responses, even for coalesced reads.
                    self.peer_close = Some(p.first().copied().unwrap_or(0));
                    self.pending.clear();
                    return Ok(data);
                }
                _ => return Err(InvalidData.into()),
            }
            if self.ack > 5 {
                out.write_all(&[4, 5, 8, 2, self.ack])?;
                self.ack = 0;
            }
        }
        let used = self.pending.len() - rest.len();
        self.pending.drain(..used);
        Ok(data)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn direct_session_wire_parity() {
        let vectors: std::collections::HashMap<String, Vec<u8>> = serde_json::from_str(
            include_str!("../../../../Tests/ICAKitTests/Fixtures/direct-session.json"),
        )
        .unwrap();
        assert_eq!(bind(), vectors["bind"]);
        let mut ch = Channel::default();
        let mut out = vec![];
        let mut data = vec![];
        for b in SIGNATURE.iter().chain(&[
            5, 2, 0, 0, 0, 0, 5, 7, 0, 0, 0, 0, 7, 10, 127, 127, 73, 67, 65, 0,
        ]) {
            data.extend(ch.feed(&[*b], &mut out).unwrap());
        }
        assert_eq!(out, vectors["open"]);
        assert_eq!(data, b"\x7f\x7fICA\0");
        let mut display = ica_core::thinwire::Display::new();
        display.receive(&vectors["init"]).unwrap();
        let (_, frame) = display.receive(&vectors["fill"]).unwrap();
        let pixels = frame.unwrap();
        let at = |x: usize| {
            let i = (15 * 1024 + x) * 4;
            &pixels[i..i + 3]
        };
        assert_eq!(at(15), [0, 0, 255]);
        assert_eq!(at(30), [0, 0, 0]);
        // 4x3 cached RLE bitmap at the current point (10,10).
        let mut bitmap = vec![0xa6, 40, 1, 0x15, 0x13];
        bitmap.extend(&vectors["literalEnd"]);
        bitmap.extend([0xa1, 0, 0, 0]);
        let (_, pixels) = display.receive(&bitmap).unwrap();
        let start = (10 * 1024 + 10) * 4;
        assert_eq!(&pixels.unwrap()[start..start + 3], &[51, 34, 17]);
        for _ in 0..5 {
            ch.feed(&[3, 11, 0, 42], &mut out).unwrap();
        }
        assert!(out.ends_with(&[4, 5, 8, 2, 6]));
        ch.finish(&mut out).unwrap();
        assert!(out.ends_with(&[4, 3, 0, 0, 0]));
    }

    #[test]
    fn data_before_finish_at_every_split() {
        let bytes = [3, 10, 11, 12, 3, 11, 0, 13, 4, 3, 0, 2, 99];
        for split in 0..=bytes.len() {
            let mut ch = Channel {
                stage: Stage::Connected,
                ..Default::default()
            };
            let mut out = vec![];
            let mut data = ch.feed(&bytes[..split], &mut out).unwrap();
            if split < bytes.len() {
                assert!(!ch.finishing());
                data.extend(ch.feed(&bytes[split..], &mut out).unwrap());
            }
            assert_eq!(data, [11, 12, 13]);
            assert!(ch.finishing() && out.is_empty());
            ch.finish(&mut out).unwrap();
            assert_eq!(out, [4, 4, 0, 2, 0, 4, 3, 0, 2, 0]);
        }
    }

    #[test]
    fn short_keepalive_before_data() {
        let mut ch = Channel {
            stage: Stage::Connected,
            ..Default::default()
        };
        let mut out = vec![];
        assert_eq!(ch.feed(&[2, 5, 8, 2, 10, 42], &mut out).unwrap(), [42]);
        assert!(out.is_empty());
        assert_eq!(ch.ack, 1);
        assert!(ch.feed(&[3, 5, 8, 2], &mut out).is_err());
    }

    #[test]
    fn invalid_order_and_truncated_headers() {
        for packet in [&[2, 10, 0][..], &[0], &[5, 2, 0, 0, 0, 1], &[2, 7, 8]] {
            let mut ch = Channel::default();
            let mut out = vec![];
            ch.feed(SIGNATURE, &mut out).unwrap();
            assert!(ch.feed(packet, &mut out).is_err());
        }
    }
}

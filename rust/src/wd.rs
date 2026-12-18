//! Server-first ICA detect, WD handshake, then framed PDCRYPT1 / WD traffic.
//! The caller owns transport (including CGP FINISH on local close).
mod modules;
mod wire;
use crate::thinwire::Display;
use modules::{Logon, Offer};
use serde_json::Value;
use wire::Wire;

type Result<T> = std::result::Result<T, &'static str>;
const DETECT: &[u8] = b"\x7f\x7fICA\0";

pub enum Action {
    Send(Vec<u8>),
    Frame(Vec<u8>),
    Ready,
    Reset,
    Closed,
}
#[derive(Clone, Copy, PartialEq)]
enum Phase {
    New,
    Banner,
    Request,
    Connect,
    Running,
    Closed,
}

pub struct Session {
    logon: Logon,
    phase: Phase,
    offer: Offer,
    remaining: Option<u8>,
    resets: u8,
    saw_crypt: bool,
    saw_wd: bool,
    wire: Wire,
    raw: Vec<u8>,
    stream: Vec<u8>,
    display: Display,
    buttons: u8,
    stage: &'static str,
    opcode: Option<u8>,
    milestone: &'static str,
}

fn word(b: &[u8]) -> usize {
    u16::from_le_bytes([b[0], b[1]]) as usize
}
fn packet16(t: u8, b: &[u8]) -> Vec<u8> {
    let mut p = vec![t];
    p.extend((b.len() as u16).to_le_bytes());
    p.extend(b);
    p
}

impl Session {
    pub fn new(ica: &str) -> Result<Self> {
        Ok(Self {
            logon: Logon::parse(ica)?,
            phase: Phase::New,
            offer: Offer::default(),
            remaining: None,
            resets: 0,
            saw_crypt: false,
            saw_wd: false,
            wire: Wire::new()?,
            raw: vec![],
            stream: vec![],
            display: Display::new(),
            buttons: 0,
            stage: "wd-init",
            opcode: None,
            milestone: "wd-init",
        })
    }
    /// Only a protocol opcode may accompany a terminal packet error.
    pub fn diagnostic(&self) -> (&'static str, Option<u8>) {
        (self.stage, self.opcode)
    }

    /// Only report framing after the host has finished negotiation.
    pub fn negotiated_framing(&self) -> Option<&'static str> {
        (self.milestone != "wd-init").then_some(if self.wire.v3 { "v3" } else { "plain" })
    }

    /// Progress survives partial reads and starts over on a WD reset.
    pub fn first_image_stage(&self) -> &'static str {
        if self.display.initialized() {
            "thinwire-draw"
        } else {
            self.milestone
        }
    }

    pub fn start(&mut self) -> Result<Vec<Action>> {
        if self.phase != Phase::New {
            return Err("session already started");
        }
        self.phase = Phase::Banner;
        Ok(vec![])
    }
    pub fn receive(&mut self, bytes: &[u8]) -> Result<Vec<Action>> {
        let result = self.feed(bytes);
        if result.is_err() {
            self.phase = Phase::Closed;
        } else {
            self.opcode = None;
        }
        result
    }
    // TERMINATE reason zero returns to unframed INIT_REQUEST, without a new
    // transport connection. Acknowledge it with the old cipher first.
    fn terminate(&mut self, reason: u8, out: &mut Vec<Action>) -> Result<()> {
        if self.phase == Phase::Running {
            self.wire.send(&[5, 1, 2], out)?;
        } else {
            out.push(Action::Send(vec![5, 1, 2]));
        }
        if reason == 0 {
            if self.resets >= 3 {
                return Err("WD reset limit");
            }
            self.resets += 1;
            out.push(Action::Reset);
            self.phase = Phase::Request;
            self.milestone = "wd-init";
            self.stage = "wd-init";
            self.opcode = None;
            self.offer = Offer::default();
            self.remaining = None;
            self.saw_crypt = false;
            self.saw_wd = false;
            self.buttons = 0;
            self.wire = Wire::new()?;
            self.display = Display::new();
            self.display.begin_read();
        } else {
            self.phase = Phase::Closed;
            out.push(Action::Closed);
        }
        Ok(())
    }
    fn feed(&mut self, bytes: &[u8]) -> Result<Vec<Action>> {
        if matches!(self.phase, Phase::New | Phase::Closed) {
            return Err("inactive session");
        }
        if bytes.len() > 1024 * 1024 {
            self.stage = "wd-frame";
            return Err("ICA chunk too large");
        }
        let mut raw = std::mem::take(&mut self.raw);
        raw.extend(bytes);
        let mut data = raw.as_slice();
        let mut out = vec![];
        self.display.begin_read();
        let mut writes = 0usize;
        while !data.is_empty() {
            self.opcode = None;
            self.stage = if self.phase == Phase::Running {
                "wd-frame"
            } else {
                "wd-init"
            };
            if out.len() >= 4096 {
                return Err("WD output limit");
            }
            if self.phase == Phase::Banner || (self.phase == Phase::Request && data[0] == 127) {
                if !data.starts_with(&DETECT[..data.len().min(DETECT.len())]) {
                    return Err("invalid ICA banner");
                }
                if data.len() < DETECT.len() {
                    break;
                }
                data = &data[DETECT.len()..];
                if self.phase == Phase::Banner {
                    out.push(Action::Send(DETECT.to_vec()));
                    self.phase = Phase::Request
                }
                continue;
            }
            if self.phase != Phase::Running {
                self.opcode = Some(data[0]);
                let Some((h, n)) = wire::header(data)? else {
                    break;
                };
                if data.len() < h + n {
                    break;
                }
                let p = &data[h..h + n];
                match (self.phase, data[0]) {
                    (Phase::Request, 0) => {
                        self.offer
                            .respond(p, &self.logon, self.wire.seed, &mut out)?;
                        self.phase = Phase::Connect;
                    }
                    (Phase::Connect, 2) => self.connect(p, &mut out)?,
                    (_, 5) if !p.is_empty() => {
                        self.terminate(p[0], &mut out)?;
                        if self.phase == Phase::Closed {
                            return Ok(out);
                        }
                    }
                    _ => return Err("unexpected handshake packet"),
                }
                data = &data[h + n..];
                continue;
            }
            if data.len() < 2 {
                break;
            }
            let n = word(data) & 0x3fff;
            if n == 0 {
                return Err("empty ICA frame");
            }
            if data.len() < n + 2 {
                break;
            }
            self.stage = "basic";
            let body = self.wire.unwrap(&data[2..n + 2], &mut out)?;
            data = &data[n + 2..];
            let Some(body) = body else {
                if self.milestone == "wd-connected" {
                    self.milestone = "basic";
                }
                continue;
            };
            if self.wire.v3 {
                self.stage = "v3";
                self.wire
                    .expand(&body, &mut self.stream, &mut self.opcode)?;
            } else {
                self.stream.extend(body);
            }
            let mut stream = std::mem::take(&mut self.stream);
            let mut used = 0;
            while used < stream.len() {
                self.stage = "wd-packet";
                self.opcode = Some(stream[used]);
                let Some((h, n)) = wire::header(&stream[used..])? else {
                    break;
                };
                if stream.len() - used < h + n {
                    break;
                }
                let t = stream[used];
                let p = &stream[used + h..used + h + n];
                used += h + n;
                match t {
                    0 | 2 => return Err("handshake after connect"),
                    5 if !p.is_empty() => {
                        if p[0] == 0 && used != stream.len() {
                            return Err("trailing bytes after WD reset");
                        }
                        self.terminate(p[0], &mut out)?;
                        if self.phase == Phase::Closed {
                            return Ok(out);
                        }
                    }
                    5 => return Err("short terminate"),
                    0x3f if p.first() == Some(&1) => self.wire.send(&[0x3f, 1, 2], &mut out)?,
                    0x44 => {
                        let version = match p {
                            [1, 1, ..]
                                if self.offer.credentials != 0 && !self.offer.legacy_allowed =>
                            {
                                return Err("long credentials unsupported for V1")
                            }
                            [1, 1, ..] if self.offer.credentials != 0 => 1,
                            [3, 1, ..] if self.offer.credentials == 2 => 2,
                            [] | [_] => return Err("short WD command"),
                            [1 | 3, 1, ..] => {
                                return Err("unnegotiated or repeated credential request")
                            }
                            [1..=4, ..] => return Err("invalid credential command"),
                            // Other length-delimited commands do not consume the pending request.
                            _ => continue,
                        };
                        self.wire.send(&self.logon.credentials(version), &mut out)?;
                        self.offer.credentials = 0;
                        if self.milestone != "thinwire-init" {
                            self.milestone = "logon";
                        }
                    }
                    0x2f..=0x31 | 0x43 => {
                        let Some((&9, payload)) = p.split_first() else {
                            return Err("unbound virtual channel");
                        };
                        writes += 1;
                        if writes > 1024 {
                            return Err("too many virtual writes");
                        }
                        self.stage = "thinwire";
                        self.opcode = None;
                        self.milestone = "thinwire-init";
                        let replies = self.display.apply(payload).inspect_err(|_| {
                            self.opcode = self.display.failed_opcode();
                        })?;
                        for packet in replies {
                            self.wire.send(&packet, &mut out)?
                        }
                    }
                    _ => {} // fixed/length-checked status, pointer and other notifications
                }
            }
            stream.drain(..used);
            self.stream = stream;
        }
        let used = raw.len() - data.len();
        raw.drain(..used);
        self.raw = raw;
        if let Some(frame) = self.display.frame() {
            out.push(Action::Frame(frame));
        }
        Ok(out)
    }

    fn connect(&mut self, p: &[u8], out: &mut Vec<Action>) -> Result<()> {
        if p.len() < 4
            || self
                .remaining
                .is_some_and(|last| last.checked_sub(1) != Some(p[2]))
        {
            return Err("invalid INIT_CONNECT sequence");
        }
        self.remaining = Some(p[2]);
        match p[3] {
            4 if p.get(8) == Some(&11) && !self.saw_crypt => self.saw_crypt = true,
            4 if p.get(8) == Some(&9) => {}
            2 if p.len() >= 36 && !self.saw_wd => {
                self.saw_wd = true;
                if p[26] != 0 || p[27] != 0 {
                    return Err("unexpected compression power");
                }
                self.wire.v3 = match word(&p[30..]) {
                    0 => false,
                    3 if self.offer.reducer => true,
                    _ => return Err("unsupported reducer"),
                };
                let n = word(&p[32..]);
                let at = word(&p[34..]);
                if n > 0 {
                    if at < 36 || at + n > p.len() {
                        return Err("invalid final capabilities");
                    }
                    for (id, _) in modules::capabilities(&p[at..at + n])? {
                        if matches!(id, 0x10 | 0x31) {
                            return Err("unsupported framing capability");
                        }
                    }
                }
            }
            0 | 3 | 5 => {}
            _ => return Err("invalid INIT_CONNECT module"),
        }
        if p[2] == 0 {
            if !self.saw_crypt || !self.saw_wd {
                return Err("missing required WD modules");
            }
            out.push(Action::Send(vec![4, 0, 0]));
            out.push(Action::Ready);
            self.phase = Phase::Running;
            self.milestone = "wd-connected";
        }
        Ok(())
    }

    pub fn input(&mut self, event: &Value) -> Result<Vec<Action>> {
        if self.phase == Phase::Closed {
            return Err("closed session");
        }
        if event["close"] == true {
            self.phase = Phase::Closed;
            return Ok(vec![Action::Closed]);
        }
        if self.phase != Phase::Running {
            return Ok(vec![]);
        }
        self.stage = "wd-input";
        let number = |key: &str, max: u64| {
            event[key]
                .as_u64()
                .filter(|v| *v <= max)
                .ok_or("invalid input number")
        };
        let p = if event.get("key").is_some() {
            let code = number("key", 0x17f)?;
            if !(1..128).contains(&(code & 255)) {
                return Err("invalid scancode");
            }
            let down = event["down"].as_bool().ok_or("missing key state")?;
            let scan = code as u8 | if down { 0 } else { 128 };
            if code >= 256 {
                vec![11, 2, 224, scan]
            } else {
                vec![10, scan]
            }
        } else {
            let x = match number("x", 1023)? {
                0 | 1 => 0,
                1022 | 1023 => 1023,
                x => x,
            };
            let y = number("y", 767)?;
            let buttons = number("buttons", 7)? as u8;
            let mut state = 0;
            for i in 0..3 {
                let mask = 1 << i;
                if (self.buttons ^ buttons) & mask != 0 {
                    state |= if buttons & mask != 0 { 2 } else { 4 } << (2 * i);
                }
            }
            self.buttons = buttons;
            let mut p = vec![13];
            for v in [65536 * x / 1024 + 1, 65536 * y / 768 + 1] {
                p.extend((v as u16).to_le_bytes());
            }
            p.push(state.max(1));
            p
        };
        let mut out = vec![];
        self.wire.send(&p, &mut out)?;
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    const ICA:&str="[WFClient]\r\nUsername=before\r\n[ApplicationServers]\nDemo=\n[Demo]\nInitialProgram=#Test\nUsername=U\nDomain=D\nClearPassword=P\nLaunchReference=A=B";
    fn sent(a: &Action) -> &[u8] {
        match a {
            Action::Send(b) => b,
            _ => panic!("expected send"),
        }
    }
    fn handshake(version: u8) -> Vec<u8> {
        let mut b = [DETECT, DETECT].concat();
        b.extend(packet16(
            0,
            &[
                9, 0, 3, 4, 0, 6, 0, 2, 0, 7, 0, 5, 0, 18, 0, 0, 6, 0, 33, 0, 64, 0,
            ],
        ));
        b.extend(packet16(2, &[12, 0, 1, 4, 0, 0, 0, 0, 11, 0, 0, 0]));
        let mut wd = [0; 40];
        wd[3] = 2;
        wd[30] = version;
        wd[32..].copy_from_slice(&[4, 0, 36, 0, 0, 0, 4, 0]);
        b.extend(packet16(2, &wd));
        b
    }
    fn session() -> Session {
        let mut s = Session::new(ICA).unwrap();
        assert!(s.start().unwrap().is_empty());
        s
    }
    #[test]
    fn detect_modules_and_input() {
        let mut s = session();
        let mut out = vec![];
        for byte in handshake(0) {
            out.extend(s.receive(&[byte]).unwrap());
        }
        assert_eq!(out.len(), 9);
        assert_eq!(sent(&out[0]), DETECT);
        for (i, class) in [2, 5, 4, 4, 3, 0].into_iter().enumerate() {
            let p = sent(&out[i + 1]);
            assert_eq!(word(&p[1..]), p.len() - 3);
            assert_eq!(word(&p[3..]), p.len() - 3);
            assert_eq!(&p[5..7], &[5 - i as u8, class]);
        }
        let wd = &sent(&out[1])[3..];
        assert_eq!(&wd[86..96], b"CTXTW  \0\x09\0");
        assert_eq!(word(&wd[80..]), 3);
        let vd = &sent(&out[5])[3..];
        assert_eq!(word(&vd[36..]), 9);
        assert_eq!(&vd[180..], Display::capabilities());
        assert_eq!(sent(&out[7]), [4, 0, 0]);
        assert!(matches!(out[8], Action::Ready));
        for (event, expected) in [
            (json!({"key":30,"down":true}), vec![3, 0, 0, 10, 30]),
            (
                json!({"key":331,"down":false}),
                vec![5, 0, 0, 11, 2, 224, 203],
            ),
            (
                json!({"x":0,"y":0,"buttons":7}),
                vec![7, 0, 0, 13, 1, 0, 1, 0, 42],
            ),
            (
                json!({"x":512,"y":384,"buttons":0}),
                vec![7, 0, 0, 13, 1, 128, 1, 128, 84],
            ),
        ] {
            assert_eq!(sent(&s.input(&event).unwrap()[0]), expected)
        }
        assert!(s.input(&json!({"key":128,"down":false})).is_err());
        assert!(matches!(
            s.input(&json!({"close":true})).unwrap()[..],
            [Action::Closed]
        ));
    }

    #[test]
    fn shared_input_vectors() {
        let v: std::collections::HashMap<String, Vec<u8>> = serde_json::from_str(include_str!(
            "../../Tests/ICAKitTests/Fixtures/direct-session.json"
        ))
        .unwrap();
        let mut s = session();
        s.receive(&handshake(0)).unwrap();
        for (name, event) in [
            ("key", json!({"key":30,"down":true})),
            ("click", json!({"x":512,"y":384,"buttons":1})),
        ] {
            assert_eq!(&sent(&s.input(&event).unwrap()[0])[3..], v[name]);
        }
    }

    fn encrypt(key: u8, chain: &mut u8, data: &[u8]) -> Vec<u8> {
        data.iter()
            .map(|b| {
                *chain ^= b ^ key;
                *chain
            })
            .collect()
    }
    #[test]
    fn basic_challenge_chaining_credentials_and_terminate() {
        let mut s = session();
        let mut b = handshake(0);
        b.extend([1, 0xc0, 2]);
        let out = s.receive(&b).unwrap();
        let reply = sent(out.last().unwrap());
        assert_eq!(&reply[..4], &[3, 0, 4, 0]);
        let key = reply[4];
        assert_ne!(key, 0);
        assert_eq!(s.first_image_stage(), "basic");
        let mut rx = key | 67;
        let challenge = encrypt(key, &mut rx, b"abcPermCrypt");
        let p = [&[13, 0, 7][..], &challenge].concat();
        assert_eq!(sent(&s.receive(&p).unwrap()[0]), p);
        let mut tx = rx;
        let request = encrypt(key, &mut rx, &[68, 2, 0, 1, 1]);
        assert!(s
            .receive(&[2, 0, request[0], request[1]])
            .unwrap()
            .is_empty());
        let reply = s
            .receive(&[3, 0, request[2], request[3], request[4]])
            .unwrap();
        let plain = [
            68, 26, 0, 2, 1, 12, 0, 0, 0, 16, 0, 0, 0, 20, 0, 0, 0, 85, 0, 0, 0, 68, 0, 0, 0, 80,
            0, 0, 0,
        ];
        assert_eq!(&sent(&reply[0])[2..], encrypt(key, &mut tx, &plain));
        let end = encrypt(key, &mut rx, &[5, 1, 1]);
        let out = s.receive(&[3, 0, end[0], end[1], end[2]]).unwrap();
        assert_eq!(&sent(&out[0])[2..], encrypt(key, &mut tx, &[5, 1, 2]));
        assert!(matches!(out[1], Action::Closed));
    }

    #[test]
    fn v3_fragmented_display_and_ping() {
        let mut s = session();
        s.receive(&handshake(3)).unwrap();
        assert!(s.receive(&[5, 0, 0, 0x90, 3, 4, 36]).unwrap().is_empty());
        // Rest of INIT, a one-pixel fill, then WD CHANNEL_MONITOR.
        let mut data = vec![
            0, 1, 2, 3, 4, 5, 0x83, 0, 4, 0, 20, 12, 127, 0, 0, 0, 0, 0, 0, 0x9d, 1, 2, 3, 0, 9,
        ];
        let n = (data.len() - 1) as u8;
        data.extend([63, 1, 1, 6, 254, n * 2, 38]);
        let mut frame = vec![data.len() as u8, 0];
        frame.extend(data);
        let out = s.receive(&frame).unwrap();
        assert_eq!(sent(&out[0]), [11, 0, 0, 58, 5, 0, 21, 1, 2, 3, 4, 16, 254]);
        assert_eq!(sent(&out[1])[3], 6);
        let Action::Frame(b) = &out[3] else {
            panic!("no frame")
        };
        assert_eq!(b.len(), 1024 * 768 * 4);
        assert_eq!(&b[..3], &[3, 2, 1]);
        assert_eq!(sent(&out[2]), [6, 0, 0, 63, 1, 2, 6, 254]);
    }

    fn clear_frame(packet: &[u8]) -> Vec<u8> {
        let mut frame = ((packet.len() + 1) as u16).to_le_bytes().to_vec();
        frame.push(0);
        frame.extend(packet);
        frame
    }

    #[test]
    fn resume_virtual_write_tracks_first_image_and_reset() {
        let mut s = session();
        s.receive(&handshake(0)).unwrap();
        assert_eq!(s.first_image_stage(), "wd-connected");
        s.receive(&clear_frame(&[0x2f, 9, 0x90])).unwrap();
        assert_eq!(s.first_image_stage(), "thinwire-init");
        let resume = packet16(
            0x43,
            &[
                9, 3, 1, 2, 3, 4, 5, 0x83, 0, 4, 0, 20, 12, 127, 0, 0, 0, 0, 0, 0,
            ],
        );
        s.receive(&clear_frame(&resume[..2])).unwrap();
        assert_eq!(s.diagnostic(), ("wd-packet", None));
        let out = s.receive(&clear_frame(&resume[2..])).unwrap();
        assert_eq!(sent(&out[0])[3..], [58, 5, 0, 21, 1, 2, 3, 4]);
        assert_eq!(s.first_image_stage(), "thinwire-draw");
        assert_eq!(s.diagnostic(), ("thinwire", None));
        s.receive(&clear_frame(&[5, 1, 0])).unwrap();
        assert_eq!(s.first_image_stage(), "wd-init");
        assert_eq!(s.diagnostic(), ("wd-init", None));
    }

    #[test]
    fn extensions_preserve_deferred_logon_and_monitor() {
        let mut s = session();
        s.receive(&handshake(3)).unwrap();
        // WD extension, credential request and ping. Read the V3 extension first.
        let mut frame = vec![68, 2, 0, 8, 1, 68, 2, 0, 1, 1, 63, 1, 1];
        frame.extend([26, 0xfe, 0xaa, 0xbb, 7, 2, 0xf8]);
        let out = s.receive(&clear_frame(&frame)).unwrap();
        assert_eq!(out.len(), 2);
        assert_eq!(&sent(&out[0])[3..8], &[68, 26, 0, 2, 1]);
        assert_eq!(sent(&out[1]), [6, 0, 0, 63, 1, 2, 6, 254]);
        assert_eq!(s.first_image_stage(), "logon");
        assert_eq!(s.diagnostic(), ("wd-packet", None));
        assert!(s.receive(&clear_frame(&frame)).is_err());
        assert_eq!(s.diagnostic(), ("wd-packet", Some(0x44)));
    }

    #[test]
    fn terminal_diagnostics_exclude_headers_channels_and_payloads() {
        for (version, bytes, expected) in [
            (0, vec![1, 0, 7], ("basic", None)),
            (0, clear_frame(&[5, 1, 0, 8]), ("wd-packet", Some(5))),
            (0, vec![1, 0, 2, 1, 0, 2], ("basic", None)),
            (3, clear_frame(&[1, 2, 39]), ("v3", None)),
            (3, clear_frame(&[1, 2, 0xf8]), ("v3", Some(1))),
            (3, clear_frame(&[0xaa, 7, 2, 0xf8]), ("v3", Some(7))),
            (
                0,
                clear_frame(&[0x43, 2, 0, 8, 0xaa]),
                ("wd-packet", Some(0x43)),
            ),
            (0, clear_frame(&[68, 2, 0, 3, 1]), ("wd-packet", Some(68))),
            (0, clear_frame(&[68, 1, 0, 1]), ("wd-packet", Some(68))),
            (
                0,
                clear_frame(&[0x30, 8, 9, 0x90, 3, 1, 2, 3, 4, 0x91]),
                ("thinwire", Some(0x90)),
            ),
            (
                0,
                [clear_frame(&[63, 1, 1]), vec![0, 0]].concat(),
                ("wd-frame", None),
            ),
        ] {
            let mut s = session();
            s.receive(&handshake(version)).unwrap();
            assert!(s.receive(&bytes).is_err());
            assert_eq!(s.diagnostic(), expected);
            assert!(s.receive(&[]).is_err());
            assert_eq!(s.diagnostic(), expected);
        }
    }

    #[test]
    fn malformed_streams_are_terminal() {
        assert!(Session::new("[App]\nInitialProgram=#x\nEncryptionLevelSession=EncRC5-0").is_err());
        for b in [
            vec![127, 1],
            handshake(2),
            [DETECT, &[0, 5, 0, 9, 0, 1, 4, 0]].concat(),
        ] {
            let mut s = session();
            assert!(s.receive(&b).is_err());
            assert!(s.receive(DETECT).is_err());
        }
        for b in [
            &[4, 0, 0, 1, 2, 39][..],
            &[4, 0, 0, 1, 12, 38],
            &[1, 0, 2, 2, 0, 7, 0],
        ] {
            let mut s = session();
            s.receive(&handshake(3)).unwrap();
            assert!(s.receive(b).is_err());
        }
    }

    #[test]
    fn inline_ui_offsets_and_obfuscation() {
        let mut s =
            Session::new(&format!("{ICA}\nClientName=Desk\nKeyboardLayout=00000409")).unwrap();
        s.start().unwrap();
        let out = s.receive(&[DETECT, &[0, 1, 0, 9]].concat()).unwrap();
        let mut ui = sent(&out[6])[3..].to_vec();
        assert_eq!(&ui[40..45], &[9, 4, 0, 0, 1]);
        assert_eq!(word(&ui[70..]), 97);
        assert_eq!(word(&ui[72..]), ui.len() - 97);
        let seed = ui[45];
        assert_ne!(seed, 0);
        for i in (98..ui.len()).rev() {
            ui[i] ^= ui[i - 1] ^ seed;
        }
        ui[97] ^= seed | 67;
        for (offset, expected) in [
            (46, "D"),
            (48, "U"),
            (50, "P"),
            (56, "#Test"),
            (68, "Desk"),
            (93, "A=B"),
        ] {
            let at = word(&ui[offset..]);
            let bytes: Vec<_> = expected
                .encode_utf16()
                .chain([0])
                .flat_map(u16::to_le_bytes)
                .collect();
            assert_eq!(&ui[at..at + bytes.len()], bytes);
        }
    }

    #[test]
    fn ticket_offer_does_not_bypass_legacy_limits() {
        let mut b = handshake(0);
        let i = b.windows(5).position(|w| w == [5, 0, 18, 0, 0]).unwrap();
        b[i + 4] = 2;
        for (field, limit) in [("Username", 20), ("Domain", 17), ("ClearPassword", 14)] {
            for n in [limit, limit + 1] {
                let mut s = Session::new(&format!(
                    "{ICA}\nLogonTicket=synthetic\n{field}={}",
                    "x".repeat(n)
                ))
                .unwrap();
                s.start().unwrap();
                s.receive(&b).unwrap();
                let result = s.receive(&clear_frame(&[68, 2, 0, 1, 1]));
                if n > limit {
                    assert_eq!(result.err(), Some("long credentials unsupported for V1"));
                } else {
                    assert_eq!(result.unwrap().len(), 1);
                }
            }
        }
    }

    #[test]
    fn ticket_request_and_offcrypt() {
        let mut s = Session::new(&format!("{ICA}\nLogonTicketType=T\nLogonTicket=A=B")).unwrap();
        s.start().unwrap();
        let mut b = handshake(0);
        // Change just the server credential passing version.
        let i = b.windows(5).position(|w| w == [5, 0, 18, 0, 0]).unwrap();
        b[i + 4] = 3;
        b.extend([1, 0, 2]);
        let out = s.receive(&b).unwrap();
        let key = sent(out.last().unwrap())[4];
        let mut chain = key | 67;
        let mut p = vec![10, 0, 6];
        p.extend(encrypt(key, &mut chain, b"OffCrypt "));
        assert_eq!(sent(&s.receive(&p).unwrap()[0]), p);
        let out = s.receive(&[5, 0, 68, 2, 0, 3, 1]).unwrap();
        let p = sent(&out[0]);
        assert_eq!(&p[..7], &[45, 0, 68, 42, 0, 4, 0]);
        assert_eq!(
            &p[7..23],
            &[16, 0, 0, 0, 20, 0, 0, 0, 24, 0, 0, 0, 28, 0, 32, 0]
        );
        assert_eq!(&p[39..], &[65, 0, 61, 0, 66, 0, 0, 0]);
        assert!(s.receive(&[5, 0, 68, 2, 0, 3, 1]).is_err());
    }

    #[test]
    fn encrypted_monitor_then_reset_in_one_read() {
        let mut s = session();
        let mut b = handshake(0);
        b.extend([1, 0, 2]);
        let out = s.receive(&b).unwrap();
        let key = sent(out.last().unwrap())[4];
        let mut rx = key | 67;
        let mut tx = rx;
        let mut data = vec![7, 0, 1];
        data.extend(encrypt(key, &mut rx, &[63, 1, 1, 5, 1, 0]));
        data.extend([0, 1, 0, 9]);
        let out = s.receive(&data).unwrap();
        assert_eq!(&sent(&out[0])[3..], encrypt(key, &mut tx, &[63, 1, 2]));
        assert_eq!(&sent(&out[1])[3..], encrypt(key, &mut tx, &[5, 1, 2]));
        assert!(matches!(out[2], Action::Reset));
        assert_eq!(sent(&out[3])[0], 1);
        assert_eq!(out.len(), 9);
        assert!(s.input(&json!({"key":30,"down":true})).unwrap().is_empty());
    }
    #[test]
    fn bounded_renegotiation() {
        let mut s = session();
        s.receive(DETECT).unwrap();
        for _ in 0..3 {
            assert!(matches!(s.receive(&[5, 1, 0]).unwrap()[1], Action::Reset));
        }
        assert!(s.receive(&[5, 1, 0]).is_err());
    }
}

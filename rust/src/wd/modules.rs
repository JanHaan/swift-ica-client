//! WDModules.swift wire layouts. All offsets are relative to the owning block.
use super::{packet16, word, Action, Result};
use crate::thinwire::Display;
use std::collections::{HashMap, HashSet};

pub(super) struct Logon {
    strings: [String; 7],
    layout: u32,
    client_name: String,
}

impl Logon {
    pub fn parse(ica: &str) -> Result<Self> {
        if !ica.starts_with('[') || ica.contains('\0') || ica.len() > 1024 * 1024 {
            return Err("invalid ICA file");
        }
        let mut fields = HashMap::new();
        let mut apps = HashSet::new();
        let mut section = "";
        for line in ica.split(['\r', '\n', '\x0b', '\x0c', '\u{85}', '\u{2028}', '\u{2029}']) {
            if let Some((name, _)) = line.strip_prefix('[').and_then(|s| s.split_once(']')) {
                section = name
            } else if let Some((key, value)) = line.split_once('=') {
                if section == "ApplicationServers" {
                    apps.insert(key);
                }
                if apps.contains(section) {
                    fields.insert(key, value);
                } else {
                    fields.entry(key).or_insert(value);
                }
            }
        }
        let get = |key| fields.get(key).copied().unwrap_or("");
        if !matches!(
            get("EncryptionLevelSession")
                .trim()
                .to_ascii_lowercase()
                .as_str(),
            "" | "basic" | "encrypt" | "none"
        ) {
            return Err("unsupported ICA encryption");
        }
        if matches!(get("InitialProgram"), "" | "#") {
            return Err("missing initial program");
        }
        let strings = [
            "Username",
            "Domain",
            "ClearPassword",
            "LogonTicketType",
            "LogonTicket",
            "InitialProgram",
            "LaunchReference",
        ]
        .map(|k| get(k).to_owned());
        if strings.iter().any(|s| s.encode_utf16().count() > 256) {
            return Err("ICA field too long");
        }
        let layout = u32::from_str_radix(get("KeyboardLayout"), 16).unwrap_or(0x407);
        let client_name = match get("ClientName") {
            "" => "LINUX-ICA",
            name if name.encode_utf16().count() <= 20 => name,
            _ => return Err("ICA client name too long"),
        };
        Ok(Self {
            strings,
            layout,
            client_name: client_name.to_owned(),
        })
    }

    pub fn credentials(&self, version: u8) -> Vec<u8> {
        let mut b = if version == 2 { vec![4, 0] } else { vec![2, 1] };
        let [user, domain, password, kind, ticket, ..] = &self.strings;
        if version == 2 {
            b.resize(18, 0);
            for (at, s) in [
                (2, user),
                (6, domain),
                (10, password),
                (14, kind),
                (16, ticket),
            ] {
                if !s.is_empty() {
                    let offset = b.len() - 2;
                    set(&mut b, at, offset);
                    z(&mut b, s);
                }
            }
        } else {
            b.resize(14, 0);
            for (at, s) in [(2, user), (6, domain), (10, password)] {
                let n = b.len() - 2;
                b[at] = n as u8;
                b[at + 2] = (n >> 8) as u8;
                z(&mut b, s);
            }
        }
        packet16(0x44, &b)
    }

    fn ui(&self, deferred: bool, seed: u8, date: &Date) -> Vec<u8> {
        let mut m = date.header(0, 8, b"", 97);
        m[6..18].copy_from_slice(&b"UIModule.class"[..12]);
        m[36] = 5; // desktop, no seamless channel
        m[40..44].copy_from_slice(&self.layout.to_le_bytes());
        m[44] = 1;
        m[45] = seed;
        m[66] = 1;
        m[70] = 97;
        m[76] = 1;
        m[83] = 12;
        m[92] = 16;
        let [user, domain, password, _, _, program, reference] = &self.strings;
        let fields: [(usize, &str); 11] = [
            (46, domain),
            (48, user),
            (50, password),
            (52, "none"),
            (54, ""),
            (56, program),
            (68, &self.client_name),
            (74, ""),
            (88, "ReceiverWeb"),
            (90, "26.7.0.124"),
            (93, reference),
        ];
        for (at, s) in fields {
            append_offset(&mut m, at);
            z(&mut m, if deferred && at <= 50 { "" } else { s });
        }
        append_offset(&mut m, 95);
        m.extend([6, 0, 1, 0, 2, 0]);
        let n = m.len() - 97;
        set(&mut m, 72, n);
        let mut previous = (seed | 0x43) ^ seed;
        for byte in &mut m[97..] {
            *byte ^= previous ^ seed;
            previous = *byte;
        }
        m
    }
}

fn z(b: &mut Vec<u8>, s: &str) {
    b.extend(s.encode_utf16().chain([0]).flat_map(u16::to_le_bytes))
}
fn set(m: &mut [u8], at: usize, n: usize) {
    m[at..at + 2].copy_from_slice(&(n as u16).to_le_bytes())
}
fn append_offset(m: &mut [u8], at: usize) {
    let n = m.len();
    set(m, at, n)
}

struct Date {
    year: usize,
    month: usize,
    day: usize,
    time: [u8; 4],
}
impl Date {
    fn now() -> Result<Self> {
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| "invalid clock")?;
        let mut days = (t.as_secs() / 86400) as usize;
        let mut year = 1970;
        loop {
            if year > 2107 {
                return Err("invalid clock");
            }
            let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
            for (i, len) in [
                31,
                28 + usize::from(leap),
                31,
                30,
                31,
                30,
                31,
                31,
                30,
                31,
                30,
                31,
            ]
            .into_iter()
            .enumerate()
            {
                if days < len {
                    let s = t.as_secs();
                    return Ok(Self {
                        year,
                        month: i + 1,
                        day: days + 1,
                        time: [
                            (s / 3600 % 24) as u8,
                            (s / 60 % 60) as u8,
                            (s % 60) as u8,
                            (t.subsec_millis() / 10) as u8,
                        ],
                    });
                }
                days -= len;
            }
            year += 1;
        }
    }
    fn header(&self, class: u8, high: u8, host: &[u8], size: usize) -> Vec<u8> {
        let mut m = vec![0; size];
        m[3..6].copy_from_slice(&[class, 1, high]);
        m[19..19 + host.len()].copy_from_slice(host);
        set(
            &mut m,
            28,
            (self.year.saturating_sub(1980) << 9) | (self.month << 5) | self.day,
        );
        let [h, mn, s, _] = self.time.map(usize::from);
        set(&mut m, 30, (h << 11) | (mn << 5) | (s / 2));
        m
    }
}

fn thinwire(date: &Date, numbered: bool) -> Result<Vec<u8>> {
    let mut m = date.header(3, 5, b"VDTW30", 180);
    set(&mut m, 36, if numbered { 9 } else { 1 << 9 });
    for (at, width, height, color) in [(48, 1024u32, 768u32, 8), (72, 5120, 4096, 12)] {
        let d = &mut m[at..at + 24];
        d[0] = 2;
        d[3] = 128;
        d[4..8].copy_from_slice(&(width * height).to_le_bytes());
        set(d, 8, 0x1909);
        d[12] = color;
        d[16] = 20;
        d[18] = 1;
        set(d, 20, width as usize);
        set(d, 22, height as usize);
    }
    set(&mut m, 132, 0x8000);
    m[136..140].copy_from_slice(&(5120u32 * 4096).to_le_bytes());
    m[160] = 8;
    m[164] = 21;
    m[166] = 14;
    m[168..172].copy_from_slice(&((1u32 << 21) / 12).to_le_bytes());
    let caps = Display::capabilities();
    if caps.len() > 65535 - m.len() {
        return Err("display capabilities too large");
    }
    set(&mut m, 176, caps.len());
    append_offset(&mut m, 178);
    m.extend(caps);
    Ok(m)
}

pub fn capabilities(data: &[u8]) -> Result<Vec<(usize, &[u8])>> {
    if data.len() < 4 {
        return Err("short capability block");
    }
    let mut at = word(&data[2..]);
    if data[1] != 0 && at < 4 {
        return Err("invalid capability offset");
    }
    let mut caps = vec![];
    for _ in 0..data[1] {
        if at + 4 > data.len() {
            return Err("short capability");
        }
        let n = word(&data[at..]);
        if n < 4 || at + n > data.len() {
            return Err("invalid capability length");
        }
        caps.push((word(&data[at + 2..]), &data[at + 4..at + n]));
        at += n;
    }
    Ok(caps)
}

#[derive(Default)]
pub(super) struct Offer {
    pub reducer: bool,
    pub credentials: u8,
}
impl Offer {
    pub fn respond(
        &mut self,
        request: &[u8],
        logon: &Logon,
        seed: u8,
        out: &mut Vec<Action>,
    ) -> Result<()> {
        if request.first().copied().unwrap_or(0) <= 6 {
            return Err("unsupported WD level");
        }
        let mut seen = HashSet::new();
        let mut caps = vec![0, 1, 4, 0];
        let offered = if request.len() == 1 {
            vec![]
        } else {
            capabilities(&request[1..])?
        };
        for (id, body) in offered {
            if !seen.insert(id) {
                continue;
            }
            let reply = match id {
                2 if body.len() >= 2 => {
                    let flags = body[0] & 12;
                    self.reducer = flags != 0;
                    vec![flags, 0]
                }
                9 => vec![],
                0x12 => {
                    self.credentials = if !logon.strings[4].is_empty()
                        && body.first().copied().unwrap_or(0) >= 2
                    {
                        2
                    } else {
                        1
                    };
                    if self.credentials == 2 {
                        vec![2, 0]
                    } else {
                        vec![0]
                    }
                }
                0x21 if body.len() >= 2 && word(body) > 9 => vec![word(body).min(64) as u8, 0],
                2 | 0x21 => return Err("invalid WD capability"),
                _ => continue,
            };
            caps[1] += 1;
            caps.extend([4 + reply.len() as u8, 0, id as u8, 0]);
            caps.extend(reply);
        }
        caps.extend([4, 0, 5, 0]);
        if !seen.contains(&9)
            && self.credentials != 2
            && logon
                .strings
                .iter()
                .zip([20, 17, 14])
                .any(|(s, n)| s.encode_utf16().count() > n)
        {
            return Err("long credentials unsupported");
        }
        let date = Date::now()?;
        let mut wd = date.header(2, 9, b"WDICA", 86);
        wd[36..40].copy_from_slice(&0x149a97f5u32.to_le_bytes());
        wd[40] = date.day as u8;
        wd[41] = date.month as u8;
        set(&mut wd, 42, date.year);
        wd[44..48].copy_from_slice(&date.time);
        wd[48] = 15;
        for (at, n) in [
            (56, 5000),
            (58, 100),
            (60, 100),
            (62, 65535),
            (64, 65535),
            (66, 257),
            (72, 1),
            (74, 86),
            (80, if self.reducer { 3 } else { 0 }),
            (82, caps.len()),
            (84, 96),
        ] {
            set(&mut wd, at, n)
        }
        wd.extend(b"CTXTW  \0\x09\0");
        wd.extend(caps);
        let mut td = date.header(5, 2, b"", 60);
        set(&mut td, 36, 1460);
        td[38] = 2;
        td[40..42].copy_from_slice(&443u16.to_be_bytes());
        let mut framing = date.header(4, 2, b"PDRFRAME", 40);
        framing[36] = 9;
        let mut crypt = date.header(4, 1, b"PDCRYPT1", 41);
        crypt[36] = 11;
        crypt[40] = 1;
        let modules = [
            wd,
            td,
            framing,
            crypt,
            thinwire(&date, seen.contains(&0x21))?,
            logon.ui(self.credentials != 0, seed, &date),
        ];
        for (i, mut m) in modules.into_iter().enumerate() {
            append_offset(&mut m, 0);
            m[2] = 5 - i as u8;
            out.push(Action::Send(packet16(1, &m)));
        }
        Ok(())
    }
}

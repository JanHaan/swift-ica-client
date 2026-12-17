//! Pure planning from flattened, case-sensitive ICA fields and caller-supplied
//! switches. Plans can contain credentials and tickets, so avoid Debug on them.
//! Swift and the locked segmentation crate may differ on newly assigned Unicode characters.
use std::collections::HashMap;
use unicode_segmentation::UnicodeSegmentation;

pub type Fields<'a> = HashMap<&'a str, &'a str>;

#[derive(PartialEq, Eq)]
pub enum Route {
    Direct,
    Gateway,
}

#[derive(Clone, Copy)]
pub struct Endpoint<'a> {
    pub host: &'a str,
    pub port: u16,
}

pub enum Framing<'a> {
    Cgp {
        ticket: Option<&'a str>,
    },
    Raw,
    Socks {
        target: Endpoint<'a>,
        username: Option<&'a str>,
        password: Option<&'a str>,
    },
}

pub struct Plan<'a> {
    pub route: Route,
    pub endpoint: Endpoint<'a>,
    pub tls: bool,
    pub framing: Framing<'a>,
    pub secure_ica: Option<&'a str>,
}

impl Plan<'_> {
    pub fn refused(&self, require_tls: bool) -> bool {
        require_tls && !self.tls
    }
}

pub enum Failure<'a> {
    MissingAddress,
    BadAddress,
    UnsupportedEncryption(&'a str),
}

fn trimmed(value: &str) -> &str {
    value.trim_matches(|c: char| {
        c == '\t'
            || c == '\u{200b}'
            || (c.is_whitespace() && !matches!(c, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}'))
    })
}

// Swift unsigned initializers also accept a negatively signed zero.
fn number(value: &str) -> Option<u16> {
    match value.strip_prefix('-') {
        Some(s) if !s.is_empty() && s.bytes().all(|b| b == b'0') => Some(0),
        _ => value.parse().ok(),
    }
}

// Swift splits on Character boundaries. A colon with an attached
// combining mark, for instance, is part of the name, not a port separator.
fn split_character<'a>(s: &'a str, separator: &'static str) -> impl Iterator<Item = &'a str> {
    let mut start = 0;
    s.grapheme_indices(true)
        .filter_map(move |(i, g)| (g == separator).then_some((i, g.len())))
        .chain(std::iter::once((s.len(), 0)))
        .map(move |(i, len)| {
            let field = &s[start..i];
            start = i + len;
            field
        })
}

fn last_port(s: &str) -> Option<(&str, u16)> {
    let (i, _) = s.grapheme_indices(true).rfind(|(_, g)| *g == ":")?;
    Some((&s[..i], number(&s[i + 1..])?))
}

fn endpoint(text: &str, default: u16) -> Endpoint<'_> {
    let host = trimmed(text);
    if host.graphemes(true).next() == Some("[") {
        if let Some((i, _)) = host.grapheme_indices(true).find(|(_, g)| *g == "]") {
            let rest = &host[i + 1..];
            let port = rest.strip_prefix(':').and_then(number).unwrap_or(default);
            return Endpoint {
                host: &host[1..i],
                port,
            };
        }
    }
    let mut parts = split_character(host, ":");
    if let (Some(name), Some(suffix), None) = (parts.next(), parts.next(), parts.next()) {
        return Endpoint {
            host: name,
            port: number(suffix).unwrap_or(default),
        };
    }
    Endpoint {
        host,
        port: default,
    }
}

fn ticket(address: &str) -> bool {
    let mut bare = address.graphemes(true).next() != Some("[");
    let mut count = 0;
    for g in address.graphemes(true) {
        match g {
            // Swift compares U+037E (Greek question mark) as a semicolon.
            ";" | "\u{037e}" | " " => return true,
            "." | ":" => bare = false,
            _ => {}
        }
        count += 1;
    }
    bare && count >= 24
}

fn secure_level(value: &str) -> bool {
    let lower = value.to_ascii_lowercase();
    let mut chars = lower.graphemes(true);
    while let Some(c) = chars.next() {
        let suffix = match c {
            "r" => "c5",
            "s" => "ecureica",
            _ => continue,
        };
        if chars.clone().take(suffix.len()).eq(suffix.graphemes(true)) {
            return true;
        }
    }
    ["-0", "-40", "-56", "-128"]
        .iter()
        .any(|suffix| lower.ends_with(suffix))
}

pub fn plan<'a>(fields: &Fields<'a>, env: &Fields<'_>) -> Result<Plan<'a>, Failure<'a>> {
    let get = |key: &str| fields.get(key).copied().filter(|s| !s.is_empty());
    let enabled = |key| {
        get(key)
            .is_some_and(|s| matches!(s.to_ascii_lowercase().as_str(), "on" | "yes" | "true" | "1"))
    };
    let secure_ica = get("EncryptionLevelSession")
        .map(trimmed)
        .filter(|s| secure_level(s));
    if let Some(level) = secure_ica {
        if env.get("ICA_IGNORE_ENCRYPTION_LEVEL") != Some(&"1") {
            return Err(Failure::UnsupportedEncryption(level));
        }
    }
    let address = get("Address").ok_or(Failure::MissingAddress)?;
    let proxy = get("SSLProxyHost").map(|s| endpoint(s, 443));
    let bind = enabled("CGPSecurityTicket");
    let tls = enabled("SSLEnable");
    let is_ticket = ticket(address);
    let socks = |target| Framing::Socks {
        target,
        username: get("Username"),
        password: get("ClearPassword"),
    };

    if let Some(peer) = proxy {
        if (bind && (tls || is_ticket)) || (tls && is_ticket) {
            let framing = if bind {
                Framing::Cgp {
                    ticket: Some(address),
                }
            } else {
                let (host, port) = last_port(address).unwrap_or((address, 1494));
                socks(Endpoint { host, port })
            };
            return Ok(Plan {
                route: Route::Gateway,
                endpoint: peer,
                tls: true,
                framing,
                secure_ica,
            });
        }
    }
    if is_ticket {
        return Err(Failure::BadAddress);
    }
    let target = endpoint(address, 1494);
    if target.host.is_empty() {
        return Err(Failure::BadAddress);
    }
    let cgp_address = get("CGPAddress");
    let cgp = (bind || cgp_address.is_some()) && env.get("ICA_DIRECT_CGP") != Some(&"0");
    let peer = if tls {
        proxy.unwrap_or(Endpoint {
            host: target.host,
            port: 443,
        })
    } else if cgp {
        let port = cgp_address.map_or(2598, |s| endpoint(s, 2598).port);
        Endpoint {
            host: target.host,
            port,
        }
    } else {
        target
    };
    let framing = if cgp {
        Framing::Cgp { ticket: None }
    } else if tls && env.get("ICA_DIRECT_TLS_SOCKS") != Some(&"0") {
        socks(target)
    } else {
        Framing::Raw
    };
    Ok(Plan {
        route: Route::Direct,
        endpoint: peer,
        tls,
        framing,
        secure_ica,
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Off,
    Preferred,
    On,
}

impl Mode {
    fn parse(value: &str) -> Option<Self> {
        match value.to_ascii_lowercase().as_str() {
            "on" => Some(Self::On),
            "pref" | "preferred" => Some(Self::Preferred),
            "0" | "off" | "no" => Some(Self::Off),
            _ => None,
        }
    }

    pub fn requested(fields: &Fields<'_>, env: &Fields<'_>) -> Self {
        env.get("ICA_EDT")
            .and_then(|v| Self::parse(v))
            .or_else(|| {
                fields
                    .get("HDXoverUDP")
                    .and_then(|v| Self::parse(trimmed(v)))
            })
            .unwrap_or(Self::Off)
    }
}

pub struct EdtTarget<'a> {
    pub endpoint: Endpoint<'a>,
    pub dtls_server_name: Option<&'a str>,
    pub peer_ipv4: Option<[u8; 4]>,
}

pub struct Choice<'a> {
    pub requested: Mode,
    pub mode: Mode,
    pub target: Option<EdtTarget<'a>>,
}

fn ipv4(host: &str) -> Option<[u8; 4]> {
    let mut parts = split_character(host, ".");
    let mut bytes = [0; 4];
    for byte in &mut bytes {
        *byte = number(parts.next()?)?.try_into().ok()?;
    }
    parts.next().is_none().then_some(bytes)
}

fn udp_endpoint(text: &str) -> Option<Endpoint<'_>> {
    let (host, port) = last_port(text)?;
    let host = host.trim_matches(['[', ']']);
    if host.is_empty() {
        return None;
    }
    Some(Endpoint { host, port })
}

pub fn choose<'a>(fields: &Fields<'a>, plan: &Plan<'a>, env: &Fields<'_>) -> Choice<'a> {
    let requested = Mode::requested(fields, env);
    let tcp = Choice {
        requested,
        mode: Mode::Off,
        target: None,
    };
    if requested == Mode::Off
        || plan.route != Route::Direct
        || !matches!(plan.framing, Framing::Cgp { .. })
    {
        return tcp;
    }
    let mut peer = if plan.tls {
        plan.endpoint
    } else {
        let mut udp = fields
            .get("UDPCGPPort")
            .and_then(|s| udp_endpoint(s))
            .unwrap_or(Endpoint {
                host: plan.endpoint.host,
                port: 2598,
            });
        if udp.host == "*" {
            udp.host = plan.endpoint.host;
        }
        udp
    };
    if peer.host.graphemes(true).any(|g| g == ":") {
        return tcp;
    }
    if let Some(port) = env.get("ICA_EDT_PORT").and_then(|s| number(s)) {
        peer.port = port;
    }
    let address_ip = fields
        .get("Address")
        .and_then(|s| split_character(s, ":").find(|s| !s.is_empty()))
        .and_then(ipv4);
    let target = EdtTarget {
        endpoint: peer,
        dtls_server_name: plan.tls.then_some(peer.host),
        peer_ipv4: if plan.tls {
            address_ip
        } else {
            ipv4(peer.host).or(address_ip)
        },
    };
    Choice {
        requested,
        mode: requested,
        target: Some(target),
    }
}

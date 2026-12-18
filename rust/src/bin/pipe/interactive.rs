//! One TCP connection, one owner of TLS and protocol state. Only the bounded
//! input queue crosses threads. Dropping the helper also stops its stdin reader.
use super::{cgp, Diagnostic};
use ica_core::{
    store::DirectPlan,
    wd::{Action, Session},
};
use serde_json::Value;
use std::{
    io::{self, ErrorKind::*, Read, Write},
    net::{TcpStream, ToSocketAddrs},
    sync::mpsc::{self, Receiver, TryRecvError},
    time::{Duration, Instant},
};

const TIMEOUT: Duration = Duration::from_secs(20);
const TICK: Duration = Duration::from_millis(16);
trait Duplex: Read + Write {}
impl<T: Read + Write> Duplex for T {}

fn socks(stream: &mut impl Duplex, host: &str, port: u16) -> io::Result<()> {
    let len = u8::try_from(host.len()).map_err(|_| InvalidInput)?;
    if len == 0 || port == 0 {
        return Err(InvalidInput.into());
    }
    stream.write_all(&[5, 1, 0])?;
    let mut reply = [0; 2];
    stream.read_exact(&mut reply)?;
    if reply != [5, 0] {
        return Err(InvalidData.into());
    }
    let mut request = vec![5, 1, 0, 3, len];
    request.extend(host.as_bytes());
    request.extend(port.to_be_bytes());
    stream.write_all(&request)?;
    let mut header = [0; 4];
    stream.read_exact(&mut header)?;
    let n = match header {
        [5, 0, 0, 1] => 4,
        [5, 0, 0, 4] => 16,
        [5, 0, 0, 3] => {
            let mut b = [0];
            stream.read_exact(&mut b)?;
            usize::from(b[0])
        }
        _ => return Err(InvalidData.into()),
    };
    stream.read_exact(&mut vec![0; n + 2])
}

pub fn connect(p: DirectPlan, d: &mut Diagnostic) -> io::Result<()> {
    eprintln!(
        "Direct {} / {}",
        if p.tls { "TLS" } else { "plain TCP" },
        p.framing
    );
    let session = Session::new(&p.ica).map_err(|reason| d.protocol("ica", None, reason))?;
    d.layer = "dns";
    let host = p.host.clone();
    let port = p.port;
    let (addresses, result) = mpsc::sync_channel(1);
    // getaddrinfo can outlast the helper's deadline. No shared runtime waits
    // for the resolver thread when this single-session process exits.
    std::thread::spawn(move || {
        let _ = addresses.send(
            (host.as_str(), port)
                .to_socket_addrs()
                .map(|list| list.take(4).collect::<Vec<_>>()),
        );
    });
    let started = Instant::now();
    let peers = result.recv_timeout(TIMEOUT).map_err(|_| TimedOut)??;
    d.layer = "tcp";
    let mut result = Err(io::Error::from(NotConnected));
    for addr in peers {
        let remaining = TIMEOUT.checked_sub(started.elapsed()).ok_or(TimedOut)?;
        result = TcpStream::connect_timeout(&addr, remaining);
        if result.is_ok() {
            break;
        }
    }
    let tcp = result?;
    tcp.set_nodelay(true)?;
    tcp.set_read_timeout(Some(TIMEOUT))?;
    tcp.set_write_timeout(Some(TIMEOUT))?;
    let control = tcp.try_clone()?;
    if p.tls {
        d.layer = "tls";
        let mut roots = rustls::RootCertStore::empty();
        roots.add_parsable_certificates(rustls_native_certs::load_native_certs()?);
        let config = rustls::ClientConfig::builder_with_provider(
            rustls::crypto::ring::default_provider().into(),
        )
        .with_safe_default_protocol_versions()
        .map_err(|_| InvalidInput)?
        .with_root_certificates(roots)
        .with_no_client_auth();
        let name = p.host.try_into().map_err(|_| InvalidInput)?;
        let conn = rustls::ClientConnection::new(config.into(), name).map_err(|_| InvalidInput)?;
        let mut tls = rustls::StreamOwned::new(conn, tcp);
        while tls.conn.is_handshaking() {
            tls.conn.complete_io(&mut tls.sock)?;
        }
        if let Some((host, port)) = p.socks_target {
            d.layer = "socks";
            socks(&mut tls, &host, port)?;
        }
        control.set_read_timeout(Some(TICK))?;
        let result = run(session, &mut tls, p.framing == "cgp", d);
        tls.conn.send_close_notify();
        // The peer may have already closed. Preserve the session outcome.
        let _ = tls.flush();
        result
    } else {
        control.set_read_timeout(Some(TICK))?;
        run(session, tcp, p.framing == "cgp", d)
    }
}

pub fn run(
    session: Session,
    wire: impl Read + Write,
    cgp: bool,
    d: &mut Diagnostic,
) -> io::Result<()> {
    let (tx, rx) = mpsc::sync_channel(64);
    std::thread::spawn(move || {
        while let Some(event) = super::input(512) {
            if tx.send(event).is_err() {
                break;
            }
        }
    });
    drive(session, wire, cgp, rx, io::stdout().lock(), d)
}

fn drive(
    mut session: Session,
    mut wire: impl Duplex,
    cgp: bool,
    rx: Receiver<Value>,
    mut ui: impl Write,
    d: &mut Diagnostic,
) -> io::Result<()> {
    d.phase = "handshake";
    d.layer = "cgp-bind";
    d.progress = if cgp { "cgp-signature" } else { "ica-detect" };
    let mut channel = cgp.then(cgp::Channel::default);
    if cgp {
        wire.write_all(&cgp::bind())?;
    }
    let mut started = false;
    let mut ready = false;
    let mut delivered_image = false;
    // The local pipe preserves ordering in each direction, but old input can
    // still be in flight when a new desktop becomes ready.
    let mut generation = 0u64;
    let mut last = Instant::now();
    let mut deadline = last + TIMEOUT;
    let mut buffer = [0; 16384];
    loop {
        if let Some(ch) = channel.as_ref().filter(|ch| !ch.connected()) {
            d.progress = ch.stage();
        }
        check_deadline(ready, deadline, Instant::now(), d)?;
        let mut actions = Vec::new();
        if !started && channel.as_ref().is_none_or(cgp::Channel::connected) {
            actions.extend(session.start().map_err(|r| d.protocol("wd", None, r))?);
            d.progress = "ica-detect";
            started = true;
        }
        for _ in 0..64 {
            match rx.try_recv() {
                Ok(event) if !started && event["close"] == true => return closed(&mut ui),
                Ok(event)
                    if started
                        && (event["close"] == true
                            || (ready
                                && event["generation"].as_u64().unwrap_or(0) == generation)) =>
                {
                    actions.extend(
                        session
                            .input(&event)
                            .map_err(|_| d.protocol("input", None, "invalid input event"))?,
                    )
                }
                Ok(_) => continue,
                // An input pipe closed by its owner is a local disconnect.
                Err(TryRecvError::Disconnected) if !started => return closed(&mut ui),
                Err(TryRecvError::Disconnected) => actions.push(Action::Closed),
                Err(TryRecvError::Empty) => break,
            }
            if matches!(actions.last(), Some(Action::Closed)) {
                break;
            }
        }
        for action in actions {
            if emit(action, &mut wire, &channel, &mut ui, &mut ready, d)? {
                return Ok(());
            }
        }
        if let Some(ch) = channel.as_mut() {
            if ch.connected() && last.elapsed() >= Duration::from_secs(3) {
                d.layer = "cgp-keepalive";
                ch.keepalive(&mut wire)?;
                last = Instant::now();
            }
        }
        d.layer = "socket-read";
        let count = match wire.read(&mut buffer) {
            Ok(0) => return Err(UnexpectedEof.into()),
            Ok(n) => n,
            Err(e) if matches!(e.kind(), WouldBlock | TimedOut | Interrupted) => continue,
            Err(e) => return Err(e),
        };
        let chunk = &buffer[..count];
        let data;
        let payload = if let Some(ch) = channel.as_mut() {
            data = ch.feed(chunk, &mut wire).map_err(|error| {
                d.layer = ch.stage();
                if error.kind() == InvalidData {
                    let reason = match ch.opcode {
                        Some(8) => "peer channel close",
                        Some(12..=255) => "unsupported CGP command",
                        Some(7) => "rejected or invalid channel open",
                        _ => "invalid CGP packet",
                    };
                    d.protocol(ch.stage(), ch.opcode, reason);
                }
                error
            })?;
            &data[..]
        } else {
            chunk
        };
        let finishing = channel.as_ref().is_some_and(cgp::Channel::finishing);
        if payload.is_empty() && !finishing {
            continue;
        }
        if !started {
            for action in session.start().map_err(|r| d.protocol("wd", None, r))? {
                if emit(action, &mut wire, &channel, &mut ui, &mut ready, d)? {
                    return Ok(());
                }
            }
            d.progress = "ica-detect";
            started = true;
        }
        let result = session.receive(payload);
        d.progress = session.first_image_stage();
        d.framing = session.negotiated_framing();
        let mut actions = result.map_err(|reason| {
            // A single read may complete INIT_CONNECT and immediately fail
            // decoding the first frame, before Ready can be delivered.
            if !ready && d.framing.is_some() {
                d.phase = "first-image";
            }
            let (layer, opcode) = session.diagnostic();
            d.protocol(layer, opcode, reason)
        })?;
        let remote_wd_close = matches!(actions.last(), Some(Action::Closed));
        if finishing && !remote_wd_close {
            actions.push(Action::Closed);
        }
        for action in actions {
            if matches!(action, Action::Closed) && !delivered_image {
                d.layer = "disconnect";
                disconnect(&mut wire, &channel)?;
                let layer = if remote_wd_close { "wd" } else { "cgp" };
                return Err(d
                    .protocol(layer, None, "peer closed before first image")
                    .into());
            }
            if matches!(action, Action::Reset) {
                d.phase = "renegotiation";
                generation += 1;
                deadline = Instant::now() + TIMEOUT;
            }
            if matches!(action, Action::Ready) {
                d.phase = "first-image";
                deadline = Instant::now() + Duration::from_secs(90);
            }
            if emit(action, &mut wire, &channel, &mut ui, &mut ready, d)? {
                return Ok(());
            }
            delivered_image |= ready;
        }
    }
}
fn check_deadline(
    ready: bool,
    deadline: Instant,
    now: Instant,
    d: &mut Diagnostic,
) -> io::Result<()> {
    if !ready && now >= deadline {
        d.layer = "deadline";
        return Err(TimedOut.into());
    }
    Ok(())
}

fn disconnect(wire: &mut impl Write, channel: &Option<cgp::Channel>) -> io::Result<()> {
    if let Some(ch) = channel {
        ch.finish(wire)?;
    }
    wire.flush()
}

fn closed(ui: &mut impl Write) -> io::Result<()> {
    ui.write_all(b"{\"closed\":true}\n")?;
    ui.flush()
}
fn emit(
    action: Action,
    wire: &mut impl Write,
    channel: &Option<cgp::Channel>,
    ui: &mut impl Write,
    ready: &mut bool,
    d: &mut Diagnostic,
) -> io::Result<bool> {
    d.layer = "ui-write";
    match action {
        Action::Send(bytes) => {
            d.layer = "socket-write";
            if let Some(ch) = channel {
                ch.send(wire, &bytes)?
            } else {
                wire.write_all(&bytes)?
            }
        }
        Action::Reset => {
            *ready = false;
            ui.write_all(b"{\"reset\":true}\n")?;
        }
        Action::Ready => {
            eprintln!("WD connected, PDCRYPT1, CTXTW desktop");
            // INIT_CONNECT can precede deferred logon. Wait for actual pixels.
            *ready = false;
        }
        Action::Frame(bytes) => {
            if bytes.len() != 1024 * 768 * 4 {
                return Err(InvalidData.into());
            }
            if !*ready {
                ui.write_all(b"{\"ready\":true}\n")?;
                *ready = true;
            }
            ui.write_all(b"{\"frame\":3145728}\n")?;
            ui.write_all(&bytes)?;
            d.phase = "interactive";
        }
        Action::Closed => {
            d.layer = "disconnect";
            disconnect(wire, channel)?;
            closed(ui)?;
            return Ok(true);
        }
    }
    ui.flush()?;
    Ok(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn first_image_deadline_is_not_an_idle_timeout() {
        let mut d = Diagnostic::new();
        d.phase = "first-image";
        d.progress = "thinwire-draw";
        let now = Instant::now();
        let limit = now + Duration::from_secs(90);
        check_deadline(false, limit, now, &mut d).unwrap();
        let error = check_deadline(false, limit, limit, &mut d).unwrap_err();
        assert_eq!(d.line(error.kind()),"Direct session failure phase=first-image progress=thinwire-draw layer=deadline reason=timeout");
        check_deadline(true, limit, limit, &mut d).unwrap();
    }
    #[test]
    fn socks_no_auth_only() {
        let mut ok = io::Cursor::new(vec![
            0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0,
        ]);
        socks(&mut ok, "x", 1494).unwrap();
        assert_eq!(&ok.into_inner()[5..13], &[5, 1, 0, 3, 1, b'x', 5, 214]);
        let mut refused = io::Cursor::new(vec![0, 0, 0, 5, 2]);
        assert!(socks(&mut refused, "x", 1494).is_err());
    }
}

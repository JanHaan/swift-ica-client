//! One TCP connection, one owner of TLS and protocol state. Only the bounded
//! input queue crosses threads. Dropping the helper also stops its stdin reader.
use super::cgp;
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

pub fn connect(p: DirectPlan) -> io::Result<()> {
    eprintln!(
        "Direct {} / {}",
        if p.tls { "TLS" } else { "plain TCP" },
        p.framing
    );
    let session = Session::new(&p.ica).map_err(|_| InvalidData)?;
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
    let tcp = peers
        .iter()
        .find_map(|addr| {
            let remaining = TIMEOUT.checked_sub(started.elapsed())?;
            TcpStream::connect_timeout(addr, remaining).ok()
        })
        .ok_or(NotConnected)?;
    tcp.set_nodelay(true)?;
    tcp.set_read_timeout(Some(TIMEOUT))?;
    tcp.set_write_timeout(Some(TIMEOUT))?;
    let control = tcp.try_clone()?;
    if p.tls {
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
            socks(&mut tls, &host, port)?;
        }
        control.set_read_timeout(Some(TICK))?;
        let result = run(session, &mut tls, p.framing == "cgp");
        tls.conn.send_close_notify();
        // The peer may have already closed. Preserve the session outcome.
        let _ = tls.flush();
        result
    } else {
        control.set_read_timeout(Some(TICK))?;
        run(session, tcp, p.framing == "cgp")
    }
}

pub fn run(session: Session, wire: impl Read + Write, cgp: bool) -> io::Result<()> {
    let (tx, rx) = mpsc::sync_channel(64);
    std::thread::spawn(move || {
        while let Some(event) = super::input(512) {
            if tx.send(event).is_err() {
                break;
            }
        }
    });
    drive(session, wire, cgp, rx, io::stdout().lock())
}

fn drive(
    mut session: Session,
    mut wire: impl Duplex,
    cgp: bool,
    rx: Receiver<Value>,
    mut ui: impl Write,
) -> io::Result<()> {
    let mut channel = cgp.then(cgp::Channel::default);
    if cgp {
        wire.write_all(&cgp::bind())?;
    }
    let mut started = false;
    let mut ready = false;
    // The local pipe preserves ordering in each direction, but old input can
    // still be in flight when a new desktop becomes ready.
    let mut generation = 0u64;
    let mut last = Instant::now();
    let mut deadline = last + TIMEOUT;
    let mut buffer = [0; 16384];
    loop {
        if !ready && Instant::now() > deadline {
            return Err(TimedOut.into());
        }
        let mut actions = Vec::new();
        if !started && channel.as_ref().is_none_or(cgp::Channel::connected) {
            actions.extend(session.start().map_err(|_| InvalidData)?);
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
                    actions.extend(session.input(&event).map_err(|_| InvalidInput)?)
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
            if emit(action, &mut wire, &channel, &mut ui, &mut ready)? {
                return Ok(());
            }
        }
        if let Some(ch) = channel.as_mut() {
            if ch.connected() && last.elapsed() >= Duration::from_secs(3) {
                ch.keepalive(&mut wire)?;
                last = Instant::now();
            }
        }
        let count = match wire.read(&mut buffer) {
            Ok(0) => return Err(UnexpectedEof.into()),
            Ok(n) => n,
            Err(e) if matches!(e.kind(), WouldBlock | TimedOut | Interrupted) => continue,
            Err(e) => return Err(e),
        };
        let chunk = &buffer[..count];
        let data;
        let payload = if let Some(ch) = channel.as_mut() {
            data = ch.feed(chunk, &mut wire)?;
            &data[..]
        } else {
            chunk
        };
        let finishing = channel.as_ref().is_some_and(cgp::Channel::finishing);
        if payload.is_empty() && !finishing {
            continue;
        }
        if !started {
            for action in session.start().map_err(|_| InvalidData)? {
                if emit(action, &mut wire, &channel, &mut ui, &mut ready)? {
                    return Ok(());
                }
            }
            started = true;
        }
        let mut actions = session.receive(payload).map_err(|_| InvalidData)?;
        if finishing && !matches!(actions.last(), Some(Action::Closed)) {
            actions.push(Action::Closed);
        }
        for action in actions {
            if matches!(action, Action::Reset) {
                generation += 1;
                deadline = Instant::now() + TIMEOUT;
            }
            if matches!(action, Action::Ready) {
                deadline = Instant::now() + Duration::from_secs(90);
            }
            if emit(action, &mut wire, &channel, &mut ui, &mut ready)? {
                return Ok(());
            }
        }
    }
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
) -> io::Result<bool> {
    match action {
        Action::Send(bytes) => {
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
        }
        Action::Closed => {
            if let Some(ch) = channel {
                ch.finish(wire)?;
            }
            wire.flush()?;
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

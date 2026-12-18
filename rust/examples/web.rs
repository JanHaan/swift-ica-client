#[path = "../tests/support/peer.rs"]
mod peer;
#[path = "../src/bin/pipe/mod.rs"]
#[allow(dead_code)]
mod pipe;
#[path = "../tests/support/web.rs"]
mod web;

fn main() {
    let mut args = std::env::args().skip(1);
    let mode = args.next();
    let loopback = mode.as_deref() == Some("loopback");
    let address = if loopback {
        let port = args.next().unwrap().parse::<u16>().unwrap();
        match args.next().as_deref() {
            Some("tcp") => format!("127.0.0.1:{port}"),
            Some("cgp") => format!("127.0.0.1\r\nCGPAddress=*:{port}"),
            Some("tls-cgp") => format!("127.0.0.1:1494\r\nSSLEnable=On\r\nSSLProxyHost=127.0.0.1:{port}\r\nCGPAddress=*:2598"),
            Some("tls") => {
                format!("127.0.0.1:1494\r\nSSLEnable=On\r\nSSLProxyHost=127.0.0.1:{port}")
            }
            _ => panic!("unknown loopback mode"),
        }
    } else {
        "app.example:1494".to_owned()
    };
    let ica = format!("[ApplicationServers]\r\nEditor=\r\n[Editor]\r\nInitialProgram=#Editor\r\nAddress={address}\r\nLogonTicket=synthetic");
    let mut store = web::Store {
        step: 0,
        replace: match mode.as_deref() {
            Some("session" | "loopback") => Some((8, &ica)),
            Some(_) => Some((5, web::LOGIN)),
            None => None,
        },
    };
    pipe::start_with(&mut store, |plan, diagnostic| {
        if loopback {
            assert_eq!(plan.host, "127.0.0.1");
            return pipe::interactive::connect(plan, diagnostic);
        }
        let session =
            ica_core::wd::Session::new(&plan.ica).map_err(|_| std::io::ErrorKind::InvalidInput)?;
        pipe::interactive::run(session, peer::Peer::new(), false, diagnostic)
    })
}

#[path = "../tests/support/peer.rs"]
mod peer;
#[path = "../src/bin/pipe/mod.rs"]
#[allow(dead_code)]
mod pipe;
#[path = "../tests/support/web.rs"]
mod web;
fn main() {
    let arg = std::env::args().nth(1);
    let mut store = web::Store {
        step: 0,
        replace: match arg.as_deref(){
            Some("session")=>Some((8,"[ApplicationServers]\r\nEditor=\r\n[Editor]\r\nInitialProgram=#Editor\r\nAddress=app.example:1494\r\nLogonTicket=synthetic")),
            Some(_)=>Some((5,web::LOGIN)),
            None=>None,
        },
    };
    pipe::start_with(&mut store, |plan| {
        let session =
            ica_core::wd::Session::new(&plan.ica).map_err(|_| std::io::ErrorKind::InvalidInput)?;
        pipe::interactive::run(session, peer::Peer::new(), false)
    })
}

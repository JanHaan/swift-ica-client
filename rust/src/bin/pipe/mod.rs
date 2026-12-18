//! Private JSON-lines interface to the two command-line frontends.
mod cgp;
pub mod interactive;
use ica_core::store::{launch, Error, Transport};
use serde_json::{json, Value};
use std::io::{self, BufRead, Read, Write};

fn input(limit: u64) -> Option<Value> {
    let mut line = String::new();
    io::stdin().lock().take(limit).read_line(&mut line).ok()?;
    if !line.ends_with('\n') {
        return None;
    }
    serde_json::from_str(&line).ok()
}
fn output(value: Value) -> Option<()> {
    let mut out = io::stdout().lock();
    writeln!(out, "{value}").ok()?;
    out.flush().ok()
}
fn run(
    http: impl Transport,
    connect: impl FnOnce(ica_core::store::DirectPlan) -> io::Result<()>,
) -> Result<(), Error> {
    let args = input(2 << 20).ok_or(Error::Site)?;
    let arg = |k: &str| args[k].as_str().ok_or(Error::Site);
    let p = launch(
        http,
        arg("site")?,
        arg("user")?,
        arg("password")?,
        |names| {
            output(json!(names))?;
            usize::try_from(input(64)?.as_u64()?).ok()
        },
    )?;
    if args["interactive"] == true {
        return connect(p).map_err(|_| Error::Transport);
    }
    output(json!({"host":p.host,"port":p.port,"tls":p.tls,"framing":p.framing}))
        .ok_or(Error::Launch)
}
pub fn start(http: impl Transport) {
    start_with(http, interactive::connect)
}
pub fn start_with(
    http: impl Transport,
    connect: impl FnOnce(ica_core::store::DirectPlan) -> io::Result<()>,
) {
    std::panic::set_hook(Box::new(|_| {}));
    if let Err(error) = run(http, connect) {
        eprintln!("Direct store failed ({error:?})");
        std::process::exit(1)
    }
}

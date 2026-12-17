//! Private JSON-lines interface to the two command-line frontends.
use ica_core::store::{launch, Error, Transport};
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};

fn input() -> Option<Value> {
    let mut line = String::new();
    io::stdin().lock().read_line(&mut line).ok()?;
    serde_json::from_str(&line).ok()
}
fn output(value: Value) -> Option<()> {
    let mut out = io::stdout().lock();
    writeln!(out, "{value}").ok()?;
    out.flush().ok()
}
fn run(http: impl Transport) -> Result<(), Error> {
    let args = input().ok_or(Error::Site)?;
    let arg = |k: &str| args[k].as_str().ok_or(Error::Site);
    let p = launch(
        http,
        arg("site")?,
        arg("user")?,
        arg("password")?,
        |names| {
            output(json!(names))?;
            usize::try_from(input()?.as_u64()?).ok()
        },
    )?;
    output(json!({"host":p.host,"port":p.port,"tls":p.tls,"framing":p.framing}))
        .ok_or(Error::Launch)
}
pub fn start(http: impl Transport) {
    std::panic::set_hook(Box::new(|_| {}));
    if let Err(error) = run(http) {
        eprintln!("Direct store failed ({error:?})");
        std::process::exit(1)
    }
}

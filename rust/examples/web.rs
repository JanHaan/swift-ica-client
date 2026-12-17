#[path = "../src/bin/pipe/mod.rs"]
mod pipe;
#[path = "../tests/support/web.rs"]
mod web;
fn main() {
    let mut store = web::Store {
        step: 0,
        replace: std::env::args().nth(1).map(|_| (5, web::LOGIN)),
    };
    pipe::start(&mut store)
}

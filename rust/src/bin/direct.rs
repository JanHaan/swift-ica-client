mod pipe;
fn main() {
    pipe::start(ica_core::store::Https::default())
}

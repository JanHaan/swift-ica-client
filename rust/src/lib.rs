//! Shared protocol core.

#[cfg(test)]
mod tests {
    #[test]
    fn little_endian_wire_bytes() {
        assert_eq!(u16::from_le_bytes([0x34, 0x12]), 0x1234);
    }
}
pub mod launch;
pub mod store;
pub mod thinwire;
pub mod wd;

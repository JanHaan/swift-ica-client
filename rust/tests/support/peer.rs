//! In-memory VDA for the web example only. Decode the actual client writes.
//! A key paints the left half, a mouse button paints the right half.
use std::collections::{HashMap, VecDeque};
use std::io::{self, ErrorKind::*, Read, Write};
const DETECT: &[u8] = b"\x7f\x7fICA\0";
pub struct Peer {
    queue: VecDeque<u8>,
    stage: usize,
    key: u8,
    tx: u8,
    rx: u8,
    x: i32,
    color: u8,
    vectors: HashMap<String, Vec<u8>>,
}
impl Peer {
    pub fn new() -> Self {
        Self {
            queue: DETECT.iter().copied().collect(),
            stage: 0,
            key: 0,
            tx: 0,
            rx: 0,
            x: 0,
            color: 0,
            vectors: serde_json::from_str(include_str!(
                "../../../Tests/ICAKitTests/Fixtures/direct-session.json"
            ))
            .unwrap(),
        }
    }
    fn display(&mut self, commands: &[u8]) {
        let mut bytes = vec![48, commands.len() as u8 + 1, 9];
        bytes.extend(commands);
        self.send(&bytes);
    }
    fn send(&mut self, bytes: &[u8]) {
        self.queue.extend([bytes.len() as u8 + 1, 0, 1]);
        for byte in bytes {
            self.tx ^= byte ^ self.key;
            self.queue.push_back(self.tx);
        }
    }
    fn paint(&mut self, x: i32) {
        self.color = self.color.wrapping_add(53);
        let mut fill = vec![159, self.color, 145, 200, 128, 0];
        fill.extend(((x - self.x) as i16).to_be_bytes());
        self.x = x;
        fill.extend([131, 0, 2, 0, 190, 0]);
        self.display(&fill);
    }
    fn accept(&mut self, p: &[u8]) -> io::Result<()> {
        match self.stage {
            0 if p == DETECT => self
                .queue
                .extend([0, 11, 0, 7, 0, 1, 4, 0, 6, 0, 18, 0, 2, 0]),
            1..=6
                if p.len() > 6
                    && p[0] == 1
                    && p[5] as usize == 6 - self.stage
                    && p[6] == [0, 2, 5, 4, 4, 3, 0][self.stage] =>
            {
                if self.stage == 6 {
                    let mut pd = [0; 12];
                    pd[0] = 12;
                    pd[2] = 1;
                    pd[3] = 4;
                    pd[8] = 11;
                    let mut wd = [0; 40];
                    wd[0] = 40;
                    wd[3] = 2;
                    wd[32] = 4;
                    wd[34] = 36;
                    wd[38] = 4;
                    self.queue.extend([2, 12, 0]);
                    self.queue.extend(pd);
                    self.queue.extend([2, 40, 0]);
                    self.queue.extend(wd);
                    self.queue.extend([1, 0, 2]);
                }
            }
            7 if p == [4, 0, 0] => {}
            8 if p.starts_with(&[3, 0, 4, 0]) && p.len() == 5 => {
                self.key = p[4];
                self.tx = self.key | 67;
                self.rx = self.tx;
                self.send(&[68, 2, 0, 3, 1]);
            }
            9 | 10 if p.len() >= 4 && p[2] == 1 => {
                let mut packet = p[3..].to_vec();
                for b in &mut packet {
                    let c = *b;
                    *b ^= self.rx ^ self.key;
                    self.rx = c;
                }
                if self.stage == 9 {
                    let ticket: Vec<u8> = "synthetic"
                        .encode_utf16()
                        .chain([0])
                        .flat_map(u16::to_le_bytes)
                        .collect();
                    if !packet.starts_with(&[68, 38, 0, 4, 0]) || !packet.ends_with(&ticket) {
                        return Err(InvalidData.into());
                    }
                    self.stage = 10;
                    self.display(&self.vectors["init"].clone());
                    self.paint(0);
                    return Ok(());
                }
                match packet.as_slice() {
                    [10, k] if k & 128 == 0 => self.paint(0),
                    [13, _, _, _, _, state] if state & 42 != 0 => self.paint(512),
                    _ => {}
                }
                return Ok(());
            }
            _ => return Err(InvalidData.into()),
        }
        self.stage += 1;
        Ok(())
    }
}
impl Write for Peer {
    fn write(&mut self, p: &[u8]) -> io::Result<usize> {
        self.accept(p)?;
        Ok(p.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}
impl Read for Peer {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        if self.queue.is_empty() {
            std::thread::park_timeout(std::time::Duration::from_millis(8));
            return Err(WouldBlock.into());
        }
        let n = b.len().min(17);
        self.queue.read(&mut b[..n])
    }
}

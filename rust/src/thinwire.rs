//! CTXTW GDI stream. A WD virtual write may end inside any command.
#[path = "thinwire/bitmap.rs"]
mod bitmap;
use bitmap::Bitmap;
use std::collections::{HashMap, VecDeque};
use std::time::Instant;

type Result<T> = std::result::Result<T, &'static str>;
type Output = (Vec<Vec<u8>>, Option<Vec<u8>>);
type Point = (i64, i64);
const WIDTH: i64 = 1024;
const HEIGHT: i64 = 768;
const SCREEN: Rect = Rect((0, 0), (WIDTH, HEIGHT));
const MORE: &str = "incomplete Thinwire command";
const MAX_BYTES: usize = 8 << 20;

#[derive(Clone, Copy)]
struct Rect(Point, Point);
impl Rect {
    fn intersect(self, other: Self) -> Self {
        let Rect((x, y), (w, h)) = self;
        let Rect((a, b), (c, d)) = other;
        let left = x.max(a);
        let top = y.max(b);
        Self(
            (left, top),
            ((x + w).min(a + c) - left, (y + h).min(b + d) - top),
        )
    }
}

struct Reader<'a>(&'a [u8]);
impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        let (data, rest) = self.0.split_at_checked(n).ok_or(MORE)?;
        self.0 = rest;
        Ok(data)
    }
    fn byte(&mut self) -> Result<u8> {
        Ok(self.take(1)?[0])
    }
    fn word(&mut self) -> Result<usize> {
        Ok(u16::from_le_bytes(self.take(2)?.try_into().unwrap()) as usize)
    }
    fn long(&mut self) -> Result<usize> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()) as usize)
    }
    fn var(&mut self) -> Result<usize> {
        let mut v = 0;
        for shift in (0..32).step_by(7) {
            let b = self.byte()?;
            if shift == 28 && b > 15 {
                return Err("Thinwire varint overflow");
            }
            v |= ((b & 127) as usize) << shift;
            if b < 128 {
                return Ok(v);
            }
        }
        Err("invalid Thinwire varint")
    }
    fn chunk(&mut self, limit: usize) -> Result<&'a [u8]> {
        let n = self.var()?;
        if n > limit {
            return Err("excessive Thinwire chunk");
        }
        self.take(n)
    }
    fn be(&mut self, n: usize) -> Result<i64> {
        Ok(self.take(n)?.iter().fold(0, |v, &b| v << 8 | b as i64))
    }
    fn size(&mut self) -> Result<Point> {
        let b = self.byte()? as i64;
        match b >> 6 {
            0 => Ok((b & 7, b >> 3)),
            1 => Ok((self.be(1)?, b & 63)),
            kind => {
                let n = if kind == 2 { 2 } else { 4 };
                let y = ((b & 63) << (8 * (n - 1))) | self.be(n - 1)?;
                Ok((self.be(n)?, y))
            }
        }
    }
    fn delta(&mut self) -> Result<Point> {
        let b = self.byte()?;
        let short = ((b << 3) as i8 >> 3) as i64;
        let high = ((b << 2) as i8 >> 2) as i64;
        Ok(match b >> 5 {
            0 => (short, 0),
            1 => (0, short),
            2 => (short, self.byte()? as i8 as i64),
            3 => (self.byte()? as i8 as i64, short),
            4 | 5 => {
                let y = high << 8 | self.be(1)?;
                (self.be(2)? as i16 as i64, y)
            }
            _ => {
                let y = high << 24 | self.be(3)?;
                (self.be(4)? as i32 as i64, y)
            }
        })
    }
    fn point(&mut self, current: &mut Point) -> Result<Point> {
        let (x, y) = self.delta()?;
        let p = (current.0 + x, current.1 + y);
        if i32::try_from(p.0).is_err() || i32::try_from(p.1).is_err() {
            return Err("Thinwire point overflow");
        }
        *current = p;
        Ok(p)
    }
    fn rect(&mut self, current: &mut Point) -> Result<Rect> {
        Ok(Rect(self.point(current)?, self.size()?))
    }
    fn color(&mut self, depth: u8) -> Result<u32> {
        if depth == 5 {
            return Ok(self.be(3)? as u32);
        }
        Ok(expand555(self.word()? as u32))
    }
}

fn expand555(v: u32) -> u32 {
    let c = ((v << 9 | v << 3) & 0xf800f8) | ((v << 6) & 0xf800);
    c | ((c >> 5) & 0x070707)
}

// Sequential handles. Refuse references outside the live window, including
// handles purged without a keep bit. Kept objects acquire fresh handles.
#[derive(Default)]
struct Cache {
    objects: VecDeque<Vec<u8>>,
    first: usize,
    slots: usize,
    limit: usize,
    used: usize,
    maximum: usize,
}
impl Cache {
    fn get(&self, handle: usize) -> Result<&[u8]> {
        let index = handle.wrapping_sub(self.first) & (self.slots - 1);
        self.objects
            .get(index)
            .map(Vec::as_slice)
            .ok_or("missing Thinwire object")
    }
    fn put(&mut self, data: Vec<u8>) -> Result<()> {
        if self.objects.len() >= self.slots
            || data.len() > self.maximum
            || self.used + data.len() + 4 > self.limit
        {
            return Err("Thinwire cache full");
        }
        self.used += data.len() + 4;
        self.objects.push_back(data);
        Ok(())
    }
    fn purge(&mut self, r: &mut Reader) -> Result<()> {
        let n = r.var()?;
        if n > self.objects.len() {
            return Err("invalid Thinwire purge");
        }
        let bits = r.take(n.div_ceil(8))?;
        for i in 0..n {
            let obj = self.objects.pop_front().unwrap();
            self.first = (self.first + 1) & (self.slots - 1);
            if bits[i / 8] & (1 << (i % 8)) != 0 {
                self.objects.push_back(obj)
            } else {
                self.used -= obj.len() + 4
            }
        }
        Ok(())
    }
}

struct Image {
    rect: Rect,
    format: u8,
    total: usize,
    bytes: Vec<u8>,
}

struct Canvas {
    pixels: Vec<u8>,
    clip: Rect,
    brush: u32,
    dirty: bool,
    budget: usize,
}

fn rop3(op: u8, p: u32, s: u32, d: u32) -> u32 {
    // One bit of the truth table per (pattern, source, destination).
    let select = |mask: u32, yes: u32, no: u32| (mask & yes) | (!mask & no);
    let bit = |i: u8| 0u32.wrapping_sub(((op >> i) & 1) as u32);
    let pair = |i| select(d, bit(i + 1), bit(i));
    select(p, select(s, pair(6), pair(4)), select(s, pair(2), pair(0)))
}

impl Canvas {
    fn charge(&mut self, n: usize) -> Result<()> {
        self.budget = self
            .budget
            .checked_sub(n)
            .ok_or("Thinwire drawing budget exceeded")?;
        Ok(())
    }
    fn index(x: i64, y: i64) -> usize {
        ((y * WIDTH + x) * 4) as usize
    }
    fn read(&self, x: i64, y: i64) -> u32 {
        let i = Self::index(x, y);
        u32::from_le_bytes(self.pixels[i..i + 4].try_into().unwrap())
    }
    // Draw only visible pixels. The source closure receives offsets from
    // the original destination even after clipping.
    fn draw(
        &mut self,
        rect: Rect,
        clip: Rect,
        op: u8,
        mut source: impl FnMut(i64, i64) -> Option<u32>,
    ) -> Result<()> {
        let Rect((x, y), (w, h)) = rect.intersect(clip).intersect(SCREEN);
        if w <= 0 || h <= 0 {
            return Ok(());
        }
        self.charge((w * h) as usize)?;
        let Rect((dx, dy), _) = rect;
        for row in y..y + h {
            for col in x..x + w {
                if let Some(s) = source(col - dx, row - dy) {
                    let color = if op == 0xcc {
                        s
                    } else {
                        rop3(op, self.brush, s, self.read(col, row))
                    };
                    let i = Self::index(col, row);
                    self.pixels[i..i + 4].copy_from_slice(&(color | 0xff000000).to_le_bytes());
                    self.dirty = true;
                }
            }
        }
        Ok(())
    }
    fn copy(&mut self, src: Rect, dst: Point, op: u8) -> Result<()> {
        let Rect((sx, sy), size) = src;
        let Rect((x, y), (w, h)) = Rect(dst, size)
            .intersect(self.clip)
            .intersect(SCREEN)
            .intersect(Rect((dst.0 - sx, dst.1 - sy), SCREEN.1));
        if w <= 0 || h <= 0 {
            return Ok(());
        }
        self.charge((w * h) as usize)?;
        // Snapshot the visible source before overlapping writes.
        let mut snapshot = Vec::with_capacity((w * h) as usize);
        for row in y..y + h {
            for col in x..x + w {
                snapshot.push(self.read(sx + col - dst.0, sy + row - dst.1));
            }
        }
        self.draw(Rect((x, y), (w, h)), SCREEN, op, |a, b| {
            Some(snapshot[(b * w + a) as usize])
        })
    }
}

pub struct Display {
    pending: Vec<u8>,
    failed: bool,
    depth: u8,
    current: Point,
    fill: u32,
    text: u32,
    background: u32,
    opaque: bool,
    cache: Cache,
    canvas: Canvas,
    image: Option<Image>,
    timers: HashMap<usize, Instant>,
}

impl Display {
    pub fn new() -> Self {
        Self {
            pending: vec![],
            failed: false,
            depth: 0,
            current: (0, 0),
            fill: 0,
            text: 0,
            background: 0xffffff,
            opaque: false,
            cache: Cache::default(),
            image: None,
            timers: HashMap::new(),
            canvas: Canvas {
                pixels: vec![],
                clip: SCREEN,
                brush: 0,
                dirty: false,
                budget: 0,
            },
        }
    }

    /// WDModules.thinwireCapabilities at 100%, one monitor, H.264 disabled.
    pub fn capabilities() -> Vec<u8> {
        vec![
            0, 9, 4, 0, 10, 0, 0x20, 0, 2, 0, 1, 0, 100, 0, 4, 0, 4, 0, 4, 0, 3, 0, 4, 0, 8, 0, 4,
            0, 14, 0, 4, 0, 25, 0, 6, 0, 16, 0, 15, 0, 4, 0, 21, 0, 4, 0, 34, 0,
        ]
    }

    /// Responses include the WD packet type. A fatal error ends the stream.
    pub fn receive(&mut self, data: &[u8]) -> Result<Output> {
        self.begin_read();
        let replies = self.apply(data)?;
        Ok((replies, self.frame()))
    }

    // One socket read can carry many virtual writes. Charge them together and
    // copy the display only once, after processing all commands in that read.
    pub(crate) fn begin_read(&mut self) {
        self.canvas.budget = 16 * 1024 * 768;
        self.canvas.dirty = false;
    }
    pub(crate) fn frame(&self) -> Option<Vec<u8>> {
        self.canvas.dirty.then(|| self.canvas.pixels.clone())
    }
    pub(crate) fn apply(&mut self, data: &[u8]) -> Result<Vec<Vec<u8>>> {
        if self.failed {
            return Err("Thinwire stream closed");
        }
        self.failed = true;
        if data.len() > MAX_BYTES + 128 - self.pending.len() {
            return Err("Thinwire input limit");
        }
        let mut input = std::mem::take(&mut self.pending);
        input.extend_from_slice(data);
        let mut r = Reader(&input);
        let mut replies = vec![];
        let mut commands = 0;
        while !r.0.is_empty() {
            commands += 1;
            if commands > 65536 || replies.len() >= 256 {
                return Err("Thinwire command limit");
            }
            let start = r.0.len();
            // The point is speculative until all operands are available.
            let mut point = self.current;
            match self.command(&mut r, &mut point, &mut replies) {
                Ok(()) => self.current = point,
                Err(MORE) => {
                    input.drain(..input.len() - start);
                    self.pending = input;
                    break;
                }
                Err(e) => return Err(e),
            }
        }
        self.failed = false;
        Ok(replies)
    }

    fn init(&mut self, r: &mut Reader, p: &mut Point, replies: &mut Vec<Vec<u8>>) -> Result<()> {
        let version = r.byte()?;
        let id = r.take(4)?;
        let depth = r.byte()?;
        if version != 3 || !matches!(depth, 4 | 5) || r.size()? != SCREEN.1 {
            return Err("unsupported Thinwire mode");
        }
        let (log, handles, max) = (r.var()?, r.var()?, r.var()?);
        r.var()?;
        r.var()?;
        if !(2..=28).contains(&log) || !(1..=16).contains(&handles) || max > MAX_BYTES {
            return Err("invalid Thinwire cache geometry");
        }
        let len = r.word()?;
        r.word()?;
        check_caps(r.take(len)?).map_err(|_| "invalid or unsupported Thinwire capabilities")?;
        self.canvas.charge((WIDTH * HEIGHT) as usize)?;
        *p = (0, 0);
        self.depth = depth;
        self.canvas.clip = SCREEN;
        self.canvas.pixels = 0xff000000u32
            .to_le_bytes()
            .repeat((WIDTH * HEIGHT) as usize);
        self.canvas.dirty = false;
        self.canvas.brush = 0;
        self.fill = 0;
        self.text = 0;
        self.background = 0xffffff;
        self.opaque = false;
        self.timers.clear();
        self.image = None;
        self.cache = Cache {
            slots: 1 << handles,
            limit: (1usize << log).min(MAX_BYTES),
            maximum: max,
            ..Default::default()
        };
        let mut ack = vec![0x3a, 5, 0, 0x15];
        ack.extend_from_slice(id);
        replies.push(ack);
        // WD REDRAW length and four packed 12-bit edges (0,0,1024,768).
        replies.push(vec![6, 6, 0, 0, 0, 0, 0, 4, 0x30]);
        Ok(())
    }
    fn command(&mut self, r: &mut Reader, p: &mut Point, replies: &mut Vec<Vec<u8>>) -> Result<()> {
        let op = r.byte()?;
        if op == 0x90 {
            return self.init(r, p, replies);
        }
        if self.depth == 0 {
            return Err("Thinwire command before INIT");
        }
        let c = &mut self.canvas;
        match op {
            // The framebuffer has no cursor plane. Consume pointer metadata.
            0x91 => {
                let flags = r.byte()?;
                r.size()?;
                if flags & 1 == 0 {
                    if r.byte()? & 1 != 0 {
                        r.word()?;
                    }
                    r.word()?;
                }
                r.word()?;
            }
            0x92 | 0xbc | 0xaa..=0xac | 0xb7..=0xba | 0xbd => {}
            0x93 => c.clip = SCREEN,
            0x94 => c.clip = r.rect(p)?.intersect(SCREEN),
            0x96 => c.brush = r.color(self.depth)?,
            0x98 => self.opaque = !self.opaque,
            0x99 => self.text = r.color(self.depth)?,
            0x9a => self.background = r.color(self.depth)?,
            0x9c..=0x9f => {
                let color = if op & 1 != 0 {
                    r.color(self.depth)?
                } else {
                    self.fill
                };
                let rect = r.rect(p)?;
                self.fill = color;
                c.draw(
                    rect,
                    if op & 2 == 0 { c.clip } else { SCREEN },
                    0xcc,
                    |_, _| Some(color),
                )?;
            }
            0xa2 => {
                let rop = r.byte()?;
                let src = r.rect(p)?;
                c.copy(src, r.point(p)?, rop)?;
            }
            0xa0 | 0xa1 | 0xa3 => {
                let mut rop = 0xcc;
                let mut sub = None;
                let mut surface = false;
                if op == 0xa0 {
                    sub = Some(Rect(r.size()?, r.size()?))
                }
                let handle = if op == 0xa3 {
                    rop = r.byte()?;
                    if ((rop >> 2) ^ rop) & 0x33 == 0 {
                        return c.draw(r.rect(p)?, c.clip, rop, |_, _| Some(0));
                    }
                    let flags = r.byte()?;
                    if !matches!(flags, 0 | 2 | 6) {
                        return Err("unsupported Thinwire blit flags");
                    }
                    surface = flags & 4 != 0;
                    let h = r.word()?;
                    if flags & 2 != 0 {
                        sub = Some(Rect(r.size()?, r.size()?))
                    }
                    h
                } else {
                    r.word()?
                };
                let dst = r.point(p)?;
                if surface {
                    if handle != 0 {
                        return Err("unsupported Thinwire surface");
                    }
                    return c.copy(sub.ok_or("missing source rectangle")?, dst, rop);
                }
                let obj = self.cache.get(handle)?;
                let bmp =
                    Bitmap::object(obj, c).map_err(|_| "invalid or unsupported Thinwire bitmap")?;
                bmp.blit(c, sub, dst, c.clip, rop)?;
            }
            0xa4 => {
                let rect = r.rect(p)?;
                let count = r.byte()? as usize + 1;
                let mut pen = r.point(p)?;
                let handles = r.take(2 * count)?;
                if self.opaque {
                    c.draw(rect, c.clip, 0xcc, |_, _| Some(self.background))?
                }
                for (i, pair) in handles.chunks_exact(2).enumerate() {
                    let obj = self
                        .cache
                        .get(u16::from_le_bytes([pair[0], pair[1]]) as usize)?;
                    glyph(c, obj, &mut pen, i == 0, self.text)
                        .map_err(|_| "invalid Thinwire glyph")?;
                }
            }
            0xa6 | 0xa7 => self.cache.put(r.chunk(self.cache.maximum)?.to_vec())?,
            0xa8 | 0xa9 => {
                let cache = &mut self.cache;
                let last = cache
                    .objects
                    .back_mut()
                    .ok_or("missing Thinwire cache object")?;
                let data = r.chunk((cache.maximum - last.len()).min(cache.limit - cache.used))?;
                cache.used += data.len();
                last.extend_from_slice(data);
            }
            0xad => self.cache.purge(r)?,
            0xae => {
                let id = r.word()?;
                if self.timers.len() >= 256 {
                    return Err("Thinwire timer limit");
                }
                self.timers.insert(id, Instant::now());
            }
            0xaf => {
                let id = r.word()?;
                let elapsed = self
                    .timers
                    .remove(&id)
                    .map_or(0, |t| t.elapsed().as_millis().min(u32::MAX as u128) as u32);
                let mut reply = vec![0x3a, 7, 0, 0x14];
                reply.extend_from_slice(&(id as u16).to_le_bytes());
                reply.extend_from_slice(&elapsed.to_le_bytes());
                replies.push(reply);
            }
            0xbb => {
                r.take(17)?;
            }
            0xbe => {
                r.byte()?;
            }
            0xc0 => {
                if r.byte()? != 0 {
                    let mask = r.byte()?;
                    if mask & !31 != 0 {
                        return Err("unknown Thinwire metrics");
                    }
                    if mask & 1 != 0 {
                        r.byte()?;
                    }
                    r.long()?;
                    for _ in 0..mask.count_ones() {
                        r.var()?;
                    }
                }
            }
            0xc2 | 0xc3 | 0xc5 | 0xc8 => {
                if op == 0xc3 {
                    let image = self
                        .image
                        .as_mut()
                        .ok_or("unexpected Thinwire continuation")?;
                    let bytes = r.chunk(image.total - image.bytes.len())?;
                    if bytes.is_empty() {
                        return Err("empty Thinwire continuation");
                    }
                    image.bytes.extend_from_slice(bytes);
                } else {
                    if self.image.is_some() {
                        return Err("unfinished Thinwire image");
                    }
                    let total = r.long()?;
                    let format = r.byte()?;
                    let origin = (r.word()? as i64, r.word()? as i64);
                    let size = (r.word()? as i64, r.word()? as i64);
                    bitmap::dimensions(size, format)?;
                    if total == 0 || total > MAX_BYTES {
                        return Err("invalid Thinwire image length");
                    }
                    if op == 0xc8 {
                        r.long()?;
                    }
                    if op != 0xc2 {
                        let count = r.word()? & 31;
                        r.take(8 * count)?;
                    }
                    let bytes = r.chunk(total)?.to_vec();
                    self.image = Some(Image {
                        rect: Rect(origin, size),
                        format,
                        total,
                        bytes,
                    });
                }
                if let Some(img) = &self.image {
                    if img.bytes.len() == img.total {
                        let bmp = Bitmap::decode(img.format, img.rect.1, &img.bytes, c)
                            .map_err(|_| "invalid Thinwire image")?;
                        bmp.blit(c, None, img.rect.0, SCREEN, 0xcc)?;
                        self.image = None;
                    }
                }
            }
            _ => return Err("unsupported Thinwire opcode"),
        }
        Ok(())
    }
}

fn check_caps(bytes: &[u8]) -> Result<()> {
    if bytes.is_empty() {
        return Ok(());
    }
    let mut r = Reader(bytes);
    r.byte()?;
    let count = r.byte()?;
    let offset = r.word()?;
    r.take(offset.checked_sub(4).ok_or("bad capability offset")?)?;
    for _ in 0..count {
        let length = r.word()?;
        let id = r.word()?;
        let payload = r.take(length.checked_sub(4).ok_or("short capability")?)?;
        if id == 0x17 && !matches!(payload, [0 | 1, 0] | [0 | 1, 0, 0, 0]) {
            return Err("video profile");
        }
    }
    if !r.0.is_empty() {
        return Err("trailing capabilities");
    }
    Ok(())
}

fn glyph(c: &mut Canvas, bytes: &[u8], pen: &mut Point, first: bool, color: u32) -> Result<()> {
    let mut r = Reader(bytes);
    if r.byte()? != 2 {
        return Err("expected glyph");
    }
    let (x, y) = r.size()?;
    let (w, h) = (x + 1, y + 1);
    if w > WIDTH || h > HEIGHT {
        return Err("excessive glyph");
    }
    let (dx, dy) = r.delta()?;
    let (advance, baseline) = r.delta()?;
    if !first {
        pen.0 += advance;
        pen.1 += baseline;
    }
    let rect = Rect((pen.0 + dx, pen.1 + dy), (w, h));
    pen.0 += w;
    let stride = (w + 7) / 8;
    let bits = r.take((stride * h) as usize)?;
    c.draw(rect, c.clip, 0xcc, |x, y| {
        (bits[(stride * y + x / 8) as usize] & (0x80 >> (x % 8)) != 0).then_some(color)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    // ThinwireStreamBuilder.initCommand(1024, 768, profile: 0).
    const INIT: &[u8] = &[
        0x90, 3, 0x78, 0x56, 0x34, 0x12, 5, 0x83, 0, 4, 0, 16, 8, 0x80, 0x80, 2, 0, 0, 16, 0, 0, 0,
        0, 2, 4, 0, 8, 0, 0x17, 0, 0, 0, 0, 0, 4, 0, 14, 0,
    ];

    fn ready() -> Display {
        let mut d = Display::new();
        d.receive(INIT).unwrap();
        d
    }

    #[test]
    fn handshake_bytewise() {
        let caps = Display::capabilities();
        assert_eq!(caps.len(), 48);
        check_caps(&caps).unwrap();
        assert_eq!(caps[1], 9);
        let mut d = Display::new();
        for b in &INIT[..INIT.len() - 1] {
            assert_eq!(d.receive(&[*b]).unwrap(), (vec![], None));
        }
        let (replies, frame) = d.receive(&[0]).unwrap();
        assert_eq!(
            replies,
            vec![
                vec![0x3a, 5, 0, 0x15, 0x78, 0x56, 0x34, 0x12],
                vec![6, 6, 0, 0, 0, 0, 0, 4, 0x30]
            ]
        );
        assert!(frame.is_none());
        assert_eq!(
            d.receive(&[0xaf, 1, 2]).unwrap().0,
            [vec![0x3a, 7, 0, 20, 1, 2, 0, 0, 0, 0]]
        );
    }

    #[test]
    fn partial_rect_clip_rop_and_overlap() {
        let mut d = ready();
        assert!(d
            .receive(&[0x94, 1, 9, 0x9d, 1, 2, 3, 0x1f])
            .unwrap()
            .1
            .is_none());
        let frame = d
            .receive(&[
                0x0b, 0x93, // fill 3x1, clipped to x=1
                0x96, 0xab, 0xcd, 0xef, 0xa3, 0xf0, 0, 9, // brush at x=0
                0xa2, 0xcc, 0, 10, 1, // move first two pixels right one
                0xa3, 0x55, 1, 9, 0xbe, 0, // invert x=2
            ])
            .unwrap()
            .1
            .unwrap();
        assert_eq!(frame.len(), 1024 * 768 * 4);
        assert_eq!(
            &frame[..16],
            &[0xef, 0xcd, 0xab, 255, 0xef, 0xcd, 0xab, 255, 252, 253, 254, 255, 0, 0, 0, 255]
        );
    }

    #[test]
    fn cached_bitmap_and_glyph_fragments() {
        let mut d = ready();
        let data = [
            0xa6, 5, 1, 5, 1, 1, 2, 0xa8, 4, 3, 4, 5, 6, 0xa1, 0, 0, 0, 0xad, 1,
            1, // renew handle 0 as 1
            0xa0, 1, 9, 1, 0, 2, 0xa6, 6, 2, 10, 0x21, 1, 0xa0, 0x40, 0x99, 255, 255, 0, 0xa4, 0,
            0x27, 1, 1, 2, 0, 2, 0,
        ];
        for b in data {
            d.receive(&[b]).unwrap();
        }
        assert_eq!(d.canvas.read(0, 0), 0xff010203);
        assert_eq!(d.canvas.read(2, 0), 0xff040506);
        for x in [3, 7] {
            assert_eq!(d.canvas.read(x, 1), 0xffffff00);
            assert_eq!(d.canvas.read(x + 1, 1), 0xff000000);
            assert_eq!(d.canvas.read(x + 1, 2), 0xffffff00);
        }
    }

    #[test]
    fn images_continuation_and_rle_copy_above() {
        let mut d = ready();
        assert!(d
            .receive(&[0xc2, 2, 0, 0, 0, 4, 1, 0, 2, 0, 1, 0, 1, 0, 1, 0])
            .unwrap()
            .1
            .is_none());
        d.receive(&[0xc3, 1, 0x7c]).unwrap();
        assert_eq!(d.canvas.read(1, 2), 0xffff0000);
        // 6x2: one BGR literal, five repeats, then six from above.
        d.receive(&[
            0xc5, 5, 0, 0, 0, 0x15, 0, 0, 0, 0, 6, 0, 2, 0, 0, 128, 5, 0x5c, 3, 2, 1, 0xc5,
        ])
        .unwrap();
        assert_eq!(d.canvas.read(5, 1), 0xff010203);
        assert_eq!(d.canvas.read(6, 1), 0xff000000);
    }

    #[test]
    fn bounded_draw_and_decode() {
        // 12 pixels, run encoded with a full-width extended count.
        let mut d = ready();
        assert!(d
            .receive(&[
                0xa6, 11, 1, 0x15, 0x0d, 0x57, 255, 255, 255, 255, 255, 255, 255, 0xa1, 0, 0, 0
            ])
            .is_err());
        let mut d = ready();
        // Largest signed X followed by a positive delta.
        assert!(d
            .receive(&[0x9e, 0xc0, 0, 0, 0, 127, 255, 255, 255, 9, 0x9e, 1, 9])
            .is_err());
        let mut d = ready();
        // A short command can cover an entire screen.
        assert!(d.receive(&[0x9e, 0, 0x83, 0, 4, 0].repeat(17)).is_err());
        assert!(d.receive(&[]).is_err());
    }

    #[test]
    fn fail_closed() {
        for i in [6, 9, 11, 12, 24, 26, 30] {
            let mut bad = INIT.to_vec();
            bad[i] = 255;
            assert!(Display::new().receive(&bad).is_err(), "index {i}");
        }
        assert!(Display::new().receive(&[0x9e, 0, 9]).is_err());
        for command in [
            &[0xa6, 255, 255, 255, 255, 16][..],
            &[0xa6, 0x81, 0x80, 2],
            &[0xa8, 0],
            &[0xc3, 0],
            &[0xa1, 0, 0, 0],
            &[0xa6, 3, 1, 5, 0, 0xa1, 0, 0, 0],
            &[0xa6, 5, 1, 0x15, 0x0d, 0x57, 255, 0xa1, 0, 0, 0],
            &[0x9f, 1, 2, 3, 0, 9, 0xb1],
        ] {
            let mut d = ready();
            assert!(d.receive(command).is_err(), "{command:?}");
            assert!(d.receive(INIT).is_err());
        }
    }
}

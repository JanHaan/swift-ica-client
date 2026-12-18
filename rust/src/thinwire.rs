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
    fn bitmap(&self, handle: usize, palette: Option<usize>, canvas: &mut Canvas) -> Result<Bitmap> {
        let colors = match palette {
            Some(h) => Some(complete(
                bitmap::palette(canvas, self.get(h)?),
                "truncated Thinwire palette",
            )?),
            None => None,
        };
        complete(
            Bitmap::object(self.get(handle)?, canvas, colors.as_deref()),
            "truncated Thinwire bitmap",
        )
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
    clip: Vec<Rect>,
    palette: [u32; 256],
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
        clipped: bool,
        op: u8,
        mut source: impl FnMut(i64, i64) -> Option<u32>,
    ) -> Result<()> {
        let count = if clipped { self.clip.len() } else { 1 };
        if count > 1 {
            self.charge(count)?;
        }
        for i in 0..count {
            let clip = if clipped { self.clip[i] } else { SCREEN };
            let Rect((x, y), (w, h)) = rect.intersect(clip).intersect(SCREEN);
            if w <= 0 || h <= 0 {
                continue;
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
        }
        Ok(())
    }
    fn copy(&mut self, src: Rect, dst: Point, op: u8) -> Result<()> {
        let Rect((sx, sy), size) = src;
        let Rect((x, y), (w, h)) = Rect(dst, size)
            .intersect(if self.clip.len() == 1 {
                self.clip[0]
            } else {
                SCREEN
            })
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
        self.draw(Rect((x, y), (w, h)), true, op, |a, b| {
            Some(snapshot[(b * w + a) as usize])
        })
    }
}

pub struct Display {
    pending: Vec<u8>,
    failed: bool,
    failed_opcode: Option<u8>,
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
            failed_opcode: None,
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
                clip: vec![SCREEN],
                palette: bitmap::default_palette(),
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

    /// Only the command boundary is diagnostic. Stream limits have no opcode.
    pub fn failed_opcode(&self) -> Option<u8> {
        self.failed_opcode
    }

    /// True once a complete INIT has been accepted, even after a later failure.
    pub fn initialized(&self) -> bool {
        self.depth != 0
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
            let op = r.byte()?;
            // The point is speculative until all operands are available.
            let mut point = self.current;
            match self.command(op, &mut r, &mut point, &mut replies) {
                Ok(()) => self.current = point,
                Err(MORE) => {
                    input.drain(..input.len() - start);
                    self.pending = input;
                    break;
                }
                Err(e) => {
                    self.failed_opcode = Some(op);
                    return Err(e);
                }
            }
        }
        self.failed = false;
        Ok(replies)
    }

    fn init(&mut self, r: &mut Reader, p: &mut Point, replies: &mut Vec<Vec<u8>>) -> Result<()> {
        let version = r.byte()?;
        let id = r.take(4)?;
        let depth = r.byte()?;
        if version != 3 {
            return Err("unsupported Thinwire INIT version");
        }
        if !matches!(depth, 4 | 5) {
            return Err("unsupported Thinwire INIT depth");
        }
        if r.size()? != SCREEN.1 {
            return Err("unsupported Thinwire INIT dimensions");
        }
        let (log, handles, max) = (r.var()?, r.var()?, r.var()?);
        r.var()?;
        r.var()?;
        if !(2..=28).contains(&log) {
            return Err("invalid Thinwire cache size");
        }
        if !(1..=16).contains(&handles) {
            return Err("invalid Thinwire handle count");
        }
        if max > MAX_BYTES {
            return Err("excessive Thinwire object size");
        }
        let len = r.word()?;
        r.word()?;
        complete(check_caps(r.take(len)?), "truncated Thinwire capabilities")?;
        self.canvas.charge((WIDTH * HEIGHT) as usize)?;
        *p = (0, 0);
        self.depth = depth;
        self.canvas.clip = vec![SCREEN];
        self.canvas.palette = bitmap::default_palette();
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
    fn command(
        &mut self,
        op: u8,
        r: &mut Reader,
        p: &mut Point,
        replies: &mut Vec<Vec<u8>>,
    ) -> Result<()> {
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
            0x93 => c.clip = vec![SCREEN],
            0x94 => c.clip = vec![r.rect(p)?.intersect(SCREEN)],
            0x95 => {
                let origin = r.point(p)?;
                let obj = self.cache.get(r.word()?)?;
                c.clip = complete(region(obj, origin, c), "truncated Thinwire region")?;
            }
            0x96 => c.brush = r.color(self.depth)?,
            0x97 => {
                let flags = r.byte()?;
                if flags & !3 != 0 {
                    return Err("unsupported Thinwire brush flags");
                }
                let palette = if flags & 1 != 0 {
                    Some(r.word()?)
                } else {
                    None
                };
                let handle = r.word()?;
                if flags & 2 != 0 {
                    r.size()?;
                }
                // Match Swift's solid approximation of pattern brushes.
                c.brush = self.cache.bitmap(handle, palette, c)?.first();
            }
            0x98 => self.opaque = !self.opaque,
            0x99 => self.text = r.color(self.depth)?,
            0x9a => self.background = r.color(self.depth)?,
            0x9b => {
                let first = r.byte()? as usize;
                let obj = self.cache.get(r.word()?)?;
                complete(
                    bitmap::change_palette(c, first, obj),
                    "truncated Thinwire palette",
                )?;
            }
            0x9c..=0x9f => {
                let color = if op & 1 != 0 {
                    r.color(self.depth)?
                } else {
                    self.fill
                };
                let rect = r.rect(p)?;
                self.fill = color;
                c.draw(rect, op & 2 == 0, 0xcc, |_, _| Some(color))?;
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
                let mut palette = None;
                if op == 0xa0 {
                    sub = Some(Rect(r.size()?, r.size()?))
                }
                let handle = if op == 0xa3 {
                    rop = r.byte()?;
                    if ((rop >> 2) ^ rop) & 0x33 == 0 {
                        return c.draw(r.rect(p)?, true, rop, |_, _| Some(0));
                    }
                    let flags = r.byte()?;
                    if !matches!(flags, 0..=3 | 6) {
                        return Err("unsupported Thinwire blit flags");
                    }
                    surface = flags & 4 != 0;
                    if flags & 1 != 0 {
                        palette = Some(r.word()?);
                    }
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
                let bmp = self.cache.bitmap(handle, palette, c)?;
                bmp.blit(c, sub, dst, true, rop)?;
            }
            0xa4 => {
                let rect = r.rect(p)?;
                let count = r.byte()? as usize + 1;
                let mut pen = r.point(p)?;
                let handles = r.take(2 * count)?;
                if self.opaque {
                    c.draw(rect, true, 0xcc, |_, _| Some(self.background))?
                }
                for (i, pair) in handles.chunks_exact(2).enumerate() {
                    let obj = self
                        .cache
                        .get(u16::from_le_bytes([pair[0], pair[1]]) as usize)?;
                    complete(
                        glyph(c, obj, &mut pen, i == 0, self.text),
                        "truncated Thinwire glyph",
                    )?;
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
                        let bmp = complete(
                            Bitmap::decode(img.format, img.rect.1, &img.bytes, c, None),
                            "truncated Thinwire image",
                        )?;
                        bmp.blit(c, None, img.rect.0, false, 0xcc)?;
                        self.image = None;
                    }
                }
            }
            _ => return Err("unsupported Thinwire opcode"),
        }
        Ok(())
    }
}

// A length-delimited object cannot borrow more bytes from the command stream.
fn complete<T>(result: Result<T>, truncated: &'static str) -> Result<T> {
    match result {
        Err(MORE) => Err(truncated),
        other => other,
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
            return Err("unsupported Thinwire video profile");
        }
    }
    if !r.0.is_empty() {
        return Err("trailing capabilities");
    }
    Ok(())
}

fn region(bytes: &[u8], mut origin: Point, canvas: &mut Canvas) -> Result<Vec<Rect>> {
    let mut r = Reader(bytes);
    if r.byte()? != 5 {
        return Err("expected Thinwire region");
    }
    r.size()?; // Bounding size, not part of the list of drawing clips.
    let extra = r.var()?;
    if extra >= 256 {
        return Err("Thinwire region limit");
    }
    canvas.charge(extra + 1)?;
    let mut clips = Vec::with_capacity(extra + 1);
    for _ in 0..=extra {
        clips.push(r.rect(&mut origin)?.intersect(SCREEN));
    }
    if !r.0.is_empty() {
        return Err("trailing Thinwire region bytes");
    }
    Ok(clips)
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
    c.draw(rect, true, 0xcc, |x, y| {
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
    fn cached_rle_keeps_input_and_output_bounds() {
        // 6x2 V1. Only the implicit fill/copy may be clipped. The rest of
        // the cache object must be consumed exactly, including escape bytes.
        for (payload, error) in [
            (&[0x75, 13][..], "excessive Thinwire literals"),
            (&[0x35, 13], "excessive Thinwire literals"),
            (&[0x57, 13], "excessive Thinwire run code"),
            (&[0x3f, 12, 13], "excessive Thinwire run code"),
            (&[0xd7, 255, 255], "truncated Thinwire bitmap"),
            (&[0x63, 11, 51, 34], "truncated Thinwire bitmap"),
            (&[0x63, 11, 51, 34, 17, 0], "trailing bitmap bytes"),
        ] {
            let mut d = ready();
            let mut cmd = vec![0xa6, (3 + payload.len()) as u8, 1, 0x15, 0x0d];
            cmd.extend(payload);
            cmd.extend([0xa1, 0, 0, 0]);
            assert_eq!(d.receive(&cmd).unwrap_err(), error);
            assert_eq!(d.failed_opcode(), Some(0xa1));
        }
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
    fn only_terminal_command_failures_report_an_opcode() {
        let mut d = Display::new();
        d.receive(&INIT[..6]).unwrap();
        assert!(!d.initialized());
        assert_eq!(d.failed_opcode(), None);
        assert_eq!(d.receive(&[0x91]), Err("unsupported Thinwire INIT depth"));
        assert!(!d.initialized());
        assert_eq!(d.failed_opcode(), Some(0x90));

        let mut d = ready();
        d.receive(&[0x92, 0xa1, 0x97]).unwrap();
        assert_eq!(d.failed_opcode(), None);
        assert_eq!(d.receive(&[0x99, 0]), Err("missing Thinwire object"));
        assert!(d.initialized());
        assert_eq!(d.failed_opcode(), Some(0xa1));
        assert!(d.receive(INIT).is_err());
        assert_eq!(d.failed_opcode(), Some(0xa1));

        let mut d = ready();
        assert_eq!(d.receive(&[0x92; 65537]), Err("Thinwire command limit"));
        assert_eq!(d.failed_opcode(), None);
        let mut d = ready();
        assert_eq!(d.receive(&[0x92, 0xb1]), Err("unsupported Thinwire opcode"));
        assert_eq!(d.failed_opcode(), Some(0xb1));
    }

    #[test]
    fn fragmented_region_and_pattern_before_first_fill() {
        let mut d = ready();
        for byte in [
            0xa6, 7, 5, 11, 1, 0, 9, 2, 9, // two 1x1 clips separated by one pixel
            0x95, 1, 0, 0, // origin x=1; region deltas stay local
            0xa6, 4, 1, 1, 1, 0x80, // monochrome white then black
            0x97, 2, 1, 0, 0, // brush with packed origin
            0xa3, 0xf0, 0,
        ] {
            assert!(d.receive(&[byte]).unwrap().1.is_none());
            assert_eq!(d.failed_opcode(), None);
        }
        let frame = d.receive(&[11]).unwrap().1.unwrap();
        assert_eq!(
            &frame[..16],
            &[0, 0, 0, 255, 255, 255, 255, 255, 0, 0, 0, 255, 255, 255, 255, 255]
        );
        d.receive(&[0x93, 0x9d, 1, 2, 3, 1, 9]).unwrap();
        assert_eq!(d.canvas.read(2, 0), 0xff010203);
    }

    #[test]
    fn indexed_rows_system_and_local_palette() {
        let mut d = ready();
        for byte in [
            0xa6, 5, 3, 0, 1, 2, 3, 0x9b, 7, 0, 0, // system slot 7
            0xa6, 4, 4, 1, 7, 9, // local palette uses slot 7 and VGA red
            0xa6, 5, 1, 2, 8, 0x1f, 0x0f, // 1x2, low nibbles are padding
            0xa3, 0xcc, 3, 1, 0, 2, 0, 0, 17, 0, 0xa6, 4, 1, 3, 0, 7, 0xa1, 3, 0, 1, 0x97, 1, 1, 0,
            2, 0, 0xa3, 0xf0, 1, 9,
        ] {
            d.receive(&[byte]).unwrap();
        }
        assert_eq!(d.canvas.read(0, 0), 0xffff0000);
        assert_eq!(d.canvas.read(0, 1), 0xff010203);
        assert_eq!(d.canvas.read(1, 0), 0xff010203);
        assert_eq!(d.canvas.read(2, 0), 0xffff0000);
        d.receive(INIT).unwrap();
        d.receive(&[0xc2, 1, 0, 0, 0, 3, 0, 0, 0, 0, 1, 0, 1, 0, 1, 7])
            .unwrap();
        assert_eq!(d.canvas.read(0, 0), 0xffc0c0c0);
    }

    #[test]
    fn malformed_cached_orders_are_terminal() {
        for (command, op, error) in [
            (
                &[0xa6, 3, 5, 9, 0, 0x95, 0, 0, 0][..],
                0x95,
                "truncated Thinwire region",
            ),
            (
                &[0xa6, 4, 5, 9, 0x80, 2, 0x95, 0, 0, 0],
                0x95,
                "Thinwire region limit",
            ),
            (
                &[0xa6, 2, 3, 0, 0x9b, 0, 0, 0],
                0x9b,
                "invalid Thinwire palette length",
            ),
            (&[0x97, 4], 0x97, "unsupported Thinwire brush flags"),
            (
                &[0xa6, 3, 1, 1, 0, 0x97, 0, 0, 0],
                0x97,
                "truncated Thinwire bitmap",
            ),
            (
                &[
                    0xa6, 3, 4, 0, 1, 0xa6, 4, 1, 3, 0, 1, 0xa3, 0xcc, 1, 0, 0, 1, 0, 0,
                ],
                0xa3,
                "invalid Thinwire palette index",
            ),
        ] {
            let mut d = ready();
            assert_eq!(d.receive(command), Err(error));
            assert_eq!(d.failed_opcode(), Some(op));
        }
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

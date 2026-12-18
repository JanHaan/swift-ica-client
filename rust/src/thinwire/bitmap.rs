use super::{Canvas, Point, Reader, Rect, Result, HEIGHT, WIDTH};

pub(super) struct Bitmap {
    size: Point,
    pixels: Vec<u32>,
}

pub(super) fn dimensions((w, h): Point, format: u8) -> Result<usize> {
    if w < 1 || h < 1 || w > WIDTH || h > HEIGHT {
        return Err("unsupported Thinwire bitmap dimensions");
    }
    if !matches!(format, 1..=5 | 0x14 | 0x15 | 0x24 | 0x25) {
        return Err("unsupported Thinwire bitmap format");
    }
    Ok((w * h) as usize)
}

pub(super) fn default_palette() -> [u32; 256] {
    let mut colors = std::array::from_fn(|i| i as u32 * 0x010101);
    colors[..16].copy_from_slice(&[
        0, 0x800000, 0x008000, 0x808000, 0x000080, 0x800080, 0x008080, 0xc0c0c0, 0x808080,
        0xff0000, 0x00ff00, 0xffff00, 0x0000ff, 0xff00ff, 0x00ffff, 0xffffff,
    ]);
    colors
}

fn entries(data: &[u8], canvas: &mut Canvas, first: Option<usize>) -> Result<Vec<u32>> {
    let mut r = Reader(data);
    let kind = r.byte()?;
    let n = r.byte()? as usize + 1;
    let stride = match kind {
        3 => 3,
        4 => 1,
        _ => return Err("expected Thinwire palette"),
    };
    if r.0.len() != n * stride {
        return Err("invalid Thinwire palette length");
    }
    canvas.charge(n)?;
    let mut colors = Vec::with_capacity(n);
    for i in 0..n {
        let color = if kind == 3 {
            r.color(5)?
        } else {
            canvas.palette[r.byte()? as usize]
        };
        // System palette remaps see earlier entries in the same update.
        if let Some(start) = first {
            if let Some(slot) = canvas.palette.get_mut(start + i) {
                *slot = color;
            }
        }
        colors.push(color);
    }
    Ok(colors)
}

pub(super) fn palette(canvas: &mut Canvas, data: &[u8]) -> Result<Vec<u32>> {
    entries(data, canvas, None)
}
pub(super) fn change_palette(canvas: &mut Canvas, first: usize, data: &[u8]) -> Result<()> {
    entries(data, canvas, Some(first)).map(|_| ())
}

impl Bitmap {
    pub(super) fn first(&self) -> u32 {
        self.pixels[0]
    }
    pub(super) fn object(
        data: &[u8],
        canvas: &mut Canvas,
        palette: Option<&[u32]>,
    ) -> Result<Self> {
        let mut r = Reader(data);
        if r.byte()? != 1 {
            return Err("expected bitmap");
        }
        let format = r.byte()?;
        let (w, h) = r.size()?;
        Self::decode(format, (w + 1, h + 1), r.0, canvas, palette)
    }
    pub(super) fn decode(
        format: u8,
        size: Point,
        data: &[u8],
        canvas: &mut Canvas,
        palette: Option<&[u32]>,
    ) -> Result<Self> {
        let n = dimensions(size, format)?;
        canvas.charge(n)?;
        let mut r = Reader(data);
        let mut pixels = Vec::with_capacity(n);
        if format <= 3 {
            let bpp = match format {
                1 => 1,
                2 => 4,
                _ => 8,
            };
            let colors = palette.unwrap_or(if format == 1 {
                &[0, 0xffffff]
            } else {
                &canvas.palette
            });
            let width = size.0 as usize;
            for _ in 0..size.1 {
                let row = r.take((width * bpp).div_ceil(8))?;
                for x in 0..width {
                    let bit = x * bpp;
                    let index = (row[bit / 8] >> (8 - bpp - bit % 8)) & (255 >> (8 - bpp));
                    pixels.push(
                        *colors
                            .get(index as usize)
                            .ok_or("invalid Thinwire palette index")?,
                    );
                }
            }
        } else if format < 16 {
            for _ in 0..n {
                pixels.push(r.color(format)?)
            }
        } else {
            rle(&mut r, format, size.0 as usize, n, &mut pixels)?;
        }
        if !r.0.is_empty() {
            return Err("trailing bitmap bytes");
        }
        Ok(Self { size, pixels })
    }
    pub(super) fn blit(
        &self,
        c: &mut Canvas,
        sub: Option<Rect>,
        dst: Point,
        clipped: bool,
        op: u8,
    ) -> Result<()> {
        let Rect((x, y), (w, h)) = sub.unwrap_or(Rect((0, 0), self.size));
        if x < 0 || y < 0 || x + w > self.size.0 || y + h > self.size.1 {
            return Err("invalid bitmap source");
        }
        c.draw(Rect(dst, (w, h)), clipped, op, |a, b| {
            Some(self.pixels[((y + b) * self.size.0 + x + a) as usize])
        })
    }
}

fn extended(r: &mut Reader) -> Result<usize> {
    let b = r.byte()?;
    if b < 255 {
        return Ok(b as usize);
    }
    let w = r.word()?;
    if w < 65535 {
        return Ok(w);
    }
    r.long()
}

// Swift TWRLEDecoder.lengths. Escape operands occur in literal/run order.
fn lengths(r: &mut Reader, code: u8) -> Result<(usize, usize)> {
    Ok(match code as usize {
        k @ 0..=0x16 => (0, k),
        0x17 => (0, extended(r)?),
        k @ 0x18..=0x22 => (1, k - 0x18),
        0x23 => (1, extended(r)?),
        k @ 0x24..=0x28 => (2, k - 0x24),
        0x29 => (2, extended(r)?),
        k @ 0x2a..=0x34 => (k - 0x27, 0),
        0x35 => (extended(r)?, 0),
        k @ 0x36..=0x3a => (k - 0x33, 1),
        0x3b => (extended(r)?, 1),
        k @ 0x3c..=0x3d => (k - 0x39, 2),
        0x3e => (extended(r)?, 2),
        _ => (extended(r)?, extended(r)?),
    })
}

fn literal(r: &mut Reader, depth: u8) -> Result<u32> {
    if depth == 4 {
        return r.color(4);
    }
    // RLE literals are BGR, unlike the uncompressed RGB format.
    let bytes = r.take(3)?;
    Ok(u32::from_le_bytes([bytes[0], bytes[1], bytes[2], 0]))
}

fn above(out: &[u32], width: usize) -> u32 {
    if out.len() < width {
        0
    } else {
        out[out.len() - width]
    }
}

fn rle(r: &mut Reader, format: u8, width: usize, n: usize, out: &mut Vec<u32>) -> Result<()> {
    let depth = format & 15;
    if n * (depth as usize - 2) < 32 {
        for _ in 0..n {
            out.push(literal(r, depth)?)
        }
        return Ok(());
    }
    let mut v2 = (format >> 4 == 2).then(|| V2::new(depth));
    let (mut prev, mut cur) = (u32::MAX, 0);
    while out.len() < n {
        let header = r.byte()?;
        let (lit, run) = lengths(r, header & 63)?;
        let explicit = header & 64 != 0;
        let copy = header & 128 != 0;
        let left = n - out.len();
        if lit > left {
            return Err("excessive Thinwire literals");
        }
        // Swift TWRLEDecoder.fill/copy stop at the bitmap edge. A terminal
        // run can extend past it, even after an exact literal ending. Bound
        // the encoded count independently before adding the implicit pixel.
        if run > n {
            return Err("excessive Thinwire run code");
        }
        if let Some(state) = v2.as_mut().filter(|_| explicit && lit > 0) {
            state.literals(r, depth, lit, out)?;
            prev = if out.len() > 1 {
                out[out.len() - 2]
            } else {
                cur
            };
            cur = out[out.len() - 1];
        } else {
            for _ in 0..lit {
                if explicit {
                    prev = cur;
                    cur = literal(r, depth)?;
                } else {
                    std::mem::swap(&mut prev, &mut cur);
                }
                out.push(cur);
            }
        }
        // Swift skips the implicit fill after literals at the bitmap boundary.
        if out.len() == n {
            break;
        }
        for _ in 0..(run + 1).min(n - out.len()) {
            out.push(if copy { above(out, width) } else { cur });
        }
        if !explicit && out.len() < n {
            if !copy || above(out, width) != prev {
                std::mem::swap(&mut prev, &mut cur)
            }
            out.push(cur);
        } else if explicit && copy {
            let last = out[out.len() - 1];
            if last != cur {
                prev = cur;
                cur = last;
            }
        }
    }
    Ok(())
}

use super::expand555;
// Protocol colour-cache seeds from Swift TWRLEDecoder.
const SEED16: [u32; 128] = [
    0x0000, 0x6110, 0x2000, 0x7e1f, 0x4000, 0x2110, 0x6000, 0x0110, 0x63ff, 0x0000, 0x43ff, 0x7f08,
    0x23ff, 0x7e18, 0x03ff, 0x6739, 0x03f0, 0x6118, 0x23f0, 0x4118, 0x43f0, 0x2118, 0x63f0, 0x0118,
    0x011f, 0x5ad6, 0x7f00, 0x211f, 0x411f, 0x7e10, 0x611f, 0x0000, 0x4100, 0x2010, 0x6100, 0x0010,
    0x0100, 0x6010, 0x2100, 0x7f1f, 0x7f18, 0x0000, 0x0000, 0x0000, 0x0842, 0x0000, 0x7e08, 0x7bde,
    0x23e0, 0x2018, 0x03e0, 0x0018, 0x63e0, 0x6018, 0x43e0, 0x4018, 0x401f, 0x7f10, 0x601f, 0x35ad,
    0x001f, 0x0000, 0x7e00, 0x201f, 0x39ce, 0x0000, 0x7d08, 0x4a52, 0x7fe0, 0x7c18, 0x0000, 0x0000,
    0x0200, 0x6310, 0x2200, 0x7c1f, 0x4200, 0x2310, 0x6200, 0x0310, 0x031f, 0x0000, 0x7d00, 0x231f,
    0x431f, 0x7c10, 0x631f, 0x0421, 0x6318, 0x0208, 0x4318, 0x2208, 0x2318, 0x4208, 0x0318, 0x6208,
    0x7d18, 0x2529, 0x56b5, 0x0000, 0x0000, 0x0000, 0x7ff0, 0x7c08, 0x4300, 0x2210, 0x6300, 0x0210,
    0x0300, 0x6210, 0x2300, 0x7d1f, 0x421f, 0x7d10, 0x621f, 0x0000, 0x021f, 0x6b5a, 0x7c00, 0x221f,
    0x7fff, 0x2218, 0x0218, 0x6308, 0x6218, 0x0308, 0x4218, 0x2308,
];
const SEED24: [u32; 128] = [
    0x000000, 0xff8000, 0xececec, 0xbfbfbf, 0xc7c7c7, 0x949494, 0xdedede, 0x8d8d8d, 0x000080,
    0xff8080, 0xc2c2c2, 0x919191, 0x0000c0, 0xff80c0, 0xf0f0f0, 0xa3a3a3, 0x800000, 0xffc000,
    0xe3e3e3, 0xb0b0b0, 0xc000c0, 0xc8c8c8, 0xd1d1d1, 0x828282, 0xc00000, 0x800080, 0xcdcdcd,
    0x9e9e9e, 0x8000c0, 0xffc0c0, 0xffffff, 0xacacac, 0xebebeb, 0xb8b8b8, 0xff0000, 0x008000,
    0xc0ffff, 0xd9d9d9, 0xc0c0c0, 0x939393, 0xc5c5c5, 0x969696, 0x008080, 0xc0c000, 0x80ffff,
    0xf7f7f7, 0xff00c0, 0x0080c0, 0xe4e4e4, 0xb7b7b7, 0x808000, 0x00c000, 0xd6d6d6, 0x858585,
    0xc080c0, 0xcfcfcf, 0xcacaca, 0x999999, 0x808080, 0xc08000, 0x00ffff, 0xf8f8f8, 0x8080c0,
    0x00c0c0, 0x00ffc0, 0xd0d0d0, 0x8080ff, 0x00c0ff, 0x00ff80, 0xe2e2e2, 0xfbfbfb, 0xa8a8a8,
    0xfefefe, 0xadadad, 0xc080ff, 0xe7e7e7, 0x00ff00, 0xcccccc, 0xd5d5d5, 0x868686, 0x80ffc0,
    0xdfdfdf, 0xff00ff, 0x0080ff, 0xc0ff00, 0x80ff80, 0xf4f4f4, 0xa7a7a7, 0xc0ffc0, 0xf1f1f1,
    0xc0c0ff, 0xe8e8e8, 0x80ff00, 0xc0ff80, 0xdadada, 0x898989, 0x8000ff, 0xffc0ff, 0xffffc0,
    0xd7d7d7, 0xfcfcfc, 0xafafaf, 0xffff80, 0xe5e5e5, 0xc000ff, 0xe0e0e0, 0xf9f9f9, 0xaaaaaa,
    0xd2d2d2, 0x818181, 0xffff00, 0xcbcbcb, 0x0000ff, 0xff80ff, 0xd8d8d8, 0x8b8b8b, 0xf3f3f3,
    0xa0a0a0, 0xeaeaea, 0xb9b9b9, 0xefefef, 0xbcbcbc, 0xf6f6f6, 0xa5a5a5, 0xdddddd, 0x8e8e8e,
    0xc4c4c4, 0x979797,
];

// V2 switches between colour-cache and delta coding at literal group
// boundaries. A miss replaces the even entry and demotes its old colour.
struct V2 {
    score: i32,
    cache: [u32; 128],
}
impl V2 {
    fn new(depth: u8) -> Self {
        Self {
            score: -10,
            cache: if depth == 4 {
                SEED16.map(expand555)
            } else {
                SEED24
            },
        }
    }
    fn literals(&mut self, r: &mut Reader, depth: u8, n: usize, out: &mut Vec<u32>) -> Result<()> {
        if self.score > 0 {
            let mut last = out.last().copied().unwrap_or(0);
            for _ in 0..n {
                last = if depth == 4 {
                    self.delta16(r, last)?
                } else {
                    self.delta24(r, last)?
                };
                out.push(last);
            }
            return Ok(());
        }
        for _ in 0..n {
            let tag = r.byte()? as usize;
            if tag < 128 {
                self.score -= 1;
                out.push(self.cache[tag]);
                if tag & 1 != 0 {
                    self.cache.swap(tag, tag - 1)
                }
            } else {
                self.score += 1;
                let (color, hash) = if depth == 4 {
                    let v = (((tag & 127) as u32) << 8) | r.byte()? as u32;
                    (expand555(v), v ^ (v >> 4) ^ (v >> 7) ^ (v >> 13))
                } else {
                    let v = literal(r, 5)?;
                    (v, v ^ (v >> 5) ^ (v >> 11) ^ (v >> 15) ^ (v >> 20))
                };
                let slot = (hash as usize & 63) * 2;
                self.cache[slot + 1] = self.cache[slot];
                self.cache[slot] = color;
                out.push(color);
            }
        }
        Ok(())
    }
    fn delta24(&mut self, r: &mut Reader, last: u32) -> Result<u32> {
        let p = r.byte()? as u32;
        let (b, g, red) = match p {
            0..=127 => {
                self.score += 1;
                let q = r.byte()? as u32;
                (p & 31, ((p >> 2) & 24) | (q & 7), q >> 3)
            }
            128..=191 => {
                self.score += 2;
                (p & 3, (p >> 2) & 3, (p >> 4) & 3)
            }
            192..=223 => {
                self.score -= 1;
                let q = r.word()? as u32;
                (
                    ((p << 2) & 124) | ((q >> 7) & 2) | (q & 1),
                    (q >> 1) & 127,
                    q >> 9,
                )
            }
            _ => {
                self.score -= 2;
                (r.byte()? as u32, r.byte()? as u32, r.byte()? as u32)
            }
        };
        // One packed addition, including carries between channels.
        let zz = |v: u32| (if v & 1 != 0 { v ^ 511 } else { v }) >> 1;
        Ok(last.wrapping_add(zz(red) << 16 | zz(g) << 8 | zz(b)) & 0xffffff)
    }
    fn delta16(&mut self, r: &mut Reader, last: u32) -> Result<u32> {
        let p = r.byte()? as u32;
        let (b, g, red) = if p < 128 {
            self.score += 1;
            (p & 3, p >> 4, (p >> 2) & 3)
        } else {
            self.score -= 1;
            let q = r.byte()? as u32;
            ((p >> 2) & 31, ((p << 3) & 24) | (q & 7), q >> 3)
        };
        let zz = |v: u32| if v & 1 != 0 { v ^ 63 } else { v };
        let delta = (zz(red) << 18) + (zz(g) << 10) + (zz(b) << 2);
        let c = (last | 0x070707).wrapping_add(delta);
        Ok((c & 0xf8f8f8) | ((c >> 5) & 0x070707))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn swift_rle_v2_cache_and_new_colour() {
        let mut pixels = vec![];
        let mut r = Reader(&[0x64, 0x80, 0x56, 0x34, 0x12, 0x21, 0xc8]);
        rle(&mut r, 0x25, 4, 12, &mut pixels).unwrap();
        assert_eq!(pixels, [0x123456, 0xb8b8b8, 0xb8b8b8, 0].repeat(3));
        assert!(r.0.is_empty());
    }
    #[test]
    fn swift_rle_v2_deltas() {
        let mut state = V2::new(5);
        let mut pixels = vec![];
        state
            .literals(
                &mut Reader(&[0x80, 0x30, 0x20, 0x10].repeat(11)),
                5,
                11,
                &mut pixels,
            )
            .unwrap();
        state
            .literals(&mut Reader(&[0x98, 4, 0]), 5, 2, &mut pixels)
            .unwrap();
        assert_eq!(&pixels[11..], &[0x0f2130, 0x0f2132]);
        assert_eq!(
            V2::new(4)
                .delta16(&mut Reader(&[1]), expand555(0x4210))
                .unwrap(),
            0x848c7b
        );
    }
}

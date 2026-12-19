//! 「重ねる方式」(時間割の body_cache) の絵の置き場所と合成。UtsushiMirrorMin 用。
//!
//! ループするモーションの 1 周分のコマについて、次を覚えておく:
//!   - 元の絵 (口を閉じ、目を開けた絵。RGBA8)
//!   - 形ごとの差分 (口の あ・い・う・え・お、目を閉じた形、目を半分閉じた形): 元の絵と違う画素を囲む四角と、その中の RGB の差
//! 合成では、元の絵に「差分 × 重み」を足す。重み 1 のときは、その形を描いた絵と同じになる。

use godot::prelude::*;
use std::io::{Read, Write};

/// 形の数: 0..5 = aa, ih, ou, ee, oh / 5 = blink / 6 = blink を半分
pub const SLOTS: usize = 12;
/// これより小さい差 (0〜255 の段) は、違いとして数えない
const DIFF_THRESHOLD: i16 = 2;
/// 囲む四角を広げる画素数
const MARGIN: usize = 2;
/// ファイルの始めの印
const MAGIC: &[u8; 6] = b"UMBC2\n";

/// 画素 (4 バイト) の並びを、同じ画素の続き (背景など) をまとめて縮める。
/// 印 (u16): 上の 1 ビットが立っていれば「次の 1 画素を n 回」、立っていなければ「n 画素をそのまま」
fn rle_encode(px: &[u8]) -> Vec<u8> {
    let n = px.len() / 4;
    let get = |i: usize| &px[i * 4..i * 4 + 4];
    let mut out = Vec::with_capacity(px.len() / 2);
    let mut i = 0;
    while i < n {
        let mut run = 1;
        while i + run < n && run < 0x7fff && get(i + run) == get(i) {
            run += 1;
        }
        if run >= 3 {
            out.extend_from_slice(&((0x8000 | run) as u16).to_le_bytes());
            out.extend_from_slice(get(i));
            i += run;
            continue;
        }
        let start = i;
        while i < n && i - start < 0x7fff {
            if i + 2 < n && get(i) == get(i + 1) && get(i) == get(i + 2) {
                break;
            }
            i += 1;
        }
        out.extend_from_slice(&((i - start) as u16).to_le_bytes());
        out.extend_from_slice(&px[start * 4..i * 4]);
    }
    out
}

/// 2 枚の絵を混ぜる (t = 0 で a、1 で b)
pub fn blend_bytes(a: &[u8], b: &[u8], t: f32) -> Vec<u8> {
    let w = (t.clamp(0.0, 1.0) * 256.0).round() as u32;
    a.iter().zip(b).map(|(&x, &y)| ((x as u32 * (256 - w) + y as u32 * w + 128) >> 8) as u8).collect()
}

fn rle_decode(data: &[u8], out_len: usize) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(out_len);
    let mut p = 0;
    while p + 2 <= data.len() && out.len() < out_len {
        let tag = u16::from_le_bytes([data[p], data[p + 1]]) as usize;
        p += 2;
        if tag & 0x8000 != 0 {
            let px = data.get(p..p + 4)?;
            for _ in 0..(tag & 0x7fff) {
                out.extend_from_slice(px);
            }
            p += 4;
        } else {
            out.extend_from_slice(data.get(p..p + tag * 4)?);
            p += tag * 4;
        }
    }
    (out.len() == out_len).then_some(out)
}

#[derive(Debug, Clone)]
struct Variant {
    x0: usize,
    y0: usize,
    w: usize,
    h: usize,
    /// w * h * 3 (RGB) の差
    diff: Vec<i16>,
}

#[derive(Debug, Clone, Default)]
struct Frame {
    /// 元の絵 (rle_encode で縮めたもの。等倍の大きさでもメモリに収まるように)
    base: Vec<u8>,
    variants: Vec<Option<Variant>>,
}

#[derive(Debug, Default)]
pub struct FrameStore {
    width: usize,
    height: usize,
    frames: Vec<Option<Frame>>,
    /// 最後に覚えた元の絵 (縮める前)。続く add_variant で使う
    last_raw: Option<(usize, Vec<u8>)>,
}

impl FrameStore {
    pub fn reset(&mut self, width: usize, height: usize, count: usize) {
        self.width = width;
        self.height = height;
        self.frames = vec![None; count];
        self.last_raw = None;
    }

    fn frame_len(&self) -> usize {
        self.width * self.height * 4
    }

    pub fn set_base(&mut self, idx: usize, rgba: &[u8]) -> bool {
        if idx >= self.frames.len() || rgba.len() != self.frame_len() {
            return false;
        }
        self.frames[idx] = Some(Frame { base: rle_encode(rgba), variants: vec![None; SLOTS] });
        self.last_raw = Some((idx, rgba.to_vec()));
        true
    }

    pub fn has_frame(&self, idx: usize) -> bool {
        self.frames.get(idx).map(|f| f.is_some()).unwrap_or(false)
    }

    /// 形 slot を描いた絵を覚える (元の絵との差分だけ)。違いがあれば true
    pub fn add_variant(&mut self, idx: usize, slot: usize, rgba: &[u8]) -> bool {
        let (w, h) = (self.width, self.height);
        if slot >= SLOTS || rgba.len() != w * h * 4 {
            return false;
        }
        let Some(raw) = self.raw_base(idx) else {
            return false;
        };
        let base = &raw[..];
        let Some(Some(frame)) = self.frames.get_mut(idx) else {
            return false;
        };
        let (mut x0, mut y0, mut x1, mut y1) = (usize::MAX, usize::MAX, 0usize, 0usize);
        for y in 0..h {
            let row = y * w * 4;
            for x in 0..w {
                let p = row + x * 4;
                let differs = (0..3).any(|c| (rgba[p + c] as i16 - base[p + c] as i16).abs() > DIFF_THRESHOLD);
                if differs {
                    x0 = x0.min(x);
                    y0 = y0.min(y);
                    x1 = x1.max(x);
                    y1 = y1.max(y);
                }
            }
        }
        if x0 == usize::MAX {
            frame.variants[slot] = None;
            return false;
        }
        let x0 = x0.saturating_sub(MARGIN);
        let y0 = y0.saturating_sub(MARGIN);
        let x1 = (x1 + MARGIN).min(w - 1);
        let y1 = (y1 + MARGIN).min(h - 1);
        let (vw, vh) = (x1 - x0 + 1, y1 - y0 + 1);
        let mut diff = Vec::with_capacity(vw * vh * 3);
        for y in y0..=y1 {
            for x in x0..=x1 {
                let p = (y * w + x) * 4;
                for c in 0..3 {
                    diff.push(rgba[p + c] as i16 - base[p + c] as i16);
                }
            }
        }
        frame.variants[slot] = Some(Variant { x0, y0, w: vw, h: vh, diff });
        true
    }

    /// 元の絵に、形ごとの差分 × 重みを足した絵を返す。コマが無ければ空
    /// コマ idx の元の絵を、縮める前の形で返す
    fn raw_base(&self, idx: usize) -> Option<Vec<u8>> {
        if let Some((i, raw)) = &self.last_raw {
            if *i == idx {
                return Some(raw.clone());
            }
        }
        let frame = self.frames.get(idx)?.as_ref()?;
        rle_decode(&frame.base, self.frame_len())
    }

    pub fn region_diff(&self, idx: usize, x: usize, y: usize, w: usize, h: usize, base: &[u8]) -> f32 {
        let fw = self.width;
        let Some(full) = self.raw_base(idx) else { return 255.0 };
        if x + w > fw || y + h > self.height || base.len() != w * h * 4 {
            return 255.0;
        }
        let mut sum = 0u64;
        for row in 0..h {
            let a = &full[((y + row) * fw + x) * 4..((y + row) * fw + x + w) * 4];
            let b = &base[row * w * 4..(row + 1) * w * 4];
            sum += a.chunks_exact(4).zip(b.chunks_exact(4)).map(|(a, b)| (0..3).map(|c| a[c].abs_diff(b[c]) as u64).sum::<u64>()).sum::<u64>();
        }
        sum as f32 / (w * h * 3) as f32
    }

    /// 画面の一部だけを描いた 2 枚 (元の形 base と、形 slot の rgba。左上が x, y、大きさ w x h) の差を覚える
    #[allow(clippy::too_many_arguments)]
    pub fn add_variant_region(&mut self, idx: usize, slot: usize, x: usize, y: usize, w: usize, h: usize, base: &[u8], rgba: &[u8]) -> bool {
        if slot >= SLOTS || x + w > self.width || y + h > self.height || base.len() != w * h * 4 || rgba.len() != base.len() {
            return false;
        }
        let Some(Some(frame)) = self.frames.get_mut(idx) else {
            return false;
        };
        let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0usize, 0usize);
        for (i, (a, b)) in rgba.chunks_exact(4).zip(base.chunks_exact(4)).enumerate() {
            if (0..3).any(|c| (a[c] as i16 - b[c] as i16).abs() > DIFF_THRESHOLD) {
                let (px, py) = (i % w, i / w);
                x0 = x0.min(px);
                y0 = y0.min(py);
                x1 = x1.max(px + 1);
                y1 = y1.max(py + 1);
            }
        }
        if x1 <= x0 {
            frame.variants[slot] = None;
            return false;
        }
        let (x0, y0) = (x0.saturating_sub(MARGIN), y0.saturating_sub(MARGIN));
        let (x1, y1) = ((x1 + MARGIN).min(w), (y1 + MARGIN).min(h));
        let mut diff = Vec::with_capacity((x1 - x0) * (y1 - y0) * 3);
        for py in y0..y1 {
            for px in x0..x1 {
                let p = (py * w + px) * 4;
                for c in 0..3 {
                    diff.push(rgba[p + c] as i16 - base[p + c] as i16);
                }
            }
        }
        frame.variants[slot] = Some(Variant { x0: x + x0, y0: y + y0, w: x1 - x0, h: y1 - y0, diff });
        true
    }

    pub fn compose(&self, idx: usize, weights: &[f32]) -> Vec<u8> {
        let Some(Some(frame)) = self.frames.get(idx) else {
            return Vec::new();
        };
        let Some(mut out) = self.raw_base(idx) else {
            return Vec::new();
        };
        let w = self.width;
        // 効く形の四角をまとめた範囲で、足し算を整数 (1/256 単位) で行い、最後に 0〜255 に収める
        let active: Vec<(i32, &Variant)> = frame
            .variants
            .iter()
            .enumerate()
            .filter_map(|(s, v)| {
                let wt = weights.get(s).copied().unwrap_or(0.0).clamp(0.0, 1.0);
                match v {
                    Some(v) if wt > 0.001 => Some(((wt * 256.0).round() as i32, v)),
                    _ => None,
                }
            })
            .collect();
        if active.is_empty() {
            return out;
        }
        let ux0 = active.iter().map(|(_, v)| v.x0).min().unwrap();
        let uy0 = active.iter().map(|(_, v)| v.y0).min().unwrap();
        let ux1 = active.iter().map(|(_, v)| v.x0 + v.w).max().unwrap();
        let uy1 = active.iter().map(|(_, v)| v.y0 + v.h).max().unwrap();
        let uw = ux1 - ux0;
        let mut acc = vec![0i32; uw * (uy1 - uy0) * 3];
        for (wt, v) in &active {
            for vy in 0..v.h {
                let ay = v.y0 + vy - uy0;
                for vx in 0..v.w {
                    let ax = v.x0 + vx - ux0;
                    let d = (vy * v.w + vx) * 3;
                    let a = (ay * uw + ax) * 3;
                    for c in 0..3 {
                        acc[a + c] += v.diff[d + c] as i32 * wt;
                    }
                }
            }
        }
        for y in uy0..uy1 {
            for x in ux0..ux1 {
                let a = ((y - uy0) * uw + (x - ux0)) * 3;
                let p = (y * w + x) * 4;
                for c in 0..3 {
                    let add = acc[a + c];
                    if add != 0 {
                        // 四捨五入して足す
                        let delta = if add >= 0 { (add + 128) >> 8 } else { -((-add + 128) >> 8) };
                        out[p + c] = (out[p + c] as i32 + delta).clamp(0, 255) as u8;
                    }
                }
            }
        }
        out
    }

    pub fn count(&self) -> usize {
        self.frames.len()
    }

    /// 覚えていないコマを、一番近い (前後に回って) 覚えたコマで埋める。埋めた数を返す
    pub fn fill_missing(&mut self) -> usize {
        let n = self.frames.len();
        if n == 0 || self.frames.iter().all(|f| f.is_none()) {
            return 0;
        }
        let mut filled = 0;
        for i in 0..n {
            if self.frames[i].is_some() {
                continue;
            }
            let src = (1..n).find_map(|d| {
                [(i + n - d) % n, (i + d) % n].into_iter().find(|&j| self.frames[j].is_some())
            });
            if let Some(j) = src {
                self.frames[i] = self.frames[j].clone();
                filled += 1;
            }
        }
        filled
    }

    pub fn frames_present(&self) -> usize {
        self.frames.iter().filter(|f| f.is_some()).count()
    }

    /// ファイルへ書く (書き出しをまたいで使うため)
    pub fn save(&self, path: &std::path::Path) -> std::io::Result<()> {
        let tmp = path.with_extension("tmp");
        {
            let mut f = std::io::BufWriter::new(std::fs::File::create(&tmp)?);
            f.write_all(MAGIC)?;
            for v in [self.width, self.height, self.frames.len()] {
                f.write_all(&(v as u32).to_le_bytes())?;
            }
            for fr in &self.frames {
                match fr {
                    None => f.write_all(&[0])?,
                    Some(fr) => {
                        f.write_all(&[1])?;
                        f.write_all(&(fr.base.len() as u32).to_le_bytes())?;
                        f.write_all(&fr.base)?;
                        f.write_all(&[fr.variants.len() as u8])?;
                        for v in &fr.variants {
                            match v {
                                None => f.write_all(&[0])?,
                                Some(v) => {
                                    f.write_all(&[1])?;
                                    for n in [v.x0, v.y0, v.w, v.h] {
                                        f.write_all(&(n as u32).to_le_bytes())?;
                                    }
                                    let mut buf = Vec::with_capacity(v.diff.len() * 2);
                                    for d in &v.diff {
                                        buf.extend_from_slice(&d.to_le_bytes());
                                    }
                                    f.write_all(&buf)?;
                                }
                            }
                        }
                    }
                }
            }
            f.flush()?;
        }
        std::fs::rename(&tmp, path)
    }

    /// ファイルから読む。大きさが違う・壊れているときは Err
    pub fn load(&mut self, path: &std::path::Path, width: usize, height: usize) -> std::io::Result<()> {
        let bad = || std::io::Error::new(std::io::ErrorKind::InvalidData, "bad body cache file");
        let mut f = std::io::BufReader::new(std::fs::File::open(path)?);
        let mut magic = [0u8; 6];
        f.read_exact(&mut magic)?;
        if &magic != MAGIC {
            return Err(bad());
        }
        let mut u32s = |f: &mut std::io::BufReader<std::fs::File>| -> std::io::Result<usize> {
            let mut b = [0u8; 4];
            f.read_exact(&mut b)?;
            Ok(u32::from_le_bytes(b) as usize)
        };
        let (w, h, count) = (u32s(&mut f)?, u32s(&mut f)?, u32s(&mut f)?);
        if w != width || h != height || count == 0 || count > 100_000 {
            return Err(bad());
        }
        let mut frames = Vec::with_capacity(count);
        let mut flag = [0u8; 1];
        for _ in 0..count {
            f.read_exact(&mut flag)?;
            if flag[0] == 0 {
                frames.push(None);
                continue;
            }
            let plen = u32s(&mut f)?;
            if plen > w * h * 4 + w * h * 2 + 16 {
                return Err(bad());
            }
            let mut packed = vec![0u8; plen];
            f.read_exact(&mut packed)?;
            if rle_decode(&packed, w * h * 4).is_none() {
                return Err(bad());
            }
            let base = packed;
            f.read_exact(&mut flag)?;
            let nv = flag[0] as usize;
            let mut variants = vec![None; SLOTS.max(nv)];
            for slot in 0..nv {
                f.read_exact(&mut flag)?;
                if flag[0] == 0 {
                    continue;
                }
                let (x0, y0, vw, vh) = (u32s(&mut f)?, u32s(&mut f)?, u32s(&mut f)?, u32s(&mut f)?);
                if x0 + vw > w || y0 + vh > h {
                    return Err(bad());
                }
                let mut raw = vec![0u8; vw * vh * 3 * 2];
                f.read_exact(&mut raw)?;
                let diff = raw.chunks_exact(2).map(|c| i16::from_le_bytes([c[0], c[1]])).collect();
                variants[slot] = Some(Variant { x0, y0, w: vw, h: vh, diff });
            }
            variants.truncate(SLOTS);
            frames.push(Some(Frame { base, variants }));
        }
        self.width = w;
        self.height = h;
        self.frames = frames;
        self.last_raw = None;
        // 使った印に、ファイルの時刻を今にする (古いものから消すため)
        if let Ok(file) = std::fs::OpenOptions::new().write(true).open(path) {
            let _ = file.set_modified(std::time::SystemTime::now());
        }
        Ok(())
    }

    pub fn memory_bytes(&self) -> usize {
        self.frames
            .iter()
            .flatten()
            .map(|f| f.base.len() + f.variants.iter().flatten().map(|v| v.diff.len() * 2).sum::<usize>())
            .sum()
    }
}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct VrmFrameCache {
    base: Base<RefCounted>,
    store: FrameStore,
}

#[godot_api]
impl VrmFrameCache {
    /// 大きさ (RGBA8 の幅・高さ) とコマの数を決め、覚えた絵を全部捨てる
    #[func]
    fn reset(&mut self, width: i32, height: i32, count: i32) {
        self.store.reset(width.max(0) as usize, height.max(0) as usize, count.max(0) as usize);
    }

    /// コマ idx の元の絵 (口を閉じ、目を開けた絵) を覚える
    #[func]
    fn set_base(&mut self, idx: i32, rgba: PackedByteArray) -> bool {
        idx >= 0 && self.store.set_base(idx as usize, rgba.as_slice())
    }

    /// コマ idx で形 slot (0..4 = aa, ih, ou, ee, oh / 5 = blink / 6 = blink を半分) を描いた絵を覚える
    #[func]
    fn add_variant(&mut self, idx: i32, slot: i32, rgba: PackedByteArray) -> bool {
        idx >= 0 && slot >= 0 && self.store.add_variant(idx as usize, slot as usize, rgba.as_slice())
    }

    #[func]
    fn has_frame(&self, idx: i32) -> bool {
        idx >= 0 && self.store.has_frame(idx as usize)
    }

    /// コマ idx に、形ごとの重み (SLOTS 個) を掛けて重ねた絵 (RGBA8)
    #[func]
    fn compose(&self, idx: i32, weights: PackedFloat32Array) -> PackedByteArray {
        if idx < 0 {
            return PackedByteArray::new();
        }
        PackedByteArray::from(self.store.compose(idx as usize, weights.as_slice()).as_slice())
    }

    #[func]
    fn count(&self) -> i32 {
        self.store.count() as i32
    }

    /// 覚えたコマの数 (count と同じなら 1 周分そろっている)
    #[func]
    fn frames_present(&self) -> i32 {
        self.store.frames_present() as i32
    }

    /// 画面の一部 (rect) だけを描いた 2 枚の差を、形 slot として覚える
    #[func]
    fn add_variant_region(&mut self, idx: i32, slot: i32, rect: Rect2i, base: PackedByteArray, rgba: PackedByteArray) -> bool {
        let (p, s) = (rect.position, rect.size);
        if idx < 0 || slot < 0 || p.x < 0 || p.y < 0 || s.x <= 0 || s.y <= 0 {
            return false;
        }
        self.store.add_variant_region(
            idx as usize, slot as usize, p.x as usize, p.y as usize, s.x as usize, s.y as usize, base.as_slice(), rgba.as_slice(),
        )
    }

    /// 覚えた元の絵の四角 rect と、同じ所だけを描いた絵 base の差の平均 (0〜255)。比べられなければ 255
    #[func]
    fn region_diff(&self, idx: i32, rect: Rect2i, base: PackedByteArray) -> f32 {
        let (p, s) = (rect.position, rect.size);
        if idx < 0 || p.x < 0 || p.y < 0 || s.x <= 0 || s.y <= 0 {
            return 255.0;
        }
        self.store.region_diff(idx as usize, p.x as usize, p.y as usize, s.x as usize, s.y as usize, base.as_slice())
    }

    /// 形 slot が変えた四角 (無ければ大きさ 0)
    #[func]
    fn variant_rect(&self, idx: i32, slot: i32) -> Rect2i {
        let v = self.store.frames.get(idx.max(0) as usize).and_then(|f| f.as_ref()).and_then(|f| f.variants.get(slot.max(0) as usize)).and_then(|v| v.as_ref());
        v.map(|v| Rect2i::from_components(v.x0 as i32, v.y0 as i32, v.w as i32, v.h as i32)).unwrap_or_default()
    }

    /// 2 枚の絵を混ぜる (t = 0 で a、1 で b)。大きさが違えば b を返す
    #[func]
    fn blend(a: PackedByteArray, b: PackedByteArray, t: f32) -> PackedByteArray {
        if a.len() != b.len() {
            return b;
        }
        PackedByteArray::from(blend_bytes(a.as_slice(), b.as_slice(), t).as_slice())
    }

    #[func]
    fn fill_missing(&mut self) -> i32 {
        self.store.fill_missing() as i32
    }

    #[func]
    fn save(&self, path: GString) -> bool {
        self.store.save(std::path::Path::new(&path.to_string())).is_ok()
    }

    /// 大きさが width x height のファイルなら読んで true
    #[func]
    fn load(&mut self, path: GString, width: i32, height: i32) -> bool {
        self.store
            .load(std::path::Path::new(&path.to_string()), width.max(0) as usize, height.max(0) as usize)
            .is_ok()
    }

    #[func]
    fn memory_bytes(&self) -> i64 {
        self.store.memory_bytes() as i64
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn img(w: usize, h: usize, f: impl Fn(usize, usize) -> [u8; 4]) -> Vec<u8> {
        let mut v = Vec::with_capacity(w * h * 4);
        for y in 0..h {
            for x in 0..w {
                v.extend_from_slice(&f(x, y));
            }
        }
        v
    }

    #[test]
    fn full_weight_reproduces_variant_and_zero_weight_keeps_base() {
        let (w, h) = (16, 12);
        let base = img(w, h, |x, y| [(x * 10) as u8, (y * 10) as u8, 50, 255]);
        // 口の形: (5..9, 6..9) の四角だけ色が変わる
        let mouth = img(w, h, |x, y| {
            if (5..9).contains(&x) && (6..9).contains(&y) {
                [200, 20, 20, 255]
            } else {
                [(x * 10) as u8, (y * 10) as u8, 50, 255]
            }
        });
        let mut s = FrameStore::default();
        s.reset(w, h, 2);
        assert!(s.set_base(1, &base));
        assert!(s.add_variant(1, 0, &mouth));
        assert_eq!(s.compose(1, &[0.0; 6]), base);
        assert_eq!(s.compose(1, &[1.0, 0.0, 0.0, 0.0, 0.0, 0.0]), mouth);
        // 半分の重みは、元と形の間
        let half = s.compose(1, &[0.5, 0.0, 0.0, 0.0, 0.0, 0.0]);
        let p = (7 * w + 6) * 4;
        assert_eq!(half[p], ((base[p] as u16 + 200) / 2) as u8);
        // 覚えていないコマは空
        assert!(s.compose(0, &[1.0; 6]).is_empty());
    }

    #[test]
    fn two_shapes_add_up_and_clamp() {
        let (w, h) = (8, 8);
        let base = img(w, h, |_, _| [100, 100, 100, 255]);
        let a = img(w, h, |x, y| if x < 4 && y < 4 { [250, 100, 100, 255] } else { [100, 100, 100, 255] });
        let b = img(w, h, |x, y| if x >= 2 && x < 6 && y < 4 { [250, 100, 0, 255] } else { [100, 100, 100, 255] });
        let mut s = FrameStore::default();
        s.reset(w, h, 1);
        s.set_base(0, &base);
        s.add_variant(0, 0, &a);
        s.add_variant(0, 5, &b);
        let out = s.compose(0, &[1.0, 0.0, 0.0, 0.0, 0.0, 1.0]);
        // 重なった所 (x=3,y=1): 赤は 100 + 150 + 150 を 255 に収め、青は 100 - 100 = 0
        let p = (1 * w + 3) * 4;
        assert_eq!(&out[p..p + 4], &[255, 100, 0, 255]);
        // 何も変わらない所はそのまま
        let q = (7 * w + 7) * 4;
        assert_eq!(&out[q..q + 4], &[100, 100, 100, 255]);
    }

    #[test]
    fn save_and_load_round_trip() {
        let (w, h) = (8, 6);
        let base = img(w, h, |x, y| [(x * 20) as u8, (y * 30) as u8, 7, 255]);
        let v = img(w, h, |x, y| if x == 3 && y == 2 { [255, 0, 0, 255] } else { [(x * 20) as u8, (y * 30) as u8, 7, 255] });
        let mut s = FrameStore::default();
        s.reset(w, h, 3);
        s.set_base(2, &base);
        s.add_variant(2, 6, &v);
        let dir = std::env::temp_dir().join(format!("umbc_test_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("a.umbc");
        s.save(&path).unwrap();
        let mut t = FrameStore::default();
        t.load(&path, w, h).unwrap();
        assert_eq!(t.count(), 3);
        assert_eq!(t.frames_present(), 1);
        let wts = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0];
        assert_eq!(t.compose(2, &wts), s.compose(2, &wts));
        // 大きさが違えば読まない
        assert!(FrameStore::default().load(&path, w + 1, h).is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn fill_missing_copies_nearest() {
        let (w, h) = (2, 2);
        let mut s = FrameStore::default();
        s.reset(w, h, 5);
        s.set_base(1, &img(w, h, |_, _| [1, 1, 1, 255]));
        s.set_base(3, &img(w, h, |_, _| [3, 3, 3, 255]));
        assert_eq!(s.fill_missing(), 3);
        assert_eq!(s.frames_present(), 5);
        let z = [0.0; SLOTS];
        assert_eq!(s.compose(0, &z)[0], 1);
        assert_eq!(s.compose(2, &z)[0], 1);
        assert_eq!(s.compose(4, &z)[0], 3);
    }

    #[test]
    fn region_variant_matches_full_variant() {
        let (w, h) = (16, 12);
        let base = img(w, h, |x, y| [(x * 9) as u8, (y * 11) as u8, 50, 255]);
        let shape = img(w, h, |x, y| if (6..9).contains(&x) && (5..7).contains(&y) { [200, 10, 90, 255] } else { [(x * 9) as u8, (y * 11) as u8, 50, 255] });
        let (rx, ry, rw, rh) = (4, 3, 8, 6);
        let crop = |src: &[u8]| -> Vec<u8> {
            (ry..ry + rh).flat_map(|y| src[(y * w + rx) * 4..(y * w + rx + rw) * 4].to_vec()).collect()
        };
        let mut s = FrameStore::default();
        s.reset(w, h, 1);
        s.set_base(0, &base);
        assert!(s.add_variant_region(0, 0, rx, ry, rw, rh, &crop(&base), &crop(&shape)));
        assert_eq!(s.compose(0, &[1.0]), shape);
        assert_eq!(s.compose(0, &[0.0]), base);
        assert_eq!(s.region_diff(0, rx, ry, rw, rh, &crop(&base)), 0.0);
        assert!(s.region_diff(0, rx, ry, rw, rh, &vec![0u8; rw * rh * 4]) > 10.0);
        assert!(!s.add_variant_region(0, 0, 10, 3, rw, rh, &crop(&base), &crop(&shape)));
    }

    #[test]
    fn blend_ends_are_exact() {
        let (a, b) = (vec![0u8, 10, 255, 7], vec![255u8, 20, 0, 7]);
        assert_eq!(blend_bytes(&a, &b, 0.0), a);
        assert_eq!(blend_bytes(&a, &b, 1.0), b);
        assert_eq!(blend_bytes(&a, &b, 0.5)[1], 15);
    }

    #[test]
    fn rle_round_trip() {
        let mut px = Vec::new();
        for i in 0..5000u32 {
            let v = if (1000..1003).contains(&i) || i > 4000 { [0, 0, 0, 0] } else { [(i % 7) as u8, 1, 2, 255] };
            px.extend_from_slice(&v);
        }
        // 長い続き (0x7fff を超える) も
        px.extend(std::iter::repeat([9u8, 9, 9, 9]).take(40000).flatten());
        let enc = rle_encode(&px);
        assert!(enc.len() < px.len());
        assert_eq!(rle_decode(&enc, px.len()).unwrap(), px);
        assert!(rle_decode(&enc[..enc.len() - 3], px.len()).is_none());
    }

    #[test]
    fn identical_variant_is_not_stored() {
        let (w, h) = (4, 4);
        let base = img(w, h, |_, _| [10, 20, 30, 255]);
        let mut s = FrameStore::default();
        s.reset(w, h, 1);
        s.set_base(0, &base);
        assert!(!s.add_variant(0, 2, &base));
        assert_eq!(s.memory_bytes(), rle_encode(&base).len());
    }
}

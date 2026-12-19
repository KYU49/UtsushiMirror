//! 「重ねる方式」(時間割の body_cache) の絵の置き場所と合成。UtsushiMirrorMin 用。
//!
//! ループするモーションの 1 周分のコマについて、次を覚えておく:
//!   - 元の絵 (口を閉じ、目を開けた絵。RGBA8)
//!   - 形ごとの差分 (口の あ・い・う・え・お、目を閉じた形、目を半分閉じた形): 元の絵と違う画素を囲む四角と、その中の RGB の差
//! 合成では、元の絵に「差分 × 重み」を足す。重み 1 のときは、その形を描いた絵と同じになる。

use godot::prelude::*;

/// 形の数: 0..5 = aa, ih, ou, ee, oh / 5 = blink / 6 = blink を半分
pub const SLOTS: usize = 7;
/// これより小さい差 (0〜255 の段) は、違いとして数えない
const DIFF_THRESHOLD: i16 = 2;
/// 囲む四角を広げる画素数
const MARGIN: usize = 2;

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
    base: Vec<u8>,
    variants: Vec<Option<Variant>>,
}

#[derive(Debug, Default)]
pub struct FrameStore {
    width: usize,
    height: usize,
    frames: Vec<Option<Frame>>,
}

impl FrameStore {
    pub fn reset(&mut self, width: usize, height: usize, count: usize) {
        self.width = width;
        self.height = height;
        self.frames = vec![None; count];
    }

    fn frame_len(&self) -> usize {
        self.width * self.height * 4
    }

    pub fn set_base(&mut self, idx: usize, rgba: &[u8]) -> bool {
        if idx >= self.frames.len() || rgba.len() != self.frame_len() {
            return false;
        }
        self.frames[idx] = Some(Frame { base: rgba.to_vec(), variants: vec![None; SLOTS] });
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
        let Some(Some(frame)) = self.frames.get_mut(idx) else {
            return false;
        };
        let base = &frame.base;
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
    pub fn compose(&self, idx: usize, weights: &[f32]) -> Vec<u8> {
        let Some(Some(frame)) = self.frames.get(idx) else {
            return Vec::new();
        };
        let mut out = frame.base.clone();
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
    fn identical_variant_is_not_stored() {
        let (w, h) = (4, 4);
        let base = img(w, h, |_, _| [10, 20, 30, 255]);
        let mut s = FrameStore::default();
        s.reset(w, h, 1);
        s.set_base(0, &base);
        assert!(!s.add_variant(0, 2, &base));
        assert_eq!(s.memory_bytes(), base.len());
    }
}

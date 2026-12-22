//! Lazy PNG & SVG icon decoder -> cached 24x24 premultiplied tiny_skia::Pixmap.

use std::collections::HashMap;
use std::fs;
use std::path::Path;
use tiny_skia::{Pixmap, Transform};

pub struct IconCache {
    entries: HashMap<String, Option<Pixmap>>,
}

impl IconCache {
    pub fn new() -> Self {
        Self {
            entries: HashMap::new(),
        }
    }

    pub fn get(&mut self, path: &str, size: u32) -> Option<&Pixmap> {
        if path.is_empty() {
            return None;
        }
        let key = format!("{}@{}", path, size);
        if !self.entries.contains_key(&key) {
            let decoded = load_icon(path, size);
            self.entries.insert(key.clone(), decoded);
        }
        self.entries.get(&key).and_then(|o| o.as_ref())
    }
}

fn load_icon(path: &str, size: u32) -> Option<Pixmap> {
    let p = Path::new(path);
    let ext = p
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_lowercase();
    if ext == "svg" {
        return load_svg(p, size);
    }
    if ext == "png" {
        return load_png(p, size);
    }
    None
}

fn load_svg(path: &Path, size: u32) -> Option<Pixmap> {
    let data = fs::read(path).ok()?;
    let opt = resvg::usvg::Options::default();
    let tree = resvg::usvg::Tree::from_data(&data, &opt).ok()?;
    let sz = tree.size();
    if sz.width() <= 0.0 || sz.height() <= 0.0 {
        return None;
    }
    let scale = (size as f32 / sz.width()).min(size as f32 / sz.height());
    let mut pixmap = Pixmap::new(size, size)?;
    let tx = (size as f32 - sz.width() * scale) * 0.5;
    let ty = (size as f32 - sz.height() * scale) * 0.5;
    let tr = Transform::from_translate(tx, ty).pre_scale(scale, scale);
    resvg::render(&tree, tr, &mut pixmap.as_mut());
    Some(pixmap)
}

fn load_png(path: &Path, target: u32) -> Option<Pixmap> {
    let file = fs::File::open(path).ok()?;
    let mut decoder = png::Decoder::new(file);
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = decoder.read_info().ok()?;
    let mut buf = vec![0; reader.output_buffer_size()];
    let info = reader.next_frame(&mut buf).ok()?;
    let w = info.width as usize;
    let h = info.height as usize;
    if w == 0 || h == 0 {
        return None;
    }

    // Premultiplied RGBA
    let px: fn(&[u8]) -> [u8; 4] = match info.color_type {
        png::ColorType::Rgba => |p| [p[0], p[1], p[2], p[3]],
        png::ColorType::Rgb => |p| [p[0], p[1], p[2], 255],
        png::ColorType::GrayscaleAlpha => |p| [p[0], p[0], p[0], p[1]],
        png::ColorType::Grayscale => |p| [p[0], p[0], p[0], 255],
        png::ColorType::Indexed => return None,
    };
    let src: Vec<[f32; 4]> = buf[..info.buffer_size()]
        .chunks_exact(info.color_type.samples())
        .map(|p| {
            let [r, g, b, a] = px(p).map(f32::from);
            [r * a / 255.0, g * a / 255.0, b * a / 255.0, a]
        })
        .collect();
    resample(&src, w, h, target)
}

/// The source pixels that make up target pixel `i`, with weights that add up to 1.
/// Shrinking averages everything that falls into the pixel, so thin lines of a
/// large icon don't break up. Enlarging interpolates between two neighbours.
fn contributions(i: usize, from: usize, to: usize) -> Vec<(usize, f32)> {
    let ratio = from as f32 / to as f32;
    if ratio > 1.0 {
        let (a, b) = (i as f32 * ratio, (i + 1) as f32 * ratio);
        return (a as usize..(b.ceil() as usize).min(from))
            .map(|k| (k, (b.min(k as f32 + 1.0) - a.max(k as f32)).max(0.0) / ratio))
            .collect();
    }
    let c = ((i as f32 + 0.5) * ratio - 0.5).clamp(0.0, (from - 1) as f32);
    let k = c as usize;
    vec![(k, 1.0 - c.fract()), ((k + 1).min(from - 1), c.fract())]
}

fn resample(src: &[[f32; 4]], w: usize, h: usize, target: u32) -> Option<Pixmap> {
    let mut pix = Pixmap::new(target, target)?;
    let size = target as usize;
    let cols: Vec<_> = (0..size).map(|x| contributions(x, w, size)).collect();
    let data = pix.data_mut();
    for y in 0..size {
        let rows = contributions(y, h, size);
        for (x, cols) in cols.iter().enumerate() {
            let mut sum = [0.0f32; 4];
            for &(sy, wy) in &rows {
                for &(sx, wx) in cols {
                    for (s, v) in sum.iter_mut().zip(src[sy * w + sx]) {
                        *s += v * wx * wy;
                    }
                }
            }
            let at = (y * size + x) * 4;
            let a = sum[3].round().clamp(0.0, 255.0);
            for (d, v) in data[at..at + 4].iter_mut().zip(sum) {
                *d = v.round().clamp(0.0, a) as u8; // premultiplied: never above alpha
            }
        }
    }
    Some(pix)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resampling_keeps_the_average() {
        for (from, to) in [(1, 24), (7, 24), (24, 24), (25, 24), (256, 29), (1024, 24)] {
            for i in 0..to {
                let c = contributions(i, from, to);
                assert!(c.iter().all(|&(k, _)| k < from));
                assert!((c.iter().map(|&(_, w)| w).sum::<f32>() - 1.0).abs() < 1e-2, "{from}->{to} at {i}");
            }
        }
        // One-pixel stripes become even grey instead of a random pattern.
        let src: Vec<_> = (0..64 * 64).map(|i| [if i % 2 == 0 { 255.0 } else { 0.0 }, 0.0, 0.0, 255.0]).collect();
        let p = resample(&src, 64, 64, 8).unwrap();
        assert!(p.pixels().iter().all(|p| (127..=128).contains(&p.red()) && p.alpha() == 255));
    }
}

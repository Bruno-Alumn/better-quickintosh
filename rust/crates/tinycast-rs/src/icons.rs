//! Lazy PNG & SVG icon decoder -> cached 24x24 premultiplied tiny_skia::Pixmap.

use std::collections::HashMap;
use std::fs;
use std::path::Path;
use tiny_skia::{Pixmap, Transform};

/// Pictures kept in memory: 2 to 20 KB each.
const MAX_ICONS: usize = 512;

pub struct IconCache {
    entries: HashMap<String, Option<Pixmap>>,
}

impl IconCache {
    pub fn new() -> Self {
        Self {
            entries: HashMap::new(),
        }
    }

    /// Read every picture again when it is needed.
    pub fn clear(&mut self) {
        self.entries.clear();
    }

    pub fn get(&mut self, path: &str, size: u32) -> Option<&Pixmap> {
        if path.is_empty() {
            return None;
        }
        let key = format!("{}@{}", path, size);
        if !self.entries.contains_key(&key) {
            if self.entries.len() >= MAX_ICONS {
                self.entries.clear();
            }
            let decoded = load_icon(path, size);
            self.entries.insert(key.clone(), decoded);
        }
        self.entries.get(&key).and_then(|o| o.as_ref())
    }
}

fn load_icon(path: &str, size: u32) -> Option<Pixmap> {
    // By content: the name of an icon next to an application often has no or the wrong ending.
    let data = fs::read(Path::new(path)).ok()?;
    if data.starts_with(b"\x89PNG") { load_png(&data, size) } else { load_svg(&data, size) }
}

fn load_svg(data: &[u8], size: u32) -> Option<Pixmap> {
    let opt = resvg::usvg::Options::default();
    let tree = resvg::usvg::Tree::from_data(data, &opt).ok()?;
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

fn load_png(data: &[u8], target: u32) -> Option<Pixmap> {
    let mut decoder = png::Decoder::new(data);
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
    fn icons_are_told_by_their_content() {
        let d = std::env::temp_dir().join(format!("tinycast-icons-{}", std::process::id()));
        fs::create_dir_all(&d).unwrap();
        let svg = r#"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8" fill="red"/></svg>"#;
        fs::write(d.join(".DirIcon"), Pixmap::new(4, 4).unwrap().encode_png().unwrap()).unwrap();
        fs::write(d.join("wrong.png"), svg).unwrap();
        fs::write(d.join("bad.svg"), "no picture").unwrap();
        let path = |n: &str| d.join(n).to_string_lossy().into_owned();
        let mut c = IconCache::new();
        assert!(c.get(&path(".DirIcon"), 24).is_some());
        assert_eq!(c.get(&path("wrong.png"), 24).unwrap().pixel(12, 12).unwrap().red(), 255);
        assert!(c.get(&path("bad.svg"), 24).is_none() && c.get(&path("none"), 24).is_none());
        // An update of the application brings another picture.
        fs::write(d.join("bad.svg"), svg).unwrap();
        c.clear();
        assert!(c.get(&path("bad.svg"), 24).is_some());
        let _ = fs::remove_dir_all(&d);
    }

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

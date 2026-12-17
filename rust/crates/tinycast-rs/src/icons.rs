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

    // Convert to RGBA8
    let mut rgba = vec![0u8; w * h * 4];
    match info.color_type {
        png::ColorType::Rgba => {
            rgba.copy_from_slice(&buf[..w * h * 4]);
        }
        png::ColorType::Rgb => {
            for (dst, src) in rgba.chunks_exact_mut(4).zip(buf[..w * h * 3].chunks_exact(3)) {
                dst[0] = src[0];
                dst[1] = src[1];
                dst[2] = src[2];
                dst[3] = 255;
            }
        }
        png::ColorType::GrayscaleAlpha => {
            for (dst, src) in rgba.chunks_exact_mut(4).zip(buf[..w * h * 2].chunks_exact(2)) {
                dst[0] = src[0];
                dst[1] = src[0];
                dst[2] = src[0];
                dst[3] = src[1];
            }
        }
        png::ColorType::Grayscale => {
            for (dst, &g) in rgba.chunks_exact_mut(4).zip(buf[..w * h].iter()) {
                dst[0] = g;
                dst[1] = g;
                dst[2] = g;
                dst[3] = 255;
            }
        }
        _ => return None,
    }

    // Bilinear downscale into premultiplied tiny_skia::Pixmap (sharp high-DPI icons)
    let mut pix = Pixmap::new(target, target)?;
    let dst_data = pix.data_mut();
    let tw = target as usize;
    let th = target as usize;
    for y in 0..th {
        let sy = ((y as f32 + 0.5) * h as f32 / th as f32 - 0.5).clamp(0.0, (h - 1) as f32);
        let y0 = sy.floor() as usize;
        let y1 = (y0 + 1).min(h - 1);
        let fy = sy - y0 as f32;
        for x in 0..tw {
            let sx = ((x as f32 + 0.5) * w as f32 / tw as f32 - 0.5).clamp(0.0, (w - 1) as f32);
            let x0 = sx.floor() as usize;
            let x1 = (x0 + 1).min(w - 1);
            let fx = sx - x0 as f32;

            let sample = |ix: usize, iy: usize| -> [f32; 4] {
                let idx = (iy * w + ix) * 4;
                let a = rgba[idx + 3] as f32 / 255.0;
                [
                    rgba[idx] as f32 * a,
                    rgba[idx + 1] as f32 * a,
                    rgba[idx + 2] as f32 * a,
                    rgba[idx + 3] as f32,
                ]
            };
            let p00 = sample(x0, y0);
            let p10 = sample(x1, y0);
            let p01 = sample(x0, y1);
            let p11 = sample(x1, y1);
            let mut out = [0u8; 4];
            for c in 0..4 {
                let top = p00[c] * (1.0 - fx) + p10[c] * fx;
                let bot = p01[c] * (1.0 - fx) + p11[c] * fx;
                out[c] = (top * (1.0 - fy) + bot * fy).clamp(0.0, 255.0) as u8;
            }
            let di = (y * tw + x) * 4;
            dst_data[di..di + 4].copy_from_slice(&out);
        }
    }
    Some(pix)
}

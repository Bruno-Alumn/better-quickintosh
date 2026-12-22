//! Pixel-perfect Tinycast Liquid-Glass CPU renderer (tiny-skia SIMD + fontdue SF Pro).
//!
//! Renders the entire 760x492 command palette in ~1.2 ms with zero GPU/Qt/Mesa memory bloat.

// Drawing primitives take a canvas, a scale, a rectangle and a colour.
#![allow(clippy::too_many_arguments)]

use crate::engine::{CalcResult, RowItem};
use crate::icons::IconCache;
use memmap2::Mmap;
use std::collections::HashMap;
use std::fs::File;
use std::path::PathBuf;
use tiny_skia::{
    Color, FillRule, GradientStop, LinearGradient, Paint, PathBuilder, Pixmap, PixmapPaint, Point,
    Rect, SpreadMode, Stroke, Transform,
};
use ttf_parser::{Face, OutlineBuilder};

pub const CARD_W: u32 = 760;
pub const CARD_H: u32 = 492;

#[derive(Debug, Clone, Copy)]
pub struct HitRect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl HitRect {
    pub fn contains(&self, px: f32, py: f32) -> bool {
        px >= self.x && px <= self.x + self.w && py >= self.y && py <= self.y + self.h
    }
}

#[derive(Debug, Clone)]
pub enum ClickTarget {
    Row(usize),
    CalcCopy,
    QuickAiToggle,
    ModeBadgeReset,
    BottomModeMenu,
    BottomPrimaryAction,
    BottomActionsToggle,
    ActionMenuItem(usize),
    AiChip(usize),
    AiCopyAnswer,
}

#[derive(Debug, Clone)]
pub struct HitZone {
    pub rect: HitRect,
    pub target: ClickTarget,
}

pub const AI_CHIPS: &[(&str, &str)] = &[
    ("Summarize Clipboard", "Summarize this concisely in bullet points:"),
    ("Fix Grammar", "Fix grammar and make this read naturally (return only improved text):"),
    ("Translate -> ES", "Translate this into natural Spanish (return only the translation):"),
    ("Translate -> EN", "Translate this into natural English (return only the translation):"),
    ("Explain Code", "Briefly explain what this code does:"),
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ThemePalette {
    pub light: bool,
    pub reduce_motion: bool,
    pub accent: [u8; 3],
}

impl ThemePalette {
    pub const DARK_BLUE: [u8; 3] = [10, 132, 255]; // #0A84FF
    pub const LIGHT_BLUE: [u8; 3] = [0, 122, 255]; // #007AFF

    pub fn dark_default() -> Self {
        Self {
            light: false,
            reduce_motion: false,
            accent: Self::DARK_BLUE,
        }
    }

    pub fn from_json(raw: &str) -> Self {
        let Ok(v) = serde_json::from_str::<serde_json::Value>(raw) else {
            return Self::dark_default();
        };
        let app = v.get("appearance");
        let light = app
            .and_then(|a| a.get("mode"))
            .and_then(|m| m.as_str())
            .map(|s| s.eq_ignore_ascii_case("light"))
            .unwrap_or(false);
        let reduce_motion = app
            .and_then(|a| a.get("reduceMotion"))
            .and_then(|b| b.as_bool())
            .unwrap_or(false);
        let fallback = if light { Self::LIGHT_BLUE } else { Self::DARK_BLUE };
        let accent = app
            .and_then(|a| a.get("highlightColor"))
            .and_then(|s| s.as_str())
            .and_then(parse_hex_rgb)
            .unwrap_or(fallback);
        Self {
            light,
            reduce_motion,
            accent,
        }
    }

    pub fn load() -> Self {
        let path = crate::engine::home_dir().join(".config/quickintosh/shell-config.json");
        std::fs::read_to_string(path)
            .ok()
            .map(|s| Self::from_json(&s))
            .unwrap_or_else(Self::dark_default)
    }

    fn rgba(r: u8, g: u8, b: u8, a: f32) -> Color {
        Color::from_rgba(r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, a.clamp(0.0, 1.0))
            .unwrap()
    }

    pub fn accent_color(&self, alpha: f32) -> Color {
        Self::rgba(self.accent[0], self.accent[1], self.accent[2], alpha)
    }

    pub fn accent_text(&self) -> [u8; 4] {
        if self.light {
            [self.accent[0], self.accent[1], self.accent[2], 255]
        } else {
            // Slight lift on dark frosted glass so accent labels stay razor-sharp
            let lift = |c: u8| -> u8 { (c as f32 + (255.0 - c as f32) * 0.20).round() as u8 };
            [lift(self.accent[0]), lift(self.accent[1]), lift(self.accent[2]), 255]
        }
    }

    pub fn badge_text(&self) -> [u8; 4] {
        if self.light {
            [self.accent[0], self.accent[1], self.accent[2], 255]
        } else {
            let lift = |c: u8| -> u8 { (c as f32 + (255.0 - c as f32) * 0.42).round() as u8 };
            [lift(self.accent[0]), lift(self.accent[1]), lift(self.accent[2]), 255]
        }
    }

    pub fn card_bg(&self) -> Color {
        if self.light {
            Self::rgba(246, 247, 250, 0.76)
        } else {
            Self::rgba(20, 22, 26, 0.58)
        }
    }

    pub fn card_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.14)
        } else {
            Self::rgba(255, 255, 255, 0.20)
        }
    }

    pub fn top_spec_peak(&self) -> f32 {
        if self.light { 0.88 } else { 0.30 }
    }

    pub fn divider(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.09)
        } else {
            Self::rgba(255, 255, 255, 0.10)
        }
    }

    pub fn text_primary(&self) -> [u8; 4] {
        if self.light { [18, 20, 24, 230] } else { [245, 247, 250, 255] }
    }

    pub fn text_secondary(&self) -> [u8; 4] {
        if self.light { [40, 44, 52, 158] } else { [255, 255, 255, 118] }
    }

    pub fn text_muted(&self) -> [u8; 4] {
        if self.light { [40, 44, 52, 122] } else { [255, 255, 255, 96] }
    }

    pub fn icon_muted(&self) -> Color {
        if self.light {
            Self::rgba(40, 44, 52, 0.58)
        } else {
            Self::rgba(255, 255, 255, 0.58)
        }
    }

    pub fn keycap_bg(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.055)
        } else {
            Self::rgba(255, 255, 255, 0.10)
        }
    }

    pub fn keycap_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.12)
        } else {
            Self::rgba(255, 255, 255, 0.17)
        }
    }

    pub fn keycap_fg(&self) -> Color {
        if self.light {
            Self::rgba(28, 32, 38, 0.76)
        } else {
            Self::rgba(255, 255, 255, 0.78)
        }
    }

    pub fn row_selected_bg(&self) -> Color {
        if self.light {
            self.accent_color(0.14)
        } else {
            Self::rgba(255, 255, 255, 0.13)
        }
    }

    pub fn row_selected_rim(&self) -> Color {
        if self.light {
            self.accent_color(0.50)
        } else {
            Self::rgba(255, 255, 255, 0.18)
        }
    }

    pub fn row_hover_bg(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.05)
        } else {
            Self::rgba(255, 255, 255, 0.06)
        }
    }

    pub fn calc_bg(&self, focused: bool) -> Color {
        if self.light {
            if focused { self.accent_color(0.09) } else { Self::rgba(255, 255, 255, 0.45) }
        } else if focused {
            Self::rgba(255, 255, 255, 0.11)
        } else {
            Self::rgba(255, 255, 255, 0.06)
        }
    }

    pub fn calc_border(&self, focused: bool) -> Color {
        if focused {
            self.accent_color(0.65)
        } else if self.light {
            Self::rgba(0, 0, 0, 0.12)
        } else {
            self.accent_color(0.32)
        }
    }

    pub fn surface_inset_bg(&self) -> Color {
        if self.light {
            Self::rgba(255, 255, 255, 0.56)
        } else {
            Self::rgba(12, 14, 18, 0.36)
        }
    }

    pub fn surface_inset_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.10)
        } else {
            Self::rgba(255, 255, 255, 0.12)
        }
    }

    pub fn footer_pill_bg(&self) -> Color {
        if self.light {
            Self::rgba(255, 255, 255, 0.68)
        } else {
            Self::rgba(255, 255, 255, 0.11)
        }
    }

    pub fn footer_pill_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.12)
        } else {
            Self::rgba(255, 255, 255, 0.20)
        }
    }

    pub fn popup_bg(&self) -> Color {
        if self.light {
            Self::rgba(248, 249, 252, 0.94)
        } else {
            Self::rgba(26, 28, 34, 0.92)
        }
    }

    pub fn popup_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.14)
        } else {
            Self::rgba(255, 255, 255, 0.20)
        }
    }

    pub fn toast_bg(&self) -> Color {
        if self.light {
            Self::rgba(252, 253, 255, 0.94)
        } else {
            Self::rgba(24, 27, 32, 0.92)
        }
    }

    pub fn glyph_bg(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.05)
        } else {
            Self::rgba(255, 255, 255, 0.09)
        }
    }

    pub fn glyph_border(&self) -> Color {
        if self.light {
            Self::rgba(0, 0, 0, 0.11)
        } else {
            Self::rgba(255, 255, 255, 0.15)
        }
    }

    pub fn glyph_fg(&self) -> Color {
        if self.light {
            Self::rgba(32, 36, 44, 0.86)
        } else {
            Self::rgba(235, 238, 245, 0.90)
        }
    }

    pub fn destructive_red(&self) -> Color {
        if self.light {
            Self::rgba(255, 59, 48, 0.95)
        } else {
            Self::rgba(255, 69, 58, 0.95)
        }
    }
}

fn parse_hex_rgb(s: &str) -> Option<[u8; 3]> {
    let hex = s.trim().trim_start_matches('#');
    // is_ascii: slicing "é…" at a byte offset would panic.
    if hex.len() != 6 || !hex.is_ascii() {
        return None;
    }
    let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
    let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
    let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
    Some([r, g, b])
}

pub struct UiState {
    pub theme: ThemePalette,
    pub mode: String,
    pub query: String,
    pub calc: Option<CalcResult>,
    pub calc_focused: bool,
    pub rows: Vec<RowItem>,
    pub selected: usize,
    pub hovered_row: Option<usize>,
    pub scroll_y: f32,
    pub actions_open: bool,
    pub mode_menu_open: bool,
    pub menu_selected: usize,
    pub shell_output: String,
    pub qr_title: String,
    pub qr_payload: String,
    pub ai_provider: String,
    pub ai_answer: String,
    pub ai_loading: bool,
    pub notes_text: String,
    /// Scroll position of the text views (notes, AI answer, shell output).
    pub text_scroll: f32,
    /// Set by the renderer: how far the text on screen can scroll.
    pub text_max_scroll: f32,
    /// Stick to the end of the text, where notes are typed.
    pub text_follow: bool,
    pub toast: String,
    pub hit_zones: Vec<HitZone>,
}

impl UiState {
    pub fn new() -> Self {
        Self {
            theme: ThemePalette::load(),
            mode: "root".into(),
            query: String::new(),
            calc: None,
            calc_focused: false,
            rows: Vec::new(),
            selected: 0,
            hovered_row: None,
            scroll_y: 0.0,
            actions_open: false,
            mode_menu_open: false,
            menu_selected: 0,
            shell_output: String::new(),
            qr_title: String::new(),
            qr_payload: String::new(),
            ai_provider: String::new(),
            ai_answer: String::new(),
            ai_loading: false,
            notes_text: String::new(),
            text_scroll: 0.0,
            text_max_scroll: 0.0,
            text_follow: false,
            toast: String::new(),
            hit_zones: Vec::new(),
        }
    }

    /// Height of the visible part of the list (see draw_list_view).
    pub fn list_view_height(&self) -> f32 {
        if self.mode == "root" && self.calc.is_some() { 274.0 } else { 364.0 }
    }

    pub fn mode_menu_items(&self) -> Vec<(&'static str, &'static str)> {
        vec![
            ("Launcher", "mode:root"),
            ("Open Windows", "mode:windows"),
            ("Force Quit", "mode:kill"),
            ("Clipboard History", "mode:clipboard"),
            ("Snippets", "mode:snippets"),
            ("Quick Notes", "mode:notes"),
            ("Search Files", "mode:files"),
            ("Quick AI", "mode:ai"),
        ]
    }

    pub fn action_menu_items(&self) -> Vec<(&'static str, &'static str)> {
        if let Some(row) = self.rows.get(self.selected) {
            if row.id.starts_with("win:") {
                return vec![
                    ("Focus Window", "open"),
                    ("Close Window", "close_win"),
                ];
            }
            if row.id.starts_with("kill:") {
                return vec![
                    ("Quit Process (SIGTERM)", "open"),
                    ("Force Kill (SIGKILL -9)", "sigkill"),
                ];
            }
            if row.id.starts_with("app:") {
                return vec![
                    ("Open Application", "open"),
                    ("Launch on NVIDIA MX250", "mx250"),
                    ("Pin / Unpin Favorite", "favorite"),
                    ("Refresh App Index", "refresh"),
                ];
            }
            if row.id.starts_with("file:") {
                return vec![
                    ("Open File / Folder", "open"),
                    ("Copy File Path", "copy_path"),
                    ("Send via TailClip", "tailclip"),
                ];
            }
        }
        vec![
            ("Execute Selected", "open"),
            ("Open Windows", "mode:windows"),
            ("Force Quit", "mode:kill"),
            ("Clipboard History", "mode:clipboard"),
            ("Snippets", "mode:snippets"),
            ("Quick Notes", "mode:notes"),
            ("Search Files", "mode:files"),
            ("Quick AI", "mode:ai"),
        ]
    }

    pub fn active_popup_items(&self) -> Vec<(&'static str, &'static str)> {
        if self.mode_menu_open {
            self.mode_menu_items()
        } else {
            self.action_menu_items()
        }
    }
}

struct SkiaOutline(PathBuilder);
impl OutlineBuilder for SkiaOutline {
    fn move_to(&mut self, x: f32, y: f32) {
        self.0.move_to(x, y);
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.0.line_to(x, y);
    }
    fn quad_to(&mut self, x1: f32, y1: f32, x: f32, y: f32) {
        self.0.quad_to(x1, y1, x, y);
    }
    fn curve_to(&mut self, x1: f32, y1: f32, x2: f32, y2: f32, x: f32, y: f32) {
        self.0.cubic_to(x1, y1, x2, y2, x, y);
    }
    fn close(&mut self) {
        self.0.close();
    }
}

struct CachedGlyph {
    xmin: i32,
    ymin_top: i32, // offset from baseline downward to top of bitmap (negative = above baseline)
    width: usize,
    height: usize,
    advance: f32,
    alpha: Vec<u8>,
}

pub struct FontPack {
    // Memory-mapped read-only .otf/.ttf files -> demand-paged by OS (~0.3 MB RSS instead of 240 MB!)
    fonts: [Mmap; 5],
    glyph_cache: HashMap<(u8, u16, char), CachedGlyph>,
    /// For characters the fonts above lack. Opened when the first one is drawn.
    fallbacks: Option<Vec<Mmap>>,
}

/// Fonts of common packages for other scripts and symbols.
fn load_fallbacks() -> Vec<Mmap> {
    [
        "noto/NotoSans-Regular.ttf",
        "noto-cjk/NotoSansCJK-Regular.ttc",
        "adobe-source-han-sans/SourceHanSans-Regular.ttc",
        "noto/NotoSansSymbols2-Regular.ttf",
        "noto/NotoSansSymbols-Regular.ttf",
        "noto/NotoSansMath-Regular.ttf",
        "noto/NotoSansArabic-Regular.ttf",
        "noto/NotoSansHebrew-Regular.ttf",
        "noto/NotoSansThai-Regular.ttf",
        "noto/NotoSansDevanagari-Regular.ttf",
        "TTF/DejaVuSans.ttf",
        "TTF/JetBrainsMonoNerdFont-Regular.ttf",
    ]
    .iter()
    .filter_map(|p| map_font(&PathBuf::from("/usr/share/fonts").join(p)))
    .collect()
}

fn has_glyph(font: &[u8], ch: char) -> bool {
    Face::parse(font, 0).is_ok_and(|f| f.glyph_index(ch).is_some())
}

/// Joiners, direction marks and variation selectors have no picture of their own.
fn is_zero_width(ch: char) -> bool {
    matches!(ch, '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}' | '\u{FE00}'..='\u{FE0F}' | '\u{FEFF}')
}

/// Sizes that differ visibly get their own bitmaps: 0.05 px steps.
fn size_key(px: f32) -> u16 {
    (px * 20.0).round() as u16
}

fn map_font(p: &std::path::Path) -> Option<Mmap> {
    let m = unsafe { Mmap::map(&File::open(p).ok()?) }.ok()?;
    Face::parse(&m, 0).is_ok().then_some(m)
}

/// Any text font of the system: well-known names first, then whatever exists.
fn find_any_font() -> Option<Mmap> {
    let home = crate::engine::home_dir();
    let roots = [
        PathBuf::from("/usr/share/fonts"),
        home.join(".local/share/fonts"),
        home.join(".nix-profile/share/fonts"),
    ];
    let mut found: Vec<PathBuf> = Vec::new();
    let mut dirs: Vec<(PathBuf, u8)> = roots.into_iter().map(|r| (r, 0)).collect();
    while let Some((dir, depth)) = dirs.pop() {
        for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let p = e.path();
            if p.is_dir() {
                if depth < 4 {
                    dirs.push((p, depth + 1));
                }
            } else if p.extension().is_some_and(|x| x == "ttf" || x == "otf") {
                found.push(p);
            }
        }
    }
    let rank = |p: &PathBuf| {
        let n = p.file_name().unwrap_or_default().to_string_lossy().into_owned();
        let known = ["NotoSans-Regular", "Inter", "DejaVuSans.", "LiberationSans-Regular", "Regular"];
        (known.iter().position(|k| n.starts_with(k) || (*k == "Regular" && n.contains(k))).unwrap_or(9), n)
    };
    found.sort_by_cached_key(rank);
    found.iter().find_map(|p| map_font(p))
}

/// Glyphs kept per size and weight. Enough for normal use; browsing thousands
/// of different characters must not grow the resident daemon for ever.
const MAX_CACHED_GLYPHS: usize = 4096;

impl FontPack {
    pub fn load() -> Self {
        let sf = crate::engine::home_dir().join(".local/share/fonts/SF-Pro");
        let map_first = |cands: &[PathBuf]| -> Mmap {
            for p in cands {
                if let Some(m) = map_font(p) {
                    return m;
                }
            }
            find_any_font().unwrap_or_else(|| {
                eprintln!("tinycast-rs: no usable .ttf or .otf font found, install one (e.g. noto-fonts)");
                std::process::exit(1)
            })
        };

        let regular = map_first(&[
            sf.join("SF-Pro-Text-Regular.otf"),
            sf.join("SF-Pro-Display-Regular.otf"),
        ]);
        let medium = map_first(&[
            sf.join("SF-Pro-Text-Medium.otf"),
            sf.join("SF-Pro-Text-Regular.otf"),
        ]);
        let semibold = map_first(&[
            sf.join("SF-Pro-Text-Semibold.otf"),
            sf.join("SF-Pro-Text-Bold.otf"),
        ]);
        let rounded_bold = map_first(&[
            sf.join("SF-Pro-Rounded-Bold.otf"),
            sf.join("SF-Pro-Display-Bold.otf"),
        ]);
        let mono = map_first(&[
            sf.join("SF-Mono-Regular.otf"),
            PathBuf::from("/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf"),
            sf.join("SF-Pro-Text-Regular.otf"),
        ]);

        Self {
            fonts: [regular, medium, semibold, rounded_bold, mono],
            glyph_cache: HashMap::new(),
            fallbacks: None,
        }
    }

    fn rasterize_cached(&mut self, font_id: u8, px: f32, ch: char) -> &CachedGlyph {
        let fid = (font_id as usize).min(4);
        let key = (fid as u8, size_key(px), ch);
        if !self.glyph_cache.contains_key(&key) {
            if self.glyph_cache.len() >= MAX_CACHED_GLYPHS {
                self.glyph_cache.clear();
            }
            let own = &self.fonts[fid];
            let glyph = if is_zero_width(ch) {
                CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance: 0.0, alpha: Vec::new() }
            } else if has_glyph(own, ch) {
                rasterize_glyph(own, px, ch)
            } else {
                let others = self.fallbacks.get_or_insert_with(load_fallbacks);
                rasterize_glyph(others.iter().find(|f| has_glyph(f, ch)).unwrap_or(own), px, ch)
            };
            self.glyph_cache.insert(key, glyph);
        }
        self.glyph_cache.get(&key).unwrap()
    }

    fn advance(&mut self, font_id: u8, px: f32, ch: char) -> f32 {
        self.rasterize_cached(font_id, px, ch).advance
    }

    pub fn measure_text(&mut self, font_id: u8, px: f32, text: &str) -> f32 {
        let mut w = 0.0f32;
        for ch in text.chars() {
            w += self.rasterize_cached(font_id, px, ch).advance;
        }
        w
    }

    /// Draw text starting at logical (x, baseline_y), rasterizing at native physical `px * scale`.
    pub fn draw_text(
        &mut self,
        pix: &mut Pixmap,
        scale: f32,
        font_id: u8,
        px: f32,
        x: f32,
        baseline_y: f32,
        text: &str,
        rgba: [u8; 4],
        max_w: f32,
        clip_y_min: i32,
        clip_y_max: i32,
    ) -> f32 {
        let phys_px = px * scale;
        let display_str: String = if max_w > 0.0 && self.measure_text(font_id, px, text) > max_w {
            let ell_w = self.measure_text(font_id, px, "\u{2026}");
            let mut acc = String::new();
            let mut cur = 0.0f32;
            for ch in text.chars() {
                let adv = self.rasterize_cached(font_id, px, ch).advance;
                if cur + adv + ell_w > max_w {
                    break;
                }
                cur += adv;
                acc.push(ch);
            }
            acc.push('\u{2026}');
            acc
        } else {
            text.to_string()
        };

        let pw = pix.width() as i32;
        let ph = pix.height() as i32;
        let clip_min_p = (clip_y_min as f32 * scale).floor() as i32;
        let clip_max_p = (clip_y_max as f32 * scale).ceil() as i32;
        let mut pen_x_phys = x * scale;

        for ch in display_str.chars() {
            let _ = self.rasterize_cached(font_id, phys_px, ch);
            let fid = (font_id as usize).min(4) as u8;
            let g = self.glyph_cache.get(&(fid, size_key(phys_px), ch)).unwrap();

            let gx0 = pen_x_phys.round() as i32 + g.xmin;
            let gy0 = (baseline_y * scale).round() as i32 + g.ymin_top;

            let sr = rgba[0] as f32;
            let sg = rgba[1] as f32;
            let sb = rgba[2] as f32;
            let sa_base = rgba[3] as f32 / 255.0;
            let data = pix.data_mut();

            for row in 0..g.height {
                let py = gy0 + row as i32;
                if py < clip_min_p || py >= clip_max_p || py < 0 || py >= ph {
                    continue;
                }
                let row_off = row * g.width;
                for col in 0..g.width {
                    let px_i = gx0 + col as i32;
                    if px_i < 0 || px_i >= pw {
                        continue;
                    }
                    let cov = g.alpha[row_off + col];
                    if cov == 0 {
                        continue;
                    }
                    let a = (cov as f32 / 255.0) * sa_base;
                    let inv = 1.0 - a;
                    let idx = ((py * pw + px_i) * 4) as usize;
                    data[idx] = (sr * a + data[idx] as f32 * inv).min(255.0) as u8;
                    data[idx + 1] = (sg * a + data[idx + 1] as f32 * inv).min(255.0) as u8;
                    data[idx + 2] = (sb * a + data[idx + 2] as f32 * inv).min(255.0) as u8;
                    data[idx + 3] = (a * 255.0 + data[idx + 3] as f32 * inv).min(255.0) as u8;
                }
            }
            pen_x_phys += g.advance;
        }
        pen_x_phys / scale
    }
}

fn rasterize_glyph(font_bytes: &[u8], px: f32, ch: char) -> CachedGlyph {
    let Ok(face) = Face::parse(font_bytes, 0) else {
        return CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance: px * 0.5, alpha: Vec::new() };
    };
    let scale = px / (face.units_per_em().max(1) as f32);
    let gid = face.glyph_index(ch).unwrap_or(ttf_parser::GlyphId(0));
    let advance = face
        .glyph_hor_advance(gid)
        .map(|a| a as f32 * scale)
        .unwrap_or(px * 0.5);

    let mut builder = SkiaOutline(PathBuilder::new());
    let Some(bbox) = face.outline_glyph(gid, &mut builder) else {
        return CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance, alpha: Vec::new() };
    };
    let Some(path) = builder.0.finish() else {
        return CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance, alpha: Vec::new() };
    };

    let min_x = (bbox.x_min as f32 * scale).floor() as i32 - 1;
    let max_x = (bbox.x_max as f32 * scale).ceil() as i32 + 1;
    // Font Y grows up; screen Y grows down
    let min_y_top = (-bbox.y_max as f32 * scale).floor() as i32 - 1;
    let max_y_bot = (-bbox.y_min as f32 * scale).ceil() as i32 + 1;
    let w = (max_x - min_x).max(0) as u32;
    let h = (max_y_bot - min_y_top).max(0) as u32;
    if w == 0 || h == 0 || w > 256 || h > 256 {
        return CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance, alpha: Vec::new() };
    }

    let Some(mut gp) = Pixmap::new(w, h) else {
        return CachedGlyph { xmin: 0, ymin_top: 0, width: 0, height: 0, advance, alpha: Vec::new() };
    };
    let tr = Transform::from_translate(-min_x as f32, -min_y_top as f32).pre_scale(scale, -scale);
    let mut paint = Paint::default();
    paint.set_color(Color::WHITE);
    paint.anti_alias = true;
    gp.fill_path(&path, &paint, FillRule::Winding, tr, None);

    let alpha: Vec<u8> = gp.pixels().iter().map(|p| p.alpha()).collect();
    CachedGlyph {
        xmin: min_x,
        ymin_top: min_y_top,
        width: w as usize,
        height: h as usize,
        advance,
        alpha,
    }
}

pub fn render_palette(
    state: &mut UiState,
    fonts: &mut FontPack,
    icons: &mut IconCache,
    scale: f32,
) -> Pixmap {
    state.hit_zones.clear();
    let s = scale.clamp(1.0, 3.0);
    let phys_w = (CARD_W as f32 * s).round() as u32;
    let phys_h = (CARD_H as f32 * s).round() as u32;
    let mut pix = Pixmap::new(phys_w, phys_h).unwrap();
    let wf = CARD_W as f32;
    let hf = CARD_H as f32;

    let theme = state.theme;

    // 1. Main Liquid-Glass rounded card (Hyprland blurs & refracts behind via layer rule!)
    fill_rrect(&mut pix, s, 0.5, 0.5, wf - 1.0, hf - 1.0, 22.0, theme.card_bg());
    stroke_rrect(&mut pix, s, 0.5, 0.5, wf - 1.0, hf - 1.0, 22.0, 1.0, theme.card_border());
    if theme.light {
        // Crisp white inner specular rim for macOS Light Liquid Glass
        stroke_rrect(
            &mut pix,
            s,
            1.5,
            1.5,
            wf - 3.0,
            hf - 3.0,
            21.0,
            1.0,
            Color::from_rgba(1.0, 1.0, 1.0, 0.72).unwrap(),
        );
    }
    // Tapered horizontal top specular rim (transparent -> peak -> transparent)
    let spec_peak = theme.top_spec_peak();
    if let Some(grad) = LinearGradient::new(
        Point::from_xy(22.0, 1.0),
        Point::from_xy(wf - 22.0, 1.0),
        vec![
            GradientStop::new(0.0, Color::from_rgba(1.0, 1.0, 1.0, 0.0).unwrap()),
            GradientStop::new(0.18, Color::from_rgba(1.0, 1.0, 1.0, spec_peak * 0.80).unwrap()),
            GradientStop::new(0.50, Color::from_rgba(1.0, 1.0, 1.0, spec_peak).unwrap()),
            GradientStop::new(0.82, Color::from_rgba(1.0, 1.0, 1.0, spec_peak * 0.80).unwrap()),
            GradientStop::new(1.0, Color::from_rgba(1.0, 1.0, 1.0, 0.0).unwrap()),
        ],
        SpreadMode::Pad,
        Transform::identity(),
    ) {
        let paint = Paint { shader: grad, ..Default::default() };
        if let Some(r) = Rect::from_xywh(22.0, 1.0, wf - 44.0, 1.0) {
            pix.fill_rect(r, &paint, Transform::from_scale(s, s), None);
        }
    }

    // 2. Top Search Bar (y = 0..62)
    draw_top_bar(&mut pix, s, state, fonts);
    // Hairline divider
    fill_rect(&mut pix, s, 1.0, 62.0, wf - 2.0, 1.0, theme.divider());

    // 3. Body area (y = 63..432)
    if !state.qr_payload.is_empty() {
        draw_qr_view(&mut pix, s, state, fonts);
    } else if !state.shell_output.is_empty() {
        draw_shell_output(&mut pix, s, state, fonts);
    } else if state.mode == "ai" {
        draw_ai_view(&mut pix, s, state, fonts);
    } else if state.mode == "notes" {
        draw_notes_view(&mut pix, s, state, fonts);
    } else {
        draw_list_view(&mut pix, s, state, fonts, icons);
    }

    // 4. Floating Liquid-Glass Footer Pills (y = 434..492)
    draw_footer(&mut pix, s, state, fonts);

    // 5. Floating Actions Popup (Cmd+K) or Mode Switcher Popup (=)
    if state.actions_open || state.mode_menu_open {
        draw_actions_popup(&mut pix, s, state, fonts);
    }

    // 6. Floating Toast Pill
    if !state.toast.is_empty() {
        let tw = (fonts.measure_text(1, 12.0, &state.toast) + 28.0).min(380.0);
        let tx = (wf - tw) * 0.5;
        let ty = hf - 92.0; // clear of the footer buttons
        fill_rrect(&mut pix, s, tx, ty, tw, 28.0, 14.0, theme.toast_bg());
        stroke_rrect(&mut pix, s, tx, ty, tw, 28.0, 14.0, 1.0, theme.accent_color(0.55));
        fonts.draw_text(&mut pix, s, 1, 12.0, tx + 14.0, ty + 18.0, &state.toast, theme.text_primary(), tw - 28.0, 0, CARD_H as i32);
    }

    // Clip corners cleanly to rounded 22px * scale silhouette
    apply_card_corner_mask(&mut pix, 22.0 * s);
    pix
}

fn draw_top_bar(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let mut x = 22.0f32;
    if state.mode == "ai" {
        draw_sparkle_icon(pix, s, x + 9.0, 31.0, 8.5, theme.accent_color(1.0));
    } else if state.mode == "notes" {
        draw_lines_icon(pix, s, x + 2.0, 24.0, theme.icon_muted());
    } else {
        draw_search_icon(pix, s, x + 8.0, 29.0, theme.icon_muted());
    }
    x += 28.0;

    if state.mode != "root" {
        let label = match state.mode.as_str() {
            "ai" => "Quick AI",
            "windows" => "Windows",
            "kill" => "Force Quit",
            "clipboard" => "Clipboard",
            "snippets" => "Snippets",
            "files" => "Files",
            "notes" => "Notes",
            other => other,
        };
        let bw = fonts.measure_text(2, 12.0, label) + 16.0;
        let by = 19.0;
        let badge_fill_a = if theme.light { 0.14 } else { 0.20 };
        fill_rrect(pix, s, x, by, bw, 24.0, 7.0, theme.accent_color(badge_fill_a));
        stroke_rrect(pix, s, x, by, bw, 24.0, 7.0, 1.0, theme.accent_color(0.45));
        fonts.draw_text(pix, s, 2, 12.0, x + 8.0, by + 16.0, label, theme.badge_text(), bw, 0, 62);
        state.hit_zones.push(HitZone {
            rect: HitRect { x, y: by, w: bw, h: 24.0 },
            target: ClickTarget::ModeBadgeReset,
        });
        x += bw + 10.0;
    }

    let mut right_limit = CARD_W as f32 - 24.0;
    if state.mode != "notes" {
        let lbl = if state.mode == "ai" { "Launcher" } else { "Quick AI" };
        let lw = fonts.measure_text(1, 13.0, lbl);
        let pill_w = lw + 6.0 + 24.0;
        let px = CARD_W as f32 - 18.0 - pill_w;
        let toggle_lbl_col = if theme.light { [40, 44, 52, 165] } else { [255, 255, 255, 150] };
        fonts.draw_text(pix, s, 1, 13.0, px, 35.5, lbl, toggle_lbl_col, lw + 4.0, 0, 62);
        let kx = px + lw + 6.0;
        fill_rrect(pix, s, kx, 20.0, 24.0, 22.0, 6.0, theme.keycap_bg());
        stroke_rrect(pix, s, kx, 20.0, 24.0, 22.0, 6.0, 1.0, theme.keycap_border());
        draw_tab_icon(pix, s, kx + 5.0, 31.0, theme.keycap_fg());
        state.hit_zones.push(HitZone {
            rect: HitRect { x: px - 4.0, y: 16.0, w: pill_w + 8.0, h: 30.0 },
            target: ClickTarget::QuickAiToggle,
        });
        right_limit = px - 14.0;
    }

    let max_input_w = (right_limit - x).max(80.0);
    if state.mode == "notes" {
        fonts.draw_text(pix, s, 0, 17.0, x, 37.0, "Floating Markdown Notes (auto-saved · Esc to exit)", theme.text_secondary(), max_input_w, 0, 62);
    } else if state.query.is_empty() {
        let ph = match state.mode.as_str() {
            "ai" => "Ask Quick AI anything\u{2026} (Enter to send)",
            "windows" => "Switch or close open windows\u{2026}",
            "kill" => "Filter processes (Enter: Quit · Shift+Enter: Kill)\u{2026}",
            "clipboard" => "Search TailClip clipboard history\u{2026}",
            "snippets" => "Search snippets\u{2026}",
            "files" => "Search files in ~\u{2026}",
            _ => "Search for apps and commands\u{2026}",
        };
        // Rounded 2px Apple Blue search caret
        fill_rrect(pix, s, x, 20.0, 2.0, 22.0, 1.0, theme.accent_color(0.95));
        fonts.draw_text(pix, s, 0, 18.0, x + 4.5, 37.5, ph, theme.text_muted(), max_input_w, 0, 62);
    } else {
        // A long query scrolls so that the end, where the user types, stays visible.
        let shown = tail_that_fits(&state.query, max_input_w - 5.0, |c| fonts.advance(0, 18.0, c)).to_string();
        let end_x = fonts.draw_text(pix, s, 0, 18.0, x, 37.5, &shown, theme.text_primary(), max_input_w - 5.0, 0, 62);
        fill_rrect(pix, s, end_x + 1.5, 20.0, 2.0, 22.0, 1.0, theme.accent_color(0.95));
    }
}

fn draw_list_view(
    pix: &mut Pixmap,
    s: f32,
    state: &mut UiState,
    fonts: &mut FontPack,
    icons: &mut IconCache,
) {
    let theme = state.theme;
    let mut list_top = 68.0f32;
    let list_bottom = 432.0f32;

    if state.mode == "root" {
        if let Some(ref calc) = state.calc {
            let cx = 12.0;
            let cy = 74.0;
            let cw = CARD_W as f32 - 24.0;
            let ch = 78.0;
            fill_rrect(pix, s, cx, cy, cw, ch, 14.0, theme.calc_bg(state.calc_focused));
            stroke_rrect(pix, s, cx, cy, cw, ch, 14.0, 1.0, theme.calc_border(state.calc_focused));

            let (res_font, res_px, res_y) = {
                let w28 = fonts.measure_text(3, 28.0, &calc.result);
                if w28 <= 370.0 {
                    (3u8, 28.0f32, cy + 49.0)
                } else {
                    let w19 = fonts.measure_text(4, 18.0, &calc.result);
                    if w19 <= 420.0 {
                        (4u8, 18.0f32, cy + 46.0)
                    } else {
                        (4u8, 14.0f32, cy + 44.0)
                    }
                }
            };
            let res_w = fonts.measure_text(res_font, res_px, &calc.result).min(450.0);
            let mut text_x = cx + 20.0;
            if let Some([r, g, b]) = calc.swatch {
                fill_rrect(pix, s, cx + 18.0, cy + 19.0, 40.0, 40.0, 10.0, Color::from_rgba8(r, g, b, 255));
                let swatch_rim = if theme.light {
                    Color::from_rgba(0.0, 0.0, 0.0, 0.22).unwrap()
                } else {
                    Color::from_rgba(1.0, 1.0, 1.0, 0.45).unwrap()
                };
                stroke_rrect(pix, s, cx + 18.0, cy + 19.0, 40.0, 40.0, 10.0, 1.5, swatch_rim);
                text_x = cx + 70.0;
            }
            let expr_max = (cw - res_w - (text_x - cx) - 34.0).max(120.0);
            let expr_col = if theme.light { [40, 44, 52, 185] } else { [255, 255, 255, 178] };
            let res_col = if theme.light { [18, 20, 24, 240] } else { [255, 255, 255, 255] };
            fonts.draw_text(pix, s, 0, 14.0, text_x, cy + 34.0, &calc.expr, expr_col, expr_max, 64, 156);
            fonts.draw_text(pix, s, 0, 11.5, text_x, cy + 56.0, &calc.subtitle, theme.accent_text(), expr_max.max(280.0), 64, 156);
            fonts.draw_text(pix, s, res_font, res_px, cx + cw - 20.0 - res_w, res_y, &calc.result, res_col, res_w + 8.0, 64, 156);

            state.hit_zones.push(HitZone {
                rect: HitRect { x: cx, y: cy, w: cw, h: ch },
                target: ClickTarget::CalcCopy,
            });
            list_top = cy + ch + 6.0;
        }
    }

    if state.rows.is_empty() && state.calc.is_none() {
        let msg = "No matching apps or commands";
        let mw = fonts.measure_text(0, 14.0, msg);
        fonts.draw_text(pix, s, 0, 14.0, (CARD_W as f32 - mw) * 0.5, 220.0, msg, theme.text_muted(), 400.0, 64, 440);
        return;
    }

    let mut y = list_top - state.scroll_y;
    let clip_min = list_top as i32;
    let clip_max = list_bottom as i32;
    let icon_phys_sz = (24.0 * s).round() as u32;

    let rows_snapshot = state.rows.clone();
    for (idx, row) in rows_snapshot.iter().enumerate() {
        let show_hdr = idx == 0 || rows_snapshot[idx - 1].section != row.section;
        if show_hdr && !row.section.is_empty() {
            let hdr_y = y;
            if hdr_y + 24.0 >= list_top && hdr_y <= list_bottom {
                fonts.draw_text(pix, s, 2, 12.0, 22.0, hdr_y + 18.0, &row.section, theme.text_secondary(), 300.0, clip_min, clip_max);
            }
            y += 26.0;
        }

        let row_h = 42.0;
        let row_x = 10.0;
        let row_w = CARD_W as f32 - 20.0;

        if y + row_h >= list_top && y <= list_bottom {
            let is_sel = idx == state.selected && !state.calc_focused;
            let is_hov = state.hovered_row == Some(idx);

            if is_sel {
                fill_rrect_clipped(pix, s, row_x, y, row_w, row_h, 10.0, theme.row_selected_bg(), clip_min, clip_max);
                stroke_rrect_clipped(pix, s, row_x, y, row_w, row_h, 10.0, 1.0, theme.row_selected_rim(), clip_min, clip_max);
            } else if is_hov {
                fill_rrect_clipped(pix, s, row_x, y, row_w, row_h, 10.0, theme.row_hover_bg(), clip_min, clip_max);
            }

            let icon_x_log = row_x + 12.0;
            let icon_y_log = y + 9.0;
            if let Some(icon_pix) = icons.get(&row.icon_path, icon_phys_sz) {
                blit_pixmap_clipped(
                    pix,
                    icon_pix,
                    (icon_x_log * s).round() as i32,
                    (icon_y_log * s).round() as i32,
                    (clip_min as f32 * s).floor() as i32,
                    (clip_max as f32 * s).ceil() as i32,
                );
            } else {
                draw_glyph_badge(pix, s, icon_x_log, icon_y_log, &row.glyph, &theme, clip_min, clip_max);
            }

            if row.running {
                let dot_y = y + 36.5;
                if (dot_y as i32) >= clip_min && (dot_y as i32) < clip_max {
                    let dot_col = if theme.light {
                        Color::from_rgba(18.0 / 255.0, 20.0 / 255.0, 24.0 / 255.0, 0.50).unwrap()
                    } else {
                        Color::from_rgba(1.0, 1.0, 1.0, 0.60).unwrap()
                    };
                    fill_circle(pix, s, row_x + 24.0, dot_y, 2.0, dot_col);
                }
            }

            let badge_w = fonts.measure_text(0, 13.0, &row.badge);
            let badge_x = row_x + row_w - 14.0 - badge_w;
            fonts.draw_text(pix, s, 0, 13.0, badge_x, y + 25.5, &row.badge, theme.text_secondary(), badge_w + 4.0, clip_min, clip_max);

            let text_x = row_x + 48.0;
            let avail_w = (badge_x - text_x - 16.0).max(80.0);
            let title_font = if is_sel { 1 } else { 0 };
            let title_max = if row.subtitle.is_empty() { avail_w } else { avail_w.min(360.0) };
            let title_end = fonts.draw_text(pix, s, title_font, 14.0, text_x, y + 26.0, &row.title, theme.text_primary(), title_max, clip_min, clip_max);

            if !row.subtitle.is_empty() {
                let sub_x = title_end + 9.0;
                let sub_max = badge_x - sub_x - 14.0;
                if sub_max > 40.0 {
                    fonts.draw_text(pix, s, 0, 13.0, sub_x, y + 26.0, &row.subtitle, theme.text_secondary(), sub_max, clip_min, clip_max);
                }
            }

            state.hit_zones.push(HitZone {
                rect: HitRect {
                    x: row_x,
                    y: y.max(list_top),
                    w: row_w,
                    h: (y + row_h).min(list_bottom) - y.max(list_top),
                },
                target: ClickTarget::Row(idx),
            });
        }
        y += row_h + 2.0;
    }
}

fn draw_qr_view(pix: &mut Pixmap, s: f32, state: &UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let wf = CARD_W as f32;
    let title = if state.qr_title.is_empty() { "QR Code" } else { &state.qr_title };
    let tw = fonts.measure_text(2, 14.0, title);
    fonts.draw_text(pix, s, 2, 14.0, (wf - tw) * 0.5, 92.0, title, theme.accent_text(), 680.0, 64, 440);

    if let Ok(code) = qrcode::QrCode::new(state.qr_payload.as_bytes()) {
        let side = code.width();
        let card_sz = 256.0f32;
        let cx = (wf - card_sz) * 0.5;
        let cy = 108.0f32;

        // Crisp rounded white quiet-zone card
        fill_rrect(pix, s, cx, cy, card_sz, card_sz, 16.0, Color::from_rgba8(255, 255, 255, 255));
        if theme.light {
            stroke_rrect(pix, s, cx, cy, card_sz, card_sz, 16.0, 1.0, Color::from_rgba(0.0, 0.0, 0.0, 0.10).unwrap());
        }
        // Whole physical pixels per module, centred, with at least the 4 modules
        // of white that the standard requires around the code.
        let (module, pad) = qr_layout((card_sz * s) as usize, side);
        let (x0, y0) = ((cx * s).round() + pad as f32, (cy * s).round() + pad as f32);
        let dark = Color::from_rgba8(18, 20, 24, 255);
        for row in 0..side {
            for col in 0..side {
                if code[(col, row)] == qrcode::Color::Dark {
                    let m = module as f32;
                    fill_rect(pix, 1.0, x0 + col as f32 * m, y0 + row as f32 * m, m, m, dark);
                }
            }
        }
    } else {
        let msg = "This is too much text for a QR code";
        let mw = fonts.measure_text(0, 14.0, msg);
        fonts.draw_text(pix, s, 0, 14.0, (wf - mw) * 0.5, 230.0, msg, theme.text_muted(), 500.0, 64, 440);
    }

    let preview: String = state.qr_payload.replace('\n', " ").chars().take(72).collect();
    let pw = fonts.measure_text(0, 12.5, &preview).min(660.0);
    let preview_col = if theme.light { [18, 20, 24, 200] } else { [255, 255, 255, 175] };
    fonts.draw_text(pix, s, 0, 12.5, (wf - pw) * 0.5, 392.0, &preview, preview_col, 660.0, 360, 432);
    let hint = "Point phone camera to scan · Esc to go back";
    let hw = fonts.measure_text(0, 11.5, hint);
    fonts.draw_text(pix, s, 0, 11.5, (wf - hw) * 0.5, 414.0, hint, theme.text_secondary(), 500.0, 380, 434);
}

fn draw_shell_output(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let x = 14.0;
    let y = 76.0;
    let w = CARD_W as f32 - 28.0;
    let h = 356.0;
    fill_rrect(pix, s, x, y, w, h, 12.0, theme.surface_inset_bg());
    stroke_rrect(pix, s, x, y, w, h, 12.0, 1.0, theme.surface_inset_border());

    let code_col = if theme.light { [22, 26, 32, 232] } else { [230, 234, 240, 255] };
    let text = std::mem::take(&mut state.shell_output);
    draw_text_view(pix, s, fonts, state, 4, 13.0, x + 14.0, y + 26.0, w - 28.0, 19.0, &text, code_col, (y as i32) + 8, (y + h) as i32 - 8);
    state.shell_output = text;
}

fn draw_ai_view(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let mut cx = 16.0f32;
    let mut cy = 76.0f32;
    let chip_bg = if theme.light {
        Color::from_rgba(1.0, 1.0, 1.0, 0.62).unwrap()
    } else {
        Color::from_rgba(1.0, 1.0, 1.0, 0.09).unwrap()
    };
    let chip_border = if theme.light {
        Color::from_rgba(0.0, 0.0, 0.0, 0.11).unwrap()
    } else {
        Color::from_rgba(1.0, 1.0, 1.0, 0.16).unwrap()
    };
    for (i, &(label, _)) in AI_CHIPS.iter().enumerate() {
        let cw = fonts.measure_text(1, 12.0, label) + 18.0;
        if cx + cw > CARD_W as f32 - 16.0 {
            cx = 16.0;
            cy += 34.0;
        }
        fill_rrect(pix, s, cx, cy, cw, 28.0, 9.0, chip_bg);
        stroke_rrect(pix, s, cx, cy, cw, 28.0, 9.0, 1.0, chip_border);
        fonts.draw_text(pix, s, 1, 12.0, cx + 9.0, cy + 18.0, label, theme.text_primary(), cw, 64, 160);
        state.hit_zones.push(HitZone {
            rect: HitRect { x: cx, y: cy, w: cw, h: 28.0 },
            target: ClickTarget::AiChip(i),
        });
        cx += cw + 8.0;
    }

    let bx = 16.0;
    let by = cy + 38.0;
    let bw = CARD_W as f32 - 32.0;
    let bh = (436.0 - by).max(120.0);
    fill_rrect(pix, s, bx, by, bw, bh, 14.0, theme.surface_inset_bg());
    stroke_rrect(pix, s, bx, by, bw, bh, 14.0, 1.0, theme.surface_inset_border());

    let header = if state.ai_provider.is_empty() {
        "BYOK Quick AI · Type a prompt above and press Enter"
    } else {
        &state.ai_provider
    };
    fonts.draw_text(pix, s, 2, 12.0, bx + 14.0, by + 24.0, header, theme.accent_text(), bw - 120.0, by as i32, (by + bh) as i32);

    if !state.ai_answer.is_empty() {
        let lbl = "Copy Answer";
        let lw = fonts.measure_text(1, 12.0, lbl);
        let lx = bx + bw - 14.0 - lw;
        let copy_col = if theme.light { theme.accent_text() } else { [255, 255, 255, 195] };
        fonts.draw_text(pix, s, 1, 12.0, lx, by + 24.0, lbl, copy_col, lw + 4.0, by as i32, (by + bh) as i32);
        state.hit_zones.push(HitZone {
            rect: HitRect { x: lx - 6.0, y: by + 8.0, w: lw + 12.0, h: 24.0 },
            target: ClickTarget::AiCopyAnswer,
        });
    }

    let body = if state.ai_loading {
        "Generating response\u{2026}"
    } else if state.ai_answer.is_empty() {
        "Zero telemetry, zero subscriptions.\n\nUses your own API key in ~/.config/tinycast-linux/config.json (Gemini, OpenAI, Anthropic, local Ollama) or your signed-in Claude CLI."
    } else {
        &state.ai_answer
    };
    let color = if state.ai_answer.is_empty() && !state.ai_loading {
        theme.text_secondary()
    } else {
        theme.text_primary()
    };
    let body = body.to_string();
    draw_text_view(pix, s, fonts, state, 0, 14.0, bx + 14.0, by + 48.0, bw - 28.0, 20.0, &body, color, (by + 30.0) as i32, (by + bh - 10.0) as i32);
}

fn draw_notes_view(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let x = 18.0;
    let y = 80.0;
    let w = CARD_W as f32 - 36.0;
    let h = 352.0;
    let text = format!("{}|", state.notes_text);
    let color = state.theme.text_primary();
    draw_text_view(pix, s, fonts, state, 0, 15.0, x, y + 18.0, w, 22.0, &text, color, 66, (y + h) as i32);
}

fn draw_footer(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let wf = CARD_W as f32;
    let hf = CARD_H as f32;

    // Airy translucent Liquid-Glass footer fade (lets Hyprland backdrop refraction shine through)
    let (g0, g1, g2) = if theme.light {
        (
            Color::from_rgba(246.0 / 255.0, 247.0 / 255.0, 250.0 / 255.0, 0.0).unwrap(),
            Color::from_rgba(246.0 / 255.0, 247.0 / 255.0, 250.0 / 255.0, 0.34).unwrap(),
            Color::from_rgba(246.0 / 255.0, 247.0 / 255.0, 250.0 / 255.0, 0.48).unwrap(),
        )
    } else {
        (
            Color::from_rgba(20.0 / 255.0, 22.0 / 255.0, 26.0 / 255.0, 0.0).unwrap(),
            Color::from_rgba(20.0 / 255.0, 22.0 / 255.0, 26.0 / 255.0, 0.20).unwrap(),
            Color::from_rgba(20.0 / 255.0, 22.0 / 255.0, 26.0 / 255.0, 0.32).unwrap(),
        )
    };
    if let Some(grad) = LinearGradient::new(
        Point::from_xy(0.0, hf - 58.0),
        Point::from_xy(0.0, hf),
        vec![
            GradientStop::new(0.0, g0),
            GradientStop::new(0.65, g1),
            GradientStop::new(1.0, g2),
        ],
        SpreadMode::Pad,
        Transform::identity(),
    ) {
        let paint = Paint { shader: grad, ..Default::default() };
        if let Some(r) = Rect::from_xywh(1.0, hf - 58.0, wf - 2.0, 57.0) {
            pix.fill_rect(r, &paint, Transform::from_scale(s, s), None);
        }
    }

    let bx = 14.0;
    let by = hf - 46.0;
    fill_rrect(pix, s, bx, by, 34.0, 34.0, 17.0, theme.footer_pill_bg());
    stroke_rrect(pix, s, bx, by, 34.0, 34.0, 17.0, 1.0, theme.footer_pill_border());
    fill_rect(pix, s, bx + 11.0, by + 14.0, 12.0, 1.6, theme.keycap_fg());
    fill_rect(pix, s, bx + 11.0, by + 19.0, 12.0, 1.6, theme.keycap_fg());
    state.hit_zones.push(HitZone {
        rect: HitRect { x: bx, y: by, w: 34.0, h: 34.0 },
        target: ClickTarget::BottomModeMenu,
    });

    let primary_lbl = if state.mode == "ai" {
        "Ask AI"
    } else if state.mode == "notes" {
        "Auto-Saved"
    } else if state.calc.is_some() && (state.calc_focused || state.rows.is_empty()) {
        "Copy Result"
    } else if let Some(row) = state.rows.get(state.selected) {
        &row.action_label
    } else {
        "Open"
    };

    let pw_lbl = fonts.measure_text(2, 13.0, primary_lbl);
    let act_lbl = "Actions";
    let aw_lbl = fonts.measure_text(1, 13.0, act_lbl);
    let pill_w = 14.0 + pw_lbl + 8.0 + 22.0 + 12.0 + 1.0 + 12.0 + aw_lbl + 8.0 + 20.0 + 4.0 + 20.0 + 14.0;
    let px = wf - 14.0 - pill_w;
    let py = hf - 46.0;

    fill_rrect(pix, s, px, py, pill_w, 34.0, 17.0, theme.footer_pill_bg());
    stroke_rrect(pix, s, px, py, pill_w, 34.0, 17.0, 1.0, theme.footer_pill_border());

    let mut cur = px + 14.0;
    fonts.draw_text(pix, s, 2, 13.0, cur, py + 21.5, primary_lbl, theme.text_primary(), pw_lbl + 4.0, 0, CARD_H as i32);
    let prim_end = cur + pw_lbl + 8.0 + 22.0;
    state.hit_zones.push(HitZone {
        rect: HitRect { x: px, y: py, w: prim_end - px + 8.0, h: 34.0 },
        target: ClickTarget::BottomPrimaryAction,
    });

    cur += pw_lbl + 8.0;
    fill_rrect(pix, s, cur, py + 7.0, 22.0, 20.0, 5.0, theme.keycap_bg());
    stroke_rrect(pix, s, cur, py + 7.0, 22.0, 20.0, 5.0, 1.0, theme.keycap_border());
    draw_return_icon(pix, s, cur + 5.0, py + 17.0, theme.keycap_fg());

    cur += 22.0 + 12.0;
    let vsep = if theme.light {
        Color::from_rgba(0.0, 0.0, 0.0, 0.12).unwrap()
    } else {
        Color::from_rgba(1.0, 1.0, 1.0, 0.18).unwrap()
    };
    fill_rect(pix, s, cur, py + 9.0, 1.0, 16.0, vsep);
    let act_start = cur + 4.0;
    cur += 13.0;

    let act_col = if theme.light { [40, 44, 52, 178] } else { [255, 255, 255, 185] };
    fonts.draw_text(pix, s, 1, 13.0, cur, py + 21.5, act_lbl, act_col, aw_lbl + 4.0, 0, CARD_H as i32);
    cur += aw_lbl + 8.0;

    fill_rrect(pix, s, cur, py + 7.0, 20.0, 20.0, 5.0, theme.keycap_bg());
    stroke_rrect(pix, s, cur, py + 7.0, 20.0, 20.0, 5.0, 1.0, theme.keycap_border());
    draw_cmd_icon(pix, s, cur + 10.0, py + 17.0, theme.keycap_fg());
    cur += 24.0;

    fill_rrect(pix, s, cur, py + 7.0, 20.0, 20.0, 5.0, theme.keycap_bg());
    stroke_rrect(pix, s, cur, py + 7.0, 20.0, 20.0, 5.0, 1.0, theme.keycap_border());
    let k_col = if theme.light { [28, 32, 38, 205] } else { [255, 255, 255, 208] };
    fonts.draw_text(pix, s, 2, 11.0, cur + 6.5, py + 21.0, "K", k_col, 14.0, 0, CARD_H as i32);

    state.hit_zones.push(HitZone {
        rect: HitRect { x: act_start, y: py, w: (px + pill_w) - act_start, h: 34.0 },
        target: ClickTarget::BottomActionsToggle,
    });
}

fn draw_actions_popup(pix: &mut Pixmap, s: f32, state: &mut UiState, fonts: &mut FontPack) {
    let theme = state.theme;
    let items = state.active_popup_items();
    let pw = 240.0f32;
    let ph = (items.len() as f32) * 32.0 + 12.0;
    let px = if state.mode_menu_open { 14.0 } else { CARD_W as f32 - 14.0 - pw };
    let py = CARD_H as f32 - 54.0 - ph;

    fill_rrect(pix, s, px, py, pw, ph, 12.0, theme.popup_bg());
    stroke_rrect(pix, s, px, py, pw, ph, 12.0, 1.0, theme.popup_border());

    let sel_idx = state.menu_selected.min(items.len().saturating_sub(1));
    for (i, &(label, _)) in items.iter().enumerate() {
        let iy = py + 6.0 + (i as f32) * 32.0;
        if i == sel_idx {
            fill_rrect(pix, s, px + 6.0, iy + 1.0, pw - 12.0, 30.0, 8.0, theme.row_selected_bg());
            stroke_rrect(pix, s, px + 6.5, iy + 1.5, pw - 13.0, 29.0, 7.5, 1.0, theme.row_selected_rim());
        }
        let font_id = if i == sel_idx { 2 } else { 1 };
        fonts.draw_text(pix, s, font_id, 13.0, px + 14.0, iy + 21.0, label, theme.text_primary(), pw - 28.0, py as i32, (py + ph) as i32);
        state.hit_zones.push(HitZone {
            rect: HitRect { x: px + 4.0, y: iy, w: pw - 8.0, h: 30.0 },
            target: ClickTarget::ActionMenuItem(i),
        });
    }
}

/// Split text into lines no wider than `max_w`, breaking at spaces and, for
/// words longer than a line (URLs, hashes), anywhere. Looks at each character once.
fn wrap_lines(text: &str, max_w: f32, mut advance: impl FnMut(char) -> f32) -> Vec<&str> {
    let mut lines = Vec::new();
    for raw in text.split('\n') {
        let mut start = 0;
        let mut width = 0.0f32;
        // Where the current line could end: byte offset after a space, and the
        // width up to there.
        let mut brk: Option<(usize, f32)> = None;
        for (i, c) in raw.char_indices() {
            let adv = advance(c);
            if width + adv > max_w && i > start && c != ' ' {
                let (at, used) = brk.take().unwrap_or((i, width));
                lines.push(&raw[start..at]);
                start = at;
                width -= used;
            }
            width += adv;
            if c == ' ' {
                brk = Some((i + 1, width));
            }
        }
        lines.push(&raw[start..]);
    }
    lines
}

/// The longest end of `text` that is not wider than `max_w`.
fn tail_that_fits(text: &str, max_w: f32, mut advance: impl FnMut(char) -> f32) -> &str {
    let mut width = 0.0;
    for (i, c) in text.char_indices().rev() {
        width += advance(c);
        if width > max_w {
            return &text[i + c.len_utf8()..];
        }
    }
    text
}

/// (Pixels per module, pixels of white around the code) for a square card.
fn qr_layout(card_px: usize, side: usize) -> (usize, usize) {
    let module = (card_px / (side + 8)).max(1);
    (module, card_px.saturating_sub(module * side) / 2)
}

/// Wrapped, scrollable text. Reads and updates the scroll state.
fn draw_text_view(
    pix: &mut Pixmap,
    s: f32,
    fonts: &mut FontPack,
    state: &mut UiState,
    font_id: u8,
    px: f32,
    x: f32,
    start_y: f32,
    max_w: f32,
    line_h: f32,
    text: &str,
    rgba: [u8; 4],
    clip_min: i32,
    clip_max: i32,
) {
    let text = text.replace('\t', "    ");
    let lines = wrap_lines(&text, max_w, |c| fonts.advance(font_id, px, c));
    let last_baseline = start_y + (lines.len().saturating_sub(1)) as f32 * line_h;
    state.text_max_scroll = (last_baseline + line_h * 0.4 - clip_max as f32).max(0.0);
    if state.text_follow {
        state.text_scroll = state.text_max_scroll;
    }
    state.text_scroll = state.text_scroll.clamp(0.0, state.text_max_scroll);
    let first = ((clip_min as f32 + state.text_scroll - start_y) / line_h).floor().max(0.0) as usize;
    for (i, line) in lines.iter().enumerate().skip(first) {
        let y = start_y + i as f32 * line_h - state.text_scroll;
        if y - line_h > clip_max as f32 {
            break;
        }
        // Width 0 = no limit: the line already fits, trailing spaces aside.
        fonts.draw_text(pix, s, font_id, px, x, y, line.trim_end(), rgba, 0.0, clip_min, clip_max);
    }
    // Slim scroll indicator, as on macOS
    if state.text_max_scroll > 0.0 {
        let view_h = (clip_max - clip_min) as f32;
        let bar_h = (view_h * view_h / (view_h + state.text_max_scroll)).max(24.0);
        let top = clip_min as f32 + (view_h - bar_h) * state.text_scroll / state.text_max_scroll;
        fill_rrect(pix, s, x + max_w + 4.0, top, 4.0, bar_h, 2.0, state.theme.icon_muted());
    }
}

// ============================================================================
// Crisp Vector Icons & Primitives (tiny-skia SIMD, scaled natively by `s`)
// ============================================================================
fn draw_glyph_badge(
    pix: &mut Pixmap,
    s: f32,
    x: f32,
    y: f32,
    glyph: &str,
    theme: &ThemePalette,
    clip_min: i32,
    clip_max: i32,
) {
    if (y as i32) < clip_min || (y as i32) + 24 > clip_max {
        return;
    }
    fill_rrect_clipped(pix, s, x, y, 24.0, 24.0, 7.0, theme.glyph_bg(), clip_min, clip_max);
    stroke_rrect(pix, s, x, y, 24.0, 24.0, 7.0, 1.0, theme.glyph_border());
    let fg = theme.glyph_fg();
    let cx = x + 12.0;
    let cy = y + 12.0;
    match glyph {
        "CLIP" => draw_cmd_icon(pix, s, cx, cy, fg),
        "AI" => draw_sparkle_icon(pix, s, cx, cy, 6.0, theme.accent_color(1.0)),
        "WM" | "WIN" => {
            stroke_rrect(pix, s, x + 6.0, y + 6.5, 12.0, 11.0, 2.0, 1.4, fg);
            fill_rect(pix, s, x + 11.5, y + 6.5, 1.2, 11.0, fg);
        }
        "KILL" => {
            let red = theme.destructive_red();
            let mut pb = PathBuilder::new();
            pb.move_to(x + 8.0, y + 8.0);
            pb.line_to(x + 16.0, y + 16.0);
            pb.move_to(x + 16.0, y + 8.0);
            pb.line_to(x + 8.0, y + 16.0);
            if let Some(p) = pb.finish() {
                stroke_path(pix, s, &p, 1.9, red);
            }
        }
        "SNIP" => {
            let mut pb = PathBuilder::new();
            pb.move_to(x + 7.5, y + 16.5);
            pb.line_to(x + 16.0, y + 8.0);
            if let Some(p) = pb.finish() {
                stroke_path(pix, s, &p, 1.8, fg);
            }
            fill_circle(pix, s, x + 7.5, y + 16.5, 1.4, fg);
        }
        "NOTE" => {
            fill_rect(pix, s, x + 6.5, y + 8.0, 11.0, 1.5, fg);
            fill_rect(pix, s, x + 6.5, y + 11.5, 11.0, 1.5, fg);
            fill_rect(pix, s, x + 6.5, y + 15.0, 7.5, 1.5, fg);
        }
        "FILE" | "DIR" => {
            stroke_rrect(pix, s, x + 6.0, y + 7.5, 12.0, 9.5, 2.0, 1.4, fg);
        }
        "SH" => {
            let mut pb = PathBuilder::new();
            pb.move_to(x + 7.0, y + 8.5);
            pb.line_to(x + 11.5, y + 12.0);
            pb.line_to(x + 7.0, y + 15.5);
            if let Some(p) = pb.finish() {
                stroke_path(pix, s, &p, 1.6, fg);
            }
            fill_rect(pix, s, x + 12.5, y + 14.5, 5.0, 1.5, fg);
        }
        "WEB" => {
            let mut pb = PathBuilder::new();
            pb.move_to(x + 8.0, y + 16.0);
            pb.line_to(x + 16.0, y + 8.0);
            pb.move_to(x + 10.5, y + 8.0);
            pb.line_to(x + 16.0, y + 8.0);
            pb.line_to(x + 16.0, y + 13.5);
            if let Some(p) = pb.finish() {
                stroke_path(pix, s, &p, 1.6, fg);
            }
        }
        _ => {
            fill_circle(pix, s, cx, cy, 3.8, fg);
        }
    }
}

fn draw_search_icon(pix: &mut Pixmap, s: f32, cx: f32, cy: f32, color: Color) {
    if let Some(c) = PathBuilder::from_circle(cx, cy, 6.2) {
        stroke_path(pix, s, &c, 1.8, color);
    }
    let mut pb = PathBuilder::new();
    pb.move_to(cx + 4.4, cy + 4.4);
    pb.line_to(cx + 9.2, cy + 9.2);
    if let Some(p) = pb.finish() {
        stroke_path(pix, s, &p, 1.9, color);
    }
}

fn draw_sparkle_icon(pix: &mut Pixmap, s: f32, cx: f32, cy: f32, r: f32, color: Color) {
    let mut pb = PathBuilder::new();
    let ir = r * 0.28;
    pb.move_to(cx, cy - r);
    pb.quad_to(cx + ir, cy - ir, cx + r, cy);
    pb.quad_to(cx + ir, cy + ir, cx, cy + r);
    pb.quad_to(cx - ir, cy + ir, cx - r, cy);
    pb.quad_to(cx - ir, cy - ir, cx, cy - r);
    pb.close();
    if let Some(p) = pb.finish() {
        let mut paint = Paint::default();
        paint.set_color(color);
        paint.anti_alias = true;
        pix.fill_path(&p, &paint, FillRule::Winding, Transform::from_scale(s, s), None);
    }
}

fn draw_lines_icon(pix: &mut Pixmap, s: f32, x: f32, y: f32, color: Color) {
    fill_rect(pix, s, x, y, 15.0, 1.8, color);
    fill_rect(pix, s, x, y + 5.5, 15.0, 1.8, color);
    fill_rect(pix, s, x, y + 11.0, 10.0, 1.8, color);
}

fn draw_tab_icon(pix: &mut Pixmap, s: f32, x: f32, cy: f32, color: Color) {
    let mut pb = PathBuilder::new();
    pb.move_to(x, cy);
    pb.line_to(x + 9.5, cy);
    pb.move_to(x + 6.2, cy - 3.3);
    pb.line_to(x + 9.5, cy);
    pb.line_to(x + 6.2, cy + 3.3);
    pb.move_to(x + 12.0, cy - 4.0);
    pb.line_to(x + 12.0, cy + 4.0);
    if let Some(p) = pb.finish() {
        stroke_path(pix, s, &p, 1.5, color);
    }
}

fn draw_return_icon(pix: &mut Pixmap, s: f32, x: f32, cy: f32, color: Color) {
    let mut pb = PathBuilder::new();
    pb.move_to(x + 10.5, cy - 3.5);
    pb.line_to(x + 10.5, cy + 1.5);
    pb.line_to(x + 1.5, cy + 1.5);
    pb.move_to(x + 4.5, cy - 1.5);
    pb.line_to(x + 1.5, cy + 1.5);
    pb.line_to(x + 4.5, cy + 4.5);
    if let Some(p) = pb.finish() {
        stroke_path(pix, s, &p, 1.4, color);
    }
}

fn draw_cmd_icon(pix: &mut Pixmap, s: f32, cx: f32, cy: f32, color: Color) {
    let d = 2.6;
    let r = 1.9;
    stroke_rrect(pix, s, cx - d, cy - d, d * 2.0, d * 2.0, 0.5, 1.2, color);
    for (ox, oy) in [(-d - r + 0.4, -d - r + 0.4), (d - 0.4, -d - r + 0.4), (-d - r + 0.4, d - 0.4), (d - 0.4, d - 0.4)] {
        stroke_rrect(pix, s, cx + ox, cy + oy, r * 1.9, r * 1.9, r * 0.95, 1.15, color);
    }
}

fn rounded_rect(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<tiny_skia::Path> {
    if w <= 0.0 || h <= 0.0 {
        return None;
    }
    let r = r.min(w * 0.5).min(h * 0.5);
    let k = 0.5522848 * r;
    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(x + w - r, y);
    pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    pb.line_to(x + w, y + h - r);
    pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    pb.line_to(x + r, y + h);
    pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();
    pb.finish()
}

fn fill_rrect(pix: &mut Pixmap, s: f32, x: f32, y: f32, w: f32, h: f32, r: f32, color: Color) {
    if let Some(p) = rounded_rect(x, y, w, h, r) {
        let mut paint = Paint::default();
        paint.set_color(color);
        paint.anti_alias = true;
        pix.fill_path(&p, &paint, FillRule::Winding, Transform::from_scale(s, s), None);
    }
}

fn fill_rrect_clipped(pix: &mut Pixmap, s: f32, x: f32, y: f32, w: f32, h: f32, r: f32, color: Color, clip_min: i32, clip_max: i32) {
    let top = y.max(clip_min as f32);
    let bot = (y + h).min(clip_max as f32);
    if bot <= top {
        return;
    }
    fill_rrect(pix, s, x, top, w, bot - top, r.min((bot - top) * 0.5), color);
}

fn stroke_rrect_clipped(
    pix: &mut Pixmap,
    s: f32,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    r: f32,
    width: f32,
    color: Color,
    clip_min: i32,
    clip_max: i32,
) {
    let top = y.max(clip_min as f32);
    let bot = (y + h).min(clip_max as f32);
    let ch = bot - top;
    if ch < 2.0 {
        return;
    }
    let half = width * 0.5;
    stroke_rrect(
        pix,
        s,
        x + half,
        top + half,
        (w - width).max(1.0),
        (ch - width).max(1.0),
        (r - half).max(0.0).min((ch - width).max(0.0) * 0.5),
        width,
        color,
    );
}

fn stroke_rrect(pix: &mut Pixmap, s: f32, x: f32, y: f32, w: f32, h: f32, r: f32, width: f32, color: Color) {
    if let Some(p) = rounded_rect(x, y, w, h, r) {
        stroke_path(pix, s, &p, width, color);
    }
}

fn stroke_path(pix: &mut Pixmap, s: f32, path: &tiny_skia::Path, width: f32, color: Color) {
    let mut paint = Paint::default();
    paint.set_color(color);
    paint.anti_alias = true;
    let st = Stroke { width, ..Default::default() };
    pix.stroke_path(path, &paint, &st, Transform::from_scale(s, s), None);
}

fn fill_rect(pix: &mut Pixmap, s: f32, x: f32, y: f32, w: f32, h: f32, color: Color) {
    // Whole device pixels, at least one: hairlines stay crisp at fractional scales.
    // The size is rounded, not the far edge: that made some of them two pixels thick.
    let whole = |v: f32| (v * s).round();
    if let Some(r) = Rect::from_xywh(whole(x), whole(y), whole(w).max(1.0), whole(h).max(1.0)) {
        let mut paint = Paint::default();
        paint.set_color(color);
        paint.anti_alias = false;
        pix.fill_rect(r, &paint, Transform::identity(), None);
    }
}

fn fill_circle(pix: &mut Pixmap, s: f32, cx: f32, cy: f32, r: f32, color: Color) {
    if let Some(p) = PathBuilder::from_circle(cx, cy, r) {
        let mut paint = Paint::default();
        paint.set_color(color);
        paint.anti_alias = true;
        pix.fill_path(&p, &paint, FillRule::Winding, Transform::from_scale(s, s), None);
    }
}

fn blit_pixmap_clipped(dst: &mut Pixmap, src: &Pixmap, x: i32, y: i32, clip_min: i32, clip_max: i32) {
    if y >= clip_max || y + (src.height() as i32) <= clip_min {
        return;
    }
    if y >= clip_min && y + (src.height() as i32) <= clip_max {
        dst.draw_pixmap(x, y, src.as_ref(), &PixmapPaint::default(), Transform::identity(), None);
        return;
    }
    // Partial clip row-by-row
    let dw = dst.width() as i32;
    let sw = src.width() as i32;
    let sh = src.height() as i32;
    let sdata = src.data();
    let ddata = dst.data_mut();
    for sy in 0..sh {
        let dy = y + sy;
        if dy < clip_min || dy >= clip_max {
            continue;
        }
        for sx in 0..sw {
            let dx = x + sx;
            if dx < 0 || dx >= dw {
                continue;
            }
            let si = ((sy * sw + sx) * 4) as usize;
            let a = sdata[si + 3] as f32 / 255.0;
            if a <= 0.0 {
                continue;
            }
            let inv = 1.0 - a;
            let di = ((dy * dw + dx) * 4) as usize;
            ddata[di] = (sdata[si] as f32 + ddata[di] as f32 * inv).min(255.0) as u8;
            ddata[di + 1] = (sdata[si + 1] as f32 + ddata[di + 1] as f32 * inv).min(255.0) as u8;
            ddata[di + 2] = (sdata[si + 2] as f32 + ddata[di + 2] as f32 * inv).min(255.0) as u8;
            ddata[di + 3] = (sdata[si + 3] as f32 + ddata[di + 3] as f32 * inv).min(255.0) as u8;
        }
    }
}

fn apply_card_corner_mask(pix: &mut Pixmap, radius: f32) {
    let w = pix.width() as i32;
    let h = pix.height() as i32;
    let r = radius;
    let data = pix.data_mut();
    let ri = radius.ceil() as i32;
    for y in 0..h {
        if y >= ri && y < h - ri {
            continue;
        }
        for x in 0..w {
            if x >= ri && x < w - ri {
                continue;
            }
            let cx = if x < ri { r } else { w as f32 - r };
            let cy = if y < ri { r } else { h as f32 - r };
            let dx = x as f32 + 0.5 - cx;
            let dy = y as f32 + 0.5 - cy;
            let dist = (dx * dx + dy * dy).sqrt();
            if dist > r + 0.5 {
                let i = ((y * w + x) * 4) as usize;
                data[i] = 0;
                data[i + 1] = 0;
                data[i + 2] = 0;
                data[i + 3] = 0;
            } else if dist > r - 0.5 {
                let cov = (r + 0.5 - dist).clamp(0.0, 1.0);
                let i = ((y * w + x) * 4) as usize;
                data[i] = (data[i] as f32 * cov) as u8;
                data[i + 1] = (data[i + 1] as f32 * cov) as u8;
                data[i + 2] = (data[i + 2] as f32 * cov) as u8;
                data[i + 3] = (data[i + 3] as f32 * cov) as u8;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn theme_parses_dark_and_light_modes() {
        let dark = ThemePalette::from_json(r##"{"appearance":{"mode":"dark","highlightColor":"#0a84ff"}}"##);
        assert!(!dark.light);
        assert_eq!(dark.accent, [10, 132, 255]);

        let light = ThemePalette::from_json(r##"{"appearance":{"mode":"light","highlightColor":"#007AFF"}}"##);
        assert!(light.light);
        assert_eq!(light.accent, [0, 122, 255]);
    }

    #[test]
    fn theme_fallbacks_to_apple_blue_on_missing_or_bad_hex() {
        let dark = ThemePalette::from_json(r#"{"appearance":{"mode":"dark","highlightColor":"bad"}}"#);
        assert!(!dark.light);
        assert_eq!(dark.accent, ThemePalette::DARK_BLUE);

        let light = ThemePalette::from_json(r#"{"appearance":{"mode":"light"}}"#);
        assert!(light.light);
        assert_eq!(light.accent, ThemePalette::LIGHT_BLUE);

        let invalid = ThemePalette::from_json("not json");
        assert!(!invalid.light);
        assert_eq!(invalid.accent, ThemePalette::DARK_BLUE);
    }

    #[test]
    fn theme_survives_non_ascii_colours() {
        let t = ThemePalette::from_json(r##"{"appearance":{"mode":"dark","highlightColor":"#ééé"}}"##);
        assert_eq!(t.accent, ThemePalette::DARK_BLUE);
    }

    #[test]
    fn wraps_words_long_words_and_empty_lines() {
        let w = |t, n| wrap_lines(t, n, |_| 1.0);
        assert_eq!(w("aa bb cc", 5.0), ["aa bb ", "cc"]);
        assert_eq!(w("abcdefgh", 3.0), ["abc", "def", "gh"]);
        assert_eq!(w("a bcdefgh", 4.0), ["a ", "bcde", "fgh"]);
        assert_eq!(w("a\n\nb", 5.0), ["a", "", "b"]);
        assert_eq!(w("", 5.0), [""]);
        assert_eq!(w("ñandú ñu", 5.0), ["ñandú ", "ñu"]);
        // Wider than the view: still one character per line, no endless loop.
        assert_eq!(w("abc", 0.5), ["a", "b", "c"]);
        for l in w(&"lorem ipsum dolor ".repeat(200), 20.0) {
            assert!(l.trim_end().chars().count() <= 20, "{l:?}");
        }
    }

    #[test]
    fn caret_end_of_long_query_stays_visible() {
        assert_eq!(tail_that_fits("abcdef", 3.0, |_| 1.0), "def");
        assert_eq!(tail_that_fits("abc", 3.0, |_| 1.0), "abc");
        assert_eq!(tail_that_fits("aé", 1.0, |_| 1.0), "é");
        assert_eq!(tail_that_fits("abc", 0.0, |_| 1.0), "");
    }

    #[test]
    fn qr_keeps_the_quiet_zone() {
        for side in [21, 33, 57, 97] {
            for card in [256, 307, 512] {
                let (m, pad) = qr_layout(card, side);
                assert!(m >= 1 && m * side + 2 * pad <= card);
                assert!(pad >= 4 * m, "side {side} card {card}");
            }
        }
        assert_eq!(qr_layout(100, 177).0, 1);
    }

    #[test]
    fn every_view_renders_awkward_content() {
        let mut fonts = FontPack::load();
        let mut icons = IconCache::new();
        let mut ui = UiState::new();
        let long = "ñ€\u{1f600}\u{0}\t wörd\n".repeat(3000);
        for mode in ["root", "ai", "notes", "files", "kill", "unknown"] {
            for scale in [1.0, 1.2, 3.0] {
                ui.mode = mode.into();
                ui.query = long.clone();
                ui.notes_text = long.clone();
                ui.ai_answer = long.clone();
                ui.text_follow = mode == "notes";
                render_palette(&mut ui, &mut fonts, &mut icons, scale);
            }
        }
        assert!(ui.text_max_scroll >= 0.0);
        ui.mode = "notes".into();
        ui.text_follow = true;
        render_palette(&mut ui, &mut fonts, &mut icons, 1.0);
        assert!(ui.text_max_scroll > 1000.0 && ui.text_scroll == ui.text_max_scroll);
        ui.shell_output = "short".into();
        ui.text_follow = false;
        render_palette(&mut ui, &mut fonts, &mut icons, 1.0);
        assert_eq!((ui.text_scroll, ui.text_max_scroll), (0.0, 0.0));
        ui.shell_output.clear();
        ui.qr_payload = "x".repeat(10_000);
        render_palette(&mut ui, &mut fonts, &mut icons, 1.0);
    }
}

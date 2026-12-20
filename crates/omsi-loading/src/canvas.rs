#[cfg(test)]
use ab_glyph::FontRef;
use ab_glyph::{Font, FontVec, GlyphId, PxScaleFont, ScaleFont, point};
use image::{Rgba, RgbaImage};
use std::time::Duration;

use super::{GraphicsBackend, LoadingVisualState, background::Backgrounds};

#[cfg(test)]
const INTER: &[u8] = include_bytes!("../../../assets/fonts/InterVariable.ttf");
const EMBEDDED_WORDMARK: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/wordmark.png"));
const EMBEDDED_SHEET: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/mark.png"));
const EMBEDDED_TIMINGS: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/mark-frames.json"));
const CREDIT: &str = "Community photo by: \"{author}\"";
const SAIRA: &[u8] = include_bytes!("../../../assets/fonts/SairaVariable.ttf");
const INK: [u8; 3] = [238, 243, 255];
const MUTED: [u8; 3] = [150, 166, 196];
const ACCENT: [u8; 3] = [47, 123, 255];
const ACCENT_HI: [u8; 3] = [120, 175, 255];
const RED: [u8; 3] = [235, 55, 70];
const PANEL: [u8; 3] = [14, 26, 54];
const TRACK: [u8; 3] = [22, 32, 56];
const FOOT: [u8; 3] = [96, 112, 145];

pub struct Canvas {
    image: RgbaImage,
    backdrop: RgbaImage,
    backdrop_key: Option<(u64, bool)>,
    backdrop_credit: Option<String>,
    credit_template: String,
    previous_backdrop: Option<(RgbaImage, Option<String>)>,
    font: FontVec,
    heavy: FontVec,
    briefing: String,
    status_word: String,
    wordmark: RgbaImage,
    mark: AnimatedLogo,
    tips: crate::tips::Tips,
    phase_labels: std::collections::HashMap<&'static str, String>,
    backend_labels: [String; 6],
}

impl Canvas {
    pub fn new() -> Self {
        Self::with_tip_translator(str::to_owned)
    }

    pub fn with_tip_translator(translate: fn(&str) -> String) -> Self {
        let wordmark = decode_png(EMBEDDED_WORDMARK).unwrap_or_default();
        let mark = decode_png(EMBEDDED_SHEET)
            .zip(serde_json::from_slice(EMBEDDED_TIMINGS).ok())
            .and_then(|(sheet, frames)| AnimatedLogo::new(sheet, frames))
            .unwrap_or_else(AnimatedLogo::empty);
        Self {
            image: RgbaImage::new(1, 1),
            backdrop: RgbaImage::new(1, 1),
            backdrop_key: None,
            backdrop_credit: None,
            credit_template: translate(CREDIT),
            previous_backdrop: None,
            font: saira(500.0, 90.0),
            heavy: saira(850.0, 84.0),
            briefing: translate("Briefing").to_uppercase(),
            status_word: translate("Status").to_uppercase(),
            wordmark,
            mark,
            tips: crate::tips::Tips::new(translate),
            phase_labels: [
                "Initializing engine",
                "Compiling shaders",
                "Map loading",
                "Preparing the session",
                "Graphics",
                "Multiplayer",
            ]
            .into_iter()
            .map(|key| (key, translate(key).to_uppercase()))
            .collect(),
            backend_labels: [
                "Vulkan",
                "DirectX 12",
                "Metal",
                "OpenGL",
                "",
                "Detecting graphics adapters",
            ]
            .map(|api| {
                if api.is_empty() {
                    return translate("Graphics").to_uppercase();
                }
                let api = if api == "Detecting graphics adapters" {
                    translate(api)
                } else {
                    api.into()
                };
                format!("{} · {api}", translate("Graphics")).to_uppercase()
            }),
        }
    }

    pub fn save(&self, path: &std::path::Path) -> image::ImageResult<()> {
        self.image.save(path)
    }

    pub fn draw(
        &mut self,
        width: u32,
        height: u32,
        fullscreen: bool,
        visual: &LoadingVisualState,
        elapsed: Duration,
        now: std::time::Instant,
        backgrounds: Option<&mut Backgrounds>,
    ) -> &RgbaImage {
        // Keep a native-resolution UI up to 4K independently of the game's render scale.
        let scale = (3840.0 / width as f32).min(2160.0 / height as f32).min(1.0);
        let width = ((width as f32 * scale).round() as u32).max(1);
        let height = ((height as f32 * scale).round() as u32).max(1);
        if self.image.dimensions() != (width, height) {
            self.image = RgbaImage::new(width, height);
            self.backdrop = RgbaImage::new(width, height);
            self.backdrop_key = None;
            self.previous_backdrop = None;
        }

        let (current, mix, revision) = backgrounds
            .map(|images| images.frame(now))
            .unwrap_or((None, 1.0, 0));
        let (w, h) = (width as f32, height as f32);
        // the unit everything is measured in (kept within reach on ultrawide displays)
        let unit = (w / 100.0).min(h / 55.0);
        if self.backdrop_key != Some((revision, fullscreen)) {
            self.previous_backdrop = if mix < 1.0 && self.backdrop_key.is_some() {
                let image = std::mem::replace(&mut self.backdrop, RgbaImage::new(width, height));
                Some((image, self.backdrop_credit.take()))
            } else {
                None
            };
            self.backdrop_credit = current
                .and_then(|photo| photo.credit.as_deref())
                .map(|author| self.credit_template.replace("{author}", author));
            // BlueOmsi's backdrop: the map's own picture under a dark blue veil (or none), a
            // fine grid, and the glow of a light bar from the sides - blue left, red right
            let cell = (3.2 * unit).max(8.0);
            for (x, y, pixel) in self.backdrop.enumerate_pixels_mut() {
                let (xf, yf) = (x as f32 / w, y as f32 / h);
                let base = backdrop(xf, yf);
                let photo = current.map(|photo| cover(&photo.image, x, y, width, height, base));
                let mut rgb: [f32; 3] = match photo {
                    Some(p) => {
                        // (grey, then tinted blue and darkened: the picture as a backdrop)
                        let l = (p[0] as f32 * 0.3 + p[1] as f32 * 0.59 + p[2] as f32 * 0.11) / 255.0;
                        let k = 0.30 + 0.12 * (1.0 - yf);
                        [l * 60.0 * k + 4.0, l * 95.0 * k + 6.0, l * 170.0 * k + 12.0]
                    }
                    None => [base[0] as f32, base[1] as f32, base[2] as f32],
                };
                // grid
                let gx = (x as f32 % cell).min(cell - x as f32 % cell);
                let gy = (y as f32 % cell).min(cell - y as f32 % cell);
                if gx < 0.6 || gy < 0.6 {
                    rgb = [rgb[0] + 5.0, rgb[1] + 9.0, rgb[2] + 18.0];
                }
                // the light bar's glow from the sides
                let blue = (1.0 - xf * 2.4).max(0.0).powi(2) * 0.55;
                let red = (1.0 - (1.0 - xf) * 2.4).max(0.0).powi(2) * 0.42;
                rgb[0] += 230.0 * red * 0.35 + 30.0 * blue * 0.2;
                rgb[1] += 40.0 * red * 0.2 + 90.0 * blue * 0.35;
                rgb[2] += 50.0 * red * 0.2 + 255.0 * blue * 0.35;
                // darker towards the bottom, where the text is
                let shade = 1.0 - 0.45 * ((yf - 0.5) / 0.5).clamp(0.0, 1.0);
                *pixel = Rgba([
                    (rgb[0] * shade).clamp(0.0, 255.0) as u8,
                    (rgb[1] * shade).clamp(0.0, 255.0) as u8,
                    (rgb[2] * shade).clamp(0.0, 255.0) as u8,
                    255,
                ]);
            }
            // the name, large: BLUE in white, OMSI in police blue, a tagline under it
            let size = if fullscreen { 9.0 } else { 7.5 } * unit;
            let left = w * 0.06;
            let top = h * 0.34;
            let blue_w = text_width(&self.heavy, "BLUE", size);
            draw_text(&mut self.backdrop, &self.heavy, "BLUE", left, top, blue_w + 2.0, size, INK);
            draw_text(&mut self.backdrop, &self.heavy, "OMSI", left + blue_w, top, w, size, ACCENT);
            let tag = "P O L I C E   S I M U L A T O R";
            draw_text(&mut self.backdrop, &self.font, tag, left + 0.3 * unit, top + 2.6 * unit, w, 1.25 * unit, MUTED);
            // a red and a blue stroke over the name, like the light bar on the roof
            let bar_w = blue_w * 0.9;
            panel(&mut self.backdrop, left, top - size * 0.95, bar_w, 0.42 * unit, 0.0, ACCENT, 1.0);
            panel(&mut self.backdrop, left + bar_w + 0.5 * unit, top - size * 0.95, bar_w, 0.42 * unit, 0.0, RED, 1.0);
            self.backdrop_key = Some((revision, fullscreen));
        }
        if mix >= 1.0 {
            self.previous_backdrop = None;
        }
        if let Some((previous, _)) = &self.previous_backdrop {
            let next_weight = (mix * 256.0).round() as u16;
            let old_weight = 256 - next_weight;
            for ((dst, &old), &next) in self
                .image
                .as_mut()
                .iter_mut()
                .zip(previous.as_raw())
                .zip(self.backdrop.as_raw())
            {
                *dst = ((u16::from(old) * old_weight + u16::from(next) * next_weight + 128) >> 8)
                    as u8;
            }
        } else {
            self.image.as_mut().copy_from_slice(self.backdrop.as_raw());
        }

        // the light bar along the top, flashing: blue twice, red twice
        let t = elapsed.as_secs_f32();
        let beat = (t * 2.2) % 2.0;
        let flash = |b: f32| (b % 0.5) < 0.17;
        let blue_on = beat < 1.0 && flash(beat);
        let red_on = beat >= 1.0 && flash(beat - 1.0);
        let bar_h = (0.5 * unit).max(3.0);
        let dim = |c: [u8; 3]| [c[0] / 3, c[1] / 3, c[2] / 3];
        panel(&mut self.image, 0.0, 0.0, w * 0.5 - 0.3 * unit, bar_h, 0.0, if blue_on { ACCENT_HI } else { dim(ACCENT) }, 1.0);
        panel(&mut self.image, w * 0.5 + 0.3 * unit, 0.0, w * 0.5, bar_h, 0.0, if red_on { RED } else { dim(RED) }, 1.0);
        if blue_on || red_on {
            let (x0, x1, c) = if blue_on { (0.0, w * 0.5, ACCENT_HI) } else { (w * 0.5, w, RED) };
            let glow = 5.0 * unit;
            for py in bar_h as u32..((bar_h + glow) as u32).min(height) {
                let a = (1.0 - (py as f32 - bar_h) / glow).powi(2) * 0.35;
                for px in x0 as u32..(x1 as u32).min(width) {
                    blend(self.image.get_pixel_mut(px, py), c, a);
                }
            }
        }

        let left = w * 0.06;
        let row_width = w * 0.88;
        let right = left + row_width;
        let footer_y = h * if fullscreen { 0.95 } else { 0.955 };
        let footer_size = 0.9 * unit;
        let seg_h = (0.7 * unit).max(4.0);
        let bar_y = footer_y - footer_size - 1.4 * unit - seg_h;
        let row_y = bar_y - 6.2 * unit;

        // the briefing: the tip of the moment in a panel with its corners cut
        let tip_size = (1.08 * unit).max(11.0);
        let tip_width = (row_width * 0.5).max(30.0 * unit).min(row_width);
        let (tips, opacity) = self
            .tips
            .layout(elapsed, (width, height), tip_width - 3.0 * unit, |text| {
                text_width(&self.font, text, tip_size)
            });
        let line_height = tip_size * 1.4;
        if !tips.is_empty() {
            let box_h = 2.6 * unit + tips.len() as f32 * line_height + 1.0 * unit;
            let box_y = row_y - 2.2 * unit - box_h;
            panel(&mut self.image, left, box_y, tip_width, box_h, 1.2 * unit, PANEL, 0.88);
            panel(&mut self.image, left, box_y, 0.3 * unit, box_h - 1.2 * unit, 0.0, ACCENT, 1.0);
            draw_text(&mut self.image, &self.font, &self.briefing, left + 1.5 * unit, box_y + 2.0 * unit, tip_width, 0.85 * unit, ACCENT);
            for (line, text) in tips.iter().enumerate() {
                draw_text_faded(
                    &mut self.image,
                    &self.font,
                    text,
                    left + 1.5 * unit,
                    box_y + 2.2 * unit + (line + 1) as f32 * line_height,
                    tip_width - 2.0 * unit,
                    tip_size,
                    INK,
                    opacity,
                );
            }
        }

        // what is being done now, and how far along
        let label = visual.progress.label();
        let label_size = 3.0 * unit;
        let label_width = text_width(&self.heavy, &label, label_size);
        let text_area = (right - left - label_width - 2.0 * unit).max(0.0);
        let blink = (t * 2.0) % 1.0 < 0.6;
        if blink {
            panel(&mut self.image, left, row_y + 0.75 * unit, 0.7 * unit, 0.7 * unit, 0.0, ACCENT, 1.0);
        }
        draw_text(&mut self.image, &self.font, &self.status_word, left + 1.3 * unit, row_y + 1.5 * unit, text_area, 0.85 * unit, ACCENT);
        draw_text(&mut self.image, &self.font, &visual.status, left, row_y + 3.6 * unit, text_area, 1.6 * unit, INK);
        draw_text(&mut self.image, &self.font, &visual.detail, left, row_y + 5.3 * unit, text_area, 1.0 * unit, MUTED);
        draw_text(&mut self.image, &self.heavy, &label, right - label_width, row_y + 5.0 * unit, label_width + 1.0, label_size, INK);

        // the progress in segments
        let segments = 48usize;
        let gap = (0.22 * unit).max(1.5);
        let seg_w = (row_width - gap * (segments as f32 - 1.0)) / segments as f32;
        let (offset, extent) = visual.progress.bar(elapsed);
        for k in 0..segments {
            let x = left + k as f32 * (seg_w + gap);
            let at = (k as f32 + 0.5) / segments as f32;
            let lit = at >= offset && at <= offset + extent;
            let edge = lit && at + 1.0 / segments as f32 > offset + extent;
            let c = if edge { ACCENT_HI } else if lit { ACCENT } else { TRACK };
            panel(&mut self.image, x, bar_y, seg_w, seg_h, (seg_h * 0.45).min(seg_w * 0.5), c, 1.0);
        }

        let backend = &self.backend_labels[match visual.backend {
            Some(GraphicsBackend::Vulkan) => 0,
            Some(GraphicsBackend::Dx12) => 1,
            Some(GraphicsBackend::Metal) => 2,
            Some(GraphicsBackend::Gl) => 3,
            Some(_) => 4,
            None => 5,
        }];
        draw_text(&mut self.image, &self.font, backend, left, footer_y, row_width * 0.5, footer_size, FOOT);
        let phase = &self.phase_labels[visual.phase.caption()];
        let phase_width = text_width(&self.font, phase, footer_size);
        draw_text(&mut self.image, &self.font, phase, right - phase_width, footer_y, phase_width + 1.0, footer_size, FOOT);
        let credit = if mix < 0.5 {
            self.previous_backdrop
                .as_ref()
                .map_or(self.backdrop_credit.as_deref(), |(_, credit)| {
                    credit.as_deref()
                })
        } else {
            self.backdrop_credit.as_deref()
        };
        if let Some(credit) = credit {
            let size = (1.0 * unit).max(11.0);
            let cw = text_width(&self.font, credit, size);
            draw_text(&mut self.image, &self.font, credit, right - cw, h * 0.06, cw + 1.0, size, FOOT);
        }
        // (the old animated mark is not drawn: BlueOmsi has its light bar)
        let _ = &self.mark;
        let _ = &self.wordmark;
        &self.image
    }
}

/// A filled box with its top left and bottom right corners cut by `cut` (BlueOmsi's panels),
/// `alpha` over what is there.
fn panel(image: &mut RgbaImage, x: f32, y: f32, w: f32, h: f32, cut: f32, rgb: [u8; 3], alpha: f32) {
    if w <= 0.0 || h <= 0.0 {
        return;
    }
    let cut = cut.min(w * 0.5).min(h * 0.5).max(0.0);
    let x0 = x.max(0.0).floor() as u32;
    let y0 = y.max(0.0).floor() as u32;
    for py in y0..((y + h).ceil().max(0.0) as u32).min(image.height()) {
        for px in x0..((x + w).ceil().max(0.0) as u32).min(image.width()) {
            let (fx, fy) = (px as f32 + 0.5, py as f32 + 0.5);
            let cov_x = ((fx - x + 0.5).min(x + w - fx + 0.5)).clamp(0.0, 1.0);
            let cov_y = ((fy - y + 0.5).min(y + h - fy + 0.5)).clamp(0.0, 1.0);
            let mut cov = cov_x * cov_y;
            if cut > 0.0 {
                // (distance inside the two cut lines)
                let tl = ((fx - x) + (fy - y) - cut) * std::f32::consts::FRAC_1_SQRT_2;
                let br = ((x + w - fx) + (y + h - fy) - cut) * std::f32::consts::FRAC_1_SQRT_2;
                cov *= (tl + 0.5).clamp(0.0, 1.0) * (br + 0.5).clamp(0.0, 1.0);
            }
            if cov > 0.0 {
                blend(image.get_pixel_mut(px, py), rgb, cov * alpha);
            }
        }
    }
}

fn decode_png(bytes: &[u8]) -> Option<RgbaImage> {
    if bytes.is_empty() {
        return None;
    }
    let mut reader =
        image::ImageReader::with_format(std::io::Cursor::new(bytes), image::ImageFormat::Png);
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(4096);
    limits.max_image_height = Some(4096);
    limits.max_alloc = Some(64 * 1024 * 1024);
    reader.limits(limits);
    Some(reader.decode().ok()?.into_rgba8())
}

#[allow(dead_code)]
pub(super) struct AnimatedLogo {
    sheet: RgbaImage,
    frames: Vec<Frame>,
    duration: Duration,
}

#[derive(Clone, Copy, serde::Deserialize)]
pub(super) struct Frame {
    x: u32,
    y: u32,
    width: u32,
    height: u32,
    duration_ms: u32,
}

#[allow(dead_code)]
impl AnimatedLogo {
    fn empty() -> Self {
        Self {
            sheet: RgbaImage::default(),
            frames: Vec::new(),
            duration: Duration::ZERO,
        }
    }

    pub(super) fn new(sheet: RgbaImage, frames: Vec<Frame>) -> Option<Self> {
        if frames.is_empty()
            || frames.iter().any(|frame| {
                frame.width == 0
                    || frame.height == 0
                    || frame.duration_ms == 0
                    || frame
                        .x
                        .checked_add(frame.width)
                        .is_none_or(|x| x > sheet.width())
                    || frame
                        .y
                        .checked_add(frame.height)
                        .is_none_or(|y| y > sheet.height())
            })
        {
            return None;
        }
        let duration = frames
            .iter()
            .map(|frame| Duration::from_millis(u64::from(frame.duration_ms)))
            .sum();
        Some(Self {
            sheet,
            frames,
            duration,
        })
    }

    fn frame(&self, elapsed: Duration) -> Option<(Sprite<'_>, u32, u32)> {
        if self.duration.is_zero() {
            return None;
        }
        // Sample at 30 Hz using the original timeline. Slow display refresh skips samples
        // and never slows the animation or changes the length of its loop.
        let ticks = elapsed.as_nanos() * 30 / 1_000_000_000;
        let mut at = (ticks * 1_000_000_000 / 30) % self.duration.as_nanos();
        for frame in &self.frames {
            let duration = u128::from(frame.duration_ms) * 1_000_000;
            if at < duration {
                return Some((
                    Sprite {
                        image: &self.sheet,
                        frame: *frame,
                    },
                    frame.width,
                    frame.height,
                ));
            }
            at -= duration;
        }
        None
    }
}

#[allow(dead_code)]
struct Sprite<'a> {
    image: &'a RgbaImage,
    frame: Frame,
}

#[allow(dead_code)]
impl Sprite<'_> {
    fn draw(&self, output: &mut RgbaImage, left: f32, top: f32, width: f32, height: f32) {
        blit(output, self.image, self.frame, left, top, width, height);
    }
}

fn image_at(
    output: &mut RgbaImage,
    image: &RgbaImage,
    left: f32,
    top: f32,
    width: f32,
    height: f32,
) {
    let frame = Frame {
        x: 0,
        y: 0,
        width: image.width(),
        height: image.height(),
        duration_ms: 0,
    };
    blit(output, image, frame, left, top, width, height);
}

fn blit(
    output: &mut RgbaImage,
    source: &RgbaImage,
    frame: Frame,
    left: f32,
    top: f32,
    width: f32,
    height: f32,
) {
    let (left, top) = (left.max(0.0).round() as u32, top.max(0.0).round() as u32);
    let width = width.round().max(1.0) as u32;
    let height = height.round().max(1.0) as u32;
    let sample_axis = |pixel: u32, out: u32, span: u32| {
        let at =
            ((pixel as f32 + 0.5) * span as f32 / out as f32 - 0.5).clamp(0.0, (span - 1) as f32);
        let first = at as u32;
        (first, (first + 1).min(span - 1), at - first as f32)
    };
    let columns: Vec<_> = (0..width.min(output.width().saturating_sub(left)))
        .map(|x| sample_axis(x, width, frame.width))
        .collect();
    for y in 0..height.min(output.height().saturating_sub(top)) {
        let (y0, y1, fy) = sample_axis(y, height, frame.height);
        for (x, &(x0, x1, fx)) in columns.iter().enumerate() {
            let mut alpha = 0.0;
            let mut color = [0.0; 3];
            // Interpolate premultiplied colors. Transparent sprite pixels
            // must not darken the edge or bleed in from the adjacent frame.
            for (sx, sy, weight) in [
                (x0, y0, (1.0 - fx) * (1.0 - fy)),
                (x1, y0, fx * (1.0 - fy)),
                (x0, y1, (1.0 - fx) * fy),
                (x1, y1, fx * fy),
            ] {
                let [r, g, b, a] = source.get_pixel(frame.x + sx, frame.y + sy).0;
                let coverage = weight * f32::from(a) / 255.0;
                alpha += coverage;
                for (sum, channel) in color.iter_mut().zip([r, g, b]) {
                    *sum += f32::from(channel) * coverage;
                }
            }
            if alpha > 0.0 {
                let pixel = output.get_pixel_mut(left + x as u32, top + y);
                for (dst, ink) in pixel.0.iter_mut().zip(color) {
                    *dst = (f32::from(*dst) * (1.0 - alpha) + ink).round() as u8;
                }
            }
        }
    }
}

fn backdrop(x: f32, y: f32) -> [u8; 3] {
    let radius_squared = (x - 0.5).powi(2) / 0.50 + (y - 0.45).powi(2) / 0.61;
    let (start, end, mix) = if radius_squared < 0.2809 {
        ([14, 24, 48], [8, 13, 28], radius_squared / 0.2809)
    } else {
        (
            [8, 13, 28],
            [3, 5, 11],
            ((radius_squared - 0.2809) / 0.7191).min(1.0),
        )
    };
    std::array::from_fn(|i| lerp(start[i], end[i], mix))
}

fn cover(image: &RgbaImage, x: u32, y: u32, width: u32, height: u32, base: [u8; 3]) -> [u8; 3] {
    let scale = (width as f32 / image.width() as f32).max(height as f32 / image.height() as f32);
    let ix = ((x as f32 - width as f32 * 0.5) / scale + image.width() as f32 * 0.5)
        .clamp(0.0, image.width() as f32 - 1.0) as u32;
    let iy = ((y as f32 - height as f32 * 0.5) / scale + image.height() as f32 * 0.5)
        .clamp(0.0, image.height() as f32 - 1.0) as u32;
    let [r, g, b, a] = image.get_pixel(ix, iy).0;
    let alpha = a as f32 / 255.0;
    std::array::from_fn(|i| lerp(base[i], [r, g, b][i], alpha))
}

fn capsule(image: &mut RgbaImage, x: f32, y: f32, w: f32, h: f32, rgb: [u8; 3]) {
    let radius = (h * 0.5).min(w * 0.5);
    let (left_center, right_center) = (x + radius, x + w - radius);
    let center_y = y + h * 0.5;
    for py in y.floor() as u32..((y + h).ceil() as u32).min(image.height()) {
        for px in x.floor() as u32..((x + w).ceil() as u32).min(image.width()) {
            let (fx, fy) = (px as f32 + 0.5, py as f32 + 0.5);
            let dx = fx - fx.clamp(left_center, right_center.max(left_center));
            let distance = dx.hypot(fy - center_y);
            let coverage = (radius + 0.5 - distance).clamp(0.0, 1.0);
            blend(image.get_pixel_mut(px, py), rgb, coverage);
        }
    }
}

fn lerp(from: u8, to: u8, at: f32) -> u8 {
    (from as f32 + (to as f32 - from as f32) * at).round() as u8
}

fn blend(pixel: &mut Rgba<u8>, rgb: [u8; 3], coverage: f32) {
    for (component, ink) in pixel.0.iter_mut().zip(rgb) {
        *component = lerp(*component, ink, coverage);
    }
}

// Chinese, Japanese, Hindi... come from a system font, read only once such a text is drawn.
fn fallback_face(main: &impl Font, lang: &str, c: char) -> Option<&'static FontVec> {
    if main.glyph_id(c).0 == 0 && c != ' ' && omsi_ui::text::inter().glyph_id(c).0 != 0 {
        // (Saira has not every letter: Inter draws Greek and Cyrillic)
        return Some(omsi_ui::text::inter());
    }
    omsi_ui::text::needs_fallback(main, c)
        .then(|| omsi_ui::text::fallback_font_in(lang, c))
        .flatten()
}

/// Saira at a weight and a width.
fn saira(weight: f32, width: f32) -> FontVec {
    use ab_glyph::VariableFont;
    let mut f = FontVec::try_from_vec(SAIRA.to_vec()).expect("embedded BlueOmsi font");
    f.set_variation(b"wght", weight);
    f.set_variation(b"wdth", width);
    f
}

fn text_width(font: &FontVec, text: &str, size: f32) -> f32 {
    let scaled = font.as_scaled(size);
    omsi_ui::i18n::with_language(|lang| {
        text.chars()
            .map(|c| match fallback_face(font, lang, c) {
                Some(face) => face.as_scaled(size).h_advance(face.glyph_id(c)),
                None => scaled.h_advance(scaled.glyph_id(c)),
            })
            .sum()
    })
}

fn draw_text(
    image: &mut RgbaImage,
    font: &FontVec,
    text: &str,
    left: f32,
    baseline: f32,
    max_width: f32,
    size: f32,
    ink: [u8; 3],
) {
    draw_text_faded(image, font, text, left, baseline, max_width, size, ink, 1.0);
}

fn draw_text_faded(
    image: &mut RgbaImage,
    font: &FontVec,
    text: &str,
    left: f32,
    baseline: f32,
    max_width: f32,
    size: f32,
    ink: [u8; 3],
    opacity: f32,
) {
    let size = size.max(1.0);
    let inter = font.as_scaled(size);
    let right = left + max_width;
    omsi_ui::i18n::with_language(|lang| {
        let mut x = left;
        let mut previous = None;
        for ch in text.chars() {
            let advance = match fallback_face(font, lang, ch) {
                Some(face) => {
                    previous = None;
                    let id = face.glyph_id(ch);
                    draw_glyph(
                        image,
                        face.as_scaled(size),
                        id,
                        x,
                        right,
                        baseline,
                        ink,
                        opacity,
                    )
                }
                None => {
                    let id = inter.glyph_id(ch);
                    x += previous.map(|p| inter.kern(p, id)).unwrap_or(0.0);
                    previous = Some(id);
                    draw_glyph(image, inter, id, x, right, baseline, ink, opacity)
                }
            };
            let Some(advance) = advance else { break };
            x += advance;
        }
    });
}

fn draw_glyph<F: Font>(
    image: &mut RgbaImage,
    font: PxScaleFont<&F>,
    id: GlyphId,
    x: f32,
    right: f32,
    baseline: f32,
    ink: [u8; 3],
    opacity: f32,
) -> Option<f32> {
    let advance = font.h_advance(id);
    if x + advance > right {
        return None;
    }
    if let Some(glyph) =
        font.outline_glyph(id.with_scale_and_position(font.scale(), point(x, baseline)))
    {
        let bounds = glyph.px_bounds();
        glyph.draw(|gx, gy, coverage| {
            let px = bounds.min.x as i32 + gx as i32;
            let py = bounds.min.y as i32 + gy as i32;
            if px >= 0 && py >= 0 && (px as u32) < image.width() && (py as u32) < image.height() {
                blend(
                    image.get_pixel_mut(px as u32, py as u32),
                    ink,
                    coverage * opacity,
                );
            }
        });
    }
    Some(advance)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chinese_comes_from_a_system_font_not_inter_missing_glyph_box() {
        if omsi_ui::text::fallback_font('中').is_none() {
            return;
        }
        let inter = FontVec::try_from_vec(INTER.to_vec()).unwrap();
        let draw = |text| {
            let mut image = RgbaImage::new(64, 64);
            draw_text(&mut image, &inter, text, 4.0, 48.0, 60.0, 40.0, INK);
            image
        };
        assert_ne!(draw("中"), draw("\u{10FFFF}"));
    }

    #[test]
    fn phase_and_backend_labels_use_the_interface_translator() {
        let canvas = Canvas::with_tip_translator(|text| format!("localized {text}"));
        assert!(
            canvas
                .phase_labels
                .values()
                .all(|label| label.starts_with("LOCALIZED "))
        );
        assert!(
            canvas
                .backend_labels
                .iter()
                .all(|label| label.starts_with("LOCALIZED "))
        );
        assert_eq!(canvas.credit_template, format!("localized {CREDIT}"));
    }

    #[test]
    fn samples_the_timeline_at_30_hz_and_keeps_unequal_frame_durations() {
        let sprite = AnimatedLogo::new(
            RgbaImage::new(2, 1),
            vec![
                Frame {
                    x: 0,
                    y: 0,
                    width: 1,
                    height: 1,
                    duration_ms: 70,
                },
                Frame {
                    x: 1,
                    y: 0,
                    width: 1,
                    height: 1,
                    duration_ms: 130,
                },
            ],
        )
        .unwrap();
        let x = |ms| sprite.frame(Duration::from_millis(ms)).unwrap().0.frame.x;
        assert_eq!(x(90), 0);
        assert_eq!(x(100), 1);
        assert_eq!(x(199), 1);
        assert_eq!(x(200), 0);
    }
}

#[cfg(test)]
mod resolution_tests {
    use super::*;
    use crate::{Phase, Progress};

    #[test]
    fn canvas_keeps_the_window_pixel_size_at_720p() {
        let visual = LoadingVisualState {
            phase: Phase::Session,
            status: "Preparing the session".into(),
            detail: "Loading traffic".into(),
            progress: Progress::count(3, 6),
            backend: Some(GraphicsBackend::Vulkan),
        };
        let mut canvas = Canvas::new();
        assert_eq!(
            canvas
                .draw(
                    1280,
                    720,
                    false,
                    &visual,
                    Duration::ZERO,
                    std::time::Instant::now(),
                    None
                )
                .dimensions(),
            (1280, 720)
        );
    }

    #[test]
    fn sprite_edges_mix_alpha_without_sampling_other_frames() {
        let source =
            RgbaImage::from_raw(3, 1, vec![255, 139, 39, 255, 0, 0, 0, 0, 0, 255, 0, 255]).unwrap();
        let frame = Frame {
            x: 0,
            y: 0,
            width: 2,
            height: 1,
            duration_ms: 1,
        };
        let mut output = RgbaImage::from_pixel(3, 1, Rgba([0, 0, 0, 255]));
        blit(&mut output, &source, frame, 0.0, 0.0, 3.0, 1.0);
        assert_eq!(output.get_pixel(1, 0).0, [128, 70, 20, 255]);
        assert_eq!(output.get_pixel(2, 0).0, [0, 0, 0, 255]);
    }
}

#[cfg(test)]
mod blueomsi_preview {
    use super::*;
    /// The loading screen as a picture: `OPENOMSI_LOADING_PREVIEW=/dir cargo test -p
    /// omsi-loading -- --ignored loading_screen_preview`.
    #[test]
    #[ignore = "writes pictures to OPENOMSI_LOADING_PREVIEW"]
    fn loading_screen_preview() {
        let out = std::path::PathBuf::from(std::env::var_os("OPENOMSI_LOADING_PREVIEW").unwrap());
        let mut c = Canvas::new();
        let v = crate::LoadingVisualState {
            phase: crate::Phase::Map,
            status: "Loading the map".into(),
            detail: "Tiles 212 of 480 - Aachen".into(),
            progress: crate::Progress::Measured { done: 212, total: 480 },
            backend: Some(crate::GraphicsBackend::Vulkan),
        };
        let now = std::time::Instant::now();
        for (name, ms) in [("loading-a", 100u64), ("loading-b", 1050)] {
            c.draw(1920, 1080, true, &v, Duration::from_millis(ms), now, None);
            c.save(&out.join(format!("{name}.png"))).unwrap();
        }
    }
}

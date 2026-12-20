//! The original translated loading tips, timed independently of rendering.
use std::time::Duration;

pub const LOADING_TIPS: [&str; 10] = [
    "Ctrl+D puts you on duty; dispatch sends the first call soon after",
    "Ctrl+N forces a call right now, and the panel's list lets you pick one",
    "Ctrl+S pulls over the car ahead of you; step out with Ctrl+Shift+G and walk to the window",
    "Ask the driver questions: a lie turns red once the breath test or the search proves it",
    "Ctrl+O orders the driver out of the car, so you can search and cuff them",
    "Take a prisoner to the station on your navigator and stop there to book them in",
    "Ctrl+Y switches lights and siren on; the traffic makes way for you",
    "Ctrl+B calls for backup; it drives to you with lights and siren",
    "Ctrl+L is the speed gun: aim at the car ahead and write a ticket from the book",
    "Esc opens the menu: the options, saving and the photo mode",
];

pub(super) struct Tips {
    entries: Vec<String>,
    first: usize,
    key: Option<(usize, u32, u32)>,
    lines: Vec<String>,
}

impl Tips {
    pub(super) fn new(translate: fn(&str) -> String) -> Self {
        Self {
            entries: LOADING_TIPS.iter().map(|tip| translate(tip)).collect(),
            first: fastrand::usize(..LOADING_TIPS.len()),
            key: None,
            lines: Vec::new(),
        }
    }

    pub(super) fn layout(
        &mut self,
        elapsed: Duration,
        dimensions: (u32, u32),
        max_width: f32,
        measure: impl Fn(&str) -> f32,
    ) -> (&[String], f32) {
        let seconds = elapsed.as_secs_f64();
        let index = (self.first + (seconds / 6.0) as usize) % self.entries.len();
        let key = (index, dimensions.0, dimensions.1);
        if self.key != Some(key) {
            self.lines = wrap_tip(&self.entries[index], max_width, measure);
            self.key = Some(key);
        }
        let position = (seconds % 6.0) as f32;
        let opacity = (position / 0.4).min((6.0 - position) / 0.4).clamp(0.0, 1.0);
        (&self.lines, opacity)
    }
}

fn wrap_tip(text: &str, width: f32, measure: impl Fn(&str) -> f32) -> Vec<String> {
    if measure(text) <= width {
        return vec![text.to_owned()];
    }
    let end = text
        .char_indices()
        .find(|(i, ch)| measure(&text[..i + ch.len_utf8()]) > width)
        .map_or(text.len(), |(i, _)| i);
    let split = if text[end..].starts_with(char::is_whitespace) {
        end
    } else {
        text[..end]
            .rfind(char::is_whitespace)
            .filter(|index| *index > 0)
            .unwrap_or(end)
    };
    let first = text[..split].trim_end().to_owned();
    let mut second = text[split..].trim_start().to_owned();
    if measure(&second) > width {
        while !second.is_empty() && measure(&format!("{second}…")) > width {
            second.pop();
        }
        second.push('…');
    }
    vec![first, second]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tips_rotate_by_elapsed_time_and_keep_translations() {
        let mut tips = Tips::new(|text| format!("translated {text}"));
        tips.first = 0;
        let measure = |text: &str| text.chars().count() as f32;
        let (lines, opacity) = tips.layout(Duration::from_secs(1), (1280, 720), 1000.0, measure);
        assert_eq!(lines[0], format!("translated {}", LOADING_TIPS[0]));
        assert_eq!(opacity, 1.0);
        let (lines, opacity) = tips.layout(Duration::from_secs(6), (1280, 720), 1000.0, measure);
        assert_eq!(lines[0], format!("translated {}", LOADING_TIPS[1]));
        assert_eq!(opacity, 0.0);
        let (lines, _) = tips.layout(Duration::from_secs(6 * LOADING_TIPS.len() as u64 + 1), (1280, 720), 1000.0, measure);
        assert_eq!(lines[0], format!("translated {}", LOADING_TIPS[0]));
    }

    #[test]
    fn narrow_tips_wrap_and_clip_at_unicode_boundaries() {
        let measure = |text: &str| text.chars().count() as f32;
        let lines = wrap_tip("Uma dica comprida para o ônibus", 17.0, measure);
        assert_eq!(lines, ["Uma dica comprida", "para o ônibus"]);
        let lines = wrap_tip("請按這些按鍵開啟選單並顯示地圖", 5.0, measure);
        assert_eq!(lines.len(), 2);
        assert!(lines.iter().all(|line| measure(line) <= 5.0));
        assert!(lines[1].ends_with('…'));
    }
}

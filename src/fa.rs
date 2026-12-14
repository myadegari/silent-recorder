//! Persian text for a renderer without complex text shaping.
//!
//! egui draws characters left to right and does not join Arabic letters.
//! So each line is shaped into the Arabic presentation forms (the joined
//! letter shapes) and then put into visual order with the Unicode bidi
//! algorithm. The result is drawn as plain left-to-right text and looks
//! like normal Persian.

use unicode_bidi::{BidiInfo, Level};

/// Brackets that must flip when the run is drawn right to left.
fn mirror(c: char) -> char {
    match c {
        '(' => ')',
        ')' => '(',
        '[' => ']',
        ']' => '[',
        '{' => '}',
        '}' => '{',
        '<' => '>',
        '>' => '<',
        '«' => '»',
        '»' => '«',
        _ => c,
    }
}

/// Converts one logical Persian string into text that egui can draw.
pub fn visual(text: &str) -> String {
    text.split('\n').map(visual_line).collect::<Vec<_>>().join("\n")
}

/// Like [`visual`], but also breaks long lines at spaces first.
/// egui wraps the visual string, and a reversed line would wrap in reverse
/// order, so the break points are chosen here, in logical order.
pub fn visual_wrapped(text: &str, max_chars: usize) -> String {
    let mut out: Vec<String> = Vec::new();
    for logical_line in text.split('\n') {
        for line in wrap_logical(logical_line, max_chars) {
            out.push(visual(&line));
        }
    }
    out.join("\n")
}

fn wrap_logical(line: &str, max_chars: usize) -> Vec<String> {
    let mut lines: Vec<String> = Vec::new();
    let mut current: Vec<&str> = Vec::new();
    let mut used = 0;
    for word in line.split_whitespace() {
        let width = word.chars().count();
        let extra = if current.is_empty() { 0 } else { 1 };
        if !current.is_empty() && used + extra + width > max_chars {
            lines.push(current.join(" "));
            current.clear();
            used = 0;
        }
        used += if current.is_empty() { width } else { width + 1 };
        current.push(word);
    }
    if !current.is_empty() {
        lines.push(current.join(" "));
    }
    if lines.is_empty() {
        lines.push(String::new());
    }
    lines
}

fn visual_line(line: &str) -> String {
    if line.is_empty() {
        return String::new();
    }
    let shaped = arabic::reshape(line, arabic::Direction::Logical);
    let info = BidiInfo::new(&shaped, Some(Level::rtl()));
    let Some(para) = info.paragraphs.first() else {
        return shaped;
    };
    let mut out = String::new();
    let (levels, runs) = info.visual_runs(para, para.range.clone());
    for range in runs {
        // `levels` is per byte, so the first byte of the run gives its level.
        let level = levels[range.start];
        let chars: Vec<char> = shaped[range].chars().collect();
        if level.is_rtl() {
            for c in chars.iter().rev() {
                out.push(mirror(*c));
            }
        } else {
            out.extend(chars);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_presentation(c: char) -> bool {
        ('\u{FE70}'..='\u{FEFC}').contains(&c)
    }

    #[test]
    fn letters_are_joined_and_reversed() {
        // Four letters, but lam-alef becomes one glyph. The result is in
        // visual order, so the last letter of the word comes first.
        let out = visual("سلام");
        assert_eq!(out.chars().count(), 3);
        assert!(out.chars().all(is_presentation), "not shaped: {out}");
        assert_eq!(out, "ﻡﻼﺳ");
    }

    #[test]
    fn words_are_reversed_for_display() {
        // "اب" must come out as "با" shapes, first letter last.
        let out = visual("اب");
        let chars: Vec<char> = out.chars().collect();
        assert_eq!(chars.len(), 2);
        assert_eq!(chars[0], '\u{FE8F}', "first visual char should be beh: {out}");
    }

    #[test]
    fn latin_and_numbers_keep_their_order() {
        assert_eq!(visual("480p"), "480p");
        let mixed = visual("کیفیت 1080p");
        assert!(mixed.contains("1080p"), "digits broke: {mixed}");
        assert!(mixed.chars().any(is_presentation));
    }

    #[test]
    fn long_text_wraps_in_reading_order() {
        let out = visual_wrapped("یک دو سه چهار پنج شش هفت هشت نه ده", 12);
        let lines: Vec<&str> = out.lines().collect();
        assert!(lines.len() > 1);
        // The first word stays on the first line.
        let first = visual("یک");
        assert!(lines[0].ends_with(&first), "first line: {:?}", lines[0]);
    }

    #[test]
    fn multiline_keeps_line_breaks() {
        let out = visual("خط اول\nخط دوم");
        assert_eq!(out.lines().count(), 2);
    }
}

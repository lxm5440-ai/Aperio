#[derive(Debug, Clone, Default)]
/// Splits cleaned TTS text into sentence-sized segments so the first
/// sentence can be synthesized and played while later ones queue.
pub struct TtsSegmenter;

impl TtsSegmenter {
    /// Sentence-first segmentation: break at sentence punctuation once
    /// the current segment is long enough to speak (~24 chars), never
    /// exceed `maxChars` (hard cap), and keep short replies whole.
    pub fn segment(text: &str, maxChars: usize) -> Vec<String> {
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return Vec::new();
        }
        let cap = if maxChars == 0 { 120 } else { maxChars.min(240) };
        let mut result = Vec::new();
        let mut current = String::new();
        let mut currentLen = 0usize;
        for ch in trimmed.chars() {
            current.push(ch);
            currentLen += 1;
            let sentenceEnd = matches!(ch, '。' | '！' | '？' | '!' | '?' | '；' | ';' | '\n');
            if (sentenceEnd && currentLen >= 24) || currentLen >= cap {
                let seg = current.trim().to_string();
                if !seg.is_empty() { result.push(seg); }
                current.clear();
                currentLen = 0;
            }
        }
        let tail = current.trim();
        if !tail.is_empty() {
            result.push(tail.to_string());
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_at_sentences_for_first_audio() {
        let text = "罗甸到三都县驾车大约一百六十四公里，预计一小时五十九分到达。过路费大约一百四十元，备选路线更便宜但慢半小时。";
        let segs = TtsSegmenter::segment(text, 4000);
        assert!(segs.len() >= 2, "{segs:?}");
        assert!(segs[0].ends_with('。'));
    }

    #[test]
    fn short_reply_stays_whole() {
        assert_eq!(TtsSegmenter::segment("好的。", 4000), vec!["好的。".to_string()]);
    }
}

//! How well a text matches what was typed, and what the user picked before.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

/// Lowercase without accents, so "camara" finds "Cámara".
pub fn fold(s: &str) -> String {
    if s.is_ascii() {
        return s.to_ascii_lowercase();
    }
    s.chars()
        .flat_map(char::to_lowercase)
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c)) // combining accents
        .map(|c| match c {
            'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
            'ç' | 'ć' | 'č' => 'c',
            'è'..='ë' | 'ē' | 'ė' | 'ę' | 'ě' => 'e',
            'ì'..='ï' | 'ī' | 'į' | 'ı' => 'i',
            'ñ' | 'ń' | 'ň' => 'n',
            'ò'..='ö' | 'ø' | 'ō' | 'ő' => 'o',
            'ś' | 'š' | 'ş' => 's',
            'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
            'ý' | 'ÿ' => 'y',
            'ź' | 'ż' | 'ž' => 'z',
            c => c,
        })
        .collect()
}

fn is_separator(c: char) -> bool {
    matches!(c, ' ' | '-' | '_' | '.' | '/' | ':' | '(' | '\u{a0}')
}

/// First letters of the words of `target`. With `humps`, "LibreOffice" is two words.
fn initials(target: &str, humps: bool) -> String {
    let mut prev = ' ';
    let mut out = String::new();
    for c in target.chars() {
        if c.is_alphanumeric() && (is_separator(prev) || (humps && prev.is_lowercase() && c.is_uppercase())) {
            out.push(c);
        }
        prev = c;
    }
    fold(&out)
}

/// From this score on the typed text stands in the target as it is, or as its initials.
/// Below are letters that only occur in the right order.
pub const DIRECT: i32 = 500;
/// Letters in the right order in a short name that starts with the first of them.
const LOOSE: i32 = 430;
/// Letters in the right order anywhere. In a long text that means little.
const SCATTERED_MAX: i32 = 200;

/// 0: no match. 1000: the same text.
pub fn fuzzy_score(query: &str, target: &str) -> i32 {
    let q = fold(query.trim());
    let t = fold(target);
    if q.is_empty() {
        return 1;
    }
    if q == t {
        return 1000;
    }
    if t.starts_with(&q) {
        return 820 - (t.len().saturating_sub(q.len())).min(100) as i32;
    }
    let at_word = |i: usize| t[..i].chars().next_back().is_none_or(is_separator);
    if let Some((idx, _)) = t.match_indices(&q).find(|(i, _)| at_word(*i)) {
        return (700 - idx.min(600) as i32).max(1);
    }
    let q_chars: Vec<char> = q.chars().collect();
    // "code visual", "left window": every word begins a word of the target.
    if q.contains(' ') {
        let words: Vec<&str> = t.split(is_separator).filter(|w| !w.is_empty()).collect();
        if q.split_whitespace().all(|w| words.iter().any(|t| t.starts_with(w))) {
            return 660;
        }
    } else if q_chars.len() >= 2 {
        // "vsc": Visual Studio Code
        let best = [false, true].map(|humps| initials(target, humps));
        if best.contains(&q) {
            return 640;
        }
        if best.iter().any(|i| i.starts_with(&q)) {
            return 610;
        }
    }
    if let Some(idx) = t.find(&q) {
        // Two letters in the middle of a word are next to nothing ("ff" in "Office").
        let base = if q_chars.len() <= 2 { 380 } else { 620 };
        return (base - idx.min(600) as i32).max(1);
    }
    let mut qi = 0usize;
    let mut score = 0i32;
    let mut streak = 0i32;
    let mut prev_c = ' ';
    let mut last = 0usize;
    for (i, ch) in t.chars().enumerate() {
        if qi < q_chars.len() && ch == q_chars[qi] {
            qi += 1;
            last = i;
            streak += 1;
            score += 18 + streak * 6 + if is_separator(prev_c) { 20 } else { 0 };
        } else {
            streak = 0;
        }
        prev_c = ch;
    }
    if qi < q_chars.len() {
        return 0;
    }
    // "ff": Firefox
    let skipped = (last + 1 - q_chars.len()) as i32;
    if t.starts_with(q_chars[0]) && skipped <= 30 && t.len() <= 60 {
        return LOOSE - 4 * skipped;
    }
    score.min(SCATTERED_MAX)
}

/// Score of a word that describes something, such as a keyword: only for what it begins
/// with. Both texts are folded already, because there are thousands of these.
pub fn hint_score(query: &str, hint: &str) -> i32 {
    if query.is_empty() {
        return 0;
    }
    if query == hint {
        return 1000;
    }
    let at_word = |i: usize| hint[..i].chars().next_back().is_none_or(is_separator);
    match hint.match_indices(query).map(|(i, _)| i).find(|i| at_word(*i)) {
        Some(0) => 820 - (hint.len() - query.len()).min(100) as i32,
        Some(i) => (700 - i.min(600) as i32).max(1),
        None => 0,
    }
}

/// Score of a name with a typing mistake in it, for a text that does not match otherwise:
/// one wrong, missing, extra or swapped letter, two from eight letters on. The rest of
/// the name may still be missing ("chorm" finds "Google Chrome").
pub fn typo_score(query: &str, target: &str) -> i32 {
    let q: Vec<char> = fold(query.trim()).chars().collect();
    if !(4..=24).contains(&q.len()) {
        return 0;
    }
    let allowed = if q.len() >= 8 { 2 } else { 1 };
    let t: Vec<char> = fold(target).chars().take(80).collect();
    let mut best = allowed + 1;
    for start in 0..t.len() {
        if start > 0 && !is_separator(t[start - 1]) {
            continue;
        }
        let word = &t[start..t.len().min(start + q.len() + allowed)];
        // The first letter is rarely the wrong one, but may be swapped with the second.
        let swapped = word.len() > 1 && word[0] == q[1] && word[1] == q[0];
        if word.first() == Some(&q[0]) || swapped {
            best = best.min(prefix_distance(&q, word));
        }
    }
    if best > allowed { 0 } else { 300 - 60 * best as i32 }
}

/// Fewest edits that turn `q` into the beginning of `t`; swapping two neighbours is one.
fn prefix_distance(q: &[char], t: &[char]) -> usize {
    let mut before: Vec<usize> = Vec::new();
    let mut prev: Vec<usize> = (0..=t.len()).collect();
    for i in 1..=q.len() {
        let mut row = vec![i; t.len() + 1];
        for j in 1..=t.len() {
            row[j] = (prev[j - 1] + (q[i - 1] != t[j - 1]) as usize).min(prev[j] + 1).min(row[j - 1] + 1);
            if i > 1 && j > 1 && q[i - 1] == t[j - 2] && q[i - 2] == t[j - 1] {
                row[j] = row[j].min(before[j - 2] + 1);
            }
        }
        before = std::mem::replace(&mut prev, row);
    }
    prev.into_iter().min().unwrap_or(q.len())
}

const MAX_ITEMS: usize = 300;
const MAX_QUERIES: usize = 300;
const MAX_PICKS: usize = 5;
const MAX_QUERY_LEN: usize = 32;
const MAX_FILE: u64 = 1 << 20;
/// A pick counts half after this many seconds.
const HALF_LIFE: f64 = 30.0 * 86400.0;

/// How often something was used, fading with time.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq)]
struct Use {
    weight: f64,
    at: i64,
}

impl Use {
    fn now(&self, now: i64) -> f64 {
        // A time in the future (a clock that was wrong) counts as now.
        let age = now.saturating_sub(self.at).max(0) as f64;
        self.weight * 0.5f64.powf(age / HALF_LIFE)
    }
    fn add(&mut self, now: i64) {
        *self = Use { weight: self.now(now) + 1.0, at: now };
    }
    fn sane(&self) -> bool {
        self.weight.is_finite() && (0.0..=1000.0).contains(&self.weight)
    }
}

/// What the user picked, and for which typed text. Stays on this machine.
#[derive(Debug, Default, Serialize, Deserialize)]
pub struct History {
    #[serde(default)]
    items: BTreeMap<String, Use>,
    #[serde(default)]
    queries: BTreeMap<String, BTreeMap<String, Use>>,
    #[serde(skip)]
    path: PathBuf,
}

impl History {
    /// A missing, broken or huge file is an empty history. `seed` (use counts of an older
    /// version) is read only when there is no file yet.
    pub fn load(path: &Path, seed: impl FnOnce() -> Vec<(String, i32)>, now: i64) -> Self {
        let mut h = match fs::metadata(path) {
            Err(_) => {
                let items = seed()
                    .into_iter()
                    .filter(|(_, n)| *n > 0)
                    .map(|(id, n)| (id, Use { weight: n.min(10) as f64, at: now }));
                Self { items: items.collect(), ..Default::default() }
            }
            Ok(m) if m.is_file() && m.len() <= MAX_FILE => {
                fs::read(path).ok().and_then(|b| serde_json::from_slice::<Self>(&b).ok()).unwrap_or_default()
            }
            Ok(_) => Self::default(),
        };
        h.path = path.to_path_buf();
        h.items.retain(|_, u| u.sane());
        h.queries.retain(|_, picks| {
            picks.retain(|_, u| u.sane());
            !picks.is_empty()
        });
        h.trim(now);
        h
    }

    fn key(query: &str) -> String {
        fold(query).split_whitespace().collect::<Vec<_>>().join(" ")
    }

    /// The user ran `id` after typing `query`.
    pub fn pick(&mut self, query: &str, id: &str, now: i64) {
        self.items.entry(id.into()).or_insert(Use { weight: 0.0, at: now }).add(now);
        let q = Self::key(query);
        if !q.is_empty() && q.chars().count() <= MAX_QUERY_LEN {
            let picks = self.queries.entry(q).or_default();
            // Whoever changes their mind should not have to outvote months of habit.
            for (other, u) in picks.iter_mut() {
                if other != id {
                    u.weight *= 0.5;
                }
            }
            picks.entry(id.into()).or_insert(Use { weight: 0.0, at: now }).add(now);
        }
        self.trim(now);
    }

    fn trim(&mut self, now: i64) {
        fn keep<V>(map: &mut BTreeMap<String, V>, max: usize, worth: impl Fn(&V) -> f64) {
            while map.len() > max {
                let Some(least) = map.iter().min_by(|a, b| worth(a.1).total_cmp(&worth(b.1))).map(|e| e.0.clone())
                else {
                    return;
                };
                map.remove(&least);
            }
        }
        for picks in self.queries.values_mut() {
            keep(picks, MAX_PICKS, |u| u.now(now));
        }
        keep(&mut self.items, MAX_ITEMS, |u| u.now(now));
        keep(&mut self.queries, MAX_QUERIES, |p| p.values().map(|u| u.now(now)).sum());
    }

    /// 0 to 150: used often and lately.
    pub fn habit(&self, id: &str, now: i64) -> i32 {
        self.items.get(id).map_or(0, |u| {
            let w = u.now(now);
            (150.0 * w / (w + 4.0)) as i32
        })
    }

    /// 0 to 650: picked before for this text, or for one that it begins or continues.
    pub fn learned(&self, query: &str, id: &str, now: i64) -> i32 {
        let q = Self::key(query);
        if q.is_empty() {
            return 0;
        }
        let share = |picks: &BTreeMap<String, Use>, max: f64| {
            let Some(w) = picks.get(id).map(|u| u.now(now)) else { return 0.0 };
            let total: f64 = picks.values().map(|u| u.now(now)).sum();
            // One pick is a strong hint, three are a habit; a pick that faded is neither.
            if total > 0.0 { max * w / total * (w.min(3.0) + 3.0).min(w * 4.0) / 6.0 } else { 0.0 }
        };
        let exact = self.queries.get(&q).map_or(0.0, |p| share(p, 650.0));
        let longer = self
            .queries
            .range(q.clone()..)
            .take_while(|(k, _)| k.starts_with(&q))
            .filter(|(k, _)| **k != q)
            .map(|(_, p)| share(p, 200.0))
            .fold(0.0, f64::max);
        let shorter = q
            .char_indices()
            .skip(1)
            .filter_map(|(i, _)| self.queries.get(&q[..i]))
            .map(|p| share(p, 150.0))
            .fold(0.0, f64::max);
        exact.max(longer).max(shorter) as i32
    }

    /// Ids used at least twice lately, the most used first.
    pub fn favourites_of_late(&self, now: i64) -> Vec<&str> {
        let mut list: Vec<(f64, &str)> =
            self.items.iter().map(|(id, u)| (u.now(now), id.as_str())).filter(|(w, _)| *w >= 1.5).collect();
        list.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(b.1)));
        list.into_iter().map(|(_, id)| id).collect()
    }

    /// Replaces the file in one step. It tells what the user does: readable only by them.
    pub fn save(&self) -> std::io::Result<()> {
        if let Some(dir) = self.path.parent() {
            fs::create_dir_all(dir)?;
        }
        let tmp = self.path.with_extension("tmp");
        let mut f = fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&tmp)?;
        f.set_permissions(fs::Permissions::from_mode(0o600))?;
        f.write_all(&serde_json::to_vec(self)?)?;
        drop(f);
        fs::rename(&tmp, &self.path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAY: i64 = 86400;
    const NOW: i64 = 1_800_000_000;

    /// The names ordered as a search would show them, without those that do not match.
    fn order<'a>(q: &str, names: &[&'a str]) -> Vec<&'a str> {
        let mut v: Vec<_> = names.iter().map(|n| (fuzzy_score(q, n), *n)).filter(|x| x.0 > 0).collect();
        v.sort_by_key(|x| std::cmp::Reverse(x.0));
        v.into_iter().map(|x| x.1).collect()
    }

    #[test]
    fn short_forms_find_the_right_name() {
        let apps = [
            "LibreOffice Writer", "Firefox", "Visual Studio Code", "GNU Image Manipulation Program", "Files",
            "Volume Mixer Sound Control", "Cámara", "System Monitor", "Calculator",
        ];
        for (q, want) in [
            ("ff", "Firefox"), ("ffx", "Firefox"), ("vsc", "Visual Studio Code"), ("lo", "LibreOffice Writer"),
            ("low", "LibreOffice Writer"), ("lw", "LibreOffice Writer"), ("gimp", "GNU Image Manipulation Program"),
            ("camara", "Cámara"), ("code visual", "Visual Studio Code"), ("fi", "Files"), ("mon", "System Monitor"),
            ("calc", "Calculator"),
        ] {
            assert_eq!(order(q, &apps).first(), Some(&want), "{q}: {:?}", order(q, &apps));
        }
    }

    #[test]
    fn scattered_letters_never_beat_a_real_match() {
        let title = "Firefox: how to configure a very long window title, second edition";
        assert!(fuzzy_score("fce", title) <= SCATTERED_MAX);
        assert!(fuzzy_score("title", title) >= DIRECT);
        assert!(fuzzy_score("ff", "Firefox") < DIRECT && fuzzy_score("ff", "Firefox") > SCATTERED_MAX);
        assert_eq!([hint_score("brow", "web browser"), hint_score("rows", "web browser")], [696, 0]);
        assert_eq!([hint_score("video", "video"), hint_score("", "x")], [1000, 0]);
        // Text of any alphabet, and separators of more than one byte, are cut at characters.
        assert!(fuzzy_score("b", "ñ\u{a0}b") > 600);
        assert_eq!(fuzzy_score("настройки", "Настройки"), 1000);
    }

    #[test]
    fn typing_mistakes_are_forgiven_only_when_small() {
        for (q, t) in [
            ("firfeox", "Firefox"), ("chorme", "Google Chrome"), ("chorm", "Google Chrome"), ("spotfy", "Spotify"),
            ("calulcator", "Calculator"), ("disocrd", "Discord"), ("camera", "Cámara"), ("ghosttu", "Ghostty"),
            ("ifrefox", "Firefox"),
        ] {
            assert!(typo_score(q, t) > 0, "{q} / {t}");
        }
        for (q, t) in [("fir", "far"), ("slack", "Files"), ("mail", "Calculator"), ("", "x"), ("firefox", ""), ("music", "Magic")] {
            assert_eq!(typo_score(q, t), 0, "{q} / {t}");
        }
        assert!(typo_score("firfeox", "Firefox") < LOOSE);
    }

    #[test]
    fn a_pick_is_remembered_for_its_query_and_fades() {
        let mut h = History::default();
        h.pick("Té", "app:telegram", NOW);
        assert!(h.learned("te", "app:telegram", NOW) > 400);
        assert_eq!(h.learned("te", "app:terminal", NOW), 0);
        // On the way to it, and one letter further, it is a hint.
        for q in ["t", "tel"] {
            assert!((50..=200).contains(&h.learned(q, "app:telegram", NOW)), "{q}");
        }
        assert_eq!(h.learned("x", "app:telegram", NOW), 0);
        assert_eq!(h.learned("", "app:telegram", NOW), 0);
        assert!(h.learned("te", "app:telegram", NOW + 400 * DAY) < 10);
        // A habit of months gives way to a new one after a few picks.
        for _ in 0..30 {
            h.pick("te", "app:telegram", NOW);
        }
        for _ in 0..4 {
            h.pick("te", "app:terminal", NOW + DAY);
        }
        let at = NOW + DAY;
        assert!(h.learned("te", "app:terminal", at) > h.learned("te", "app:telegram", at));
        // How often something is used at all is another matter.
        assert!(h.habit("app:telegram", at) > h.habit("app:terminal", at));
        assert_eq!(h.favourites_of_late(at), ["app:telegram", "app:terminal"]);
    }

    #[test]
    fn history_file_is_bounded_private_and_may_be_garbage() {
        let d = std::env::temp_dir().join(format!("tinycast-history-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        let p = d.join("deep/history.json");
        let none = || panic!("the old counts are read once");
        let mut h = History::load(&p, || vec![("app:a".into(), 500), ("app:b".into(), -1)], NOW);
        assert!(h.habit("app:a", NOW) > 100 && h.habit("app:b", NOW) == 0);
        for i in 0..2000 {
            h.pick(&format!("q{i}"), &format!("app:{i}"), NOW + i);
            h.pick("same", &format!("app:{i}"), NOW + i);
        }
        h.pick(&"long".repeat(50), "app:z", NOW + 3000);
        h.save().unwrap();
        assert_eq!(fs::metadata(&p).unwrap().permissions().mode() & 0o777, 0o600);
        assert!(fs::metadata(&p).unwrap().len() < 100_000);
        let back = History::load(&p, none, NOW + 3000);
        assert!(back.items.len() <= MAX_ITEMS && back.queries.len() <= MAX_QUERIES);
        assert!(back.queries.values().all(|p| p.len() <= MAX_PICKS));
        assert!(back.learned("q1999", "app:1999", NOW + 3000) > 400);
        assert!(back.queries.keys().all(|k| k.len() <= MAX_QUERY_LEN));

        for bad in ["", "{", "[]", "null", r#"{"items":{"a":3}}"#, "\u{0}\u{0}\u{0}"] {
            fs::write(&p, bad).unwrap();
            let mut h = History::load(&p, none, NOW);
            assert_eq!(h.learned("x", "a", NOW), 0);
            h.pick("x", "a", NOW);
            h.save().unwrap();
            assert!(History::load(&p, none, NOW).learned("x", "a", NOW) > 0, "{bad:?}");
        }
        // Values no clock and no counter can produce.
        fs::write(&p, r#"{"items":{"a":{"weight":-5,"at":0},"b":{"weight":1e300,"at":0},"c":{"weight":2,"at":9223372036854775807}}}"#).unwrap();
        let h = History::load(&p, none, NOW);
        assert_eq!((h.habit("a", NOW), h.habit("b", NOW), h.habit("c", NOW)), (0, 0, 50));
        let _ = fs::remove_dir_all(&d);
    }
}

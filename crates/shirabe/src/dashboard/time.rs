//! UTC times as the document writes them.
//!
//! A [`Timestamp`] is parsed from an RFC 3339 time koto recorded (any
//! offset, any fraction) and always written in UTC to the second with a `Z`:
//! `2026-11-01T09:05:00Z`. Two times compare by their full precision, so the
//! produced-key tie rule sees a millisecond's difference.

use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Serialize, Serializer};

/// A UTC instant.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Timestamp {
    secs: i64,
    nanos: u32,
}

impl Timestamp {
    /// The producer's clock now.
    pub fn now() -> Timestamp {
        Timestamp::from_system(SystemTime::now())
    }

    /// The instant a [`SystemTime`] names.
    pub fn from_system(t: SystemTime) -> Timestamp {
        match t.duration_since(UNIX_EPOCH) {
            Ok(d) => Timestamp {
                secs: d.as_secs() as i64,
                nanos: d.subsec_nanos(),
            },
            Err(e) => {
                let d = e.duration();
                let mut secs = -(d.as_secs() as i64);
                let mut nanos = 0;
                if d.subsec_nanos() > 0 {
                    secs -= 1;
                    nanos = 1_000_000_000 - d.subsec_nanos();
                }
                Timestamp { secs, nanos }
            }
        }
    }

    /// Seconds since the Unix epoch.
    pub fn unix_seconds(self) -> i64 {
        self.secs
    }

    /// The instant `secs` seconds after this one (before it when negative).
    pub fn plus_seconds(self, secs: i64) -> Timestamp {
        Timestamp {
            secs: self.secs + secs,
            nanos: self.nanos,
        }
    }

    /// Parse an RFC 3339 time: `YYYY-MM-DDTHH:MM:SS`, an optional fraction,
    /// then `Z` or an offset `+HH:MM` / `-HH:MM`. `None` for anything else.
    pub fn parse(text: &str) -> Option<Timestamp> {
        let b = text.as_bytes();
        if b.len() < 20 {
            return None;
        }
        let num = |from: usize, len: usize| -> Option<i64> {
            let s = b.get(from..from + len)?;
            if !s.iter().all(u8::is_ascii_digit) {
                return None;
            }
            std::str::from_utf8(s).ok()?.parse().ok()
        };
        let year = num(0, 4)?;
        let month = num(5, 2)?;
        let day = num(8, 2)?;
        let hour = num(11, 2)?;
        let minute = num(14, 2)?;
        let second = num(17, 2)?;
        if b[4] != b'-' || b[7] != b'-' || !matches!(b[10], b'T' | b't') {
            return None;
        }
        if b[13] != b':' || b[16] != b':' {
            return None;
        }
        if !(1..=12).contains(&month)
            || day < 1
            || day > days_in_month(year, month)
            || hour > 23
            || minute > 59
            || second > 60
        {
            return None;
        }
        let mut i = 19;
        let mut nanos: u32 = 0;
        if b.get(i) == Some(&b'.') {
            i += 1;
            let start = i;
            while i < b.len() && b[i].is_ascii_digit() {
                i += 1;
            }
            let frac = &b[start..i];
            if frac.is_empty() {
                return None;
            }
            let mut n: u32 = 0;
            for (k, d) in frac.iter().take(9).enumerate() {
                n += u32::from(d - b'0') * 10u32.pow(8 - k as u32);
            }
            nanos = n;
        }
        let offset_secs = match b.get(i) {
            Some(b'Z') | Some(b'z') if i + 1 == b.len() => 0,
            Some(sign @ (b'+' | b'-')) if i + 6 == b.len() && b[i + 3] == b':' => {
                let oh = num(i + 1, 2)?;
                let om = num(i + 4, 2)?;
                if oh > 23 || om > 59 {
                    return None;
                }
                let o = oh * 3600 + om * 60;
                if *sign == b'+' {
                    o
                } else {
                    -o
                }
            }
            _ => return None,
        };
        let days = days_from_civil(year, month, day);
        let secs = days * 86_400 + hour * 3600 + minute * 60 + second - offset_secs;
        Some(Timestamp { secs, nanos })
    }

    /// The time as the document writes it: UTC, to the second, with `Z`.
    pub fn to_rfc3339(self) -> String {
        let days = self.secs.div_euclid(86_400);
        let rem = self.secs.rem_euclid(86_400);
        let (y, m, d) = civil_from_days(days);
        format!(
            "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
            rem / 3600,
            (rem % 3600) / 60,
            rem % 60
        )
    }
}

impl std::fmt::Display for Timestamp {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.to_rfc3339())
    }
}

impl Serialize for Timestamp {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.to_rfc3339())
    }
}

fn is_leap(y: i64) -> bool {
    (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

fn days_in_month(y: i64, m: i64) -> i64 {
    match m {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 if is_leap(y) => 29,
        2 => 28,
        _ => 0,
    }
}

/// Days from 1970-01-01 to the civil date (Howard Hinnant's algorithm).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// The civil date `z` days from 1970-01-01.
fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (if m <= 2 { y + 1 } else { y }, m, d)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_koto_time_is_written_in_utc_to_the_second() {
        let t = Timestamp::parse("2026-11-01T09:05:00.123Z").unwrap();
        assert_eq!(t.to_rfc3339(), "2026-11-01T09:05:00Z");
        let t = Timestamp::parse("2026-11-01T11:05:00+02:00").unwrap();
        assert_eq!(t.to_rfc3339(), "2026-11-01T09:05:00Z");
        let t = Timestamp::parse("2024-02-29T23:59:59-00:30").unwrap();
        assert_eq!(t.to_rfc3339(), "2024-03-01T00:29:59Z");
        assert_eq!(
            Timestamp::parse("1970-01-01T00:00:00Z")
                .unwrap()
                .unix_seconds(),
            0
        );
    }

    #[test]
    fn times_compare_at_full_precision() {
        let a = Timestamp::parse("2026-11-01T09:05:00.001Z").unwrap();
        let b = Timestamp::parse("2026-11-01T09:05:00.002Z").unwrap();
        assert!(a < b);
        assert_eq!(a.to_rfc3339(), b.to_rfc3339());
    }

    #[test]
    fn malformed_times_do_not_parse() {
        for bad in [
            "",
            "2026-11-01",
            "2026-11-01 09:05:00Z",
            "2026-13-01T09:05:00Z",
            "2026-02-30T09:05:00Z",
            "2026-11-01T09:05:00",
            "2026-11-01T09:05:00.Z",
            "2026-11-01T09:05:00+0200",
            "2026-11-01T09:05:00Zjunk",
        ] {
            assert_eq!(Timestamp::parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn now_round_trips_through_its_text() {
        let now = Timestamp::now();
        let back = Timestamp::parse(&now.to_rfc3339()).unwrap();
        assert_eq!(back.unix_seconds(), now.unix_seconds());
        assert_eq!(
            Timestamp::from_system(UNIX_EPOCH - std::time::Duration::from_millis(1500))
                .to_rfc3339(),
            "1969-12-31T23:59:58Z"
        );
    }
}

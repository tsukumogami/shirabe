//! Placing the question guard's fixture records
//! (`hooks/testdata/question-guard/`) for a test: their `TIME-NOW` timestamp
//! marker is stamped with a time near the test's clock, and `TIME-OLD` with
//! one long before it.
#![allow(dead_code)]

use std::path::Path;

/// A time in the record's own form (`YYYY-MM-DDTHH:MM:SS.fffZ`, UTC).
pub fn stamp(ms: i64) -> String {
    let days = ms.div_euclid(86_400_000);
    let rem = ms.rem_euclid(86_400_000);
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{:03}Z",
        rem / 3_600_000,
        rem / 60_000 % 60,
        rem / 1000 % 60,
        rem % 1000
    )
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as i64
}

/// Copies a fixture record to `to`, `TIME-NOW` stamped as `now`.
pub fn place_record_at(from: &Path, to: &Path, now: i64) {
    let raw = std::fs::read_to_string(from).unwrap();
    let out = raw
        .replace(
            r#""timestamp":"TIME-NOW""#,
            &format!(r#""timestamp":"{}""#, stamp(now)),
        )
        .replace(
            r#""timestamp":"TIME-OLD""#,
            r#""timestamp":"2001-01-01T00:00:00.000Z""#,
        );
    std::fs::write(to, out).unwrap();
}

/// Copies a fixture record to `to`, `TIME-NOW` stamped as the current time.
pub fn place_record(from: &Path, to: &Path) {
    place_record_at(from, to, now_ms());
}

/// A message typed into a session while a turn is running, as the harness
/// records it: not a `user` entry but an `attachment` entry of type
/// `queued_command`, its origin nested under `attachment`, with a top-level
/// `timestamp`. `attachment` is the attachment object without its `type`,
/// which this adds; `at` is the time in the record's own form. Compact JSON,
/// one line, as the harness writes it.
pub fn queued_command(attachment: serde_json::Value, at: &str) -> String {
    let mut a = attachment;
    let obj = a.as_object_mut().expect("attachment is an object");
    obj.insert("type".into(), "queued_command".into());
    obj.entry("prompt")
        .or_insert_with(|| "QUEUED-TEXT-1".into());
    obj.entry("commandMode").or_insert_with(|| "prompt".into());
    obj.entry("timestamp").or_insert_with(|| at.into());
    serde_json::json!({
        "parentUuid": "QUEUED-ID-1",
        "isSidechain": false,
        "attachment": a,
        "type": "attachment",
        "uuid": "QUEUED-ID-2",
        "timestamp": at,
        "renderedRole": "system",
        "userType": "external",
        "entrypoint": "cli",
    })
    .to_string()
}

/// Places a fixture record as `place_record` does, then appends `lines`, so
/// they sit after the turn the fixture's input names, as messages typed
/// while that turn ran.
pub fn place_record_with(from: &Path, to: &Path, lines: &[String]) {
    place_record(from, to);
    let mut out = std::fs::read_to_string(to).unwrap();
    if !out.ends_with('\n') {
        out.push('\n');
    }
    for l in lines {
        out.push_str(l);
        out.push('\n');
    }
    std::fs::write(to, out).unwrap();
}

//! The JSON renderer: the bytes `--json` prints and a loopback backend
//! would serve unchanged.

use super::redact::Published;

/// `doc` as one line of JSON followed by a newline. The keys come in the
/// order the document types declare them, which is the reference page's.
pub fn to_bytes(doc: &Published) -> Result<Vec<u8>, serde_json::Error> {
    let mut out = serde_json::to_vec(doc)?;
    out.push(b'\n');
    Ok(out)
}

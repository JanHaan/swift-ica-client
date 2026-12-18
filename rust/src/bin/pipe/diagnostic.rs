//! One bounded failure line. Never retain error objects, payloads, input,
//! peer strings or launch fields. Protocol labels come from static literals.
use std::io::ErrorKind;

pub struct Diagnostic {
    pub(super) phase: &'static str,
    pub(super) progress: &'static str,
    pub(super) layer: &'static str,
    pub(super) reason: Option<&'static str>,
    pub(super) framing: Option<&'static str>,
    pub(super) opcode: Option<u8>,
}

impl Diagnostic {
    pub(super) fn new() -> Self {
        Self {
            phase: "setup",
            progress: "start",
            layer: "ica",
            reason: None,
            opcode: None,
            framing: None,
        }
    }

    pub(super) fn protocol(
        &mut self,
        layer: &'static str,
        opcode: Option<u8>,
        reason: &'static str,
    ) -> ErrorKind {
        self.layer = layer;
        self.opcode = opcode;
        self.reason = Some(reason);
        ErrorKind::InvalidData
    }

    pub(super) fn line(&self, kind: ErrorKind) -> String {
        let reason = self.reason.unwrap_or(match kind {
            ErrorKind::UnexpectedEof => "peer-eof",
            ErrorKind::TimedOut | ErrorKind::WouldBlock => "timeout",
            ErrorKind::ConnectionReset => "peer-reset",
            ErrorKind::ConnectionAborted => "connection-aborted",
            ErrorKind::ConnectionRefused => "connection-refused",
            ErrorKind::BrokenPipe => "broken-pipe",
            ErrorKind::InvalidData if self.layer == "tls" => "TLS verification or handshake",
            ErrorKind::InvalidData if self.layer == "socks" => "SOCKS negotiation",
            ErrorKind::InvalidData => "invalid-data",
            ErrorKind::InvalidInput => "invalid-input",
            _ => "io-error",
        });
        let mut line = format!(
            "Direct session failure phase={} progress={} layer={} reason={}",
            self.phase, self.progress, self.layer, reason
        );
        if let Some(op) = self.opcode {
            line.push_str(&format!(" opcode=0x{op:02X}"))
        }
        if let Some(framing) = self.framing {
            line.push_str(&format!(" wd={framing}"))
        }
        if line.len() > 192 || !line.bytes().all(|b| b.is_ascii_graphic() || b == b' ') {
            return "Direct session failure (invalid diagnostic)".into();
        }
        line
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bounded_and_no_io_text() {
        let mut d = Diagnostic::new();
        d.phase = "first-image";
        d.progress = "wd-connected";
        d.layer = "socket-read";
        for (kind, label) in [
            (ErrorKind::UnexpectedEof, "peer-eof"),
            (ErrorKind::TimedOut, "timeout"),
            (ErrorKind::ConnectionReset, "peer-reset"),
            (ErrorKind::Other, "io-error"),
        ] {
            let error = std::io::Error::new(kind, "private address / token");
            assert_eq!(d.line(error.kind()),format!("Direct session failure phase=first-image progress=wd-connected layer=socket-read reason={label}"));
        }
        d.protocol("wd", None, "bad\nline");
        assert_eq!(
            d.line(ErrorKind::InvalidData),
            "Direct session failure (invalid diagnostic)"
        );
    }
}

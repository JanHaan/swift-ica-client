use ica_core::launch::*;

pub fn fields(text: &str) -> Option<Fields<'_>> {
    if text.is_empty() {
        return Some(Fields::new());
    }
    text.split(',')
        .map(|pair| pair.split_once('=').filter(|(key, _)| !key.is_empty()))
        .collect()
}

fn mode(value: Mode) -> &'static str {
    match value {
        Mode::Off => "off",
        Mode::Preferred => "preferred",
        Mode::On => "on",
    }
}

// Only synthetic cases may use this format, which includes test credentials.
pub fn summary(file: &Fields<'_>, env: &Fields<'_>) -> String {
    let plan = match plan(file, env) {
        Ok(plan) => plan,
        Err(Failure::MissingAddress) => return "missingAddress".into(),
        Err(Failure::BadAddress) => return "badAddress".into(),
        Err(Failure::UnsupportedEncryption(_)) => return "unsupportedEncryption".into(),
    };
    assert_eq!(plan.refused(true), !plan.tls);
    assert!(!plan.refused(false));
    let choice = choose(file, &plan, env);
    let framing = match plan.framing {
        Framing::Cgp { ticket: Some(t) } => format!("ticket={t}"),
        Framing::Cgp { ticket: None } => "cgp".into(),
        Framing::Raw => "raw".into(),
        Framing::Socks {
            target,
            username,
            password,
        } => format!(
            "socks={}:{}/{}/{}",
            target.host,
            target.port,
            username.unwrap_or("-"),
            password.unwrap_or("-")
        ),
    };
    let target = choice.target.map(|t| {
        let ip = t.peer_ipv4.map(|v| std::net::Ipv4Addr::from(v).to_string());
        format!(
            "{}:{}/{}/{}",
            t.endpoint.host,
            t.endpoint.port,
            t.dtls_server_name.unwrap_or("-"),
            ip.as_deref().unwrap_or("-")
        )
    });
    format!(
        "{} {}:{} {} {} {} {} {} {}",
        match plan.route {
            Route::Direct => "direct",
            Route::Gateway => "gateway",
        },
        plan.endpoint.host,
        plan.endpoint.port,
        if plan.tls { "tls" } else { "tcp" },
        framing,
        if plan.secure_ica.is_some() {
            "secure"
        } else {
            "basic"
        },
        mode(choice.requested),
        mode(choice.mode),
        target.as_deref().unwrap_or("-")
    )
}

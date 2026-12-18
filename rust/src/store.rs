//! Single-use direct Receiver for Web conversation. Transport errors and
//! server documents never become diagnostic text.
use crate::launch::{self, Fields, Route};
use roxmltree::{Document, Node};
use serde_json::Value;
use std::{io::Read, time::Duration};
use url::Url;

#[derive(Debug, PartialEq)]
pub enum Error {
    Site,
    Transport,
    Authentication,
    Resources,
    Selection,
    Launch,
}
type Result<T> = std::result::Result<T, Error>;
const LIMIT: usize = 2 * 1024 * 1024;

pub struct Request<'a> {
    pub url: Url,
    pub get: bool,
    pub form: &'a [(&'a str, &'a str)],
}

pub trait Transport {
    fn send(&mut self, request: Request) -> Result<String>;
}

pub struct Https(ureq::Agent);
impl Default for Https {
    fn default() -> Self {
        Self(
            ureq::AgentBuilder::new()
                .redirects(0)
                .timeout(Duration::from_secs(30))
                .build(),
        )
    }
}
impl Transport for Https {
    fn send(&mut self, mut r: Request) -> Result<String> {
        let token = self
            .0
            .cookie_store()
            .get_request_values(&r.url)
            .find(|(k, _)| *k == "CsrfToken")
            .map(|(_, v)| v.to_owned());
        if r.get && r.url.path().contains("/Resources/LaunchIca/") {
            r.url
                .query_pairs_mut()
                .append_pair("CsrfToken", token.as_deref().ok_or(Error::Launch)?)
                .append_pair("IsUsingHttps", "Yes");
        }
        let mut req = self
            .0
            .request_url(if r.get { "GET" } else { "POST" }, &r.url)
            .set("X-Citrix-IsUsingHTTPS", "Yes")
            .set("X-Requested-With", "XMLHttpRequest")
            .set(
                "X-Citrix-AM-CredentialTypes",
                "none, username, domain, password, savecredentials",
            )
            .set(
                "X-Citrix-AM-LabelTypes",
                "none, plain, heading, information, warning, error, confirmation",
            );
        if let Some(t) = token {
            if !t.bytes().all(|b| b.is_ascii_graphic()) {
                return Err(Error::Transport);
            }
            req = req.set("Csrf-Token", &t);
        }
        let response = if r.get {
            req.call()
        } else {
            req.send_form(r.form)
        }
        .map_err(|_| Error::Transport)?;
        if response.status() != 200 {
            return Err(Error::Transport);
        }
        let mut body = String::new();
        response
            .into_reader()
            .take(LIMIT as u64 + 1)
            .read_to_string(&mut body)
            .map_err(|_| Error::Transport)?;
        if body.len() > LIMIT {
            return Err(Error::Transport);
        }
        Ok(body)
    }
}

fn xml(s: &str) -> Result<Document<'_>> {
    Document::parse_with_options(
        s,
        roxmltree::ParsingOptions {
            nodes_limit: 50000,
            ..Default::default()
        },
    )
    .map_err(|_| Error::Authentication)
}
fn child<'a>(n: Node<'a, '_>, key: &str) -> Option<Node<'a, 'a>> {
    let mut found = n.children().filter(|x| x.tag_name().name() == key);
    let first = found.next()?;
    found.next().is_none().then_some(first)
}

fn domain<'a>(req: Node<'a, '_>, user: &str) -> Option<&'a str> {
    let (prefix, name) = user.split_once('\\')?;
    if prefix.is_empty() || name.is_empty() {
        return None;
    }
    let combo = child(child(req, "Input")?, "ComboBox")?;
    let choices = child(combo, "DisplayValues")?;
    let mut matched = None;
    for choice in choices.children().filter(Node::is_element) {
        let display = child(choice, "Display")?.text()?;
        let value = child(choice, "Value")?.text()?;
        if display.eq_ignore_ascii_case(prefix) || value.eq_ignore_ascii_case(prefix) {
            if matched.is_some() {
                return None;
            }
            matched = Some(value);
        }
    }
    matched
}

fn credentials<'a>(
    doc: &'a Document,
    user: &'a str,
    password: &'a str,
) -> Option<Vec<(&'a str, &'a str)>> {
    let root = doc.root_element();
    let auth = child(root, "AuthenticationRequirements")?;
    if root.tag_name().name() != "AuthenticateResponse"
        || child(root, "Result")?.text()? != "more-info"
        || child(auth, "PostBack")?.text()? != "ExplicitAuth/LoginAttempt"
    {
        return None;
    }
    let mut form = Vec::new();
    for req in child(auth, "Requirements")?
        .children()
        .filter(Node::is_element)
    {
        let cred = child(req, "Credential")?;
        let kind = child(cred, "Type")?.text()?;
        let id = child(cred, "ID").and_then(|n| n.text()).unwrap_or("");
        let value = match (id, kind) {
            ("username", "username") => user,
            ("password", "password") => password,
            ("domain", "domain") => domain(req, user)?,
            ("saveCredentials", "savecredentials") => "false",
            ("loginBtn", "none") => child(child(req, "Input")?, "Button")?.text()?,
            ("", "none") => continue,
            _ => return None,
        };
        if form.iter().any(|(k, _)| *k == id) {
            return None;
        }
        form.push((id, value));
    }
    for key in ["username", "password", "loginBtn"] {
        if !form.iter().any(|(k, _)| *k == key) {
            return None;
        }
    }
    if form.iter().any(|(k, _)| *k == "domain") {
        form.iter_mut().find(|(k, _)| *k == "username")?.1 = user.split_once('\\')?.1;
    }
    form.push((
        "StateContext",
        child(root, "StateContext")?.text().unwrap_or(""),
    ));
    Some(form)
}

pub struct DirectPlan {
    pub host: String,
    pub port: u16,
    pub tls: bool,
    pub framing: &'static str,
    // Preserve launch fields for session setup, never for diagnostics.
    pub ica: String,
    pub socks_target: Option<(String, u16)>,
}

pub(crate) fn ica_fields(ica: &str) -> Fields<'_> {
    let mut fields = Fields::new();
    // Match ICAFile: only advertised application sections override prior keys.
    let mut applications = std::collections::HashSet::new();
    let mut listing = false;
    let mut application = false;
    for line in ica.split(['\r', '\n', '\x0b', '\x0c', '\u{85}', '\u{2028}', '\u{2029}']) {
        if let Some((section, _)) = line.strip_prefix('[').and_then(|s| s.split_once(']')) {
            listing = section == "ApplicationServers";
            application = applications.contains(section);
        } else if let Some((key, value)) = line.split_once('=') {
            if listing {
                applications.insert(key);
            }
            if application {
                fields.insert(key, value);
            } else {
                fields.entry(key).or_insert(value);
            }
        }
    }
    fields
}

fn direct(ica: String) -> Result<DirectPlan> {
    if !ica.starts_with('[') || ica.contains('\0') {
        return Err(Error::Launch);
    }
    let fields = ica_fields(&ica);
    let p = launch::plan(&fields, &Fields::new()).map_err(|_| Error::Launch)?;
    if p.route != Route::Direct || p.endpoint.host.is_empty() || p.endpoint.port == 0 {
        return Err(Error::Launch);
    }
    let framing = match p.framing {
        launch::Framing::Cgp { .. } => "cgp",
        launch::Framing::Socks { .. } => "socks",
        launch::Framing::Raw => "raw",
    };
    Ok(DirectPlan {
        socks_target: match p.framing {
            launch::Framing::Socks { target, .. } => Some((target.host.into(), target.port)),
            _ => None,
        },
        host: p.endpoint.host.into(),
        port: p.endpoint.port,
        tls: p.tls,
        framing,
        ica,
    })
}

// Accept only fixed store paths and opaque resource identifiers. No
// server-supplied authority, query, encoded separator or traversal.
fn resource_path<'a>(item: &'a Value, key: &str, prefix: &str) -> Option<&'a str> {
    let path = item[key].as_str()?;
    let id = path.strip_prefix(prefix)?;
    (!matches!(id, "" | "." | "..")
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.=".contains(&b)))
    .then_some(path)
}

pub fn launch(
    mut http: impl Transport,
    site: &str,
    user: &str,
    password: &str,
    select: impl FnOnce(&[&str]) -> Option<usize>,
) -> Result<DirectPlan> {
    let base = Url::parse(&format!("{}/", site.trim_end_matches('/'))).map_err(|_| Error::Site)?;
    if base.scheme() != "https"
        || !base.username().is_empty()
        || base.password().is_some()
        || base.query().is_some()
        || base.fragment().is_some()
        || user.is_empty()
        || password.is_empty()
    {
        return Err(Error::Site);
    }
    let mut send = |path: &str, get: bool, form: &[(&str, &str)]| {
        let url = base.join(path).map_err(|_| Error::Site)?;
        if url.origin() != base.origin() || !url.path().starts_with(base.path()) {
            return Err(Error::Site);
        }
        http.send(Request { url, get, form })
    };
    send("", true, &[])?;
    let config = send("Home/Configuration", false, &[])?;
    if xml(&config)?.root_element().tag_name().name() != "clientSettings" {
        return Err(Error::Site);
    }
    let list = [("format", "json"), ("resourceDetails", "Default")];
    send("Resources/List", false, &list)?;
    let methods = send("Authentication/GetAuthMethods", false, &[])?;
    let doc = xml(&methods)?;
    if !doc.root_element().children().any(|n| {
        n.tag_name().name() == "method"
            && n.attribute("name") == Some("ExplicitForms")
            && n.attribute("url") == Some("ExplicitAuth/Login")
    }) {
        return Err(Error::Authentication);
    }
    let login = send("ExplicitAuth/Login", false, &[])?;
    let doc = xml(&login)?;
    let form = credentials(&doc, user, password).ok_or(Error::Authentication)?;
    let reply = send("ExplicitAuth/LoginAttempt", false, &form)?;
    let status = xml(&reply)?;
    let root = status.root_element();
    if root.tag_name().name() != "AuthenticationStatus"
        || child(root, "Result").and_then(|n| n.text()) != Some("success")
    {
        return Err(Error::Authentication);
    }
    let resources: Value = serde_json::from_str(&send("Resources/List", false, &list)?)
        .map_err(|_| Error::Resources)?;
    let apps: Vec<_> = resources["resources"]
        .as_array()
        .ok_or(Error::Resources)?
        .iter()
        .filter_map(|r| {
            Some((
                r["name"].as_str()?,
                resource_path(r, "launchstatusurl", "Resources/GetLaunchStatus/")?,
                resource_path(r, "launchurl", "Resources/LaunchIca/")?,
            ))
        })
        .collect();
    if apps.is_empty() {
        return Err(Error::Resources);
    }
    let names: Vec<_> = apps.iter().map(|a| a.0).collect();
    let &(name, status, ica) = select(&names)
        .and_then(|i| apps.get(i))
        .ok_or(Error::Selection)?;
    for _ in 0..30 {
        let reply = send(
            status,
            false,
            &[
                ("displayNameDesktopTitle", name),
                ("createFileFetchTicket", "false"),
            ],
        )?;
        let state: Value = serde_json::from_str(&reply).map_err(|_| Error::Launch)?;
        match state["status"].as_str() {
            Some("success") => return direct(send(ica, true, &[])?),
            Some("retry") => std::thread::sleep(Duration::from_secs(
                state["pollTimeout"].as_u64().unwrap_or(3).clamp(1, 10),
            )),
            _ => return Err(Error::Launch),
        }
    }
    Err(Error::Launch)
}

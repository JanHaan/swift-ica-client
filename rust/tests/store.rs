use ica_core::store::{launch, Error};
#[path = "support/web.rs"]
mod web;
use web::*;
#[test]
fn direct_store() {
    let mut http = Store {
        step: 0,
        replace: None,
    };
    let plan = launch(&mut http, SITE, "example", "private-password", |names| {
        assert_eq!(names, ["Editor"]);
        Some(0)
    })
    .unwrap();
    assert_eq!(http.step, 9);
    assert_eq!(
        (plan.host.as_str(), plan.port, plan.framing),
        ("app.example", 1494, "raw")
    );
    assert!(plan.ica.contains("private-ticket"));
}
#[test]
fn failures_stop_without_echo_or_resubmission() {
    for (step, reply, error) in [
        (
            4,
            LOGIN.replace("ExplicitAuth/LoginAttempt", "https://elsewhere.example/"),
            Error::Authentication,
        ),
        (5, LOGIN.into(), Error::Authentication),
        (
            6,
            APPS.replace("Resources/LaunchIca/a.ica", "Resources/LaunchIca/%2e%2e"),
            Error::Resources,
        ),
        (
            7,
            r#"{"status":"error","errorId":"private-ticket"}"#.into(),
            Error::Launch,
        ),
        (
            8,
            "[App]\nAddress=app.example\nEncryptionLevelSession=RC5-private-ticket".into(),
            Error::Launch,
        ),
    ] {
        let mut http = Store {
            step: 0,
            replace: Some((step, &reply)),
        };
        let e = launch(&mut http, SITE, "example", "private-password", |_| Some(0))
            .err()
            .unwrap();
        assert_eq!(http.step, step + 1);
        assert_eq!(e, error);
        assert!(!format!("{e:?}").contains("private"));
    }
}

#[test]
fn rejects_before_transport_or_launch() {
    for site in [
        "http://store.example",
        "https://user@store.example",
        "https://store.example/?query",
    ] {
        let mut http = Store {
            step: 0,
            replace: None,
        };
        let result = launch(&mut http, site, "example", "private-password", |_| Some(0));
        assert_eq!(result.err(), Some(Error::Site));
        assert_eq!(http.step, 0);
    }
    let mut http = Store {
        step: 0,
        replace: None,
    };
    let result = launch(&mut http, SITE, "example", "private-password", |_| Some(1));
    assert_eq!(result.err(), Some(Error::Selection));
    assert_eq!(http.step, 7);
}

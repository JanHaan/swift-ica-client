use ica_core::store::{Error, Request, Transport};
pub const SITE: &str = "https://store.example/Citrix/StoreWeb";
pub const LOGIN: &str = r#"<AuthenticateResponse xmlns="urn:example"><Result>more-info</Result><StateContext/>
<AuthenticationRequirements><PostBack>ExplicitAuth/LoginAttempt</PostBack><Requirements>
<Requirement><Credential><ID>username</ID><Type>username</Type></Credential></Requirement>
<Requirement><Credential><ID>password</ID><Type>password</Type></Credential></Requirement>
<Requirement><Credential><ID>loginBtn</ID><Type>none</Type></Credential><Input><Button>Log On</Button></Input></Requirement>
</Requirements></AuthenticationRequirements></AuthenticateResponse>"#;
pub const APPS: &str = r#"{"resources":[{"name":"Editor","launchurl":"Resources/LaunchIca/a.ica","launchstatusurl":"Resources/GetLaunchStatus/a"}]}"#;
pub struct Store<'a> {
    pub step: usize,
    pub replace: Option<(usize, &'a str)>,
}
impl Transport for &mut Store<'_> {
    fn send(&mut self, r: Request) -> Result<String, Error> {
        let (path, body) = [
            ("", ""),
            ("Home/Configuration", "<clientSettings/>"),
            ("Resources/List", r#"{"unauthorized":true}"#),
            (
                "Authentication/GetAuthMethods",
                r#"<authMethods><method name="ExplicitForms" url="ExplicitAuth/Login"/></authMethods>"#,
            ),
            ("ExplicitAuth/Login", LOGIN),
            (
                "ExplicitAuth/LoginAttempt",
                "<AuthenticationStatus><Result>success</Result></AuthenticationStatus>",
            ),
            ("Resources/List", APPS),
            ("Resources/GetLaunchStatus/a", r#"{"status":"success"}"#),
            (
                "Resources/LaunchIca/a.ica",
                "[Editor]\r\nAddress=app.example:1494\r\nLogonTicket=private-ticket",
            ),
        ][self.step];
        assert_eq!(r.url.as_str(), format!("{SITE}/{path}"));
        assert_eq!(r.get, matches!(self.step, 0 | 8));
        if self.step == 5 && self.replace.is_none() {
            assert!(
                r.form
                    == [
                        ("username", "example"),
                        ("password", "private-password"),
                        ("loginBtn", "Log On"),
                        ("StateContext", "")
                    ]
            );
        }
        let reply = self
            .replace
            .filter(|x| x.0 == self.step)
            .map_or(body, |x| x.1);
        self.step += 1;
        Ok(reply.into())
    }
}

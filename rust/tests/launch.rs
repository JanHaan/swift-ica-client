mod support;
use support::{fields, summary};

#[test]
fn shared_launch_routing() {
    let mut cases = include_str!("launch.txt")
        .lines()
        .filter(|s| !s.starts_with('#') && !s.is_empty())
        .peekable();
    assert!(cases.peek().is_some());
    for line in cases {
        let [name, file, env, expected]: [&str; 4] =
            line.split('|').collect::<Vec<_>>().try_into().unwrap();
        assert_eq!(summary(&fields(file).unwrap(), &fields(env).unwrap()), expected, "{name}");
    }
}

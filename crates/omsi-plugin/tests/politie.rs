//! The police mod (plugins/politie) runs against the fake game: on duty, a call offered and
//! taken, a car stopped, checked and let go, a laser reading, off duty - with no errors.
mod common;

use common::{Game, dir};
use omsi_plugin::{HostConfig, Plugins};
use std::path::Path;

fn load() -> (Plugins, std::path::PathBuf) {
    let d = dir("politie");
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/politie"));
    std::fs::create_dir_all(d.join("politie")).unwrap();
    for f in std::fs::read_dir(from).unwrap().flatten() {
        std::fs::copy(f.path(), d.join("politie").join(f.file_name())).unwrap();
    }
    let p = Plugins::load(&[d.clone()], &HostConfig::default());
    assert_eq!(p.lua.len(), 1, "politie did not load");
    (p, d)
}

fn no_errors(g: &Game) {
    let errors: Vec<&String> = g
        .messages
        .iter()
        .filter(|m| m.starts_with("Lua plugin"))
        .collect();
    assert!(errors.is_empty(), "{errors:?}");
}

fn ctrl(p: &mut Plugins, g: &mut Game, key: &str) {
    g.held = vec!["ControlLeft".into()];
    g.keys = vec![(key.into(), true)];
    p.frame(g);
    g.keys.clear();
    g.held.clear();
    p.frame(g);
}

fn toasted(p: &Plugins, what: &str) -> bool {
    p.ui.borrow()
        .toasts()
        .iter()
        .any(|t| t.text.contains(what) || t.title.as_deref().is_some_and(|s| s.contains(what)))
}

#[test]
fn the_police_mod_goes_on_duty_takes_a_call_and_stops_a_car() {
    let (mut p, _d) = load();
    let mut g = Game::new();
    for _ in 0..3 {
        p.frame(&mut g);
    }
    no_errors(&g);
    let owner = p.ui.borrow().panels()[0].owner;
    assert_eq!(p.ui.borrow().panels()[0].id, "meldkamer");

    // on duty
    ctrl(&mut p, &mut g, "KeyD");
    assert!(toasted(&p, "in dienst"), "no duty toast");

    // a call comes within the half hour (the wait is capped at 1800 s; a frame is 0.5 s)
    let mut offered = false;
    for _ in 0..3700 {
        p.frame(&mut g);
        if toasted(&p, "Melding") {
            offered = true;
            break;
        }
    }
    no_errors(&g);
    assert!(offered, "no call offered");
    p.ui.borrow_mut().click(owner, "meldkamer", Some("accept"));
    p.frame(&mut g);
    p.frame(&mut g);
    assert!(toasted(&p, "rijdt aan"), "not taken");

    // the car ahead (id 7, 30 m in front) is stopped, checked and let go
    ctrl(&mut p, &mut g, "KeyL");
    assert!(toasted(&p, "km/h gemeten"), "no laser reading");
    ctrl(&mut p, &mut g, "KeyS");
    assert!(
        g.log.borrow().iter().any(|l| l == "pull_over 7"),
        "{:?}",
        g.log.borrow()
    );
    p.ui.borrow_mut().click(owner, "meldkamer", Some("check"));
    p.frame(&mut g);
    p.ui.borrow_mut().click(owner, "meldkamer", Some("release"));
    p.frame(&mut g);
    assert!(g.log.borrow().iter().any(|l| l == "release 7"));

    // the call given back, off duty
    p.ui.borrow_mut().click(owner, "meldkamer", Some("drop"));
    p.frame(&mut g);
    ctrl(&mut p, &mut g, "KeyD");
    assert!(toasted(&p, "uit dienst"));
    for _ in 0..4 {
        p.frame(&mut g);
    }
    no_errors(&g);
    p.finalize();
}

#[test]
fn the_police_mods_props_draw_without_errors() {
    let d = dir("politie-props");
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/politie"));
    std::fs::create_dir_all(d.join("propstest")).unwrap();
    std::fs::copy(from.join("props.lua"), d.join("propstest/props.lua")).unwrap();
    std::fs::write(
        d.join("propstest/main.lua"),
        r#"
local props = require("props")
local done = false
function on_frame()
if done then return end
done = true
local ok, err = pcall(function()
props.triangle("c1_t", 10, 20, 45)
props.pylon("c1_p", 12, 20)
props.marker("c1_m", 0, 0)
props.blue("c1_b", 5, 5, 1.8)
props.flash(0.01)
local n = #omsi.mesh.list()
assert(n == 5, "meshes: " .. n)
props.clear("c1")
assert(#omsi.mesh.list() == 0, "left: " .. #omsi.mesh.list())
end)
omsi.message(ok and "props ok" or ("props failed: " .. tostring(err)))
end
"#,
    )
    .unwrap();
    let mut p = Plugins::load(&[d], &HostConfig::default());
    assert_eq!(p.lua.len(), 1, "propstest did not load");
    let mut g = Game::new();
    for _ in 0..3 {
        p.frame(&mut g);
    }
    assert!(g.messages.iter().any(|m| m == "props ok"), "{:?}", g.messages);
}

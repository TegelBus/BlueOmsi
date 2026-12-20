//! The police mod (plugins/police) runs against the fake game: on duty, a call offered and
//! taken, a car stopped, checked and let go, a laser reading, off duty - with no errors.
mod common;

use common::{Game, dir};
use omsi_plugin::{HostConfig, Plugins};
use std::path::Path;

fn load(tag: &str) -> (Plugins, std::path::PathBuf) {
    let d = dir(tag);
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/police"));
    std::fs::create_dir_all(d.join("police")).unwrap();
    for f in std::fs::read_dir(from).unwrap().flatten() {
        std::fs::copy(f.path(), d.join("police").join(f.file_name())).unwrap();
    }
    // (no pursuits: a stop then always stops)
    std::fs::create_dir_all(d.join("police/data")).unwrap();
    std::fs::write(d.join("police/data/settings.json"), r#"{"pursuits": false, "rate": 30}"#).unwrap();
    let p = Plugins::load(&[d.clone()], &HostConfig::default());
    assert_eq!(p.lua.len(), 1, "police did not load");
    (p, d)
}

fn no_errors(g: &Game) {
    let errors: Vec<&String> = g
        .messages
        .iter()
        .filter(|m| m.starts_with("Lua plugin") || m.starts_with("Police"))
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
    let (mut p, _d) = load("police-duty");
    let mut g = Game::new();
    for _ in 0..3 {
        p.frame(&mut g);
    }
    no_errors(&g);
    let owner = p.ui.borrow().panels()[0].owner;
    assert_eq!(p.ui.borrow().panels()[0].id, "dispatch");

    // on duty
    ctrl(&mut p, &mut g, "KeyD");
    assert!(toasted(&p, "on duty"), "no duty toast");

    // a call comes within the half hour (the wait is capped at 1800 s; a frame is 0.5 s)
    let mut offered = false;
    for _ in 0..3700 {
        p.frame(&mut g);
        if toasted(&p, "Call ") {
            offered = true;
            break;
        }
    }
    no_errors(&g);
    assert!(offered, "no call offered: {:?}", g.messages);
    p.ui.borrow_mut().click(owner, "dispatch", Some("accept"));
    p.frame(&mut g);
    p.frame(&mut g);
    assert!(toasted(&p, "responding to"), "not taken");

    // the car ahead (id 7, 30 m in front) is stopped, checked and let go
    ctrl(&mut p, &mut g, "KeyL");
    assert!(toasted(&p, "km/h measured"), "no laser reading");
    ctrl(&mut p, &mut g, "KeyS");
    assert!(
        g.log.borrow().iter().any(|l| l == "pull_over 7"),
        "{:?}",
        g.log.borrow()
    );
    p.ui.borrow_mut().click(owner, "dispatch", Some("plate"));
    p.frame(&mut g);
    p.ui.borrow_mut().click(owner, "dispatch", Some("release"));
    p.frame(&mut g);
    assert!(g.log.borrow().iter().any(|l| l == "release 7"));

    // the call given back, off duty
    p.ui.borrow_mut().click(owner, "dispatch", Some("drop"));
    p.frame(&mut g);
    ctrl(&mut p, &mut g, "KeyD");
    assert!(toasted(&p, "off duty"));
    for _ in 0..4 {
        p.frame(&mut g);
    }
    no_errors(&g);
    // the shift report, and closing it
    let ids: Vec<String> = p.ui.borrow().panels().iter().map(|e| e.id.clone()).collect();
    assert!(ids.iter().any(|i| i == "report"), "no shift report: {ids:?}");
    p.ui.borrow_mut().click(owner, "report", Some("report_close"));
    p.frame(&mut g);
    let ids: Vec<String> = p.ui.borrow().panels().iter().map(|e| e.id.clone()).collect();
    assert!(!ids.iter().any(|i| i == "report"), "report still open");
    p.finalize();
}

#[test]
fn the_police_mods_props_draw_without_errors() {
    let d = dir("police-props");
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/police"));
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

#[test]
fn the_police_mod_on_foot_with_priority_and_backup() {
    let (mut p, _d) = load("police-foot");
    let mut g = Game::new();
    p.frame(&mut g);
    let owner = p.ui.borrow().panels()[0].owner;
    ctrl(&mut p, &mut g, "KeyD");
    // priority and backup from the panel (the fake game has neither: a message, no error)
    p.ui.borrow_mut().click(owner, "dispatch", Some("prio"));
    p.frame(&mut g);
    p.ui.borrow_mut().click(owner, "dispatch", Some("backup"));
    p.frame(&mut g);
    assert!(toasted(&p, "No unit"), "backup without a car");
    // out of the vehicle: on foot, the panel and the keys still work
    g.vehicle = false;
    g.view = "foot".into();
    for _ in 0..6 {
        p.frame(&mut g);
    }
    ctrl(&mut p, &mut g, "KeyK");
    ctrl(&mut p, &mut g, "KeyS");
    assert!(toasted(&p, "Get in your vehicle"), "a stop needs the vehicle");
    // a call comes and is taken on foot
    let mut offered = false;
    for _ in 0..3700 {
        p.frame(&mut g);
        if toasted(&p, "Call 10") {
            offered = true;
            break;
        }
    }
    assert!(offered);
    ctrl(&mut p, &mut g, "KeyA");
    for _ in 0..4 {
        p.frame(&mut g);
    }
    no_errors(&g);
    ctrl(&mut p, &mut g, "KeyD");
    no_errors(&g);
    p.finalize();
}

#[test]
fn a_near_call_is_staged_and_marked_without_errors() {
    let d = dir("politie-near");
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/police"));
    std::fs::create_dir_all(d.join("police/data")).unwrap();
    for f in std::fs::read_dir(from).unwrap().flatten() {
        if f.path().is_file() {
            std::fs::copy(f.path(), d.join("police").join(f.file_name())).unwrap();
        }
    }
    // calls close by (100-200 m), many an hour: the call is staged as soon as it is taken
    std::fs::write(
        d.join("police/data/settings.json"),
        r#"{"min_dist": 100, "max_dist": 200, "rate": 30, "pursuits": false}"#,
    )
    .unwrap();
    let mut p = Plugins::load(&[d], &HostConfig::default());
    let mut g = Game::new();
    p.frame(&mut g);
    ctrl(&mut p, &mut g, "KeyD");
    for round in 0..6 {
        let mut offered = false;
        for _ in 0..3700 {
            p.frame(&mut g);
            if p.ui.borrow().toasts().iter().any(|t| t.title.as_deref().is_some_and(|s| s.starts_with("Call 10")) && !t.text.contains("closed")) {
                offered = true;
                break;
            }
        }
        assert!(offered, "round {round}");
        ctrl(&mut p, &mut g, "KeyA");
        for _ in 0..30 {
            p.frame(&mut g);
        }
        no_errors(&g);
        let owner = p.ui.borrow().panels()[0].owner;
        p.ui.borrow_mut().click(owner, "dispatch", Some("drop"));
        p.frame(&mut g);
    }
    no_errors(&g);
}

#[test]
fn a_pursuit_starts_and_is_followed_without_errors() {
    let d = dir("police-chase");
    let from = Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/police"));
    std::fs::create_dir_all(d.join("police/data")).unwrap();
    for f in std::fs::read_dir(from).unwrap().flatten() {
        if f.path().is_file() {
            std::fs::copy(f.path(), d.join("police").join(f.file_name())).unwrap();
        }
    }
    let mut p = Plugins::load(&[d], &HostConfig::default());
    let mut g = Game::new();
    p.frame(&mut g);
    ctrl(&mut p, &mut g, "KeyD");
    // stop the car ahead until one driver flees (7 %), letting the others go
    let mut chased = false;
    for _ in 0..200 {
        ctrl(&mut p, &mut g, "KeyS");
        if toasted(&p, "Pursuit started") {
            chased = true;
            break;
        }
        ctrl(&mut p, &mut g, "KeyR");
    }
    assert!(chased, "no driver fled in 200 stops");
    assert!(g.log.borrow().iter().all(|l| !l.starts_with("Lua")));
    for _ in 0..40 {
        p.frame(&mut g);
    }
    no_errors(&g);
    ctrl(&mut p, &mut g, "KeyD");
    no_errors(&g);
}

#[test]
fn a_driver_is_ordered_out_searched_and_arrested_without_errors() {
    let (mut p, _d) = load("police-out");
    let mut g = Game::new();
    p.frame(&mut g);
    let owner = p.ui.borrow().panels()[0].owner;
    ctrl(&mut p, &mut g, "KeyD");
    ctrl(&mut p, &mut g, "KeyS");
    assert!(g.log.borrow().iter().any(|l| l == "pull_over 7"));
    // on foot by the car (car 7 stands at 130, 50 in the fake game)
    g.vehicle = false;
    g.view = "foot".into();
    g.camera_pos = [129.0, 47.0, 0.0];
    for _ in 0..4 {
        p.frame(&mut g);
    }
    ctrl(&mut p, &mut g, "KeyO");
    for el in ["search_driver", "plate", "check", "arrest"] {
        p.ui.borrow_mut().click(owner, "dispatch", Some(el));
        p.frame(&mut g);
    }
    for _ in 0..120 {
        p.frame(&mut g);
    }
    no_errors(&g);
    ctrl(&mut p, &mut g, "KeyD");
    no_errors(&g);
}

#[test]
fn a_call_is_forced_by_key_and_from_the_list() {
    let (mut p, _d) = load("police-force");
    let mut g = Game::new();
    p.frame(&mut g);
    let owner = p.ui.borrow().panels()[0].owner;
    ctrl(&mut p, &mut g, "KeyD");
    // at once, not after a wait
    ctrl(&mut p, &mut g, "KeyN");
    assert!(toasted(&p, "Call "), "no call forced: {:?}", g.messages);
    // a chosen kind from the panel's list, replacing the offer
    p.ui.borrow_mut().click(owner, "dispatch", Some("pick"));
    p.frame(&mut g);
    p.ui.borrow_mut().click(owner, "dispatch", Some("force_burglary"));
    p.frame(&mut g);
    assert!(toasted(&p, "Burglary"), "no burglary call");
    p.ui.borrow_mut().click(owner, "dispatch", Some("accept"));
    p.frame(&mut g);
    // not while a call is being worked on
    ctrl(&mut p, &mut g, "KeyN");
    assert!(toasted(&p, "Finish or hand back"));
    for _ in 0..20 {
        p.frame(&mut g);
    }
    no_errors(&g);
}

#[test]
fn a_driver_is_questioned_ticketed_and_taken_into_custody_without_errors() {
    let (mut p, _d) = load("police-talk");
    let mut g = Game::new();
    p.frame(&mut g);
    let owner = p.ui.borrow().panels()[0].owner;
    ctrl(&mut p, &mut g, "KeyD");
    ctrl(&mut p, &mut g, "KeyL");
    ctrl(&mut p, &mut g, "KeyS");
    g.vehicle = false;
    g.view = "foot".into();
    g.camera_pos = [129.0, 47.0, 0.0];
    for _ in 0..4 {
        p.frame(&mut g);
    }
    let click = |p: &mut Plugins, g: &mut Game, el: &str| {
        p.ui.borrow_mut().click(owner, "dispatch", Some(el));
        p.frame(g);
    };
    click(&mut p, &mut g, "plate");
    click(&mut p, &mut g, "ask");
    for q in ["why", "where", "drink", "car", "anything", "search"] {
        click(&mut p, &mut g, &format!("ask_{q}"));
    }
    click(&mut p, &mut g, "check");
    click(&mut p, &mut g, "book");
    for t in ["speed", "phone", "belt", "inspection"] {
        click(&mut p, &mut g, &format!("tk_{t}"));
    }
    assert!(toasted(&p, "Ticket"), "no ticket written: {:?}", g.messages);
    ctrl(&mut p, &mut g, "KeyO");
    click(&mut p, &mut g, "search_driver");
    click(&mut p, &mut g, "arrest");
    let mut cuffed = false;
    for _ in 0..120 {
        p.frame(&mut g);
        cuffed |= toasted(&p, "handcuffed");
    }
    no_errors(&g);
    assert!(cuffed, "not taken into custody: {:?}", g.messages);
    ctrl(&mut p, &mut g, "KeyD");
    no_errors(&g);
}

#[test]
fn a_pedestrian_is_stopped_questioned_checked_and_let_go() {
    let (mut p, _d) = load("police-ped");
    let mut g = Game::new();
    p.frame(&mut g);
    let owner = p.ui.borrow().panels()[0].owner;
    ctrl(&mut p, &mut g, "KeyD");
    g.vehicle = false;
    g.view = "foot".into();
    g.camera_pos = [129.0, 47.0, 0.0];
    p.frame(&mut g);
    ctrl(&mut p, &mut g, "KeyH");
    assert!(toasted(&p, "Stop there"), "not stopped: {:?}", g.messages);
    let click = |p: &mut Plugins, g: &mut Game, el: &str| {
        p.ui.borrow_mut().click(owner, "dispatch", Some(el));
        p.frame(g);
    };
    click(&mut p, &mut g, "ped_ask");
    for q in ["where", "id", "drink", "pockets", "why"] {
        click(&mut p, &mut g, &format!("pedq_{q}"));
    }
    click(&mut p, &mut g, "ped_id");
    click(&mut p, &mut g, "ped_search");
    ctrl(&mut p, &mut g, "KeyH");
    for _ in 0..10 {
        p.frame(&mut g);
    }
    no_errors(&g);
}

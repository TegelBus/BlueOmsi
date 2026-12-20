//! Routing to a point on a directed road, including the partial first and last lanes.

use super::*;
use omsi_sim::traffic::way::{lane_time, lanes_near, way_to_any};
use std::collections::BinaryHeap;

pub(crate) struct DestinationPath {
    pub lanes: Vec<usize>,
    pub start_s: f32,
    pub end_s: f32,
    pub end: DVec3,
}

#[derive(PartialEq)]
struct Node(f32, usize);
impl Eq for Node {}
impl Ord for Node {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        other.0.total_cmp(&self.0)
    }
}
impl PartialOrd for Node {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

/// The way to a point on the map: along the roads as they are linked, and where that finds
/// none (a map whose roads do not quite meet at a junction, a pin behind a car on a one-way
/// street, a car on a road the strict search does not start from) a more forgiving search
/// that turns round and steps over small gaps between roads, so that a route is set whatever
/// the vehicle and wherever on the map it stands.
pub(crate) fn route_to_destination(
    net: &Network,
    bus: DVec3,
    heading: f64,
    at: DVec2,
) -> Option<DestinationPath> {
    // (the vehicle at the height of the road under it: a map whose road network sits at
    // another height than the vehicle - its tiles' heights read another way - would leave
    // every road "too far" in 3D)
    let bus = on_net(net, bus);
    let found =
        route_strict(net, bus, heading, at).or_else(|| route_forgiving(net, bus, heading, at));
    if found.is_none() {
        explain_no_route(net, bus, at);
    }
    found
}

/// `p` at the height of the nearest street (in plan) within 300 m.
pub(crate) fn on_net(net: &Network, p: DVec3) -> DVec3 {
    let mut best: Option<(f64, f64)> = None;
    for i in lanes_near(net, p.truncate(), 300.0) {
        let l = &net.lanes[i];
        if l.kind != LaneKind::Street {
            continue;
        }
        for q in &l.points {
            let d = (q.truncate() - p.truncate()).length();
            if best.is_none_or(|b| d < b.0) {
                best = Some((d, q.z));
            }
        }
    }
    match best {
        Some((_, z)) => DVec3::new(p.x, p.y, z),
        None => p,
    }
}

/// Why no route was found, in the log (once in a while: the search is retried).
fn explain_no_route(net: &Network, bus: DVec3, at: DVec2) {
    use std::sync::atomic::{AtomicU64, Ordering};
    static LAST: AtomicU64 = AtomicU64::new(0);
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    if now.saturating_sub(LAST.load(Ordering::Relaxed)) < 20 {
        return;
    }
    LAST.store(now, Ordering::Relaxed);
    let streets = net.lanes.iter().filter(|l| l.kind == LaneKind::Street).count();
    let nearest = |c: DVec2| {
        lanes_near(net, c, 600.0)
            .into_iter()
            .filter(|&i| net.lanes[i].kind == LaneKind::Street)
            .filter_map(|i| {
                let l = &net.lanes[i];
                let (s, _) = l.nearest_point(c.extend(l.start().z))?;
                let (p, h) = l.at(s);
                Some((i, (p.truncate() - c).length(), p.z, h, l.next.len()))
            })
            .min_by(|a, b| a.1.total_cmp(&b.1))
    };
    log::warn!(
        "navigator: no route from ({:.1}, {:.1}, {:.1}) to ({:.1}, {:.1}): {} lanes, {} streets, \
         grid {} cells; nearest street to the vehicle {:?}, to the destination {:?} \
         (lane, distance, height, heading, next lanes)",
        bus.x,
        bus.y,
        bus.z,
        at.x,
        at.y,
        net.lanes.len(),
        streets,
        net.grid.len(),
        nearest(bus.truncate()),
        nearest(at),
    );
}

fn route_strict(
    net: &Network,
    bus: DVec3,
    heading: f64,
    at: DVec2,
) -> Option<DestinationPath> {
    if !at.is_finite() || !bus.is_finite() || !heading.is_finite() {
        return None;
    }
    let starts: Vec<_> = lanes_near(net, bus.truncate(), 90.0)
        .into_iter()
        .filter(|&i| net.lanes[i].kind == LaneKind::Street)
        .collect();
    // Use the navigator's existing heading-aware selection of the road under the bus.
    let (_, k) = way_to_any(net, bus, heading, &starts, 30_000.0)?;
    let start = starts[k];
    let (start_s, _) = net.lanes[start].nearest_point(bus)?;
    let mut goals: HashMap<usize, (f32, f64)> = lanes_near(net, at, 250.0)
        .into_iter()
        .filter_map(|i| {
            let l = &net.lanes[i];
            if l.kind != LaneKind::Street {
                return None;
            }
            let (s, _) = l.nearest_point(at.extend(l.start().z))?;
            let d = (l.at(s).0.truncate() - at).length();
            (d <= 250.0).then_some((i, (s, d)))
        })
        .collect();
    let nearest = goals.values().map(|g| g.1).min_by(f64::total_cmp)?;
    // Opposite carriageways may both serve a pin. Do not "reach" an isolated road by
    // silently picking an unrelated street hundreds of metres from the destination.
    goals.retain(|_, g| g.1 <= nearest + 8.0);
    // A cheaper arrival later on a lane cannot dominate an earlier arrival: only the
    // latter may reach a pin behind it. Keep the non-dominated (cost, entry) labels.
    struct Label {
        lane: usize,
        s: f32,
        cost: f32,
        parent: Option<usize>,
        active: bool,
    }
    let mut labels = vec![Label {
        lane: start,
        s: start_s,
        cost: 0.0,
        parent: None,
        active: true,
    }];
    let mut by_lane: HashMap<usize, Vec<usize>> = HashMap::new();
    by_lane.insert(start, vec![0]);
    let mut heap = BinaryHeap::new();
    heap.push(Node(0.0, 0));
    let mut best: Option<(f32, usize, f32)> = None;
    while let Some(Node(cost, state)) = heap.pop() {
        if !labels[state].active {
            continue;
        }
        if best.is_some_and(|b| cost > b.0) {
            break;
        }
        let i = labels[state].lane;
        let lane = &net.lanes[i];
        let from = labels[state].s;
        let time_per_m = lane_time(lane) / lane.length().max(0.5);
        if let Some(&(s, _)) = goals.get(&i) {
            if s + 0.1 >= from {
                let total = cost + (s - from).max(0.0) * time_per_m;
                if best.is_none_or(|b| total < b.0) {
                    best = Some((total, state, s));
                }
            }
        }
        let mut relax = |j: usize, cost: f32, s: f32| {
            if j >= net.lanes.len() || net.lanes[j].kind != LaneKind::Street {
                return;
            }
            let known = by_lane.entry(j).or_default();
            if known
                .iter()
                .any(|&k| labels[k].active && labels[k].cost <= cost && labels[k].s <= s + 0.05)
            {
                return;
            }
            for &k in known.iter() {
                if cost <= labels[k].cost && s <= labels[k].s + 0.05 {
                    labels[k].active = false;
                }
            }
            let next = labels.len();
            labels.push(Label {
                lane: j,
                s,
                cost,
                parent: Some(state),
                active: true,
            });
            known.push(next);
            heap.push(Node(cost, next));
        };
        let through = (lane.length() - from).max(0.0) * time_per_m;
        for &j in &lane.next {
            relax(j, cost + through, 0.0);
        }
        for j in [lane.left, lane.right].into_iter().flatten() {
            let Some(other) = net.lanes.get(j) else {
                continue;
            };
            let p = lane.at(from).0;
            let Some((s, _)) = other.nearest_point(p) else {
                continue;
            };
            if angle_diff(lane.at(from).1 as f64, other.at(s).1 as f64).abs() < 30.0 {
                relax(j, cost + 4.0, s);
            }
        }
    }
    let (_, mut state, end_s) = best?;
    let end_lane = labels[state].lane;
    let mut lanes = Vec::new();
    loop {
        lanes.push(labels[state].lane);
        match labels[state].parent {
            Some(p) => state = p,
            None => break,
        }
    }
    lanes.reverse();
    let keep: Vec<_> = lanes
        .iter()
        .enumerate()
        .filter_map(|(k, &i)| {
            let beside = lanes
                .get(k + 1)
                .is_some_and(|j| net.lanes[i].left == Some(*j) || net.lanes[i].right == Some(*j));
            (!beside).then_some(i)
        })
        .collect();
    Some(DestinationPath {
        start_s: keep
            .first()
            .and_then(|&i| net.lanes[i].nearest_point(bus))
            .map(|p| p.0)
            .unwrap_or(start_s),
        lanes: keep,
        end_s,
        end: net.lanes[end_lane].at(end_s).0,
    })
}

/// Roads whose start is this close to where another ends count as joined (m).
const GAP: f64 = 14.0;
/// What turning round costs, and stepping over a gap (s).
const TURN_ROUND: f32 = 25.0;
const STEP_OVER: f32 = 4.0;

/// The forgiving search: from any street near the vehicle (turning round costs a little), to
/// the street nearest the pin within 600 m, along linked roads and over small gaps.
fn route_forgiving(
    net: &Network,
    bus: DVec3,
    heading: f64,
    at: DVec2,
) -> Option<DestinationPath> {
    if !at.is_finite() || !bus.is_finite() || !heading.is_finite() {
        return None;
    }
    let street = |i: usize| net.lanes.get(i).is_some_and(|l| l.kind == LaneKind::Street);
    // the goals: the nearest street to the pin, and the others about as near
    let mut goals: HashMap<usize, (f32, f64)> = lanes_near(net, at, 600.0)
        .into_iter()
        .filter(|&i| street(i))
        .filter_map(|i| {
            let l = &net.lanes[i];
            let (s, _) = l.nearest_point(at.extend(l.start().z))?;
            let d = (l.at(s).0.truncate() - at).length();
            (d <= 600.0).then_some((i, (s, d)))
        })
        .collect();
    let nearest = goals.values().map(|g| g.1).min_by(f64::total_cmp)?;
    goals.retain(|_, g| g.1 <= nearest + 15.0);
    // the starts: every street near the vehicle, the way it faces or not
    let mut starts: Vec<(usize, f32, f32)> = Vec::new();
    for radius in [40.0, 120.0, 300.0] {
        starts = lanes_near(net, bus.truncate(), radius)
            .into_iter()
            .filter(|&i| street(i))
            .filter_map(|i| {
                let l = &net.lanes[i];
                let (s, d) = l.nearest_point(bus)?;
                if d > radius {
                    return None;
                }
                let turn = angle_diff(heading, l.at(s).1 as f64).abs() > 100.0;
                Some((i, s, d as f32 * 0.2 + if turn { TURN_ROUND } else { 0.0 }))
            })
            .collect();
        if !starts.is_empty() {
            break;
        }
    }
    if starts.is_empty() {
        return None;
    }
    // states: entering lane `i` at `s`; the starts first, then each lane from its start
    struct State {
        lane: usize,
        s: f32,
        cost: f32,
        parent: Option<usize>,
    }
    let mut states: Vec<State> = Vec::new();
    let mut entered: HashMap<usize, usize> = HashMap::new();
    let mut heap = BinaryHeap::new();
    for &(i, s, c) in &starts {
        states.push(State { lane: i, s, cost: c, parent: None });
        heap.push(Node(c, states.len() - 1));
    }
    let mut best: Option<(f32, usize, f32)> = None;
    let mut done = 0usize;
    while let Some(Node(cost, k)) = heap.pop() {
        if cost > states[k].cost + 1e-3 {
            continue;
        }
        if best.is_some_and(|b| cost > b.0) {
            break;
        }
        done += 1;
        if done > 400_000 {
            break;
        }
        let (i, from) = (states[k].lane, states[k].s);
        let lane = &net.lanes[i];
        let time_per_m = lane_time(lane) / lane.length().max(0.5);
        if let Some(&(s, _)) = goals.get(&i) {
            if s + 0.1 >= from {
                let total = cost + (s - from).max(0.0) * time_per_m;
                if best.is_none_or(|b| total < b.0) {
                    best = Some((total, k, s));
                }
            }
        }
        let through = cost + (lane.length() - from).max(0.0) * time_per_m;
        let mut go = |j: usize, c: f32, states: &mut Vec<State>, heap: &mut BinaryHeap<Node>| {
            if !street(j) || j == i {
                return;
            }
            match entered.get(&j) {
                Some(&e) if states[e].cost <= c => {}
                Some(&e) => {
                    states[e].cost = c;
                    states[e].parent = Some(k);
                    heap.push(Node(c, e));
                }
                None => {
                    states.push(State { lane: j, s: 0.0, cost: c, parent: Some(k) });
                    entered.insert(j, states.len() - 1);
                    heap.push(Node(c, states.len() - 1));
                }
            }
        };
        for &j in &lane.next {
            go(j, through, &mut states, &mut heap);
        }
        for j in [lane.left, lane.right].into_iter().flatten() {
            go(j, cost + 4.0, &mut states, &mut heap);
        }
        // over a small gap to a road that starts near where this one ends
        let end = lane.at(lane.length()).0;
        let h = lane.at(lane.length()).1 as f64;
        for j in lanes_near(net, end.truncate(), GAP) {
            if j == i || lane.next.contains(&j) || !street(j) {
                continue;
            }
            let o = &net.lanes[j];
            let (sp, sh) = o.at(0.0);
            if (sp - end).truncate().length() <= GAP && angle_diff(h, sh as f64).abs() < 75.0 {
                go(j, through + STEP_OVER, &mut states, &mut heap);
            }
        }
    }
    let (_, mut k, end_s) = best?;
    let end_lane = states[k].lane;
    let mut lanes = vec![];
    loop {
        lanes.push(states[k].lane);
        match states[k].parent {
            Some(p) => k = p,
            None => break,
        }
    }
    lanes.reverse();
    let start_s = states[k].s;
    Some(DestinationPath {
        lanes,
        start_s,
        end_s,
        end: net.lanes[end_lane].at(end_s).0,
    })
}

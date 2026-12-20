//! Cars with a destination (BlueOmsi): a backup unit that drives to the player, a car that
//! flees from them. Where the road forks, such a car takes the way that serves its goal
//! (`ai_state::goal_choice`) instead of the traffic's usual choice, and it drives as an
//! emergency vehicle on an active drive (`emergency::active`): over the limit, through
//! junctions kept for it, with the traffic making way.
//!
//! For a place to drive to, every lane gets the distance from its start to the place, worked
//! out once backwards over the network (Dijkstra over the lanes' links, backwards from the lanes near
//! the place); a fork then takes the way with the least distance left. A car fleeing looks
//! one lane past each fork for the way that ends furthest from what it flees.

use std::cmp::Ordering;
use std::collections::BinaryHeap;
use std::sync::Arc;

use super::*;
use crate::traffic::Goal;

/// Lanes within this distance of the place count as being there (m).
const AT_PLACE: f64 = 25.0;

#[derive(PartialEq)]
struct Item(f32, usize);
impl Eq for Item {}
impl PartialOrd for Item {
    fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
        Some(self.cmp(o))
    }
}
impl Ord for Item {
    // (a min-heap on the cost)
    fn cmp(&self, o: &Self) -> Ordering {
        o.0.partial_cmp(&self.0).unwrap_or(Ordering::Equal)
    }
}

/// Per lane of `net`, how far it is from the lane's start to `place` (f32::INFINITY where no
/// way leads there). Only lanes of streets are driven.
pub fn distances_to(net: &Network, place: DVec3) -> Vec<f32> {
    let n = net.lanes.len();
    let mut cost = vec![f32::INFINITY; n];
    let mut heap = BinaryHeap::new();
    let mut seed = |l: usize, s: f32, cost: &mut Vec<f32>, heap: &mut BinaryHeap<Item>| {
        if s < cost[l] {
            cost[l] = s;
            heap.push(Item(s, l));
        }
    };
    let mut any = false;
    for (i, l) in net.lanes.iter().enumerate() {
        if l.kind != LaneKind::Street {
            continue;
        }
        if let Some((s, d)) = l.nearest_point(place) {
            if d <= AT_PLACE {
                seed(i, s.max(0.0), &mut cost, &mut heap);
                any = true;
            }
        }
    }
    if !any {
        if let Some((i, s, _)) = net.nearest_lane(place, LaneKind::Street) {
            seed(i, s.max(0.0), &mut cost, &mut heap);
        }
    }
    // (the lanes that lead into each, from `next`: `Network::prev` is kept only for some)
    let mut into: Vec<Vec<usize>> = vec![Vec::new(); n];
    for (i, l) in net.lanes.iter().enumerate() {
        for &m in &l.next {
            if m < n {
                into[m].push(i);
            }
        }
    }
    while let Some(Item(c, u)) = heap.pop() {
        if c > cost[u] {
            continue;
        }
        for &p in &into[u] {
            let lp = &net.lanes[p];
            if lp.kind != LaneKind::Street {
                continue;
            }
            let nc = c + lp.length();
            if nc < cost[p] {
                cost[p] = nc;
                heap.push(Item(nc, p));
            }
        }
    }
    cost
}

impl TrafficSim {
    fn goal_car(&mut self, id: u64) -> Option<&mut AiCar> {
        self.cars
            .iter_mut()
            .find(|c| c.id == id && !c.is_bus() && !c.is_rail() && c.bus.is_none())
    }

    /// Car `id` drives to `place` with priority, taking at every fork the way with the least
    /// distance left. False for no such car (or a bus, a rail vehicle).
    pub fn drive_to(&mut self, id: u64, place: DVec3) -> bool {
        let cost = distances_to(&self.net, place);
        let Some(car) = self.goal_car(id) else {
            return false;
        };
        car.state.goal = Some(Arc::new(Goal::To { cost }));
        car.state.forced_priority = true;
        // (what it planned past the next lane is planned again with the goal)
        car.state.ahead.clear();
        true
    }

    /// Car `id` crashed (a plugin's accident: a police call's collision): knocked off its
    /// route as when the player hits it - it slides `push` (m/s, x east, y north), turns
    /// at `spin` deg/s, takes the dent of a blow at `speed` km/h on the side `push` comes
    /// from, puts its hazards on and stands where it ends up until it is removed or
    /// [`Self::unwreck`]ed. False for no such car, a bus, a train or a car that cannot move.
    pub fn wreck(&mut self, id: u64, push: DVec2, spin: f64, speed: f32) -> bool {
        let Some(car) = self.cars.iter_mut().find(|c| c.id == id) else {
            return false;
        };
        if car.is_bus()
            || car.is_rail()
            || car.vehicle.ty.def.fixed
            || car.body.kind != crate::ai_motion::MotionKind::Road
        {
            return false;
        }
        car.body.set_loose(true);
        let mass = car.vehicle.physics.mass_kg.max(500.0);
        let v = push.length() as f32;
        if v > 0.0 {
            // (as from a car as heavy as itself: half the blow's speed stays with it)
            car.body.collision_impulse(push * 2.0, v, mass, mass);
        }
        car.body.spin(spin);
        car.state.hazards = true;
        car.state.speed = 0.0;
        let s = (speed / 3.6).max(0.0);
        if s > 0.0 {
            // the dent: where the blow came from, at the body's edge
            let local = car.vehicle.body_rotation().inverse();
            let into = local.transform_vector3(glam::Vec3::new(push.x as f32, push.y as f32, 0.0));
            let into = into.normalize_or_zero();
            let point = -into * (car.half_width + 0.5) + glam::Vec3::new(0.0, 0.0, 0.7);
            car.vehicle
                .receive_dynamic_impact(point, into * s, s, 0.5 * mass * s * s);
        }
        true
    }

    /// A car [`Self::wreck`]ed back onto its route, its hazards off.
    pub fn unwreck(&mut self, id: u64) -> bool {
        let Some(car) = self.cars.iter_mut().find(|c| c.id == id) else {
            return false;
        };
        if !car.body.is_loose() {
            return false;
        }
        car.body.set_loose(false);
        car.state.hazards = false;
        true
    }

    /// Car `id` flees from `from`: priority, and at every fork the way that leads furthest
    /// away. Called again as the pursuer moves.
    pub fn flee_from(&mut self, id: u64, from: DVec3) -> bool {
        let Some(car) = self.goal_car(id) else {
            return false;
        };
        let fresh = !matches!(car.state.goal.as_deref(), Some(Goal::Flee { .. }));
        car.state.goal = Some(Arc::new(Goal::Flee {
            from: from.truncate(),
        }));
        car.state.forced_priority = true;
        // a car told to stop by the police that flees does not stop any more
        if car.double_park.is_some_and(|d| d.ordered) {
            car.double_park = None;
            car.state.hazards = false;
        }
        if fresh {
            car.state.ahead.clear();
        }
        true
    }

    /// Car `id` drives as the traffic does again.
    pub fn clear_goal(&mut self, id: u64) -> bool {
        let Some(car) = self.cars.iter_mut().find(|c| c.id == id) else {
            return false;
        };
        car.state.goal = None;
        car.state.forced_priority = false;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::super::scenario_tests::{add_car, street, traffic, Fixture};
    use super::*;

    const DT: f32 = 0.05;

    fn run(t: &mut TrafficSim, secs: f32) {
        for _ in 0..(secs / DT).round() as usize {
            t.tick(DT, None);
        }
    }

    /// A road north to a fork at 200 m: one way on north-east, one north-west.
    fn fork() -> (Fixture, TrafficSim, u64) {
        let f = Fixture::new();
        let mut net = Network {
            lanes: vec![
                street(DVec3::ZERO, 0.0, 200.0),
                street(DVec3::new(0.0, 200.0, 0.0), 15.0, 300.0),
                street(DVec3::new(0.0, 200.0, 0.0), -15.0, 300.0),
            ],
            ..Default::default()
        };
        net.link(1.5);
        let mut t = traffic(&f, net);
        let id = add_car(&mut t, &f, 0, 20.0, 0x60a1, Some(10.0));
        (f, t, id)
    }

    fn lane_of(t: &TrafficSim, id: u64) -> usize {
        t.cars.iter().find(|c| c.id == id).unwrap().state.lane
    }

    #[test]
    fn the_lane_costs_lead_to_the_place() {
        let (_f, t, _) = fork();
        let east_end = t.net.lanes[1].end();
        let cost = distances_to(&t.net, east_end);
        assert!(cost[1].is_finite() && cost[0].is_finite());
        assert!(cost[2].is_infinite(), "the west way does not lead east: {}", cost[2]);
        assert!((cost[0] - (cost[1] + t.net.lanes[0].length())).abs() < 1.0);
    }

    #[test]
    fn a_car_with_a_place_takes_the_way_there_both_ways() {
        for (way, other) in [(1usize, 2usize), (2, 1)] {
            let (_f, mut t, id) = fork();
            let end = t.net.lanes[way].end();
            assert!(t.drive_to(id, end));
            run(&mut t, 22.0);
            assert_eq!(lane_of(&t, id), way, "took {} not {}", lane_of(&t, id), other);
            assert!(t.cars.iter().find(|c| c.id == id).unwrap().state.priority_drive);
        }
    }

    #[test]
    fn a_fleeing_car_takes_the_way_away_and_will_not_stand() {
        let (_f, mut t, id) = fork();
        assert!(t.order_stop(id));
        // the pursuer stands north-east of the fork: away is north-west
        let from = t.net.lanes[1].end();
        assert!(t.flee_from(id, from));
        run(&mut t, 22.0);
        assert_eq!(lane_of(&t, id), 2);
        assert_eq!(t.stop_state(id), Some((false, false)), "no longer stopping");
        assert!(t.clear_goal(id));
        assert!(!t.cars.iter().find(|c| c.id == id).unwrap().state.forced_priority);
    }
}

# BlueOmsi: The Omsi 2 Policing mod

**BlueOmsi** is an independent fork of [openOMSI](https://github.com/openOMSI-org/openOMSI)
that adds police and emergency-service gameplay: a control room with calls at real streets,
traffic stops, a speed laser, accidents, breakdowns and roadworks on the road.
It is **not** an official openOMSI release and is not endorsed by the openOMSI project.

## What BlueOmsi adds

* **Engine:** `traffic.pull_over(id)`, `traffic.release(id)`, `traffic.stop_state(id)` and
  `traffic.set_priority(on)`, `traffic.drive_to(id, at)`, `traffic.flee(id, from)` and
  `traffic.clear_goal(id)` for plugins (cars that route to a place or flee from one): an AI car brakes to a stop, puts its hazards on and stands until released
  (`crates/omsi-sim/src/ai_traffic/double_park.rs`).
* **The police mod** (`plugins/police`): go on duty, take calls from the control room,
  stop and check cars, measure speeds, hand out fines and make arrests. Calls put cars,
  warning triangles, pylons and flashing blue lights on the road.
* Its own name, logo, launcher identity and update channel (signed with BlueOmsi's own key).
* A website: https://tegelbus.github.io/BlueOmsi/ (from `site/`).

Traffic making way for a vehicle with lights and siren was already in openOMSI: a vehicle
whose script sets `TrafficPriority` above 0.5 gets a corridor.

## The police mod

| Key | Does |
| --- | --- |
| Ctrl+D | on / off duty |
| Ctrl+P | the control-room panel on / off (it takes clicks as it is) |
| Ctrl+A | accept the call offered |
| Ctrl+Y | priority: the traffic makes way as for lights and siren |
| Ctrl+B | backup: a second unit routes to you with lights and siren and stands by you |
| Ctrl+S | stop the car ahead of you |
| Ctrl+K | check: the plate from the car, licence and breath test at the window on foot, question a person, take a statement |
| Ctrl+L | laser: the speed of the car ahead |
| Ctrl+R | let the stopped car go |

On foot (step out of the car): walk to the driver's window for the licence and breath test,
to the cars of an accident for statements, to the person of a disturbance or a suspicious
situation to identify and search them. Points for calls, stops, fines and arrests bring
ranks from Cadet to Chief Inspector. Now and then a driver does not stop: a pursuit, ended by
boxing the car in (stay close while it slows down). A marker on the screen shows where to go.

Ambulances and tow trucks drive in with lights to collisions (or on request from the panel).
Other units patrol the streets and talk on the radio; going off duty shows a shift report. The
navigator routes you to each call. Calls include collisions, breakdowns, roadworks, traffic and
DUI checks, speeding complaints, disturbances, suspicious people, shoplifting, stolen vehicles
(ANPR), missing persons and road rage; the unit chosen in the launcher (Emergency Response,
Traffic Police, Community Policing) decides which come.

**Install:** download `BlueOmsi-<version>-windows-x64-setup.exe` from the
[latest release](https://github.com/TegelBus/BlueOmsi/releases/latest) and run it (no
administrator rights needed). Then open **BlueOmsi** from the Start menu or the desktop.

The launcher opens on the **Shift** screen: choose the area, the unit, the vehicle and the
shift, and press START SHIFT.

Plugins are off on a fresh install: in the launcher, **Settings → General**, switch off
**Disable plugins**.

## Building

As openOMSI: see [docs/BUILDING.md](docs/BUILDING.md). The workflow
`.github/workflows/blueomsi.yml` builds Windows x64 with the launcher on GitHub Actions.

## Licence

BlueOmsi, like openOMSI, is licensed under the [GNU AGPL v3 only](LICENSE). The original
openOMSI README is kept as [README-openOMSI.md](README-openOMSI.md); see also
[NOTICE.md](NOTICE.md), [CONTRIBUTORS.md](CONTRIBUTORS.md) and [TRADEMARKS.md](TRADEMARKS.md).
"openOMSI" is used here only to say truthfully where BlueOmsi comes from.
